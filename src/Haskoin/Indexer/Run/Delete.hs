{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE NoFieldSelectors #-}
{-# LANGUAGE OverloadedRecordDot #-}

-- |
-- Module      : Haskoin.Indexer.Run.Delete
-- Copyright   : (c) Haskoin Developers
-- License     : MIT
-- Stability   : experimental
-- Portability : POSIX
--
-- The deletion of a wallet index and of the data folder of its node,
-- under the locks that a run takes, for a program that embeds the
-- indexer ("Haskoin.Indexer.Embedded").
--
-- == The problem
--
-- hw deleted the folder of its index after a check that nothing answered
-- on the port of the indexer. That check misses a run that holds the
-- locks and does not serve: one that starts, one that stops its node, and
-- one that a user started by hand beside a service. The deletion then
-- took the folders of a run that held them. hw cannot take the locks
-- itself: a lock is two files ("Haskoin.Indexer.FolderLock"), and a copy
-- of that design in hw could drift from this one.
--
-- == The design
--
-- The steps, each before the next:
--
-- 1. __The folders.__ Both paths from the root, with no link
--    ('canonicalFolder'), as a start writes the node folder among the
--    arguments of its node, by which a node left running is found. A
--    folder that is not there is skipped, and never made; when neither is
--    there, nothing is written, not even in the folder of the programs.
-- 2. __The locks.__ Those of the folder of the index, then of the node
--    folder, in both places, by the rule of a start, but with no folder
--    made ('Haskoin.Indexer.FolderLock.lockFolderThere'). A lock that
--    another process holds, or that cannot be taken, refuses the deletion
--    with the 'FolderLocked' of a start, and nothing changes. The locks are kept as a run keeps them
--    ('keepLockThere'), and released on every way out, an asynchronous
--    exception included.
-- 3. __What the folder holds.__ Anything but a whole index: a wallet
--    index, one of another format, one whose mode file is damaged, a
--    set-up that stopped, a node folder alone. A folder with the manifest
--    of a whole index is refused ('ModeRefused' with 'WholeIndexThere'):
--    it costs hours to build, and a program that embeds the indexer never
--    makes one. A folder with the marker of step 5 is deleted whatever it
--    holds: only a deletion writes the marker.
-- 4. __A node left running.__ A node that a killed run left on the node
--    folder is stopped, and waited for with no limit, as the start of
--    wallet mode does ('stopLeftNode'). A node that cannot be signalled
--    refuses the deletion ('NodeNotStopped') before anything is deleted.
--    A wait that the caller interrupts deletes nothing.
-- 5. __The marker.__ The file @deleting@, written in the folder of the
--    index, whole after a loss of power, before anything is deleted.
--    Every start refuses a folder that holds it ('DeletionUnfinished', in
--    "Haskoin.Indexer.Run"), and
--    'Haskoin.Indexer.Embedded.indexState' calls it damaged. Without it,
--    a deletion that stopped half way left a folder that a later start
--    read as a wallet index with files missing, or as no index, with
--    leftovers that a set-up built on.
-- 6. __The deletion.__ The inner folder first: the node folder, which is
--    inside the folder of the index in hw; the node folder first when
--    neither is inside the other ('deletionPlan'). In each folder,
--    everything but its own lock file and the marker, then the marker,
--    then the lock file, then the folder. A link is removed, never what it
--    names, and a folder of another filesystem, such as a mount, is not
--    entered: the deletion stops there. A path given that is a link goes
--    after the folder that it names: the folder that it names is the one
--    that a start through it locks and uses.
-- 7. __A failure half way__ stops the deletion, with the path and the
--    reason of the system ('DeletionFailed'). The marker stays, so every
--    start is refused, and a second deletion finishes the work.
-- 8. __The end.__ The locks are released, then the files of the folder of
--    the locks whose folders are gone are deleted ('sweepLocks'). Nothing
--    else of the folder of the programs changes.
--
-- __A start during the deletion.__ While a folder is there, a start
-- computes the same name of its lock file in the home folder, from the
-- device and the number of file of the folder, and the deletion holds
-- that file: the start is refused. When the folder of the locks in the
-- home cannot lock, the lock file in the folder is the only guard, so it
-- goes last, when the folder holds nothing else. One window stays, in
-- that case only: between the removal of that file and the removal of
-- the folder, a start may lock a new file in the empty folder. The
-- removal of the folder then fails, and the deletion returns that
-- failure: the folder holds the lock file of that start alone, and that
-- start finds no index. The marker closes the window of the node folder
-- inside the folder of the index: it is still there while the node folder
-- goes, and a start of the index is refused before it reaches its node.
--
-- 'tryLocks' tries the locks of step 2 and releases them at once: a
-- hint, for a question to the user, and no protection.
module Haskoin.Indexer.Run.Delete
  ( deleteWalletIndex,
    tryLocks,
    Removal,
    removeEntry,
    markerName,
    unfinishedDeletion,

    -- * Pure parts
    Emptied (..),
    deletionPlan,
  )
where

import Control.Exception (IOException, bracket, try)
import Control.Monad (filterM, forM_, unless, when)
import Data.ByteString.Char8 qualified as C
import Data.List (isPrefixOf)
import GHC.IO.Exception (IOException (..))
import Haskoin.Indexer.Build.Drive (writePrivately)
import Haskoin.Indexer.FolderLock (Guarded (..), lockFileName, sweepLocks)
import Haskoin.Indexer.Managed.Node (NodeEvent (..), stopLeftNode)
import Haskoin.Indexer.Run.Caller (Tell)
import Haskoin.Indexer.Run.Failure (Failure (..), failWith)
import Haskoin.Indexer.Run.Node (canonicalFolder, keepLockThere, newLocks, releaseLocks, tellNode)
import Haskoin.Indexer.Run.Settings (Folders (..), nodeFolder)
import Haskoin.Indexer.Wallet.Mode.Folder (readHolds)
import Haskoin.Indexer.Wallet.Mode.Start (Holds (..), Refusal (..))
import System.Directory (doesPathExist, listDirectory, removeDirectory)
import System.FilePath (splitDirectories, (</>))
import System.Posix.Files (deviceID, getFileStatus, getSymbolicLinkStatus, isDirectory, isSymbolicLink, removeLink)
import System.Posix.Types (DeviceID)

-- | The folders of a deletion that are there, from the root, with no
-- link, and the paths given that are links to them.
data There = There
  { index :: !(Maybe FilePath),
    node :: !(Maybe FilePath),
    links :: ![FilePath]
  }

-- | Deletes a wallet index and the data folder of its node, under the
-- locks that a run takes: see the head of the module. Given how an entry
-- is removed ('removeEntry'), the folders and where the lines go. A
-- failure is told, then thrown as t'Haskoin.Indexer.Run.Failure.RunFailed'.
deleteWalletIndex :: Removal -> Folders -> Tell -> IO ()
deleteWalletIndex removal folders tell = do
  there <- thereOf folders
  unless (null (guardedOf there)) $ do
    withLocks tell folders.programs there $ do
      mapM_ (refuseWholeIndex tell) there.index
      mapM_ (stopNode tell) there.node
      mapM_ (markDeletion tell) there.index
      mapM_ (emptyAndRemove removal tell) (deletionPlan there.index there.node)
      -- Each names a folder that is gone now: a start through it would
      -- fail on a link that names nothing
      forM_ there.links $ \link -> entryThere link >>= (`when` atPath tell link (removal link))
    sweepLocks (folders.programs </> "locks")

-- | Takes the locks that 'deleteWalletIndex' takes, and releases them at
-- once: the failure of a start ('FolderLocked') is told and thrown when
-- one is held or cannot be taken. A hint for a question to the user:
-- another run may take them right after.
tryLocks :: Folders -> Tell -> IO ()
tryLocks folders tell = thereOf folders >>= \there -> withLocks tell folders.programs there (pure ())

-- | The folders of a deletion that are there.
thereOf :: Folders -> IO There
thereOf folders = do
  index <- existing folders.index
  node <- existing (nodeFolder folders)
  links <- filterM isLink [path | (path, Just _) <- [(folders.index, index), (nodeFolder folders, node)]]
  pure There {index, node, links}
  where
    existing path = do
      folder <- canonicalFolder path
      there <- doesPathExist folder
      pure (if there then Just folder else Nothing)
    isLink path = either (const False) isSymbolicLink <$> try @IOException (getSymbolicLinkStatus path)

-- | The folders to lock, in the order of a start.
guardedOf :: There -> [(Guarded, FilePath)]
guardedOf there = [(IndexFolder, folder) | Just folder <- [there.index]] <> [(NodeFolder, folder) | Just folder <- [there.node]]

-- | Runs an action under the locks of the folders that are there, given
-- the folder of the programs; they are released after it, whatever its
-- end. Each lock is kept in the step that takes it ('keepLockThere').
withLocks :: Tell -> FilePath -> There -> IO a -> IO a
withLocks tell programs there action =
  bracket newLocks releaseLocks $ \locks -> do
    mapM_ (uncurry (keepLockThere locks tell programs)) (guardedOf there)
    action

-- | Refuses the folder of a whole index, unless a deletion started in it
-- before: see the head of the module.
refuseWholeIndex :: Tell -> FilePath -> IO ()
refuseWholeIndex tell index = do
  unfinished <- unfinishedDeletion index
  holds <- readHolds index
  when (holds.manifest && not unfinished) (failWith tell (ModeRefused index WholeIndexThere))

-- | Stops the node that an earlier run left running on the node folder,
-- or ends the deletion when it cannot.
stopNode :: Tell -> FilePath -> IO ()
stopNode tell node = stopLeftNode (tellNode tell) (LeftBeforeDeletion node) node >>= either (\(pid, why) -> failWith tell (NodeNotStopped node pid why)) pure

-- | The file of the folder of an index that marks a deletion that has
-- not ended: see the head of the module.
markerName :: FilePath
markerName = "deleting"

-- | Whether the folder of an index holds the marker of a deletion that
-- has not ended. Anything at its path counts.
unfinishedDeletion :: FilePath -> IO Bool
unfinishedDeletion index = doesPathExist (index </> markerName)

-- | Writes the marker of a deletion in the folder of the index, whole
-- after a loss of power, with what it means for a person who looks.
markDeletion :: Tell -> FilePath -> IO ()
markDeletion tell index = atPath tell marker (writePrivately marker (C.pack text))
  where
    marker = index </> markerName
    text = "A deletion of this index started, and has not ended. The indexer refuses this folder while this file is there: delete the index again to finish.\n"

-- | A folder that a deletion empties, then removes: its path, and the
-- names that go last, in their order.
data Emptied = Emptied
  { folder :: !FilePath,
    final :: ![FilePath]
  }
  deriving (Eq, Show)

-- | The folders that a deletion empties and removes, in their order,
-- given the folder of the index and the node folder that are there, from
-- the root with no link: the inner one first, else the node folder
-- first; a folder that is both is one. The marker and the lock files go
-- last: see the head of the module.
deletionPlan :: Maybe FilePath -> Maybe FilePath -> [Emptied]
deletionPlan index node = case (index, node) of
  (Just i, Just n)
    | i == n -> [Emptied i (indexFinal <> nodeFinal)]
    | i `inside` n -> [Emptied i indexFinal, Emptied n nodeFinal]
  _ -> [Emptied n nodeFinal | Just n <- [node]] <> [Emptied i indexFinal | Just i <- [index]]
  where
    indexFinal = [markerName, lockFileName IndexFolder]
    nodeFinal = [lockFileName NodeFolder]
    inside inner outer = splitDirectories outer `isPrefixOf` splitDirectories inner

-- | Empties a folder, then removes it: see the head of the module.
emptyAndRemove :: Removal -> Tell -> Emptied -> IO ()
emptyAndRemove removal tell emptied = do
  let path = emptied.folder
  device <- atPath tell path (deviceID <$> getFileStatus path)
  names <- atPath tell path (listDirectory path)
  forM_ (filter (`notElem` emptied.final) names) (removeTree removal tell device . (path </>))
  forM_ (map (path </>) emptied.final) $ \file -> do
    there <- entryThere file
    when there (removeTree removal tell device file)
  atPath tell path (removal path)

-- | Removes an entry and all that it holds, on a device: a folder after
-- its entries, a link or a file at once, never what a link names. A
-- folder of another device, such as a mount, is not entered: the
-- deletion ends there.
removeTree :: Removal -> Tell -> DeviceID -> FilePath -> IO ()
removeTree removal tell device path = do
  status <- atPath tell path (getSymbolicLinkStatus path)
  when (isDirectory status) $ do
    when (deviceID status /= device) (failWith tell (DeletionFailed path "it is the folder of another filesystem, which the deletion does not enter"))
    names <- atPath tell path (listDirectory path)
    mapM_ (removeTree removal tell device . (path </>)) names
  atPath tell path (removal path)

-- | Whether an entry is there, a link that names nothing included.
entryThere :: FilePath -> IO Bool
entryThere path = either (const False) (const True) <$> try @IOException (getSymbolicLinkStatus path)

-- | Runs a step of the deletion on a path: a failure of the system ends
-- the deletion, with the path and its reason.
atPath :: Tell -> FilePath -> IO a -> IO a
atPath tell path step = try @IOException step >>= either (failWith tell . DeletionFailed path . (.ioe_description)) pure

-- | How a deletion removes one entry that holds nothing: a file, a link,
-- or a folder that it has emptied. The deletion gives 'removeEntry'; a
-- test adds its checks before it, or fails in its place.
type Removal = FilePath -> IO ()

-- | Removes a file or a link, never what it names, or an empty folder.
removeEntry :: Removal
removeEntry path = getSymbolicLinkStatus path >>= \status -> if isDirectory status then removeDirectory path else removeLink path
