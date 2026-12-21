{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE NoFieldSelectors #-}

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
-- ("Haskoin.Indexer.FolderLock"). It then refuses a folder that holds the
-- marker of a deletion that stopped before its end
-- ("Haskoin.Indexer.Run.Delete"), in both modes, with a sentence that
-- says what to do: the folder holds a part of an index only, which a
-- start would read as a wallet index with files missing, or build on.
-- Then it reads the mode of the index from the folder
-- ("Haskoin.Indexer.Wallet.Mode.Start"): before any question, and
-- before a node is chosen or started, since the node of the whole index
-- keeps every block, and the node of wallet mode deletes them. A start
-- that asks for another mode than the folder holds is refused with its
-- reason. A later start of wallet mode then reads the request of a new
-- first sync that the folder may hold ("Haskoin.Indexer.Wallet.Mode.Request"),
-- once: a request written during the run waits for the next start. The
-- lock lasts until the process ends: nothing closes its descriptors.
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
--
-- A run that fails ends on its failure, even when a signal comes while
-- its node stops: the stop of a signal before the server is a throw to
-- the thread of the run, which waits while the run stops its node with
-- exceptions masked, and would land after the failure, in its place.
-- The end of the run takes it. A run whose caller goes
-- on puts back the handlers of the signals that it found, on every way
-- out, GHC's own handler of SIGINT included.
module Haskoin.Indexer.Run
  ( runIndexer,
    setUpWalletIndex,
    runWalletIndex,
  )
where

import Control.Concurrent (MVar, getNumCapabilities, myThreadId, newEmptyMVar, putMVar, setNumCapabilities, takeMVar, throwTo)
import Control.Exception (AsyncException (..), SomeException, bracket, catch, finally, fromException, mask, throwIO, try, uninterruptibleMask_)
import Control.Monad (unless, void, when)
import Data.IORef (IORef, atomicModifyIORef', newIORef)
import Haskoin.Indexer.FolderLock (Guarded (..))
import Haskoin.Indexer.Managed.Nodes (catchSignals, newSignals, quiet)
import Haskoin.Indexer.Managed.Nodes qualified as Nodes
import Haskoin.Indexer.Run.Caller (Questions, Tell (..))
import Haskoin.Indexer.Run.Delete (unfinishedDeletion)
import Haskoin.Indexer.Run.Failure (Failure (..), failWith)
import Haskoin.Indexer.Run.Node (Held (..), Locks, keepLock, newLocks, releaseLocks)
import Haskoin.Indexer.Run.Settings (Folders (..), Settings (..))
import Haskoin.Indexer.Run.Wallet (WalletStart (..), laterStart, runWalletMode, setUpWalletMode)
import Haskoin.Indexer.Run.Whole (runWholeIndex)
import Haskoin.Indexer.Wallet.Mode.Folder (readHolds)
import Haskoin.Indexer.Wallet.Mode.Start (Refusal (..), Start (..), startOf)
import Haskoin.Network.Constants (KnownNetwork)
import System.Posix.Files (setFileCreationMask)

-- | Runs the indexer until a signal stops it, which returns, or until a
-- failure, which throws t'Haskoin.Indexer.Run.Failure.RunFailed' once the
-- node has stopped: see the head of the module. It catches SIGINT and
-- SIGTERM for the rest of the process, and holds the locks of its
-- folders until the process ends: the run of the program.
runIndexer :: (KnownNetwork n) => Settings n -> Tell -> Questions -> IO ()
runIndexer settings tell questions = do
  locks <- newLocks
  start <- startIn settings tell locks
  untilStopped False settings tell questions locks start

-- | The first start of a wallet index with the node that the indexer
-- runs, up to the files that it writes, for a caller that goes on: no
-- node is started, no port taken, and every question is answered by the
-- caller's t'Questions'. It throws
-- t'Haskoin.Indexer.Run.Failure.RunFailed' for a folder that holds a
-- wallet index already ('WalletIndexThere'), and on any failure of the
-- first start. See the head of the module for what it gives back.
setUpWalletIndex :: (KnownNetwork n) => Settings n -> Tell -> Questions -> IO ()
setUpWalletIndex settings tell questions = givingBack $ \locks ->
  startIn settings tell locks >>= \case
    Just (FirstStart width) -> setUpWalletMode settings tell questions width locks
    Just (LaterStart _ _) -> failWith tell (WalletIndexThere settings.folders.index)
    Nothing -> failWith tell (ModeRefused settings.folders.index WholeIndexThere)

-- | A later start of a wallet index, for a caller that goes on: it runs
-- until a signal stops it, which returns, or until a failure, which
-- throws t'Haskoin.Indexer.Run.Failure.RunFailed' once the node has
-- stopped. A folder with no wallet index set up is refused
-- ('NoWalletIndex'). See the head of the module for what it gives back.
runWalletIndex :: (KnownNetwork n) => Settings n -> Tell -> Questions -> IO ()
runWalletIndex settings tell questions = givingBack $ \locks -> do
  start <- startIn settings tell locks
  case start of
    Just (LaterStart _ _) -> pure ()
    _ -> failWith tell (NoWalletIndex settings.folders.index)
  untilStopped True settings tell questions locks start

-- | Locks the folder of the index for the run, then reads how the run
-- starts: 'Nothing' for the whole index. A later start of wallet mode
-- also reads, under the lock, the request of a new first sync that the
-- index has not taken ('laterStart').
startIn :: (KnownNetwork n) => Settings n -> Tell -> Locks -> IO (Maybe WalletStart)
startIn settings tell locks = do
  let index = settings.folders.index
  -- Before anything else uses the folder
  keepLock locks tell settings.folders.programs IndexFolder index
  -- Before anything reads the folder: it holds a part of an index only
  unfinished <- unfinishedDeletion index
  when unfinished (failWith tell (DeletionUnfinished index))
  -- Before the node is chosen: the node of the whole index keeps every
  -- block
  holds <- readHolds index
  case startOf holds settings.asked of
    Refused why -> failWith tell (ModeRefused index why)
    WholeIndex -> pure Nothing
    FirstWalletStart width -> pure (Just (FirstStart width))
    WalletStart file -> Just <$> laterStart settings tell file

-- | Runs a mode until a signal stops it, given whether it puts back the
-- handlers of the signals that the process had before, the locks of the
-- run and how it starts. The program keeps the run's handlers: its
-- process ends after the run.
--
-- Its own code runs with asynchronous exceptions masked, and the mode
-- does not: a signal that comes while the handlers are installed waits
-- for the mode, and every end of the mode reaches the end of the run.
-- There, the signals are quieted, and a stop that a signal started
-- before is waited for, as an t'Interrupt' does: a run that failed returns its
-- failure, whatever signal came while its node stopped, and its handlers
-- are put back on every way out.
untilStopped :: (KnownNetwork n) => Bool -> Settings n -> Tell -> Questions -> Locks -> Maybe WalletStart -> IO ()
untilStopped putsBack settings tell questions locks mode = mask $ \restore -> do
  -- A signal stops the start where it is, and the server when it serves.
  -- What it does changes once the server runs.
  thread <- myThreadId
  interrupt <- newInterrupt
  signals <- newSignals (interruptWith interrupt (tell.said "Stopping." >> throwTo thread UserInterrupt))
  -- Not cut in two by a signal: each handler installed is put back
  putBack <- uninterruptibleMask_ (catchSignals signals)
  let held = Held {onSignal = Nodes.onSignal signals, locks}
  stopped <- try . restore $ case mode of
    Nothing -> runWholeIndex settings tell questions held
    Just start -> runWalletMode settings tell questions start held
  let ending = do
        quiet signals
        disarm interrupt
        case stopped of
          Left other | fromException other /= Just UserInterrupt -> throwIO (other :: SomeException)
          _ -> tell.said "Stopped."
  if putsBack then ending `finally` putBack else ending

-- | The stop of a run before it serves: the throw of
-- 'UserInterrupt' to the thread of the run, at the first signal, which
-- the end of the run disarms. A throw to a thread that masks exceptions
-- waits until it unmasks them, and its thrower with it: a signal while a
-- failed run stops its node would land after the run, in the caller, in
-- the place of the failure. So the end of the run either disarms the
-- throw before it starts, or waits until it lands, and takes it.
data Interrupt = Interrupt
  { -- | whether no throw started yet, and none may start once it is
    -- 'False'
    armed :: !(IORef Bool),
    -- | filled once a throw that started is over
    thrown :: !(MVar ())
  }

-- | An interrupt armed.
newInterrupt :: IO Interrupt
newInterrupt = Interrupt <$> newIORef True <*> newEmptyMVar

-- | Runs a throw, unless the run ended or a throw started before.
interruptWith :: Interrupt -> IO () -> IO ()
interruptWith interrupt throw = do
  go <- atomicModifyIORef' interrupt.armed (False,)
  when go (throw `finally` putMVar interrupt.thrown ())

-- | Disarms the interrupt at the end of a run, with exceptions masked:
-- after it, no throw lands. A throw that started is waited for, and its
-- 'UserInterrupt' taken, which the wait lets land; any other exception
-- goes on.
disarm :: Interrupt -> IO ()
disarm interrupt = do
  armed <- atomicModifyIORef' interrupt.armed (False,)
  unless armed waitThrown
  where
    waitThrown = takeMVar interrupt.thrown `catch` \e -> if e == UserInterrupt then waitThrown else throwIO e

-- | Runs an action for a caller that goes on, given the locks that the
-- action keeps: the locks, the mask of the files of the process and the
-- count of the capabilities of the runtime are given back after it,
-- whatever its end. The mask is 077 from the start: the files of the
-- locks are private too.
givingBack :: (Locks -> IO a) -> IO a
givingBack action =
  bracket getNumCapabilities setNumCapabilities $ \_ ->
    bracket (setFileCreationMask 0o077) (void . setFileCreationMask) $ \_ -> do
      locks <- newLocks
      action locks `finally` releaseLocks locks
