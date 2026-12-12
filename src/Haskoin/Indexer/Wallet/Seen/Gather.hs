{-# LANGUAGE NoFieldSelectors #-}
{-# LANGUAGE OverloadedRecordDot #-}

-- |
-- Module      : Haskoin.Indexer.Wallet.Seen.Gather
-- Copyright   : (c) Haskoin Developers
-- License     : MIT
-- Stability   : experimental
-- Portability : POSIX
--
-- The fingerprints of a run of a fold of the seen set, gathered from the
-- pieces of keys that the caller of the fold gives, then sorted where
-- they are, ready for the coder ("Haskoin.Indexer.Wallet.Seen.Writer").
--
-- A fold writes several runs at the same time, each in a thread of its
-- own, so it holds several runs before it writes them. A run is held as
-- its fingerprints, not as its keys: the first bytes of each key are
-- copied when a piece is given, so that the caller's piece is not kept,
-- and the keys are copied once. The fingerprints of a run lie in one
-- array of pinned memory, which the sort kernel then sorts in place: no
-- second array. The array grows by doubling as the pieces come, up to
-- the most of the run, so that a fold of a few keys does not take the
-- memory of a whole run, and a policy of very large runs takes only what
-- its keys fill.
module Haskoin.Indexer.Wallet.Seen.Gather
  ( Gathered,
    gathering,
    gatheredCount,
    gatheredFull,
    gatherKeys,
    sortGathered,
  )
where

import Control.Monad (when)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Internal qualified as BI
import Data.Word (Word8)
import Foreign.ForeignPtr (ForeignPtr, withForeignPtr)
import Foreign.Marshal.Utils (copyBytes)
import Foreign.Ptr (plusPtr)
import Haskoin.Indexer.Scan.AddressKey (addressKeySize)
import Haskoin.Indexer.Wallet.Seen.Coder (Width, copyFingerprints, sortFingerprints, widthBytes)

-- | The fingerprints of a run gathered so far. Each call of 'gatherKeys'
-- gives a new value that may share the array of the one before and write
-- past its count: only the last value of a run may be used. Its fields
-- are strict, so that a count is never a thunk that holds what it
-- counts.
data Gathered = Gathered
  { width :: !Width,
    -- | the most fingerprints of the run
    most :: !Int,
    -- | the array, pinned, as the copy and the sort are safe calls
    array :: !(ForeignPtr Word8),
    -- | the fingerprints that the array has room for
    room :: !Int,
    -- | the fingerprints that it holds, from its start
    count :: !Int
  }

-- | A run of no fingerprint yet, of so many at most (1 at least): no
-- memory until the first keys come.
gathering :: Width -> Int -> Gathered
gathering width most = Gathered {width, most = max 1 most, array = BI.nullForeignPtr, room = 0, count = 0}

-- | The fingerprints that a run holds.
gatheredCount :: Gathered -> Int
gatheredCount gathered = gathered.count

-- | Whether a run holds as many fingerprints as it may.
gatheredFull :: Gathered -> Bool
gatheredFull gathered = gathered.count >= gathered.most

-- | Gathers the fingerprints of as many keys of a piece as the run has
-- room for, after those that it holds: the run, and the keys of the piece
-- that do not fit, for the next run. A piece of address keys of 12 bytes
-- one after the other; one that is not whole keys is refused.
gatherKeys :: Gathered -> ByteString -> IO (Either String (Gathered, ByteString))
gatherKeys gathered piece
  | BS.length piece `mod` addressKeySize /= 0 = pure (Left "the address keys of a fold are not whole keys")
  | otherwise = do
      let (now, later) = BS.splitAt ((gathered.most - gathered.count) * addressKeySize) piece
          count = gathered.count + BS.length now `div` addressKeySize
          bytes = widthBytes gathered.width
      grown <- withRoom count gathered
      copied <- withForeignPtr grown.array $ \out -> copyFingerprints gathered.width now (out `plusPtr` (gathered.count * bytes))
      -- Built before it is given, so that a result not yet read does not
      -- hold the piece
      let !run = grown {count}
      pure ((run, later) <$ copied)

-- | A run with an array that has room for so many fingerprints: the same
-- array if it has, or a new one, twice as large or as large as needed,
-- and never above the most of the run, with the fingerprints held copied.
withRoom :: Int -> Gathered -> IO Gathered
withRoom needed gathered
  | needed <= gathered.room = pure gathered
  | otherwise = do
      let room = min gathered.most (max needed (2 * gathered.room))
          bytes = widthBytes gathered.width
      array <- BI.mallocByteString (room * bytes)
      -- No copy from a run of no fingerprint, whose array is no memory
      when (gathered.count > 0) . withForeignPtr array $ \to ->
        withForeignPtr gathered.array $ \from -> copyBytes to from (gathered.count * bytes)
      pure gathered {array, room}

-- | The fingerprints of a run, sorted in place, with their duplicates: a
-- 'ByteString' over the array of the run, ready for
-- 'Haskoin.Indexer.Wallet.Seen.Coder.encodeMore', which skips the
-- duplicates. The run may no longer be used.
sortGathered :: Gathered -> IO (Either String ByteString)
sortGathered gathered = do
  sorted <- withForeignPtr gathered.array $ \memory -> sortFingerprints gathered.width memory gathered.count
  pure (BI.BS gathered.array (gathered.count * widthBytes gathered.width) <$ sorted)
