-- | The bound of the inbox between the thread that hears the node and the
-- loop that reads what it heard: what it keeps, what it drops, and the
-- mark of an overflow.
module Haskoin.Indexer.Node.InboxSpec (spec) where

import Control.Concurrent.STM (atomically)
import Haskoin.Indexer.Node.Inbox (Inbox, Kind (..), newInbox, put, putBack, takeAll, tryTake)
import Test.Hspec

-- | An item of a made inbox: a message with its number, the mark of an
-- overflow, or what is said of the connection.
data Item = Msg Int | Overflow | Said String
  deriving (Eq, Show)

kindOf :: Item -> Kind
kindOf = \case
  Msg _ -> Counted
  Overflow -> Mark
  Said _ -> Signal

-- | An inbox that keeps two messages.
inboxOfTwo :: IO (Inbox Item)
inboxOfTwo = newInbox kindOf Overflow 2

-- | Puts each item in turn.
putting :: Inbox Item -> [Item] -> IO ()
putting inbox = atomically . mapM_ (put inbox)

-- | Takes the first item, if there is one.
takeOne :: Inbox Item -> IO (Maybe Item)
takeOne = atomically . tryTake

spec :: Spec
spec = describe "an inbox of the node's messages" $ do
  it "keeps the messages up to its bound, in their order" $ do
    inbox <- inboxOfTwo
    putting inbox [Msg 1, Msg 2]
    atomically (takeAll inbox) `shouldReturn` [Msg 1, Msg 2]
  it "puts a mark in the place of the first message past its bound, and drops the next ones" $ do
    inbox <- inboxOfTwo
    putting inbox [Msg 1, Msg 2, Msg 3, Msg 4, Msg 5]
    atomically (takeAll inbox) `shouldReturn` [Msg 1, Msg 2, Overflow]
  it "drops messages until the mark is taken, also when there is room again" $ do
    inbox <- inboxOfTwo
    putting inbox [Msg 1, Msg 2, Msg 3]
    takeOne inbox `shouldReturn` Just (Msg 1)
    putting inbox [Msg 4]
    atomically (takeAll inbox) `shouldReturn` [Msg 2, Overflow]
  it "keeps messages again once the mark is taken" $ do
    inbox <- inboxOfTwo
    putting inbox [Msg 1, Msg 2, Msg 3]
    _ <- atomically (takeAll inbox)
    putting inbox [Msg 4]
    atomically (takeAll inbox) `shouldReturn` [Msg 4]
  it "never drops what is said of the connection, and does not count it" $ do
    inbox <- inboxOfTwo
    putting inbox [Said "linked", Msg 1, Msg 2, Msg 3, Said "unlinked", Msg 4]
    atomically (takeAll inbox) `shouldReturn` [Said "linked", Msg 1, Msg 2, Overflow, Said "unlinked"]
  it "counts again a message put back at its head" $ do
    inbox <- inboxOfTwo
    putting inbox [Msg 1, Msg 2]
    Just first <- takeOne inbox
    atomically (putBack inbox first)
    putting inbox [Msg 3]
    atomically (takeAll inbox) `shouldReturn` [Msg 1, Msg 2, Overflow]
  it "keeps dropping after a mark put back at its head" $ do
    inbox <- inboxOfTwo
    putting inbox [Msg 1, Msg 2, Msg 3]
    _ <- takeOne inbox
    _ <- takeOne inbox
    Just mark <- takeOne inbox
    atomically (putBack inbox mark)
    putting inbox [Msg 4]
    atomically (takeAll inbox) `shouldReturn` [Overflow]
