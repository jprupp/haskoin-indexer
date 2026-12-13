{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE NoFieldSelectors #-}
{-# LANGUAGE OverloadedRecordDot #-}

-- |
-- Module      : Haskoin.Indexer.Run
-- Copyright   : (c) Haskoin Developers
-- License     : MIT
-- Stability   : experimental
-- Portability : POSIX
--
-- A run of the indexer, as the program runs it: the whole index
-- ("Haskoin.Indexer.Run.Whole"), or wallet mode
-- ("Haskoin.Indexer.Run.Wallet"), by what the folder of the index holds
-- and what the start asks, until a signal stops it or it fails.
--
-- == Why the run is in the library
--
-- The program was all of it, with its terminal. A program that embeds the
-- indexer, as hw, needs the same run without the terminal and without an
-- end of the process. So the run is here, and takes what the program
-- took from its command line, its home folder and its terminal from its
-- caller: its t'Settings' ("Haskoin.Indexer.Run.Settings"), where its
-- lines go and who answers its questions ("Haskoin.Indexer.Run.Caller").
-- A failure ends it with an exception that carries the failure
-- ("Haskoin.Indexer.Run.Failure"). The program (@app\/Main.hs@) keeps its
-- options, its terminal and its exit code.
--
-- == The start
--
-- Before anything else uses the folder of the index, the run locks it
-- ("Haskoin.Indexer.FolderLock"), then reads the mode of the index from
-- it ("Haskoin.Indexer.Wallet.Mode.Start"): before any question, and
-- before a node is chosen or started, since the node of the whole index
-- keeps every block, and the node of wallet mode deletes them. A start
-- that asks for another mode than the folder holds is refused with its
-- reason. The lock lasts until the process ends: nothing closes its
-- descriptors.
--
-- == Stopping
--
-- SIGINT and SIGTERM stop the run, which says so at once. Before the
-- server runs, they stop it where it is, its node included. Once it
-- serves, they stop the server, then what runs beside it, then the node
-- ("Haskoin.Indexer.Run.Serve"). Only the first signal counts: a second
-- one finds a run that stops already, which waits for its node
-- ("Haskoin.Indexer.Managed.Nodes"). The run then says @Stopped.@ and
-- returns.
module Haskoin.Indexer.Run (runIndexer) where

import Control.Concurrent (myThreadId, throwTo)
import Control.Exception (AsyncException (..), throwIO, try)
import Haskoin.Indexer.FolderLock (Guarded (..))
import Haskoin.Indexer.Managed.Nodes (catchSignals, newSignals)
import Haskoin.Indexer.Managed.Nodes qualified as Nodes
import Haskoin.Indexer.Run.Caller (Questions, Tell (..))
import Haskoin.Indexer.Run.Failure (Failure (..), failWith)
import Haskoin.Indexer.Run.Node (holdLock)
import Haskoin.Indexer.Run.Settings (Folders (..), Settings (..))
import Haskoin.Indexer.Run.Wallet (WalletStart (..), runWalletMode)
import Haskoin.Indexer.Run.Whole (runWholeIndex)
import Haskoin.Indexer.Wallet.Mode.Folder (readHolds)
import Haskoin.Indexer.Wallet.Mode.Start (Start (..), startOf)

-- | Runs the indexer until a signal stops it, which returns, or until a
-- failure, which throws t'Haskoin.Indexer.Run.Failure.RunFailed' once the
-- node has stopped: see the head of the module. It catches SIGINT and
-- SIGTERM for the rest of the process.
runIndexer :: Settings -> Tell -> Questions -> IO ()
runIndexer settings tell questions = do
  let index = settings.folders.index
  -- Before anything else uses the folder
  _ <- holdLock tell settings.folders.programs IndexFolder index
  -- Before the node is chosen: the node of the whole index keeps every
  -- block
  holds <- readHolds index
  mode <- case startOf holds settings.asked of
    Refused why -> failWith tell (ModeRefused index why)
    WholeIndex -> pure Nothing
    FirstWalletStart width -> pure (Just (FirstStart width))
    WalletStart file -> pure (Just (LaterStart file))
  -- A signal stops the start where it is, and the server when it serves.
  -- What it does changes once the server runs.
  thread <- myThreadId
  signals <- newSignals (tell.said "Stopping." >> throwTo thread UserInterrupt)
  catchSignals signals
  let onSignal = Nodes.onSignal signals
  stopped <- try $ case mode of
    Nothing -> runWholeIndex settings tell questions onSignal
    Just start -> runWalletMode settings tell questions start onSignal
  case stopped of
    Left UserInterrupt -> tell.said "Stopped."
    Left other -> throwIO other
    Right () -> tell.said "Stopped."
