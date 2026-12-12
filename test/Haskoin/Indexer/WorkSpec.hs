{-# LANGUAGE OverloadedRecordDot #-}

-- | The work of a block header, worked by hand from its target: the
-- numbers that the nodes give (@GetBlockProof@), which the file of the
-- blocks adds up along the chain.
module Haskoin.Indexer.WorkSpec (spec) where

import Data.Word (Word32)
import Haskoin.Block.Common (BlockHeader (..))
import Haskoin.Indexer.Work (headerWork)
import Haskoin.Network.Constants (btc, btcRegTest)
import Haskoin.Network.Data (Network (..))
import Test.Hspec

spec :: Spec
spec = describe "the work of a header" $ do
  it "is 4,295,032,833 for the first block of Bitcoin, of difficulty 1" $
    -- Bits 1d00ffff: the target is ffff × 2^208, and 2^256 / (ffff × 2^208
    -- + 1) = 2^48 / 65,535, rounded down = 4,295,032,833
    headerWork btc.genesisHeader `shouldBe` 4295032833
  it "is 2 for a block of regtest, whose target is the highest allowed" $
    -- Bits 207fffff: the target is 7fffff × 2^232, a little under 2^255,
    -- and 2^256 / (target + 1) is a little over 2
    headerWork btcRegTest.genesisHeader `shouldBe` 2
  it "is none for bits that give no target: zero, negative, or past 256 bits" $
    -- 00000000 is zero; 04923456 has the sign bit of the compact form;
    -- ff123456 shifts its digits past 256 bits
    map (headerWork . withBits) [0x00000000, 0x04923456, 0xff123456] `shouldBe` [0, 0, 0]

-- | The first header of regtest with other bits.
withBits :: Word32 -> BlockHeader
withBits bits = BlockHeader {version = first.version, prev = first.prev, merkle = first.merkle, timestamp = first.timestamp, bits, nonce = first.nonce}
  where
    first = btcRegTest.genesisHeader
