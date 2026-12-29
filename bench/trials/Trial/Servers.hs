{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoFieldSelectors #-}

-- | The two servers of a trial: haskoin-store 3, with Valkey, and the
-- indexer, a plain process of this build; and the waits until both have a
-- block.
--
-- __haskoin-store__ follows the trial's node as the indexer does: it reads
-- the chain over the node's RPC and from its block files, hears each
-- change over ZeroMQ, and publishes over the RPC; it has no peers. Its
-- program is that of @--store BIN@, which testbed starts here: not in a
-- container, where testbed shows a program none of the folders that the
-- store needs, which are the blocks of the node and its own database in
-- @WORK\/store@, which a later run takes again. It has no prices, which
-- would ask a server on the Internet.
--
-- __Valkey__ is that of the @PATH@, else that of nixpkgs in a container
-- (testbed's 'nixpkgs'). It listens on a socket in the folder of testbed,
-- and keeps nothing on disk.
module Trial.Servers
  ( withStore,
    Indexer (..),
    newIndexer,
    startIndexer,
    stopIndexer,
    bestHash,
    waitForBest,
    folds,
  )
where

import Control.Concurrent (threadDelay)
import Control.Exception (finally)
import Control.Monad (unless, void)
import Data.Bytewise.Json (Value (..), decodeStrict)
import Data.IORef (IORef, newIORef, readIORef, writeIORef)
import Data.List (isInfixOf)
import Data.Text (Text)
import Data.Text qualified as T
import Haskoin.Indexer.Exceptions (trySync)
import Haskoin.Indexer.Started (Started (..), startLogged, stopStarted)
import System.Directory (createDirectoryIfMissing)
import System.FilePath ((</>))
import System.IO (IOMode (..))
import System.Process (getPid)
import Testbed (Ready (..), command, folder, nixpkgs, start, stop, withWorkspace)
import Trial.Ask (Asker, Reply (..), Source (..), ask, get)
import Trial.Options (Ports (..), Settings (..))
import Trial.Rpc (maybeField, quit, storePassword, storeUser)

-- | Runs Valkey and haskoin-store for the length of an action, on the
-- network of a run (@btcreg@, @bchreg@), following the node whose blocks
-- folder is given. The store is ready once it answers @GET \/health@.
withStore :: Settings -> Ports -> Text -> FilePath -> Asker -> IO a -> IO a
withStore settings ports net blocks asker action = do
  program <- maybe (quit "give --store BIN, the program haskoin-store of its release 3") pure settings.store
  createDirectoryIfMissing True database
  withWorkspace $ \workspace -> do
    let socket = folder workspace </> "valkey.sock"
    let server = nixpkgs "valkey" "valkey-server"
    valkey <- start workspace server (valkeyArguments socket) (Prints "eady to accept connections")
    store <- start workspace (command program) (storeArguments socket) (Answers health)
    action `finally` (stop store >> stop valkey)
  where
    database = settings.work </> "store"
    health = void (ask asker FromLoopback ports.store (get "health" "/health"))
    -- haskoin-store 3 refuses a Valkey that never evicts an entry of its
    -- xpub cache: it wants a bound and a policy that evicts only the keys
    -- with an expiry
    valkeyArguments socket =
      ["--port", "0", "--unixsocket", socket, "--save", "", "--appendonly", "no"]
        <> ["--maxmemory", settings.valkeyMemory, "--maxmemory-policy", "volatile-lru"]
    storeArguments socket =
      [ "--net",
        T.unpack net,
        "--dir",
        database,
        "--host",
        "127.0.0.1",
        "--port",
        show ports.store,
        "--node-rpc",
        "http://" <> storeUser <> ":" <> storePassword <> "@127.0.0.1:" <> show ports.rpc <> "/",
        "--node-blocks",
        blocks,
        "--redis-url",
        "unix:" <> socket,
        "--block-timeout",
        "3153600000",
        "--tx-timeout",
        "3153600000",
        "--no-blockchain-info",
        "--block-cache-mb",
        "16",
        "+RTS",
        "-N2",
        "-A8m",
        "-M" <> settings.storeMemory,
        "-RTS"
      ]

-- | The indexer of a run, which starts in the middle of the making of the
-- chain, and stops at the end of the run.
data Indexer = Indexer
  { program :: !FilePath,
    arguments :: ![String],
    work :: !FilePath,
    port :: !Int,
    running :: !(IORef (Maybe Started))
  }

-- | The indexer of a run on a network, not started.
newIndexer :: FilePath -> Settings -> Ports -> Text -> IO Indexer
newIndexer program settings ports net = do
  running <- newIORef Nothing
  let arguments =
        [ "--net",
          T.unpack net,
          "--node",
          settings.work </> "node",
          "--dir",
          settings.work </> "index",
          "--port",
          show ports.index,
          "--node-rpc",
          "http://127.0.0.1:" <> show ports.rpc,
          "--block-timeout",
          "3153600000",
          "--tx-timeout",
          "3153600000"
        ]
  pure Indexer {program, arguments, work = settings.work, port = ports.index, running}

-- | Starts the indexer, which builds its index on its first start, and
-- waits until it serves. Its outputs go after those of earlier starts, to
-- @WORK\/indexer.out@ and @WORK\/indexer.err@, and its pid to
-- @WORK\/indexer.pid@.
startIndexer :: Asker -> Indexer -> IO ()
startIndexer asker indexer = do
  started <- startLogged AppendMode indexer.program indexer.work indexer.work "indexer" indexer.arguments
  writeIORef indexer.running (Just started)
  getPid started.process >>= mapM_ (writeFile (indexer.work </> "indexer.pid") . show)
  let wait :: Int -> IO ()
      wait left = do
        served <- bestHash asker indexer.port
        unless (served /= Nothing) $ if left == 0 then quit "the indexer did not start" else threadDelay 100000 >> wait (left - 1)
  wait 600

-- | Stops the indexer if this run started it.
stopIndexer :: Indexer -> IO ()
stopIndexer indexer = readIORef indexer.running >>= mapM_ stopStarted

-- | The hash of the best block of a server, if it answers.
bestHash :: Asker -> Int -> IO (Maybe Text)
bestHash asker port = do
  reply <- trySync (ask asker FromLoopback port (get "best" "/block/best?notx=true"))
  pure $ case reply of
    Right r | r.status == 200, Just block <- decodeStrict r.body, Just (String hash) <- maybeField "hash" block -> Just hash
    _ -> Nothing

-- | Waits until the server on a port has a block as its best block: the
-- indexer looks at the node's files every 5 seconds.
waitForBest :: Asker -> Int -> Text -> IO ()
waitForBest asker port block = go (1200 :: Int)
  where
    go left = do
      best <- bestHash asker port
      unless (best == Just block) $
        if left == 0 then quit ("the server on port " <> show port <> " did not reach block " <> T.unpack block) else threadDelay 250000 >> go (left - 1)

-- | The lines of the log of the indexer that say what it followed.
folds :: FilePath -> IO [String]
folds work = filter (\line -> "settled" `isInfixOf` line || "left the chain" `isInfixOf` line) . lines <$> readFile (work </> "indexer.err")
