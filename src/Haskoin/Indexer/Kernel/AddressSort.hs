-- |
-- Module      : Haskoin.Indexer.Kernel.AddressSort
-- Copyright   : (c) Haskoin Developers
-- License     : MIT
-- Stability   : experimental
-- Portability : POSIX
--
-- The address sort kernel in C, @cbits\/haskoin_indexer_address_sort.c@:
-- sorts the funding records or the history records of a bucket by
-- address key, transaction and position, for step 4 of the first
-- build.
--
-- == The problem
--
-- Step 4 sorts 3.7 billion funding records and 3.6 billion history
-- records of mainnet, a bucket at a time. A sort that knows nothing of
-- the records ("Sediment.Sort") moves each record three times, once for
-- each byte of the key where the records of a bucket still differ. It
-- was half of the processor time of the step.
--
-- == The design
--
-- The kernel deals each record to a small group of neighbour keys, and
-- keeps the order that the records of a group had. In a group it finds
-- the address of each record with a table, sorts the addresses only,
-- and merges the runs of each address, which the scan left in the order
-- of the chain. A group that is too large for that is cut into groups
-- again. The C header says how, why every array comes out sorted
-- whatever its keys, how often a record is copied, and what was
-- rejected.
--
-- == The spare
--
-- The kernel works in a t'Spare', memory that the caller lends it: room
-- for half of the records, which it deals to, and 4 MiB, where it
-- orders a group. Half, and not all: the first half of the records goes
-- to the spare, and the second half to the start of the array. A group
-- is then sorted from these two parts straight to its place in the
-- array.
--
-- Step 4 has that memory already. Its spare is the buffer that it then
-- writes the address records of the bucket to, which has room for half
-- of the bytes of the records of the bucket
-- ('Haskoin.Indexer.Build.AddressesPlan.bucketNeed'): one allocation
-- for both. 'withSpare' allocates a spare for a caller that has no such
-- buffer: the sorts of a string, here. One spare serves the sort of the
-- funding records and then the one of the history records.
--
-- == The result
--
-- The result is the one of 'Sediment.Sort.sortBuffer' with the first 20
-- bytes of a funding record, or the 16 bytes of a history record, as
-- the key: the order of the bytes. Records with equal keys keep the
-- order that they had, and step 4 has none that differ.
--
-- == The range of the keys
--
-- Each sort takes the lowest and the highest number that the first 4
-- bytes of a key of the bucket can have
-- ('Haskoin.Indexer.Kernel.Route.bucketNumbers'). It is a hint: the
-- kernel cuts that range into groups without a pass that reads it. A
-- key outside the range is sorted to its place like any other, so a
-- wrong range costs time and nothing else. A caller that knows nothing
-- gives the whole range, from 'minBound' to 'maxBound'.
--
-- == The foreign call
--
-- The call is @safe@: the sort of a bucket of mainnet takes tenths of a
-- second, and a task that sorts must not hold the other threads at a
-- collection. So the records must be in memory that the collector does
-- not move: the C heap, or a pinned array.
module Haskoin.Indexer.Kernel.AddressSort
  ( -- * The spare
    Spare (..),
    spareBytes,
    withSpare,

    -- * A bucket in the C heap
    sortFundings,
    sortHistories,

    -- * A string of records
    sortedFundings,
    sortedHistories,
  )
where

import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Internal qualified as BI
import Data.ByteString.Unsafe (unsafeUseAsCStringLen)
import Data.Word (Word32, Word8)
import Foreign.C.Types (CInt (..), CSize (..))
import Foreign.ForeignPtr (withForeignPtr)
import Foreign.Marshal.Utils (copyBytes)
import Foreign.Ptr (Ptr, castPtr)
import Haskoin.Indexer.Files.Address.Build (fundingSize, historySize)
import Sediment.Drive (withMemory)
import System.IO.Unsafe (unsafePerformIO)

-- | Memory that a sort works in, with the count of its bytes: 'spareBytes'
-- at least, at an address that is a multiple of 8, as the C library
-- gives it. A sort may write anything to it.
data Spare = Spare !(Ptr Word8) !Int

