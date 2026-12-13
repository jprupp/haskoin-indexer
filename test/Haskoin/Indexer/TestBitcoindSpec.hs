{-# LANGUAGE OverloadedStrings #-}

-- | The rules of the @bitcoind@ of the specs: which program found they
-- take, and what a case does without one.
module Haskoin.Indexer.TestBitcoindSpec (spec) where

import Haskoin.Indexer.Embedded (NodeProgram (..), Place (..))
import Haskoin.Indexer.TestBitcoind (WithoutNode (..), usable, withoutNode)
import Test.Hspec

spec :: Spec
spec = do
  describe "a bitcoind found for the specs" $ do
    it "is taken from the PATH, whatever it says that it is" $
      usable NodeProgram {path = "/usr/local/bin/bitcoind", place = OnPath, version = Nothing}
        `shouldBe` Just "/usr/local/bin/bitcoind"
    it "is taken from the cache when it names itself Bitcoin Core with its version" $
      usable NodeProgram {path = "/home/u/.cache/haskoin-indexer-tests/bitcoin-core-32.1/bitcoind", place = Downloaded, version = Just "32.1.0"}
        `shouldBe` Just "/home/u/.cache/haskoin-indexer-tests/bitcoin-core-32.1/bitcoind"
    it "is not taken from the cache when it does not name itself, and is downloaded again" $
      usable NodeProgram {path = "/home/u/.cache/haskoin-indexer-tests/bitcoin-core-32.1/bitcoind", place = Downloaded, version = Nothing}
        `shouldBe` Nothing
  describe "a case without a bitcoind" $ do
    it "fails on CI, with the reason" $
      withoutNode (Just "true") "The network is down."
        `shouldBe` FailCase "CI must run every spec that needs a node, and this one got none. The network is down."
    it "is pending on a machine that is not CI, with the reason" $
      withoutNode Nothing "The network is down." `shouldBe` PendCase "The network is down."
    it "is pending when CI is set to another value than true" $
      withoutNode (Just "false") "The network is down." `shouldBe` PendCase "The network is down."
