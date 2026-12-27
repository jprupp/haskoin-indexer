{-# LANGUAGE OverloadedStrings #-}

-- | The address sort kernel in C, through its binding: the order of a
-- few records written out, a hint that is wrong, and arrays of many
-- records, which the kernel cuts into groups, against the sort of lists
-- of the library on their keys.
--
-- @cbits\/check\/address_sort_check.c@ gives the kernel the arrays of
-- every shape with a small spare, under the sanitizers. Here the spare
-- is the one of the binding, which orders a group of 53,000 funding
-- records at once: an array of more is cut into groups.
module Haskoin.Indexer.Kernel.AddressSortSpec (spec) where

import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.List (sort, sortOn)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Word (Word32)
import Haskoin.Indexer.Files.Address.Cases (fundingRecord, historyRecord, markedFunding)
import Haskoin.Indexer.Kernel.AddressSort
import Test.Hspec
import Test.Hspec.QuickCheck (modifyMaxSuccess, prop)
import Test.QuickCheck (Gen, chooseInt, elements, forAll, listOf, (===))
import Text.Printf (printf)

spec :: Spec
spec = do
  describe "sortedFundings" $ do
    it "puts the record of key 11… before the record of key 22…" $
      sortedFundings anywhere (fundingRecord lower 9 9 9 <> fundingRecord low 1 1 1 <> fundingRecord high 5 5 5)
        `shouldBe` fundingRecord low 1 1 1 <> fundingRecord lower 9 9 9 <> fundingRecord high 5 5 5
    it "compares the keys from their first byte: 01ff… comes before 0200…" $
      sortedFundings anywhere (fundingRecord "020000000000000000000000" 1 0 1 <> fundingRecord "01ffffffffffffffffffffff" 2 0 2)
        `shouldBe` fundingRecord "01ffffffffffffffffffffff" 2 0 2 <> fundingRecord "020000000000000000000000" 1 0 1
    it "puts transaction 255 of an address before its transaction 256" $
      -- 255 is 000000ff and 256 is 00000100: the order of the numbers,
      -- not of their last bytes
      sortedFundings anywhere (fundingRecord low 256 0 1 <> fundingRecord low 255 7 2)
        `shouldBe` fundingRecord low 255 7 2 <> fundingRecord low 256 0 1
    it "puts position 2 of a transaction of an address before its position 10, whatever the amounts" $
      sortedFundings anywhere (fundingRecord low 40 10 1 <> fundingRecord low 40 2 50000)
        `shouldBe` fundingRecord low 40 2 50000 <> fundingRecord low 40 10 1
    it "leaves two records of one output of an address in the order that they had, whatever their amounts" $
      sortedFundings anywhere (fundingRecord high 1 1 1 <> fundingRecord low 3 4 900 <> fundingRecord low 3 4 100)
        `shouldBe` fundingRecord low 3 4 900 <> fundingRecord low 3 4 100 <> fundingRecord high 1 1 1
    it "moves the amount of a record and its mark of an unspent output with the record" $
      sortedFundings anywhere (markedFunding high 3 1 700 <> fundingRecord low 8 0 600)
        `shouldBe` fundingRecord low 8 0 600 <> markedFunding high 3 1 700
    it "sorts 120,000 records the same when every key is outside the range that it was told, below it or above it" $ do
      -- The kernel reads the range only for an array that it cuts into
      -- groups, so the records are many. The addresses are the 1,000 of
      -- the case below. The range is from 63000000 to 63000001: the keys
      -- of addresses 0 to 369 are below it (address 369 starts with
      -- 62fff849) and those of addresses 370 to 999 above (address 370
      -- starts with 63004669). The last record is the newest transaction
      -- of address 999, whose key starts with 628f5c29 + 19,980,000 =
      -- 63c03b09: 119,999 - 999 = 119,000
      let records = [fundingRecordOf (0x628f5c29 + 20000 * (rank `mod` 1000)) (119999 - rank) 3 | rank <- [0 .. 119999]]
          sorted = sortedFundings (0x63000000, 0x63000001) (BS.concat records)
      BS.take 28 sorted `shouldBe` fundingRecord "628f5c29aaaaaaaaaaaaaaaa" 999 3 999
      BS.drop (28 * 119999) sorted `shouldBe` fundingRecord "63c03b09aaaaaaaaaaaaaaaa" 119000 3 119000
      sorted `shouldBe` BS.concat (sortOn (BS.take 20) records)
    it "gives no record for no record" $
      sortedFundings anywhere "" `shouldBe` ""
    it "leaves 3 bytes after the last whole record where they are" $
      sortedFundings anywhere (fundingRecord high 5 5 5 <> fundingRecord low 1 1 1 <> "end")
        `shouldBe` fundingRecord low 1 1 1 <> fundingRecord high 5 5 5 <> "end"
    it "sorts 120,000 records of 1,000 addresses, given with the newest transaction first, in the order of their first 20 bytes" $ do
      -- Address N of 1,000 has a key that starts with 628f5c29 + 20,000 N,
      -- which is of bucket 77 of 200, and the 120 transactions 119,999 -
      -- N down to 999 - N, by steps of 1,000. The first record is the
      -- transaction 999 of address 0
      let records = [fundingRecordOf (0x628f5c29 + 20000 * (rank `mod` 1000)) (119999 - rank) 3 | rank <- [0 .. 119999]]
          sorted = sortedFundings (0x628f5c29, 0x63d70a3d) (BS.concat records)
      BS.take 28 sorted `shouldBe` fundingRecord "628f5c29aaaaaaaaaaaaaaaa" 999 3 999
      sorted `shouldBe` BS.concat (sortOn (BS.take 20) records)
    it "sorts 120,000 records of one address, in no order, by transaction and position" $ do
      -- 7,919 and 120,000 share no factor: each transaction from 0 to
      -- 119,999 comes once, so record 77 is the one of transaction 77
      let records = [fundingRecordOf 0x628f5c29 (rank * 7919 `mod` 120000) 3 | rank <- [0 .. 119999]]
          sorted = sortedFundings (0x628f5c29, 0x63d70a3d) (BS.concat records)
      BS.take 28 (BS.drop (28 * 77) sorted) `shouldBe` fundingRecord "628f5c29aaaaaaaaaaaaaaaa" 77 3 77
      sorted `shouldBe` BS.concat (sortOn (BS.take 20) records)

  describe "sortedHistories" $ do
    it "puts the record of key 11… before the record of key 22…, and transaction 5 of an address before its transaction 7" $
      sortedHistories anywhere (historyRecord high 2 <> historyRecord low 7 <> historyRecord low 5)
        `shouldBe` historyRecord low 5 <> historyRecord low 7 <> historyRecord high 2
    it "keeps both of two records that are the same" $
      sortedHistories anywhere (historyRecord high 2 <> historyRecord low 7 <> historyRecord high 2)
        `shouldBe` historyRecord low 7 <> historyRecord high 2 <> historyRecord high 2
    it "sorts 150,000 records of 1,000 addresses, given with the newest transaction first, in the order of their bytes" $ do
      let records = [historyRecordOf (0x628f5c29 + 20000 * (rank `mod` 1000)) (149999 - rank) | rank <- [0 .. 149999]]
      sortedHistories (0x628f5c29, 0x63d70a3d) (BS.concat records) `shouldBe` BS.concat (sort records)

  modifyMaxSuccess (const 300) . describe "on records drawn at random, of a few addresses" $ do
    prop "sortedFundings gives the records in the order of their first 20 bytes, when no two records have the same" $
      forAll (listOf fundingDrawn) $ \drawn ->
        -- The rank of a record is its position: no two share key,
        -- transaction and position
        let records = [fundingRecordOf start tx (fromIntegral rank) | (rank, (start, tx)) <- zip [0 :: Int ..] drawn]
         in sortedFundings anywhere (BS.concat records) === BS.concat (sortOn (BS.take 20) records)
    prop "sortedHistories gives the records in the order of their bytes" $
      forAll (listOf fundingDrawn) $ \drawn ->
        let records = [historyRecordOf start tx | (start, tx) <- drawn]
         in sortedHistories anywhere (BS.concat records) === BS.concat (sort records)
  where
    low, lower, high :: Text
    low = "111111111111111111111111"
    lower = "111111111111111111111112"
    high = "222222222222222222222222"

-- | The range of a caller that knows nothing of its keys.
anywhere :: (Word32, Word32)
anywhere = (minBound, maxBound)

-- | A key that starts with this number of 4 bytes, then 8 bytes aa.
keyOf :: Int -> Text
keyOf start = Text.pack (printf "%08xaaaaaaaaaaaaaaaa" start)

-- | A funding record of the key of a number: the transaction, the
-- position, and the transaction number as the amount.
fundingRecordOf :: Int -> Int -> Word32 -> ByteString
fundingRecordOf start tx position = fundingRecord (keyOf start) (fromIntegral tx) position (fromIntegral tx)

-- | The history record of the same key and transaction.
historyRecordOf :: Int -> Int -> ByteString
historyRecordOf start tx = historyRecord (keyOf start) (fromIntegral tx)

-- | The start of the key of one of 5 addresses, and one of 40
-- transactions.
fundingDrawn :: Gen (Int, Int)
fundingDrawn = (,) <$> elements [0, 1, 0x628f5c29, 0x63d70a3d, 0xffffffff] <*> chooseInt (0, 39)
