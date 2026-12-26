{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE NoFieldSelectors #-}

-- |
-- Module      : Haskoin.Indexer.Run.Serve
-- Copyright   : (c) Haskoin Developers
-- License     : MIT
-- Stability   : experimental
-- Portability : POSIX
--
-- The server of a run of the indexer, in both modes: it answers the
-- routes beside the work that keeps its answers up to date, the follower
-- of the mode, until a signal, or until that work ends on a failure.
--
-- __Stopping.__ A signal closes the server: it stops taking connections,
-- and gives the requests that run five seconds to end. The work is then
-- halted as the t'Work' of its mode halts it: the follower of the whole index
-- is cancelled where it is, a fold included, and the follower of wallet
-- mode is told to stop, and waited for. A failure of the work that no
-- later call can mend closes the server, with its line in the log.
--
-- __The port, before the node.__ A run takes the port of its server
-- before it starts its node, or before the build with a node of the
-- user's ('withPort'): a port that a server of the machine uses fails
-- the run in a second, and not after the node has started, which takes
-- minutes, and a stop that takes minutes more. The socket is bound then,
-- and listens only when the server runs: until then, a client that
-- connects is refused, as by a port where nothing listens, and is not
-- left waiting for an answer that the run gives hours later. The socket
-- takes the address as Warp's own does (@SO_REUSEADDR@): on Linux, a
-- port where another socket only is bound, as the port of another run
-- whose node starts, binds too, and the later of the two runs that
-- listen there fails when it listens, as before.
module Haskoin.Indexer.Run.Serve
  ( withPort,
    Listen (..),
    Work (..),
    serveBeside,
  )
where

import Control.Concurrent (forkOnWithUnmask, newEmptyMVar, putMVar, readMVar)
import Control.Concurrent.Async (Async, withAsync)
import Control.Exception (bracket, catch)
import Control.Monad (join, void, when)
import Data.IORef (IORef, atomicModifyIORef', newIORef, readIORef, writeIORef)
import Data.Streaming.Network (bindPortGen)
import Data.String (fromString)
import Foreign.C.Error (Errno (..), eADDRINUSE)
import GHC.IO.Exception (IOException (..))
import Haskoin.Indexer.Run.Caller (Tell (..))
import Haskoin.Indexer.Run.Failure (Failure (..), failWith)
import Network.Socket (Socket)
import Network.Socket qualified as Socket
import Network.Wai (Application)
import Network.Wai.Handler.Warp qualified as Warp

-- | Runs an action with a socket bound to an address and a port, which
-- does not listen yet ('serveBeside' makes it listen), and closes it
-- after: see the head of the module. A socket that cannot be bound ends
-- the run ('CannotServe'). The socket is closed when the process runs
-- another program, such as the node.
withPort :: Tell -> String -> Int -> (Socket -> IO a) -> IO a
withPort tell host port = bracket bound Socket.close
  where
    bound = do
      socket <- bindPortGen Socket.Stream port (fromString host) `catch` cannotServe tell host port
      socket <$ Socket.withFdSocket socket Socket.setCloseOnExecIfNeeded

-- | The failure of a server that cannot use its address, from the error
-- of the system.
cannotServe :: Tell -> String -> Int -> IOException -> IO a
cannotServe tell host port e =
  -- The description of the system, such as "Address already in use": the
  -- kind of the error alone ("resource busy") says less
  failWith tell (CannotServe host port (e.ioe_errno == Just (let Errno code = eADDRINUSE in code)) e.ioe_description)

-- | Where the server listens, and what it says once it does.
data Listen = Listen
  { -- | the socket bound to the address and the port ('withPort')
    socket :: !Socket,
    host :: !String,
    port :: !Int,
    -- | the lines that say that it serves
    ready :: IO ()
  }

-- | The work beside the server, which may end on a failure of the kind
-- @a@.
data Work a = Work
  { -- | Runs until it is halted, which gives 'Nothing', or until a
    -- failure that lasts, which it has written in the log.
    run :: IO (Maybe a),
    -- | Halts the work once the server is closed. The work is cancelled
    -- after it, if it still runs.
    halt :: Async () -> IO ()
  }

-- | Serves an application beside a work, given what sets the action of a
-- signal, until a signal, or until the work fails: its failure then. A
-- server that cannot listen ends the run ('CannotServe'). See the head
-- of the module.
serveBeside :: Tell -> Listen -> (IO () -> IO ()) -> Work a -> Application -> IO (Maybe a)
serveBeside tell listen onSignal work app = do
  turn <- newIORef 0
  -- What closes the server, once it listens
  closer <- newEmptyMVar
  stopped <- newIORef Nothing
  let settings =
        Warp.setBeforeMainLoop listen.ready
          . Warp.setInstallShutdownHandler (\close -> putMVar closer close >> onSignal (tell.said "Stopping." >> close))
          . Warp.setGracefulShutdownTimeout (Just 5)
          . Warp.setFork (connectionsInTurn turn)
          -- Warp's own handler writes the same line on the standard
          -- error, outside the log: a full one held the thread of the
          -- connection, a broken one ended it
          . Warp.setOnException (\_ e -> when (Warp.defaultShouldDisplayException e) (tell.logged (show e)))
          $ Warp.defaultSettings
      -- Ends with the line of a failure, and closes the server: a stop of
      -- the server halts it instead
      beside =
        work.run
          >>= mapM_
            ( \why -> do
                writeIORef stopped (Just why)
                -- Not `finally`: a stop cancels this thread, whose wait for the
                -- closer would then hold the stop when the server never
                -- listened
                join (readMVar closer)
            )
  withAsync beside $ \running -> do
    -- The backlog of Warp's own socket
    (Socket.listen listen.socket (max 2048 Socket.maxListenQueue) >> Warp.runSettingsSocket settings listen.socket app)
      `catch` cannotServe tell listen.host listen.port
    work.halt running
  readIORef stopped

-- | How Warp starts the thread of each connection: on the cores of the
-- runtime in turn, and held on its core.
--
-- GHC's runtime moves a thread that waits for its core to a core that has
-- nothing to run, and wakes that core. When one client asks one
-- transaction at a time, the thread of its connection so ran each
-- request on a core that had slept, slower, with its caches emptied in
-- the deep sleep. On testnet4 inside 4 cores, one such request took 148
-- to 158 µs of processor time, and 308 to 329 µs from the client's
-- side; held on its core, 72 µs and 89 to 90 µs (2026-12-05). The
-- threads that a question started for each of its reads had kept every
-- core awake, at a cost under load: since the reads from memory start
-- none ("Sediment.CacheFirst"), the one client had lost two
-- thirds of its answers a second. Held, the connections share the cores
-- by their count; the threads that a question starts for its parts
-- still move to the cores that have nothing to run. A huge question
-- runs on a thread of its own, not held ("Haskoin.Indexer.Web.Gate"): run
-- on the thread of its connection, a page of 200,000 items kept the light
-- questions of its core waiting, since the runtime moves no held thread.
connectionsInTurn ::
  -- | the count of connections started, which gives the next core
  IORef Int ->
  -- | what the thread of the connection runs
  ((forall a. IO a -> IO a) -> IO ()) ->
  IO ()
connectionsInTurn started connection = do
  core <- atomicModifyIORef' started (\count -> (count + 1, count))
  void (forkOnWithUnmask core connection)
