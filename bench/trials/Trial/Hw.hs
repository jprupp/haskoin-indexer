{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoFieldSelectors #-}

-- | The stage of @hw@ of @store-compare@ (@--hw BIN@): haskoin-wallet's
-- @hw@ against the indexer, then against haskoin-store, on the trial's
-- node, once the comparison has ended: what a user of @hw@ sees when the
-- indexer answers in the place of haskoin-store. It replaces
-- @bench\/check\/hw_trial.py@, which ran on what @store_compare.py --keep@
-- left: as a stage of the same run, it holds no program across two
-- processes.
--
-- The stage runs @hw@ against each server in turn, each run a throwaway
-- wallet of its own, checked in @hw@'s own answers ("Trial.Hw.Run"):
--
-- * the whole index;
-- * wallet mode on the trial's node;
-- * on Bitcoin, wallet mode on a pruned node of Bitcoin Core that
--   follows the trial's node ("Trial.Hw.WalletMode").
--
-- Each run goes through these steps ("Trial.Hw.Steps"):
--
-- 1. @hw@ syncs, then receives a payment: unconfirmed, then confirmed;
-- 2. @hw@ sends a payment, which it publishes through its server: the
--    node has it, and @hw@ sees its change, unconfirmed then confirmed;
-- 3. a reorganisation takes that block out of the chain: @hw@ sees its
--    payment unconfirmed again, then confirmed in the block that replaces
--    it;
-- 4. on Bitcoin Cash, an output with tokens pays the wallet: @hw@ sees
--    it, locks it, refuses to spend it, and leaves it out of a payment of
--    all the coins;
-- 5. the same wallet in a second home, synced against haskoin-store: the
--    same balance, transactions and coins as the first.
--
-- In wallet mode, the run also stops wallet mode while a payment is in
-- the mempool and mines its block; on Bitcoin, has the node replace a
-- payment with a higher fee; asks wallet mode and the whole index the
-- same questions; makes a new first sync; and adds a portfolio that a
-- block paid before wallet mode followed it.
--
-- The node pays the wallet and mines from a wallet of its own,
-- @hw-trial-funds@, at the clock of now. A run that fails ends with the
-- step and why; the next run goes on, and the stage then ends the trial
-- with the code 1. After the stage, the node of Bitcoin Cash is ahead of
-- its miner: the run can no longer be used with @--reuse@.
module Trial.Hw
  ( hwStage,
  )
where

import Control.Exception (fromException)
import Control.Monad (forM, when)
import Data.IORef (readIORef)
import Data.Text qualified as T
import Haskoin.Indexer.Exceptions (trySync)
import Trial.Env (Env (..))
import Trial.Hw.Home
import Trial.Hw.Run
import Trial.Hw.Steps
import Trial.Hw.WalletMode
import Trial.Nodes (Bitcoind)
import Trial.Options (Ports (..), Settings (..))
import Trial.Rpc (TrialFailure (..), quit)

-- | The stage, with the program @hw@: a run against each server, then the
-- end of the trial if one failed.
hwStage :: Env -> Bitcoind -> FilePath -> IO ()
hwStage env bitcoind program = do
  hw <- newHw program env.settings.hwImage (env.settings.names <> "-" <> show env.settings.first)
  let modes = [WholeIndex, WalletMode] <> [PrunedWalletMode | not env.cash]
  outcomes <- forM modes $ \mode -> do
    run <- newHwRun env hw mode
    trySync (hwRun run bitcoind) >>= \case
      Right () -> pure True
      Left failure -> do
        -- a failed step says why in its own words; anything else as it is
        say (T.pack (maybe (show failure) (\(TrialFailure why) -> why) (fromException failure)))
        pure False
  let failed = length (filter not outcomes)
  when (failed > 0) $ quit ("the stage of hw failed in " <> show failed <> " of its " <> show (length modes) <> " runs")

-- | A run of the stage against one server.
hwRun :: HwRun -> Bitcoind -> IO ()
hwRun run bitcoind = do
  let env = run.env
      serverPort = if run.mode == WholeIndex then env.ports.index else walletPort run
  say ("hw trial on " <> env.net <> describeMode run.mode)
  rate <- feeRate run
  withHomeOn run serverPort "hw-index" $ \index -> do
    describeHw run.hw index >>= say
    newMnemonic run index
    prepareFunds run
    withNodeOf run bitcoind $ \pruned ->
      withServerOf run index pruned $ \server -> do
        receivePayment run index server
        sent <- sendPayment run index rate
        reorganise run index sent
        when env.cash $ tokens run index rate sent.left
        when (run.mode /= WholeIndex && not env.cash) $ replacePayment run index sent.left
        againstStore run index
        mapM_
          ( \s -> do
              againstWhole run index
              newSync s index
              addAccount s index
              stopServer s
          )
          server
  checks <- readIORef run.checked
  say ("hw trial on " <> env.net <> describeMode run.mode <> ": " <> T.pack (show checks) <> " checks passed")

-- | The words of a mode, after the network.
describeMode :: Mode -> T.Text
describeMode = \case
  WholeIndex -> ""
  WalletMode -> " in wallet mode"
  PrunedWalletMode -> " in wallet mode on a pruned node"

-- | Runs an action beside the pruned node of the mode, if it has one.
withNodeOf :: HwRun -> Bitcoind -> (Maybe FilePath -> IO a) -> IO a
withNodeOf run bitcoind action
  | run.mode == PrunedWalletMode = withPrunedNode run bitcoind (action . Just)
  | otherwise = action Nothing

-- | Runs an action beside wallet mode, if the mode has it.
withServerOf :: HwRun -> Home -> Maybe FilePath -> (Maybe WalletServer -> IO a) -> IO a
withServerOf run index pruned action
  | run.mode == WholeIndex = action Nothing
  | otherwise = withWalletServer run index pruned (action . Just)
