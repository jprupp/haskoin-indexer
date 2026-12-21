{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE NoFieldSelectors #-}

-- |
-- Module      : Haskoin.Indexer.Managed.Nodes
-- Copyright   : (c) Haskoin Developers
-- License     : MIT
-- Stability   : experimental
-- Portability : POSIX
--
-- The node that the indexer runs, with an RPC of its own, and the stop
-- of the program: one signal stops the server, the follower and the
-- node, in a fixed order, each with its wait.
--
-- == The problem
--
-- The program made the RPC of its node at the first question, and gave
-- that one to every later question, whatever the ports. And once the
-- server listens, a signal closes the server and does nothing else: the
-- rest of the program must still stop in an order that lets each part
-- end its work, and wait for the node, which writes its data to the
-- drive as it stops.
--
-- == The design
--
-- __One RPC for the node.__ 'withLinkedNode' starts a node with an RPC of
-- its own, on the node's port and with the cookie of its folder. It is
-- made when the start first asks whether the node answers, and is the
-- same for the rest of the node's life: the start asks every half
-- second, and the node keeps its ports when the watch starts it again.
--
-- __Scopes, not a list of stops.__ A node stops at the end of the scope
-- of its start, however the scope ends:
-- 'Haskoin.Indexer.Managed.Node.withManagedNode' is a bracket. A signal
-- ends only the innermost thing that the program does: until the server
-- listens, it interrupts the program's thread, and then it closes the
-- server ('Signals'). The rest stops as the scopes end, from the inside
-- out, which is the order of the code:
--
-- 1. the server, which gives the requests that run five seconds to end;
-- 2. the follower of the chain, which closes the index;
-- 3. the node of the index, with its wait.
--
-- So the users of the node stop before the node. Until the server
-- listens, the same scopes end from wherever the program is: a node that
-- is starting is stopped once its process runs. The end of a scope runs
-- whatever its inside threw: a stop whose line cannot be written stops
-- its node all the same, then throws. A stop has no time limit, since a
-- node writes its data to the drive first, and a second signal does not
-- end a wait: a node that never ends keeps the program running, until a
-- @kill -9@ of the indexer. That stops the node started with the death
-- signal ("Haskoin.Indexer.Managed.Spawn"); a node of the whole index
-- runs on, and the next start takes it again.
--
-- Rejected: a list of stops that a signal runs. The thread of the signal
-- would stop a node that the bracket of its start stops too, and the
-- program's thread could end, and the process with it, before that stop
-- had waited for its node. And an end that is not a signal, such as a
-- follower that cannot go on, would stop nothing of the list. The scopes
-- stop the node at every end of the program but @kill -9@.
--
-- __The first signal only.__ 'Signals' keeps the action of a signal, which
-- the program sets as it goes. The first signal takes it and runs it; a
-- later one finds nothing, and the program goes on with its stop. An
-- action set after the first signal is never run: the program stops
-- already. Two signals at once run the action once.
module Haskoin.Indexer.Managed.Nodes
  ( -- * A node with its RPC
    LinkedNode (..),
    StartNode,
    withLinkedNode,

    -- * The signals
    Signals,
    newSignals,
    catchSignals,
    onSignal,
    signalled,
    quiet,
    SystemAction (..),
    systemAction,
  )
where

import Control.Monad (join, (<=<))
import Data.IORef (IORef, atomicModifyIORef', atomicWriteIORef, newIORef, readIORef, writeIORef)
import Data.Maybe (fromMaybe)
import Foreign.C.Types (CInt (..))
import Haskoin.Indexer.Audience (RunBy (..))
import Haskoin.Indexer.Managed.Command (NodeSettings (..), Ports (..))
import Haskoin.Indexer.Managed.Node (ManagedNode, Readiness, StartFailure, nodePorts)
import Haskoin.Indexer.Node.Rpc (Rpc, RpcAddress (..), newRpc, withRunBy)
import Haskoin.Indexer.Options (cookiePath)
import System.Posix.Signals (Handler (..), Signal, installHandler, sigINT, sigTERM)

-- | A node of the indexer whose RPC answers.
data LinkedNode = LinkedNode
  { -- | its data folder
    folder :: !FilePath,
    ports :: !Ports,
    -- | its RPC, on its port of this machine, with the cookie of its
    -- folder
    rpc :: !Rpc
  }

-- | How a node of the indexer starts beside an action:
-- 'Haskoin.Indexer.Managed.Node.withManagedNode', or
-- 'Haskoin.Indexer.Managed.Node.withWalletNode', given the lines of
-- its events and its folder. 'withLinkedNode' gives the rest: the settings
-- of the node by its ports, whether its RPC answers, and the action.
type StartNode n a = (Ports -> NodeSettings n) -> (Ports -> IO Readiness) -> (ManagedNode n -> IO a) -> IO (Either StartFailure a)

-- | Starts a node of the indexer, or takes the one that runs, with an RPC
-- of its own, and runs an action beside it once the RPC answers. The
-- first argument asks whether it answers: the program gives
-- 'Haskoin.Indexer.Managed.Sync.readiness'. The node stops after the
-- action, however the action ends.
withLinkedNode :: (Rpc -> IO Readiness) -> (Ports -> NodeSettings n) -> StartNode n a -> (LinkedNode -> IO a) -> IO (Either StartFailure a)
withLinkedNode ready settingsOf start action = do
  linked <- newIORef Nothing
  start settingsOf (ready <=< rpcFor linked) $ \node -> do
    let ports = nodePorts node
    rpc <- rpcFor linked ports
    action LinkedNode {folder = (settingsOf ports).folder, ports, rpc}
  where
    -- Made at the first question, once the ports are known
    rpcFor :: IORef (Maybe Rpc) -> Ports -> IO Rpc
    rpcFor linked ports =
      readIORef linked >>= \case
        Just rpc -> pure rpc
        Nothing -> do
          let settings = settingsOf ports
          rpc <- withRunBy (RunByIndexer settings.audience) <$> newRpc RpcAddress {host = "127.0.0.1", port = ports.rpc, user = Nothing} (cookiePath settings.network settings.folder)
          rpc <$ writeIORef linked (Just rpc)

-- | What the first SIGINT or SIGTERM does: see the head of the module.
newtype Signals = Slot (IORef (Maybe (IO ())))

-- | What a first signal does, to begin with. No signal reaches it until
-- 'catchSignals'.
newSignals :: IO () -> IO Signals
newSignals first = Slot <$> newIORef (Just first)

-- | Has SIGINT and SIGTERM run 'signalled' from now on, in the place of
-- their default action, which ends the process at once. The action that
-- puts their handlers before back as they were: a run whose caller goes
-- on after it gives it the handlers that it had ("Haskoin.Indexer.Run").
--
-- As they were, GHC's handler of SIGINT included: its runtime installs
-- it as a handler that the system resets to the default action as it
-- runs it, so that a second Ctrl-C ends a program that no longer
-- answers. 'installHandler' tells it as a handler of every signal
-- ('Catch'), and would put it back so; only the system tells the
-- difference ('systemAction'), and it is put back as 'CatchOnce', which
-- installs it as the runtime did. A signal must not come while it
-- installs: the caller masks it ("Haskoin.Indexer.Run").
catchSignals :: Signals -> IO (IO ())
catchSignals signals = do
  before <- mapM catchOne [sigINT, sigTERM]
  pure (mapM_ (\(signal, handler) -> installHandler signal handler Nothing) before)
  where
    catchOne signal = do
      action <- systemAction signal
      told <- installHandler signal (Catch (signalled signals)) Nothing
      pure (signal, asItWas action told)

-- | The handler that puts a signal back as it was, given what the system
-- did at the signal and the handler that 'installHandler' told: a
-- handler that the system resets runs once, and one that ran once
-- already left the default action.
asItWas :: Maybe SystemAction -> Handler -> Handler
asItWas action told = case (action, told) of
  (Just DefaultAction, _) -> Default
  (Just HandlerOnce, Catch run) -> CatchOnce run
  (Just HandlerOnce, CatchInfo run) -> CatchInfoOnce run
  _ -> told

-- | What the system does at a signal, as far as a handler put back
-- needs it (@cbits\/haskoin_indexer_signal.h@).
data SystemAction
  = -- | the default action of the signal
    DefaultAction
  | -- | a handler that the system resets to the default as it runs it
    HandlerOnce
  | -- | any other: a handler of every signal, or none
    OtherAction
  deriving (Eq, Show)

-- | What the system does at a signal now; 'Nothing' when it cannot say.
-- It changes nothing.
systemAction :: Signal -> IO (Maybe SystemAction)
systemAction signal =
  c_signalAction signal >>= \case
    0 -> pure (Just DefaultAction)
    1 -> pure (Just HandlerOnce)
    2 -> pure (Just OtherAction)
    _ -> pure Nothing

-- | @haskoin_indexer_signal_action@ of @cbits\/haskoin_indexer_signal.h@.
foreign import ccall unsafe "haskoin_indexer_signal_action"
  c_signalAction :: CInt -> IO CInt

-- | Sets what the first signal does, unless a signal came already.
onSignal :: Signals -> IO () -> IO ()
onSignal (Slot slot) action = atomicModifyIORef' slot (\set -> (action <$ set, ()))

-- | What a signal does: the action set last, at the first signal, and
-- nothing at the next ones. The action is taken and the slot emptied in
-- one step.
signalled :: Signals -> IO ()
signalled (Slot slot) = join (atomicModifyIORef' slot (\set -> (Nothing, fromMaybe (pure ()) set)))

-- | Empties the slot without running its action: a signal from now on
-- does nothing, as after a first one. For the end of a run, whose
-- handlers stay until they are put back.
quiet :: Signals -> IO ()
quiet (Slot slot) = atomicWriteIORef slot Nothing
