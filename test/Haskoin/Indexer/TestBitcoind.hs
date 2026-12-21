{-# LANGUAGE OverloadedRecordDot #-}

-- | The program @bitcoind@ of Bitcoin Core that the specs which need a
-- real node run, on every machine, CI included.
--
-- == The problem
--
-- These specs took the @bitcoind@ of the @PATH@, and were pending without
-- one. CI has none, so they never ran there, and nothing said so but a
-- count of pending cases.
--
-- == The design
--
-- The specs get their node as a program that embeds the indexer gets
-- one, through "Haskoin.Indexer.Embedded": 'findNode' takes the
-- @bitcoind@ of the @PATH@ first, so the node of a developer keeps
-- working, then the one that an earlier run downloaded into the cache
-- folder of the tests ('testCache'); 'downloadNode' downloads it when
-- there is none, with no question. So the specs run the release that the
-- product downloads, checked by the same SHA-256, and kept whole only
-- once it is checked (the product's file @.part@ and its rename). A
-- program of the cache that does not name itself Bitcoin Core is not
-- taken, and downloaded again ('usable').
--
-- The specs run in several processes at once: a lock file of the cache
-- makes one of them download, while the others wait, then find its
-- program.
--
-- A case that gets no node fails on CI and is pending elsewhere
-- ('withoutNode'): CI can never lose these specs in silence again, and a
-- machine with no network still runs the others.
--
-- Not a container: the indexer starts, confines and reads the files of
-- its own node, and a node in a container would test a setup that no user
-- runs. Not Nix: CI and many machines have none.
module Haskoin.Indexer.TestBitcoind
  ( testBitcoind,
    testNode,
    testCache,
    usable,
    WithoutNode (..),
    withoutNode,
  )
where

import Control.Exception (bracket)
import Data.Maybe (isJust)
import Data.Text qualified as Text
import Haskoin.Indexer.Backoff (retrying)
import Haskoin.Indexer.Embedded (Folders (..), NodeProgram (..), Place (..), describeFailure, downloadNode, findNode)
import Haskoin.Indexer.FolderLock (LockFailure (..), lockFile, releaseLock)
import Haskoin.Network.Constants (btcRegTest)
import Haskoin.Network.Data (Network)
import System.Directory (XdgDirectory (..), getXdgDirectory)
import System.FilePath ((</>))

-- | The @bitcoind@ of Bitcoin Core for the specs: the one of the @PATH@,
-- else the one of the cache of the tests, else one downloaded there; or
-- why there is none, such as a download that failed.
testBitcoind :: IO (Either String FilePath)
testBitcoind = testNode btcRegTest

-- | The @bitcoind@ of the node of a network, by the rule of 'testBitcoind':
-- Bitcoin Core, or Bitcoin Cash Node for a network of Bitcoin Cash, which
-- the trial @store-compare@ runs (@bench\/trials@). The @bitcoind@ of the
-- @PATH@ is taken only when it is the program of that network.
testNode :: Network n -> IO (Either String FilePath)
testNode network = do
  cache <- testCache
  -- Only the programs folder is used: by the version query and the download
  let folders = Folders {index = cache, node = cache, programs = cache}
      found = (>>= usable) <$> findNode folders network
      download =
        downloadNode folders network (\_ -> pure ()) >>= \case
          Left failure -> pure (Left ("The PATH has no bitcoind of " <> name <> ", and none was downloaded into " <> cache <> ": " <> Text.unpack (describeFailure failure)))
          Right program -> pure (maybe (Left ("The bitcoind downloaded to " <> program.path <> " does not answer --version as " <> name <> ".")) Right (usable program))
  -- Looked for again under the lock: another process may have downloaded it
  found >>= maybe (whileLocked (cache </> "download-lock") (found >>= maybe download (pure . Right))) (pure . Right)
  where
    name = if isJust network.cashAddrPrefix then "Bitcoin Cash Node" else "Bitcoin Core"

-- | The cache folder of the tests: @$XDG_CACHE_HOME\/haskoin-indexer-tests@,
-- or @~\/.cache\/haskoin-indexer-tests@. Never a folder of the product's
-- own runs, which the specs must leave as they are.
testCache :: IO FilePath
testCache = getXdgDirectory XdgCache "haskoin-indexer-tests"

-- | The path of a program that 'findNode' found, when the specs take it:
-- the one of the @PATH@, whatever it says that it is, as the program
-- takes it; one of the cache only when it names itself the node of its
-- network with its version, else it is downloaded again.
usable :: NodeProgram -> Maybe FilePath
usable program = case (program.place, program.version) of
  (OnPath, _) -> Just program.path
  (Downloaded, Just _) -> Just program.path
  _ -> Nothing

-- | What a case does when it gets no node.
data WithoutNode
  = -- | it fails, with this message
    FailCase !String
  | -- | it is pending, with this reason
    PendCase !String
  deriving (Eq, Show)

-- | What a case does when it gets no node, given the value of the
-- variable @CI@ and the reason: it fails on CI (@CI=true@, as GitHub
-- sets it), where every spec must run, and is pending elsewhere.
withoutNode :: Maybe String -> String -> WithoutNode
withoutNode ci reason
  | ci == Just "true" = FailCase ("CI must run every spec that needs a node, and this one got none. " <> reason)
  | otherwise = PendCase reason

-- | Runs an action under the lock of a file, which it waits for, or why
-- the lock cannot be taken. The lock of the indexer's folders
-- ('lockFile'), which does not wait, is tried again ('retrying'); it waits as long as another process holds
-- it, with no backstop, since that process may run a long spec.
whileLocked :: FilePath -> IO (Either String a) -> IO (Either String a)
whileLocked path action = bracket (retrying acquire) (either (\_ -> pure ()) releaseLock) (either (pure . Left) (\_ -> action))
  where
    acquire =
      lockFile path >>= \case
        Left Held -> pure Nothing
        Left failure -> pure (Just (Left ("The lock " <> path <> " cannot be taken: " <> show failure <> ".")))
        Right lock -> pure (Just (Right lock))
