{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE NoFieldSelectors #-}

-- | The command line of the trial @store-compare@, and the ports and
-- names that follow from it.
--
-- The options are those of @bench\/check\/store_compare.py@, which this
-- trial replaces, where they still mean something; the ports keep the
-- scheme of the Python (the node's RPC on the first port, haskoin-store on
-- the fourth, the indexer on the fifth); the stage of @hw@ ("Trial.Hw")
-- takes the eighth to the tenth.
module Trial.Options
  ( Settings (..),
    Chain (..),
    StoreProgram (..),
    readSettings,
    Ports (..),
    portsFrom,
    defaultFirstPort,
  )
where

import Options.Applicative
import System.Directory (makeAbsolute)

-- | What a run of the trial is asked.
data Settings = Settings
  { -- | the folder of everything that the run makes
    work :: !FilePath,
    -- | the program of the indexer; none for @--stop@
    indexer :: !(Maybe FilePath),
    chain :: !Chain,
    -- | the folder of the @bitcoind@ to run, or none for the one of the
    -- specs ("Haskoin.Indexer.TestBitcoind")
    bitcoind :: !(Maybe FilePath),
    store :: !StoreProgram,
    -- | the first of the ports of the run ('Ports')
    first :: !Int,
    reuse :: !Bool,
    keep :: !Bool,
    mempoolOnly :: !Bool,
    stop :: !Bool,
    -- | the most memory of each container, as Podman reads it
    storeMemory :: !String,
    valkeyMemory :: !String,
    -- | the name of the group of the containers, before the first port
    names :: !String,
    -- | the program @hw@ of the stage of haskoin-wallet ("Trial.Hw"),
    -- if the run has that stage
    hw :: !(Maybe FilePath),
    -- | the image that runs @hw@, or none for one of the libraries that
    -- it loads ("Trial.Hw.Home")
    hwImage :: !(Maybe String)
  }

-- | The chain of a run.
data Chain = Bitcoin | BitcoinCash
  deriving (Eq, Show)

-- | Where the program of haskoin-store comes from.
data StoreProgram
  = -- | the flake of haskoin-store at the commit of the trial, which Nix
    -- builds when no cache holds it
    StoreFromFlake
  | -- | @\/bin\/haskoin-store@ of an image of a registry, best by its digest
    StoreFromImage !String
  deriving (Eq, Show)

-- | The ports of a run, from its first port, in the order of the Python
-- trial. The second is the node's port for peers. Valkey listens on a
-- socket of its group, so the third is free. The last three are those of
-- the stage of @hw@, as @hw_trial.py@ had them.
data Ports = Ports
  { rpc :: !Int,
    p2p :: !Int,
    store :: !Int,
    index :: !Int,
    zmq :: !Int,
    -- | the RPC of the miner of Bitcoin Cash
    miner :: !Int,
    -- | the program in wallet mode, of the stage of @hw@
    wallet :: !Int,
    -- | the RPC and the ZeroMQ notifications of the pruned node of that
    -- stage
    prunedRpc :: !Int,
    prunedZmq :: !Int
  }

-- | The ports from the first.
portsFrom :: Int -> Ports
portsFrom first =
  Ports
    { rpc = first,
      p2p = first + 1,
      store = first + 3,
      index = first + 4,
      zmq = first + 5,
      miner = first + 6,
      wallet = first + 7,
      prunedRpc = first + 8,
      prunedZmq = first + 9
    }

-- | The first port by default: below Linux's range of the ports of outgoing
-- connections (32768 to 60999), where the default of the Python trial,
-- 39201, lay. There a bind of the node failed twice, as an outgoing
-- connection held the port (@claude-notes\/compare.md@).
defaultFirstPort :: Int
defaultFirstPort = 29201

-- | The settings of the command line, or its help and the end.
readSettings :: IO Settings
readSettings = do
  settings <- execParser (info (parser <**> helper) (fullDesc <> progDesc description))
  work <- makeAbsolute settings.work
  hw <- traverse makeAbsolute settings.hw
  pure settings {work, hw}
  where
    description =
      "Compares the routes of the indexer with those of haskoin-store 3 on a regtest chain made for it, and on \
      \unconfirmed transactions of every kind; with --hw, then runs haskoin-wallet against the indexer. WORK is a \
      \new folder, or that of an earlier run with --reuse."

parser :: Parser Settings
parser =
  Settings
    <$> strArgument (metavar "WORK" <> help "the folder of the run: nodes, database of the store, index, logs, differences.txt")
    <*> optional (strOption (long "indexer" <> metavar "BIN" <> help "the program of the indexer"))
    <*> option chainOf (long "chain" <> metavar "btc|bch" <> value Bitcoin <> help "Bitcoin (btc, the default) or Bitcoin Cash (bch)")
    <*> optional (strOption (long "bitcoind" <> metavar "DIR" <> help "the folder of bitcoind; by default that of the PATH, else one downloaded"))
    <*> (maybe StoreFromFlake StoreFromImage <$> optional (strOption (long "store-image" <> metavar "IMAGE" <> help "run /bin/haskoin-store of this image, not the store of the flake")))
    <*> option auto (long "ports" <> metavar "FIRST" <> value defaultFirstPort <> showDefault <> help "the first of the ports of the run")
    <*> switch (long "reuse" <> help "use the chain of WORK again, and the servers that still run")
    <*> switch (long "keep" <> help "keep the nodes and the servers until --stop, or a signal")
    <*> switch (long "mempool-only" <> help "only the stages of the mempool")
    <*> switch (long "stop" <> help "stop the run that --keep holds in WORK")
    <*> strOption (long "store-memory" <> metavar "SIZE" <> value "4g" <> showDefault <> help "the memory of haskoin-store")
    <*> strOption (long "valkey-memory" <> metavar "SIZE" <> value "1g" <> showDefault <> help "the memory of Valkey")
    <*> strOption (long "names" <> metavar "PREFIX" <> value "compare" <> showDefault <> help "the name of the group of containers")
    <*> optional (strOption (long "hw" <> metavar "BIN" <> help "then run haskoin-wallet's hw against the indexer, in wallet mode, and on Bitcoin on a pruned node"))
    <*> optional (strOption (long "hw-image" <> metavar "IMAGE" <> help "run hw in this image; by default one of the libraries that hw loads"))
  where
    chainOf = eitherReader $ \case
      "btc" -> Right Bitcoin
      "bch" -> Right BitcoinCash
      other -> Left ("--chain is btc or bch, not " <> other)
