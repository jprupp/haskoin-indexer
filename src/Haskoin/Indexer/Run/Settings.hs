{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE NoFieldSelectors #-}

-- |
-- Module      : Haskoin.Indexer.Run.Settings
-- Copyright   : (c) Haskoin Developers
-- License     : MIT
-- Stability   : experimental
-- Portability : POSIX
--
-- What a run of the indexer is given: its t'Settings', with its t'Folders'.
--
-- The program reads its command line ("Haskoin.Indexer.Options") and
-- makes these settings from it, with the folders of the user's home
-- folder; a program that embeds the indexer makes them from its own.
-- The run reads nothing else: it never asks the system for the home
-- folder, and writes only in the folders given here. The settings hold
-- what the run uses, not the options: no default of the command line is
-- applied here but those that the run applies itself, such as the data
-- folder of its node in the folder of the index.
module Haskoin.Indexer.Run.Settings
  ( Settings (..),
    Folders (..),
    nodeFolder,
    AccountsFrom (..),
  )
where

import Data.Maybe (fromMaybe)
import Data.Word (Word64)
import Haskoin.Indexer.Managed.Choice (NodeChoice)
import Haskoin.Indexer.Node.Rpc (RpcAddress)
import Haskoin.Indexer.Wallet.Descriptor (Descriptor)
import Haskoin.Indexer.Wallet.Input (Source)
import Haskoin.Indexer.Wallet.Mode.Start (Asked)
import Haskoin.Indexer.Web.Health (BlockLimit)
import Haskoin.Network.Data (Net, Network)
import System.FilePath ((</>))

-- | The folders of a run, which are all that it reads and writes, but the
-- node's folder of the user's in 'usersNode' and the folder of a node of
-- the user's (@--node@).
data Folders = Folders
  { -- | the folder of the index
    index :: !FilePath,
    -- | the data folder of the node that the indexer runs; 'Nothing' for
    -- the folder @node@ of the index
    node :: !(Maybe FilePath),
    -- | Where the indexer keeps the programs that it downloads, asks a
    -- program its version (in a folder of its own, deleted after), and
    -- keeps the locks of the folders that a folder cannot hold
    -- ("Haskoin.Indexer.FolderLock"). The program gives
    -- @~\/.haskoin-indexer@.
    programs :: !FilePath,
    -- | The default data folder of the user's nodes, @~\/.bitcoin@ for
    -- the program: block files there are a sign that the user has a
    -- node, and the first start of a node of the indexer asks first
    -- ("Haskoin.Indexer.Managed.Choice"). 'Nothing': that question is
    -- never asked.
    usersNode :: !(Maybe FilePath)
  }

-- | The data folder of the node that the indexer runs: the one given, or
-- the folder @node@ of the index.
nodeFolder :: Folders -> FilePath
nodeFolder folders = fromMaybe (folders.index </> "node") folders.node

-- | What a run uses.
data Settings (n :: Net) = Settings
  { network :: !(Network n),
    folders :: !Folders,
    -- | the node of the indexer: one that the user runs, or its own
    choice :: !NodeChoice,
    -- | the RPC of a node that the user runs, or the sentence that
    -- refuses the address given
    nodeRpc :: !(Either String RpcAddress),
    -- | the program @bitcoind@ of the node that the indexer runs, when
    -- the caller names one
    bitcoind :: !(Maybe FilePath),
    -- | the folder of the temporary files of the first build; 'Nothing'
    -- for the folder of the index
    temporary :: !(Maybe FilePath),
    -- | the address that the server of the whole index listens on
    host :: !String,
    -- | the port that the server listens on
    port :: !Int,
    -- | the bytes of memory that the first build may use
    buildMemory :: !(Maybe Int),
    -- | the cores of the first build, instead of every core of the
    -- machine ('Haskoin.Indexer.Options.buildCoresOn')
    buildCores :: !(Maybe Int),
    -- | the cores that answer questions
    -- ('Haskoin.Indexer.Options.serverCoresOn')
    cores :: !Int,
    -- | the most seconds since the best block for @\/health@
    blockTimeout :: !BlockLimit,
    -- | the most seconds since the last transaction or block before
    -- @\/health@ says that the mempool is quiet
    txTimeout :: !Word64,
    -- | what the start asks of the mode of the folder
    -- ("Haskoin.Indexer.Wallet.Mode.Start")
    asked :: !(Asked n),
    -- | where the accounts of wallet mode come from, if given
    descriptors :: !(Maybe AccountsFrom),
    -- | whether this start begins a new first sync of a wallet index in
    -- its folder, as the program's @--new-sync@ asks; a request in the
    -- folder begins one too ("Haskoin.Indexer.Wallet.Mode.Request")
    newSync :: !Bool,
    -- | The words that tell the user how to start a new first sync, in
    -- every sentence that names the remedy: the log, the failures, the
    -- check of the wallet of @\/health@ and the refusal of an address
    -- ('Haskoin.Indexer.Wallet.Node.Kind.newSyncAdvice'). The program
    -- gives 'Haskoin.Indexer.Wallet.Node.Kind.programAdvice'.
    advice :: !String
  }

-- | Where the accounts of wallet mode come from.
data AccountsFrom
  = -- | an input that the run reads: a file, or the standard input
    -- (@--descriptors@ of the program)
    FromInput !Source
  | -- | descriptors that the caller read itself, for the network of the
    -- settings: a program that embeds the indexer gives them, and the run
    -- reads no input
    FromCaller ![Descriptor]
