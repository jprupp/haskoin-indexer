{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE NoFieldSelectors #-}

-- |
-- Module      : Haskoin.Indexer.Run.Node
-- Copyright   : (c) Haskoin Developers
-- License     : MIT
-- Stability   : experimental
-- Portability : POSIX
--
-- The node of a run of the indexer, in both modes: the locks of the
-- folders, the node that the indexer runs, up to its start, and the
-- version of any node.
--
-- Without @--node@, the indexer runs a node of its own
-- ("Haskoin.Indexer.Managed.Node"), of Bitcoin Core or of Bitcoin Cash
-- Node by the network. It first asks each @bitcoind@ that it finds what
-- it is, and runs none of the other chain
-- ("Haskoin.Indexer.Managed.Program"), and refuses a data folder that
-- holds the node of another network
-- ('Haskoin.Indexer.Managed.Node.otherNetworkBlocks'). Before the first
-- start of that node, it asks the user when the machine shows that the
-- user has a node already ("Haskoin.Indexer.Managed.Choice"), finds or
-- downloads the program @bitcoind@, after a question before a download
-- ("Haskoin.Indexer.Managed.Fetch"), and refuses a drive that is too
-- small ("Haskoin.Indexer.Managed.Room"). 'prepareNode' does all that, in
-- that order, and each mode then starts the node with its own arguments.
--
-- The questions go to the caller ("Haskoin.Indexer.Run.Caller"), and the
-- programs that the indexer downloads, the folder in which it asks a
-- program its version, and the locks that a folder cannot hold go to
-- the folder of the programs of the settings
-- ("Haskoin.Indexer.Run.Settings"). The first question, whether to run
-- a node of its own beside the user's, is asked only when the settings
-- name the user's default folder of nodes: a program that embeds the
-- indexer gives none, and never gets that question.
--
-- __The locks of a run.__ A run keeps the locks of the folder of the
-- index and of the data folder of its node in its t'Locks'. The program
-- holds them until its process ends, as the locks of its process; a run
-- whose caller goes on after it releases them before it returns
-- ("Haskoin.Indexer.Run"), so that a later run of the same process takes
-- the folders again. The deletion of a wallet index keeps them the same
-- way, taken with no folder made ('keepLockThere').
module Haskoin.Indexer.Run.Node
  ( holdLock,
    Locks,
    newLocks,
    keepLock,
    keepLockThere,
    releaseLocks,
    Held (..),
    Preparation (..),
    prepareNode,
    canonicalFolder,
    roomShort,
    tellNode,
    startVersion,
  )
where

import Control.Exception (uninterruptibleMask_)
import Control.Monad (forM, unless, void, when, (>=>))
import Data.IORef (IORef, atomicModifyIORef', newIORef)
import Data.Maybe (isJust)
import Haskoin.Indexer.Build.Drive (freeBytes)
import Haskoin.Indexer.FolderLock (Guarded (..), LockRefusal, Locked, aloneOf, describeAlone, lockFolder, lockFolderThere, releaseFolder)
import Haskoin.Indexer.Managed.Answer (saysYes, saysYesOrNothing)
import Haskoin.Indexer.Managed.Choice (Facts (..), FirstStart (..), Sign, cannotAsk, filesSign, programSign, question, refusal, startOrAsk)
import Haskoin.Indexer.Managed.Confine (System (..))
import Haskoin.Indexer.Managed.Fetch (askIdentity, downloadQuestion, fetchBitcoind, findDownloaded, findGiven, findOnPath, ownBitcoind)
import Haskoin.Indexer.Managed.Node (NodeEvent (..), describeNodeEvent, describeOtherNetwork, otherNetworkBlocks)
import Haskoin.Indexer.Managed.Program (Bitcoind (..), Place (..), choose, describeBitcoind)
import Haskoin.Indexer.Managed.Release (Archive (..), Download (..), archiveFor, downloadOf, megabytes)
import Haskoin.Indexer.Managed.Room (Drives (..), Short)
import Haskoin.Indexer.Networks (NetworkFacts (..), factsOf)
import Haskoin.Indexer.Node.BlocksFolder (firstFileNetworks, hasBlockFiles, openBlocksFolder)
import Haskoin.Indexer.Node.Rpc (Rpc, nodeVersion, rpcRunBy)
import Haskoin.Indexer.Node.Version (NodeVersion, versionWarning, wrongClient)
import Haskoin.Indexer.Options (blocksPath)
import Haskoin.Indexer.Run.Caller (Questions (..), Tell (..), askedAnswer)
import Haskoin.Indexer.Run.Failure (Failure (..), NoProgram (..), failWith)
import Haskoin.Indexer.Run.Settings (Folders (..), Settings (..), nodeFolder)
import Haskoin.Network.Data (Network)
import Network.HTTP.Client.TLS (newTlsManager)
import System.Directory (canonicalizePath, doesDirectoryExist, makeAbsolute)
import System.FilePath (dropTrailingPathSeparator, takeDirectory, (</>))
import System.IO.Error (catchIOError)
import System.Info (arch)
import System.Posix.Files (deviceID, getFileStatus)
import System.Timeout (timeout)

-- | Locks a folder for this process, given the folder of the programs,
-- whose folder @locks@ holds the locks that a folder cannot hold, or
-- ends the run with the reason ("Haskoin.Indexer.FolderLock"). The
-- caller is warned when the lock is in one place only.
holdLock :: Tell -> FilePath -> Guarded -> FilePath -> IO Locked
holdLock tell programs guarded folder = lockFolder (programs </> "locks") guarded folder >>= lockedOrFail tell guarded folder

-- | The lock taken on a folder, once the caller is warned that it is in
-- one place only, or the end of the run with the reason why it was not
-- taken.
lockedOrFail :: Tell -> Guarded -> FilePath -> Either LockRefusal Locked -> IO Locked
lockedOrFail tell guarded folder = \case
  Left why -> failWith tell (FolderLocked guarded folder why)
  Right locked -> locked <$ mapM_ (tell.warned . describeAlone folder) (aloneOf locked)

-- | The locks of folders that a run keeps until its end: see the head of
-- the module.
newtype Locks = Locks (IORef [Locked])

-- | No lock kept yet.
newLocks :: IO Locks
newLocks = Locks <$> newIORef []

-- | Locks a folder as 'holdLock' does, and keeps its lock in the locks of
-- the run. The lock is kept in the step that takes it, which no
-- asynchronous exception cuts, such as the stop of a signal: else a lock
-- taken and not kept would stay held until the process ends. The step
-- does not wait (the system's lock is tried, not waited for), and the
-- lines of the caller come after it.
keepLock :: Locks -> Tell -> FilePath -> Guarded -> FilePath -> IO ()
keepLock = keepLockBy lockFolder

-- | 'keepLock' of a folder that is there, which is never made
-- ('lockFolderThere'): for the deletion of a wallet index.
keepLockThere :: Locks -> Tell -> FilePath -> Guarded -> FilePath -> IO ()
keepLockThere = keepLockBy lockFolderThere

-- | 'keepLock', given how the lock of a folder is taken.
keepLockBy :: (FilePath -> Guarded -> FilePath -> IO (Either LockRefusal Locked)) -> Locks -> Tell -> FilePath -> Guarded -> FilePath -> IO ()
keepLockBy lockWith (Locks kept) tell programs guarded folder = do
  taken <- uninterruptibleMask_ $ do
    taken <- lockWith (programs </> "locks") guarded folder
    taken <$ mapM_ (\locked -> atomicModifyIORef' kept (\others -> (locked : others, ()))) taken
  void (lockedOrFail tell guarded folder taken)

-- | Releases every lock kept, the last one taken first, and forgets
-- them: a second release releases nothing.
releaseLocks :: Locks -> IO ()
releaseLocks (Locks kept) = atomicModifyIORef' kept ([],) >>= mapM_ releaseFolder

-- | What a run holds while it runs, which its modes are given: what sets
-- the action of a signal ("Haskoin.Indexer.Managed.Nodes"), and the
-- locks that it keeps.
data Held = Held
  { onSignal :: IO () -> IO (),
    locks :: !Locks
  }

-- | What a mode adds to 'prepareNode'.
data Preparation a = Preparation
  { -- | The drive that lacks room for a first start of the node, given
    -- the data folder of the node and the room of the drives, if any.
    short :: FilePath -> Drives -> Maybe Short,
    -- | What the mode does once the data folder of the node is known,
    -- and locked when it is there: before the question of the node.
    first :: FilePath -> IO a
  }

-- | The data folder of the node of the indexer and the program
-- @bitcoind@ that runs it, once each question is answered, the room
-- checked and the folder locked, with what the mode did first: see the
-- head of the module.
prepareNode :: Settings n -> Tell -> Questions -> Locks -> Preparation a -> IO (FilePath, FilePath, a)
prepareNode settings tell questions locks preparation = do
  let index = settings.folders.index
      programs = settings.folders.programs
  folder <- canonicalFolder (nodeFolder settings.folders)
  let network = settings.network
      download = downloadOf (factsOf network).client
      kept = ownBitcoind programs download
  -- What each bitcoind is, before a question: one of the other chain is
  -- no sign of a node of the network, and does not run
  given <- forM settings.bitcoind $ findGiven programs >=> either (failWith tell . CannotRunProgram) pure
  onPath <- if isJust given then pure Nothing else findOnPath programs
  downloaded <- if isJust given then pure Nothing else findDownloaded programs kept
  (passed, chosen) <- either (failWith tell . Other) pure (choose tell.audience network given onPath downloaded)
  -- The signs that the user has a node, only where the caller names the
  -- user's folder of nodes: else the question is never asked
  (files, program) <- case settings.folders.usersNode of
    Nothing -> pure (Nothing, Nothing)
    Just theirs -> (,programSign network =<< onPath) <$> filesOf network theirs
  facts <- Facts <$> doesDirectoryExist folder <*> pure files <*> pure program <*> questions.canAsk
  -- Before the lock, which writes a file in the folder
  mapM_ (failWith tell . Other . describeOtherNetwork tell.audience network folder) =<< otherNetworkBlocks network folder
  -- A folder that is there may hold the node of another indexer: locked
  -- before a question or a download. One that is not there is locked
  -- after the questions, which ask whether it is there, so that a start
  -- that stops at one leaves no folder behind
  when facts.started (keepLock locks tell programs NodeFolder folder)
  firstDone <- preparation.first folder
  case startOrAsk (isJust settings.folders.node || isJust settings.bitcoind) facts of
    Start -> pure ()
    CannotAsk sign -> failWith tell (Other (cannotAsk network sign))
    Ask sign -> do
      answer <- askedAnswer questions (question network sign folder)
      unless (saysYes answer) (failWith tell (Other (refusal sign)))
  -- Before anything is downloaded
  mapM_ (failWith tell . TooLittleRoom) =<< roomShort network folder index preparation.short
  mapM_ tell.said passed
  path <- bitcoindFor tell questions programs network download kept chosen
  -- Before the node is found or started
  unless facts.started (keepLock locks tell programs NodeFolder folder)
  pure (folder, path, firstDone)

-- | One spelling of the path of a folder, from the root, with no link
-- and no separator at its end: @bitcoind@ needs a path from the root, and
-- the indexer finds its node again by this path among the arguments of
-- the process ('Haskoin.Indexer.Managed.Node.runsOn'). A folder that is
-- not there has the spelling that it would have once made.
canonicalFolder :: FilePath -> IO FilePath
canonicalFolder folder = dropTrailingPathSeparator <$> canonicalizePath folder

-- | The drive that lacks room for the first start of a node, given the
-- network, the data folder of the node, the folder of the index and the
-- rule of the mode (the field @short@ of a t'Preparation'): none when
-- the folder of the node holds block files of the network already, as a
-- node that started before.
roomShort :: Network n -> FilePath -> FilePath -> (FilePath -> Drives -> Maybe Short) -> IO (Maybe Short)
roomShort network folder index short = do
  fresh <- not <$> hasBlockFiles (blocksPath network folder)
  if fresh then short folder <$> drivesOf folder index else pure Nothing

-- | Tells the line of an event of the node: said for what a start and a
-- stop do, warned for a node that the system does not let the indexer
-- confine, and logged for what happens to the node while the indexer
-- serves.
tellNode :: Tell -> NodeEvent -> IO ()
tellNode tell event = case event of
  Ended {} -> tell.logged line
  NotStarted {} -> tell.logged line
  Again -> tell.logged line
  Confining (NoLandlock _) -> tell.warned line
  _ -> tell.said line
  where
    line = describeNodeEvent event

-- | The program of the node of the indexer on a network, given the
-- folder of the programs, the release that it downloads, where it keeps
-- it, and the program chosen, if any: when there is none, it downloads
-- one, after a question.
bitcoindFor :: Tell -> Questions -> FilePath -> Network n -> Download -> FilePath -> Maybe Bitcoind -> IO FilePath
bitcoindFor tell questions programs network download kept = \case
  Just found -> found.path <$ tell.said (describeBitcoind tell.audience network found)
  Nothing -> case archiveFor download arch of
    Nothing -> failWith tell (NoNodeProgram download (NoArchiveFor arch))
    Just archive -> do
      person <- questions.canAsk
      unless person (failWith tell (NoNodeProgram download DownloadNotAsked))
      -- The end of the input is not the Enter key: no download
      answer <- maybe "no" id <$> questions.ask (downloadQuestion download archive kept)
      unless (saysYesOrNothing answer) (failWith tell (NoNodeProgram download DownloadRefused))
      tell.said ("Downloading " <> download.program <> " " <> download.release <> ".")
      manager <- newTlsManager
      let told size = tell.said ("Downloaded " <> show (megabytes size) <> " MB.")
      fetchBitcoind manager archive kept told >>= either (failWith tell . DownloadFailed download) pure
      tell.said ("Its SHA-256 is the one that the indexer holds for this archive: " <> archive.sha256 <> ".")
      identity <- askIdentity programs kept
      kept <$ tell.said (describeBitcoind tell.audience network (Bitcoind Downloaded kept identity))

-- | The sign of the block files of the default folder of the nodes, for
-- a network: see "Haskoin.Indexer.Managed.Choice". A folder whose files
-- cannot be read is a sign, as one of the network.
filesOf :: Network n -> FilePath -> IO (Maybe Sign)
filesOf network theirs = do
  let blocks = blocksPath network theirs
  there <- hasBlockFiles blocks
  if not there
    then pure Nothing
    else do
      found <- (firstFileNetworks =<< openBlocksFolder network blocks) `catchIOError` const (pure [])
      pure (filesSign network theirs found)

-- | The room on the drives of the data folder of the node and of the
-- folder of the index, which may not be there yet: the room of the
-- folder above them that is.
drivesOf :: FilePath -> FilePath -> IO Drives
drivesOf node index = do
  nodeAt <- existing node
  indexAt <- existing =<< makeAbsolute index
  Drives <$> freeBytes nodeAt <*> freeBytes indexAt <*> ((==) <$> device nodeAt <*> device indexAt)
  where
    device path = deviceID <$> getFileStatus path
    existing path = do
      there <- doesDirectoryExist path
      if there || takeDirectory path == path then pure path else existing (takeDirectory path)

-- | The version of the node, if its RPC answers within 5 seconds, after
-- the line that warns of a version that the indexer is not checked
-- against. It ends the run on a node of a program of another chain,
-- given how the address of its RPC is written.
startVersion :: Tell -> Network n -> String -> Rpc -> IO (Maybe NodeVersion)
startVersion tell network address rpc =
  timeout 5000000 (nodeVersion rpc) >>= \case
    Just (Right said) -> do
      mapM_ (failWith tell . Other) (wrongClient (rpcRunBy rpc) address network said)
      Just said <$ mapM_ tell.warned (versionWarning (factsOf network).client said)
    _ -> pure Nothing
