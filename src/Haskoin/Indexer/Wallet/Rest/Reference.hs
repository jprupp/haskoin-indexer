{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE NoFieldSelectors #-}

-- |
-- Module      : Haskoin.Indexer.Wallet.Rest.Reference
-- Copyright   : (c) Haskoin Developers
-- License     : MIT
-- Stability   : experimental
-- Portability : POSIX
--
-- The walk of a block that wallet mode read through REST, and of its
-- spent outputs, written in Haskell: the definition of the right answer
-- for the walk in C (@cbits\/haskoin_indexer_walk.h@) that
-- 'Haskoin.Indexer.Wallet.Rest.Block.checkSpent' calls.
--
-- == The problem
--
-- The walk in C writes the record of each output and each input of a
-- block, whose key and places wallet mode trusts to find every payment: a
-- wrong key or a wrong place would miss one, silently. This module does
-- the same work in plain loops over the bytes, with a bound tested before
-- each read, and with the key function of the scanner for each script
-- ('Haskoin.Indexer.Kernel.ScanRecords.outputKey'). It was the walk of
-- wallet mode until the walk in C took its place for its speed: it takes
-- 108 ns, and allocates about 1 kB, for each output and each input of a
-- block of Bitcoin mainnet, and the walk in C 48 ns and nothing. A
-- test gives both the same blocks, whole and damaged, and demands the
-- same records, byte for byte, and the same refusals, word for word.
--
-- == Since it was the walk of wallet mode
--
-- Two cases, which no block that the scanner took can reach, are now
-- defined, the same way in the walk in C:
--
-- * The end of a transaction is that of its record of the scan, or the
--   end of the bytes when that comes first. Before, the record of a scan
--   of other bytes, longer ones, made the walk read past the bytes.
-- * Bytes of 4 GiB or more are refused: a place in a record has 4 bytes,
--   and the place of a script past 4 GiB was cut to its low 4 bytes.
--   Only the spent outputs of a block of Bitcoin Cash of 32 MB could be
--   that long, if most of its inputs spent outputs of 10,000 bytes.
module Haskoin.Indexer.Wallet.Rest.Reference
  ( checkSpent,
    spentOutputs,
  )
where

import Control.Monad (forM_, unless, when)
import Control.Monad.ST (runST)
import Data.Bifunctor (first)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Unsafe qualified as BS (unsafeDrop, unsafeTake)
import Data.Vector.Storable qualified as VS
import Data.Vector.Storable.Mutable qualified as VSM
import Data.Vector.Unboxed qualified as VU
import Data.Vector.Unboxed.Mutable qualified as VUM
import Haskoin.Indexer.Kernel.ScanRecords (AddressKinds, outputKey)
import Haskoin.Indexer.Scan.AddressKey (noKeySecret)
import Haskoin.Indexer.Scan.Record (BlockScan (..), TxRecord (..))
import Haskoin.Indexer.Wallet.Rest.Block (BlockFailure (..), BlockInput (..), BlockOutput (..), CheckedBlock (..), ScannedBlock (..), compactAt, littleEndian)

-- | A block whose bytes passed 'Haskoin.Indexer.Wallet.Rest.Block.checkBytes',
-- with its spent outputs, checked: as many transactions as the block has,
-- as many outputs for each as it has inputs (none for the coinbase), and
-- no byte after them.
checkSpent :: AddressKinds -> ScannedBlock -> ByteString -> Either BlockFailure CheckedBlock
checkSpent kinds ScannedBlock {hash, header, bytes, scan} spentBytes = do
  let txs = scan.txs
      outputStarts = VU.scanl' (+) 0 (VU.generate (VS.length txs) (\at -> (txs VS.! at).outputCount))
      -- The coinbase spends no output
      inputCounts = VU.generate (VS.length txs) (\at -> if at == 0 then 0 else (txs VS.! at).inputCount)
  (counts, spent) <- first SpentUnreadable (spentOutputs kinds spentBytes)
  unless (VU.length counts == VS.length txs) $ Left (SpentTxCount (VU.length counts) (VS.length txs))
  forM_ (VU.findIndex id (VU.zipWith (/=) counts inputCounts)) $ \at ->
    Left (SpentInputCount at (counts VU.! at) (inputCounts VU.! at))
  (outputs, outpoints) <- walkBlock kinds bytes txs (VU.last outputStarts) (VS.length spent)
  pure
    CheckedBlock
      { hash,
        header,
        bytes,
        spentBytes,
        scan,
        outputs,
        inputs = VS.generate (VS.length spent) (\at -> BlockInput (outpoints VU.! at) (spent VS.! at)),
        outputStarts,
        inputStarts = VU.scanl' (+) 0 inputCounts
      }

-- | The outputs of every transaction of a block, and the places of the
-- outpoints of its inputs but the one of the coinbase, in the order of the
-- block, written straight into arrays of so many outputs and inputs. The
-- scanner checked these bytes already, so the walk steps over the fields
-- that it counted; a field that ends past its transaction, or another
-- count than the scan's, is still refused.
walkBlock :: AddressKinds -> ByteString -> VS.Vector TxRecord -> Int -> Int -> Either BlockFailure (VS.Vector BlockOutput, VU.Vector Int)
walkBlock kinds bytes txs outputCount inputCount = runST $ do
  outputs <- VSM.unsafeNew outputCount
  outpoints <- VUM.unsafeNew inputCount
  let eachTx at output input
        | at == VS.length txs = Right <$> ((,) <$> VS.unsafeFreeze outputs <*> VU.unsafeFreeze outpoints)
        | otherwise = case compactAt bytes end afterVersion of
            Just (ins, place)
              | ins /= tx.inputCount -> refused "another count of inputs than the scan's"
              | at > 0 && input + ins > inputCount -> refused "more inputs than spent outputs"
              | otherwise -> eachInput ins place input
            Nothing -> refused "its count of inputs ends past it"
        where
          tx = txs VS.! at
          -- Never past the bytes, whatever the scan
          end = min (tx.offset + tx.size) (BS.length bytes)
          -- The marker and the flag of a transaction with witnesses (BIP
          -- 144), which its size without witnesses leaves out
          afterVersion = tx.offset + 4 + (if tx.size /= tx.baseSize then 2 else 0)
          refused = pure . Left . TxUnreadable at
          -- An input: the outpoint, 36 bytes, the script and the sequence
          eachInput 0 place input' = case compactAt bytes end place of
            Just (outs, next) | outs == tx.outputCount -> eachOutput 0 next input'
            _ -> refused "another count of outputs than the scan's"
          eachInput left place input' = case compactAt bytes end (place + 36) of
            Just (size, script)
              | script + size + 4 <= end -> do
                  -- The coinbase spends no outpoint
                  when (at > 0) (VUM.unsafeWrite outpoints input' place)
                  eachInput (left - 1) (script + size + 4) (if at > 0 then input' + 1 else input')
            _ -> refused "an input ends past it"
          eachOutput done place input'
            | done == tx.outputCount = eachTx (at + 1) (output + done) input'
            | otherwise = case outputAt kinds bytes end place of
                Just (paid, next) -> VSM.unsafeWrite outputs (output + done) paid >> eachOutput (done + 1) next input'
                Nothing -> refused "an output ends past it"
  if tooLarge bytes then pure (Left (TxUnreadable 0 tooLargeWords)) else eachTx 0 0 0

-- | The outputs that each transaction of a block spends, from the answer of
-- @\/rest\/spenttxouts@: the count of the spent outputs of each
-- transaction, in the order of the block, and all of them in that order.
-- Each script is placed in these bytes.
--
-- A first walk checks the form and counts the outputs; a second one
-- writes them into an array of that size.
spentOutputs :: AddressKinds -> ByteString -> Either String (VU.Vector Int, VS.Vector BlockOutput)
spentOutputs kinds bytes = do
  when (tooLarge bytes) (Left tooLargeWords)
  (count, start) <- maybe (Left "the bytes end inside the count of transactions") Right (compactAt bytes size 0)
  when (count > size) (Left "more transactions than bytes")
  counts <- runST $ do
    counts <- VUM.unsafeNew count
    let eachTx at place
          | at == count = if place == size then Right <$> VU.unsafeFreeze counts else pure (Left "bytes follow the last transaction")
          | otherwise = case compactAt bytes size place of
              Just (outs, next) -> VUM.unsafeWrite counts at outs >> maybe (pure (Left "the bytes end inside an output")) (eachTx (at + 1)) (stepOver outs next)
              Nothing -> pure (Left "the bytes end inside a count of outputs")
    eachTx 0 start
  pure (counts, fill counts start)
  where
    size = BS.length bytes
    -- The place after so many outputs
    stepOver :: Int -> Int -> Maybe Int
    stepOver 0 place = Just place
    stepOver left place = do
      (scriptSize, script) <- compactAt bytes size (place + 8)
      if script + scriptSize <= size then stepOver (left - 1) (script + scriptSize) else Nothing
    -- The first walk took every field: these reads cannot fail
    fill counts start = runST $ do
      outputs <- VSM.unsafeNew (VU.sum counts)
      let eachTx at place written
            | at == VU.length counts = VS.unsafeFreeze outputs
            | otherwise = case compactAt bytes size place of
                Just (outs, next) -> eachOutput outs next written >>= \(place', written') -> eachTx (at + 1) place' written'
                Nothing -> error "spentOutputs: a count that the first walk read"
          eachOutput 0 place written = pure (place, written)
          eachOutput left place written = case outputAt kinds bytes size place of
            Just (paid, next) -> VSM.unsafeWrite outputs written paid >> eachOutput (left - 1 :: Int) next (written + 1)
            Nothing -> error "spentOutputs: an output that the first walk read"
      eachTx (0 :: Int) start (0 :: Int)

-- | The output at a place of the bytes, as a transaction and the spent
-- outputs have it: its amount in 8 bytes, least significant first, then
-- its script field with its length; and the place after it. 'Nothing' when
-- it ends past the end given.
outputAt :: AddressKinds -> ByteString -> Int -> Int -> Maybe (BlockOutput, Int)
outputAt kinds bytes end place = do
  (size, script) <- compactAt bytes end (place + 8)
  if script + size > end
    then Nothing
    else
      -- A slice of the bytes, not a copy
      let (key, tokens) = maybe (Nothing, False) (first Just) (outputKey noKeySecret kinds (BS.unsafeTake size (BS.unsafeDrop script bytes)))
       in Just (BlockOutput {value = littleEndian bytes place 8, key, tokens, scriptAt = script, scriptSize = size}, script + size)

-- | Whether bytes are too many for the places of a record, of 4 bytes.
tooLarge :: ByteString -> Bool
tooLarge bytes = BS.length bytes > 0xffffffff

-- | Why bytes of 4 GiB or more are refused.
tooLargeWords :: String
tooLargeWords = "the bytes are 4 GiB or more"