-- | The bytes of the spare for the sorts of this count of funding
-- records and of this count of history records, one after the other:
-- the half of the records of the kind that takes more bytes, rounded up
-- to a record, and 4 MiB.
--
-- The 4 MiB are @HASKOIN_INDEXER_ADDRESS_SORT_GROUP@ of the C header:
-- what the kernel takes at most to order a group, 53,000 funding records
-- or 65,000 history records. It cuts a bucket into 1,025 to 2,048
-- groups, so the groups of a bucket of 50 million records of a kind fit,
-- nearly three times the largest bucket of mainnet. Larger groups, and
-- those of an address with more records than that, are cut again.
spareBytes :: Int -> Int -> Int
spareBytes fundings histories = groupBytes + max (fundingSize * half fundings) (historySize * half histories)
  where
    half count = (max 0 count + 1) `div` 2

-- | What the kernel takes at most of a spare to order a group.
groupBytes :: Int
groupBytes = 4 * 1024 * 1024

-- | Runs an action with a spare for the sorts of this count of funding
-- records and of this count of history records, in memory of the C heap,
-- and frees it.
withSpare :: Int -> Int -> (Spare -> IO a) -> IO a
withSpare fundings histories action = withMemory size (\memory -> action (Spare memory size))
  where
    size = spareBytes fundings histories

-- | Sorts this count of funding records at the pointer by their first
-- 20 bytes: address key, transaction number, position. The pair is the
-- range of the first 4 bytes of the keys, as a hint: see the head of the
-- module.
--
-- 'False' when the spare is not one for this count of records: nothing
-- is sorted then.
sortFundings :: Spare -> (Word32, Word32) -> Ptr Word8 -> Int -> IO Bool
sortFundings = sortWith c_sort_fundings

-- | The same for history records, by all their 16 bytes: address key,
-- transaction number.
sortHistories :: Spare -> (Word32, Word32) -> Ptr Word8 -> Int -> IO Bool
sortHistories = sortWith c_sort_histories

-- | A sort of the kernel: the records, their count, the range, the
-- spare and its size.
type Sort = Ptr Word8 -> CSize -> Word32 -> Word32 -> Ptr Word8 -> CSize -> IO CInt

-- | Calls a sort of the kernel.
sortWith :: Sort -> Spare -> (Word32, Word32) -> Ptr Word8 -> Int -> IO Bool
sortWith sort (Spare spare size) (first, final) records count =
  (== 0) <$> sort records (fromIntegral count) first final spare (fromIntegral size)

-- | The funding records of a string, sorted as 'sortFundings' sorts
-- them, with the same hint. For tests and small arrays. Bytes after the
-- last whole record are left where they are.
sortedFundings :: (Word32, Word32) -> ByteString -> ByteString
sortedFundings range records = sortedWith sortFundings (withSpare count 0) count range records
  where
    count = BS.length records `div` fundingSize

-- | The history records of a string, sorted as 'sortHistories' sorts
-- them.
sortedHistories :: (Word32, Word32) -> ByteString -> ByteString
sortedHistories range records = sortedWith sortHistories (withSpare 0 count) count range records
  where
    count = BS.length records `div` historySize

-- | A copy of a string that starts with this count of records, sorted by
-- the kernel in a spare for them.
sortedWith ::
  (Spare -> (Word32, Word32) -> Ptr Word8 -> Int -> IO Bool) ->
  ((Spare -> IO Bool) -> IO Bool) ->
  Int ->
  (Word32, Word32) ->
  ByteString ->
  ByteString
sortedWith sort spared count range records = unsafePerformIO $
  unsafeUseAsCStringLen records $ \(source, bytes) -> do
    -- Pinned memory, as the call is safe
    copy <- BI.mallocByteString bytes
    _ <- withForeignPtr copy $ \target -> do
      copyBytes target (castPtr source) bytes
      spared (\spare -> sort spare range target count)
    pure (BI.BS copy bytes)

-- | @haskoin_indexer_address_sort_fundings@: answers a status of the C
-- header, 0 when the records are sorted.
foreign import ccall safe "haskoin_indexer_address_sort_fundings"
  c_sort_fundings :: Sort

-- | @haskoin_indexer_address_sort_histories@: the same for history
-- records.
foreign import ccall safe "haskoin_indexer_address_sort_histories"
  c_sort_histories :: Sort
