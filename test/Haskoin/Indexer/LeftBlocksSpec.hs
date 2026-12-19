{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE OverloadedStrings #-}

-- | What @\/health@ of the whole index says when blocks leave the chain of
-- its node, with the program of this build and the @bitcoind@ of the
-- specs on regtest ('Haskoin.Indexer.Programs.withBitcoind'). The node
-- lowers its best header at once on @invalidateblock@, and the indexer
-- asks for it again before it serves the lower best block: the clock
-- that asks every 10 s would leave the old, higher header meanwhile.
-- Wallet mode has the same case in "Haskoin.Indexer.WalletModeSpec".
module Haskoin.Indexer.LeftBlocksSpec (spec) where

import Data.Aeson (Value (..))
import Haskoin.Indexer.Managed.Nodes (LinkedNode (..))
import Haskoin.Indexer.Node.Rpc (call)
import Haskoin.Indexer.Programs
import Test.Hspec

spec :: Spec
spec = describe "the whole index beside a node whose chain loses blocks" $ do
  it "answers /health healthy with the node's new best header as soon as it serves the lower best block" $
    withServing ErrorsToFile 40 $ \node serving -> do
      -- The indexer knows the node's best header, block 40
      _ <- eventuallyGives 30 (== Just (200, Just 40, 40)) (blocksHealthServed serving.port)
      Right six <- call node.rpc "getblockhash" [Number 6]
      mustCall node.rpc "invalidateblock" [six]
      -- Blocks 6 to 40 leave: the best block and the best header are 5
      eventuallyGives 30 (\report -> fmap (\(_, _, blocks) -> blocks) report == Just 5) (blocksHealthServed serving.port)
        `shouldReturn` Just (200, Just 5, 5)
