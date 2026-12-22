{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE NoFieldSelectors #-}

-- |
-- Module      : Haskoin.Indexer.Node.Inbox
-- Copyright   : (c) Haskoin Developers
-- License     : MIT
-- Stability   : experimental
-- Portability : POSIX
--
-- The queue between the thread that hears the node's notifications and
-- the loop of the follower that reads them ("Haskoin.Indexer.Follow.Node"),
-- with a bound on the messages that it keeps.
--
-- == The problem
--
-- The listening thread reads the node's channel as fast as the node
-- writes, so that the node drops nothing while the loop follows a block.
-- The loop reads the queue only at its wakes, and a wake may wait for
-- minutes: while the node downloads the chain, a wallet index reads its
-- blocks in one long catch-up, and the node connects hundreds of blocks a
-- second meanwhile. A queue with no bound kept a message for each of
-- them; Bitcoin Cash Node says one for each transaction of each block
-- too. On testnet4, each message waiting held about 2 kB of resident
-- memory, far more than its objects: their bytes are pinned, and a
-- block of pinned memory stays as long as one of its objects lives.
--
-- == The design
--
-- The inbox keeps at most 'keptMessages' messages. Past the bound, it
-- keeps one mark of the overflow, and drops each message after it until
-- the loop takes the mark. The node itself does the same to a slow
-- reader, a thousand messages behind. The mark tells the loop at once
-- that messages were lost, also when no message comes after it, and the
-- loop reads the node's whole mempool again, as after a gap in the
-- counter of the messages. That read costs little in the case that
-- fills the inbox, a node that downloads the chain: its mempool is empty.
--
-- What the listening thread says of the connection (a new one, or its
-- end) is never dropped, and does not count: the loop needs each of them
-- to know whether it hears the node.
module Haskoin.Indexer.Node.Inbox
  ( Kind (..),
    Inbox,
    newInbox,
    keptMessages,
    put,
    takeNext,
    tryTake,
    takeAll,
    putBack,
  )
where

import Control.Concurrent.STM (STM, TQueue, TVar, flushTQueue, modifyTVar', newTQueueIO, newTVarIO, readTQueue, readTVar, tryReadTQueue, unGetTQueue, writeTQueue, writeTVar)
import Control.Monad (unless)

-- | What an item of the inbox is to its bound.
data Kind
  = -- | a message of the node: counted, and dropped after an overflow
    Counted
  | -- | the mark of an overflow
    Mark
  | -- | what the listening thread says of the connection: never dropped,
    -- not counted
    Signal
  deriving (Eq, Show)

-- | A queue of items that keeps at most a bound of messages: see the head
-- of the module.
data Inbox a = Inbox
  { kindOf :: !(a -> Kind),
    -- | the item that marks an overflow
    mark :: !a,
    bound :: !Int,
    items :: !(TQueue a),
    -- | the messages that the queue holds
    kept :: !(TVar Int),
    -- | whether the queue holds a mark, so that messages are dropped
    overflowed :: !(TVar Bool)
  }

-- | An empty inbox, given the kind of each item, the item that marks an
-- overflow, and the bound of the messages that it keeps.
newInbox :: (a -> Kind) -> a -> Int -> IO (Inbox a)
newInbox kindOf mark bound = Inbox kindOf mark bound <$> newTQueueIO <*> newTVarIO 0 <*> newTVarIO False

-- | The messages that the inbox of the follower of the node keeps: about
-- 40 MB, at 2 kB each. That is more than a
-- node at its tip says while the loop follows a block or reads the whole
-- mempool; a block of Bitcoin Cash of more than 20,000 transactions
-- fills it, and the follower then compares the whole mempool with the
-- node's, as it does when the node drops messages.
keptMessages :: Int
keptMessages = 20000

-- | Puts an item at the end of the inbox: a message after an overflow is
-- dropped, and the first one past the bound is replaced by a mark.
put :: Inbox a -> a -> STM ()
put inbox item = case inbox.kindOf item of
  Counted -> do
    overflowed <- readTVar inbox.overflowed
    kept <- readTVar inbox.kept
    unless overflowed $
      if kept >= inbox.bound
        then writeTVar inbox.overflowed True >> writeTQueue inbox.items inbox.mark
        else writeTVar inbox.kept (kept + 1) >> writeTQueue inbox.items item
  _ -> writeTQueue inbox.items item

-- | Takes the first item, waiting for one.
takeNext :: Inbox a -> STM a
takeNext inbox = readTQueue inbox.items >>= taken inbox

-- | Takes the first item, if there is one.
tryTake :: Inbox a -> STM (Maybe a)
tryTake inbox = tryReadTQueue inbox.items >>= traverse (taken inbox)

-- | Takes every item, in their order.
takeAll :: Inbox a -> STM [a]
takeAll inbox = flushTQueue inbox.items >>= mapM (taken inbox)

-- | Puts back at the head an item just taken.
putBack :: Inbox a -> a -> STM ()
putBack inbox item = do
  case inbox.kindOf item of
    Counted -> modifyTVar' inbox.kept (+ 1)
    Mark -> writeTVar inbox.overflowed True
    Signal -> pure ()
  unGetTQueue inbox.items item

-- | Counts an item that left the inbox.
taken :: Inbox a -> a -> STM a
taken inbox item = do
  case inbox.kindOf item of
    Counted -> modifyTVar' inbox.kept (subtract 1)
    Mark -> writeTVar inbox.overflowed False
    Signal -> pure ()
  pure item
