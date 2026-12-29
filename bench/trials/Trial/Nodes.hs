{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoFieldSelectors #-}

-- | The regtest nodes of a trial: the node that both servers follow, and
-- on Bitcoin Cash the miner that builds and checks each block. The
-- generator of the test data of Bitcoin Cash ("Trial.Cash.TestData") runs
-- its two nodes with it too ('withLoneNode'), on ports that testbed picks.
--
-- testbed starts a node, and stops it at the end of the trial. Its data
-- folder is a folder of WORK, not of testbed's, which goes with its end:
-- a later run takes the chain again (@--reuse@). So a node ends on
-- SIGTERM, which has it write its chain. It listens on the fixed ports of
-- the run ('Ports'), which a run with @--keep@ names. It is ready when it
-- says so on its console.
--
-- The program is the @bitcoind@ of @--bitcoind DIR@, else that of the
-- specs for the network ("Haskoin.Indexer.TestBitcoind"): the one of the
-- @PATH@, or one downloaded once. Before it starts, it must name itself
-- the client of the chain.
module Trial.Nodes
  ( Bitcoind (..),
    findBitcoind,
    nodeOptions,
    minerOptions,
    withNode,
    withLoneNode,
    answers,
  )
where

import Control.Exception (finally)
import Control.Monad (forM_, unless)
import Data.ByteString.Char8 qualified as C
import Data.Bytewise.Json (Value (..))
import Data.Either (isRight)
import Data.Text (Text)
import Haskoin.Indexer.Node.Rpc (Rpc, call)
import Haskoin.Indexer.TestBitcoind (testNode)
import Haskoin.Network.Constants (bchRegTest, btcRegTest)
import System.Directory (createDirectoryIfMissing)
import System.FilePath ((</>))
import Testbed (Ready (..), Workspace, command, freePort, start, stop, withWorkspace)
import Testbed qualified
import Trial.Cash.Tx (upgrade9Height)
import Trial.Options (Chain (..), Ports (..), Settings (..))
import Trial.Rpc (callNode, field, items, nodeAt, quit, rpcAuth, text)

-- | The program of the nodes, and the name that it gives itself.
data Bitcoind = Bitcoind
  { path :: !FilePath,
    client :: !String
  }

-- | The @bitcoind@ of a run.
findBitcoind :: Settings -> IO Bitcoind
findBitcoind settings = do
  path <- case settings.bitcoind of
    Just folder -> pure (folder </> "bitcoind")
    Nothing ->
      (if settings.chain == BitcoinCash then testNode bchRegTest else testNode btcRegTest) >>= either quit pure
  pure Bitcoind {path, client = if settings.chain == BitcoinCash then "Bitcoin Cash Node" else "Bitcoin Core"}

-- | The options of the node that both servers follow over its RPC and its
-- ZeroMQ notifications, all on one address, with its REST interface for
-- wallet mode (the stage of @hw@, "Trial.Hw").
nodeOptions :: Chain -> Ports -> [String]
nodeOptions chain ports = common <> own
  where
    notify = "tcp://127.0.0.1:" <> show ports.zmq
    -- haskoin-store waits while the node says that it is in its first
    -- download, which a node whose best block is older than -maxtipage
    -- says: the first block of regtest is of 2011
    common =
      [ "-port=" <> show ports.p2p,
        "-bind=127.0.0.1",
        "-txindex=1",
        "-maxtxfee=10",
        "-rpcauth=" <> rpcAuth,
        "-rest=1",
        "-maxtipage=2000000000",
        "-zmqpubhashblock=" <> notify
      ]
    own = case chain of
      -- Bitcoin Cash Node has no channel sequence: the indexer takes hashtx
      -- and hashblock, haskoin-store those and the double-spend proofs of
      -- hashds. The tokens come at block 116, as in the test data. It
      -- takes the outputs of OP_TRUE that fill its mempool, keeps 1 MB of
      -- transactions for 1 hour, and checks each second
      BitcoinCash ->
        [ "-whitelist=noban,mempool,relay@127.0.0.1",
          "-zmqpubhashtx=" <> notify,
          "-zmqpubhashds=" <> notify
        ]
          <> cashRules
          <> ["-acceptnonstdtxn=1", "-maxmempool=1", "-mempoolexpiry=1", "-mempoolexpirytaskperiod=0"]
      -- sequence for both servers, and hashblock above for haskoin-store
      Bitcoin -> ["-whitelist=download,noban,mempool,relay@127.0.0.1", "-fixedseeds=0", "-fallbackfee=0.0002", "-zmqpubsequence=" <> notify]

-- | The options of the miner of Bitcoin Cash, with no peer: those of both
-- nodes of the generator of the test data ("Trial.Cash.TestData").
minerOptions :: [String]
minerOptions = "-listen=0" : cashRules

-- | The rules of the chain of the test data of Bitcoin Cash: the rules
-- from before CashTokens up to block 115, and no date past which the node
-- refuses its RPC.
cashRules :: [String]
cashRules = ["-upgrade9activationheight=" <> show upgrade9Height, "-expire=0"]

-- | Runs a regtest node of a name in a data folder, with its RPC on a
-- port, and these options, for the length of an action; with the wallets
-- of the folder loaded.
withNode :: Bitcoind -> String -> FilePath -> Int -> [String] -> IO a -> IO a
withNode program name folder port options action =
  withWorkspace $ \workspace ->
    withProcess workspace program name folder port options (nodeAt port folder >>= loadWallets >> action)

-- | Runs a regtest node of a name in a data folder, with these options,
-- for the length of an action that gets its RPC. Its RPC is on the port
-- that testbed hands out, not a port of the run: a node that no other
-- program needs to find, such as the two nodes of the generator of the
-- test data ("Trial.Cash.TestData"). It loads no wallet: it may run with
-- @-disablewallet@.
withLoneNode :: Bitcoind -> String -> FilePath -> [String] -> (Rpc -> IO a) -> IO a
withLoneNode program name folder options action =
  withWorkspace $ \workspace -> do
    port <- freePort workspace
    withProcess workspace program name folder port options (nodeAt port folder >>= action)

-- | Runs a regtest node of a name in a data folder, with its RPC on a
-- port, and these options, from the moment that it is ready to the end of
-- an action. A program that is not the client of the chain is refused.
withProcess :: Workspace -> Bitcoind -> String -> FilePath -> Int -> [String] -> IO a -> IO a
withProcess workspace program name folder port options action = do
  (_, version, _) <- Testbed.run workspace (command program.path) ["-version"] ""
  unless (C.pack program.client `C.isInfixOf` version) $
    quit . concat $
      ["the ", name, " must be ", program.client, ", which ", program.path, " is not: "]
        <> [C.unpack (C.takeWhile (/= '\n') version)]
  createDirectoryIfMissing True folder
  node <- start workspace (command program.path) (arguments <> options) (Prints "init message: Done loading")
  action `finally` stop node
  where
    arguments =
      [ "-regtest",
        "-datadir=" <> folder,
        "-rpcport=" <> show port,
        "-rpcbind=127.0.0.1",
        "-rpcallowip=127.0.0.1",
        "-listenonion=0",
        "-dnsseed=0",
        "-connect=0",
        "-server=1",
        "-daemon=0",
        "-printtoconsole=1"
      ]

-- | Loads the wallets of a node's folder that it has not loaded:
-- @createwallet@ does not mark a wallet to load at the start, so a node
-- started again on the folder of an earlier run (@--reuse@) has none.
loadWallets :: Rpc -> IO ()
loadWallets rpc = do
  there <- map (text . field "name") . items . field "wallets" <$> callNode rpc "listwalletdir" []
  loaded <- map text . items <$> callNode rpc "listwallets" []
  forM_ (filter (`notElem` loaded) there) $ \name -> callNode rpc "loadwallet" [String name]

-- | Whether a node answers its RPC: one that an earlier run with @--keep@
-- holds, which a run with @--reuse@ asks without starting it.
answers :: Rpc -> IO Bool
answers rpc = isRight <$> call rpc ("getblockcount" :: Text) []
