{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE OverloadedStrings #-}

-- | The changes of the mempool that the indexer makes from the messages
-- of the node's channel @sequence@, with the transactions that it read
-- from the node, and the mempool that it makes of a whole list of the
-- node's mempool; and, for a node of Bitcoin Cash, what it asks the node
-- for after hints, what a comparison with the node's list changes, the
-- stage while it runs, the warnings of the node's date of expiry, and
-- the blocks that joined the chain in a row, taken from the queue of the
-- channel together. And where the follower stands with a node that still
-- loads the mempool of its drive, beside a node served in the test
-- process.
module Haskoin.Indexer.Follow.NodeSpec (spec) where

import Control.Concurrent (threadDelay)
import Control.Concurrent.Async (withAsync)
import Control.Concurrent.STM (atomically)
import Control.Monad (forever)
import Data.ByteString.Short (fromShort, toShort)
import Data.IORef (readIORef, writeIORef)
import Data.Map.Strict qualified as Map
import Data.Text (Text)
import GHC.Clock (getMonotonicTime)
import Haskoin.Indexer.Audience (Audience (..))
import Haskoin.Indexer.Follow.Loop (Timing (..))
import Haskoin.Indexer.Follow.Node
  ( BlocksFrom (..),
    Cause (..),
    Comparison (..),
    Heard (..),
    Keeper (..),
    NodeState (..),
    NodeWay (..),
    RunBy (..),
    Stage (..),
    applyChanges,
    atStage,
    compareWith,
    expiryNews,
    heardKind,
    loadMempool,
    mempoolNews,
    newNode,
    readNodeState,
    showsLoading,
    takeJoined,
    unknownOf,
    withNodeTiming,
  )
import Haskoin.Indexer.Hex (blockHash, hex, txHash)
import Haskoin.Indexer.Layers.Mempool (Coin (..), Member (..), emptyMempool, hasTx, memberOf, mempoolSize)
import Haskoin.Indexer.MempoolTxs (Pooled (..), child, doomed, doomedChild, fan, fanA, fanB, fanC, fanD, mempoolOf, mh5cScript, rival, spend)
import Haskoin.Indexer.Node.Inbox (newInbox, put, takeAll)
import Haskoin.Indexer.Node.Sequence (Change (..))
import Haskoin.Indexer.Node.Zmq (ZmqMessage (..))
import Haskoin.Indexer.RegtestIndex (Regtest (..), withRegtestIndex)
import Haskoin.Indexer.RpcNode (Holds (..), RpcNode (..), withRpcNode)
import Haskoin.Network.Constants (bchRegTest, btcRegTest)
import Haskoin.Network.Data (Net (..), Network)
import Haskoin.Transaction.Common (Tx, TxHash)
import Test.Hspec

spec :: Spec
spec = do
  changesSpec
  reloadSpec
  lookUpSpec
  comparisonSpec
  stageSpec
  primedSpec
  expirySpec
  joinedSpec
  loadingSpec
  behindSpec

changesSpec :: Spec
changesSpec = describe "the changes of the mempool" $ do
  it "add a transaction that came, with what the node gave of it" $
    hasTx (applyChanges (given [spend]) [Added spend.txid 5] empty) spend.txid `shouldBe` True
  it "leave out a transaction that came but that the node no longer had when it was asked" $
    mempoolSize (applyChanges (given []) [Added spend.txid 5] empty) `shouldBe` 0
  it "remove a transaction that left" $
    hasTx (applyChanges (given []) [Removed spend.txid 6] (mempoolOf [spend])) spend.txid `shouldBe` False
  it "are made in their order: a transaction that came and then left is not held" $
    mempoolSize (applyChanges (given [spend]) [Added spend.txid 5, Removed spend.txid 6] empty) `shouldBe` 0
  it "replace a transaction by fee as the node says it: the old one leaves, then the new one comes" $
    map (hasTx (applyChanges (given [rival]) [Removed spend.txid 7, Added rival.txid 8] (mempoolOf [spend]))) [spend.txid, rival.txid] `shouldBe` [False, True]
  it "add a transaction whose parent came in the same changes" $
    mempoolSize (applyChanges (given [spend, child]) [Added spend.txid 5, Added child.txid 6] empty) `shouldBe` 2
  it "leave the mempool as it is for a block that joins or leaves the chain" $
    mempoolSize (applyChanges (given []) [Connected someBlock, Disconnected someBlock] (mempoolOf [spend, child])) `shouldBe` 2
  where
    empty = emptyMempool btcRegTest
    given :: [Pooled 'BtcRegTest] -> Map.Map TxHash (Tx 'BtcRegTest, Member)
    given pool = Map.fromList [(one.txid, (one.tx, one.member)) | one <- pool]
    someBlock = blockHash "0f9188f13cb7b2c71f2a335e3a4fc328bf5beb436012afca590b1a11466e2206"

reloadSpec :: Spec
reloadSpec = aroundAll withRegtestIndex $ describe "a whole mempool read" $ do
  it "gives a transaction the outputs that it spends of other transactions of the list" $ \regtest -> do
    (pool, _) <- loadMempool (const (pure ())) btcRegTest regtest.layers family
    -- fanB spends output 0 of fan, 700,000,000 to mh5C, and the output of
    -- fanA, 799,990,000 to mh5C
    (.coins) <$> memberOf pool (txHash "da3657ee94f423a6668930686357dc15bc7956268bd8f4e52e21a1c865d832ee")
      `shouldBe` Just [Coin {value = 700000000, script = toShort mh5cScript}, Coin {value = 799990000, script = toShort mh5cScript}]
  it "holds none of the list when the chain has every other output that they spend" $ \regtest ->
    -- fan spends output 1 of 831a3f... of block 206
    snd <$> loadMempool (const (pure ())) btcRegTest regtest.layers family `shouldReturn` 0
  it "is told by a line that counts its transactions" $ \_ ->
    mempoolNews (mempoolOf [fan, fanA, fanB, fanC, fanD]) 0 `shouldBe` "The indexer has the node's mempool: 5 transactions."
  it "is told in the singular when it has one transaction" $ \_ ->
    mempoolNews (mempoolOf [spend]) 0 `shouldBe` "The indexer has the node's mempool: 1 transaction."
  it "is told with the count of the transactions that spend outputs that it does not have" $ \_ ->
    mempoolNews (mempoolOf [spend]) 2 `shouldBe` "The indexer has the node's mempool: 1 transaction, and 2 that spend outputs that it does not have."
  it "is told in the singular when one transaction spends outputs that it does not have" $ \_ ->
    mempoolNews (mempoolOf []) 1 `shouldBe` "The indexer has the node's mempool: 0 transactions, and 1 that spends outputs that it does not have."
  where
    family = Map.fromList [(one.txid, (fromShort one.member.raw, one.member.time)) | one <- [fan, fanA, fanB, fanC, fanD]]

lookUpSpec :: Spec
lookUpSpec = describe "the transactions that hints named" $ do
  it "are asked of the node once each, in the order of the hints" $
    unknownOf (const False) [child.txid, spend.txid, child.txid] `shouldBe` [child.txid, spend.txid]
  it "are not asked of the node when the layers have them" $
    unknownOf (== spend.txid) [spend.txid, rival.txid, spend.txid] `shouldBe` [rival.txid]

comparisonSpec :: Spec
comparisonSpec = describe "a list of the node's mempool, compared with the mempool layer" $ do
  it "reads from the node the transactions of the list that the mempool does not have, in the order of the list" $
    (compareWith none [spend.txid, child.txid, rival.txid] (mempoolOf [spend])).missing `shouldBe` [child.txid, rival.txid]
  it "reads none that the chain of the layers holds" $
    (compareWith (== spend.txid) [spend.txid, child.txid] (emptyMempool btcRegTest)).missing `shouldBe` [child.txid]
  it "leaves alone a transaction that both have: it is neither read again nor removed" $
    compareWith none [spend.txid] (mempoolOf [spend]) `shouldBe` Comparison {missing = [], gone = []}
  it "removes a transaction that the list does not have, and leaves its parent that the list has" $
    (compareWith none [spend.txid] (mempoolOf [spend, child])).gone `shouldBe` [child.txid]
  it "removes a transaction that the list does not have with each one that spends its outputs, parents first" $
    -- doomedChild spends the output of doomed, which the list lacks too
    (compareWith none [spend.txid, child.txid] (mempoolOf [spend, child, doomed, doomedChild])).gone `shouldBe` [doomed.txid, doomedChild.txid]
  it "removes every transaction of the mempool when the node's mempool is empty" $
    -- fan, fanA, fanB, fanC and fanD: 5
    length (compareWith none [] (mempoolOf [fan, fanA, fanB, fanC, fanD])).gone `shouldBe` 5
  where
    none = const False

stageSpec :: Spec
stageSpec = describe "the stage while the mempool is compared with the node's" $ do
  it "shows the mempool as being read after a connection, so that /health says that it is not synced until the comparison ends" $
    showsLoading Unknown Nothing `shouldBe` True
  it "stays as it is after a lost message, so that /health keeps the mempool synced" $
    showsLoading Gap Nothing `shouldBe` False
  it "stays as it is at the turn of a comparison" $
    showsLoading Turn Nothing `shouldBe` False
  it "stays as it is while the notifications are not heard, which the stage says already" $
    showsLoading Unknown (Just (NoChannel HintsWay "tcp://127.0.0.1:28342: the node closed the connection")) `shouldBe` False

primedSpec :: Spec
primedSpec = describe "whether the indexer has had the node's whole mempool once" $ do
  it "is not so while the mempool is read for the first time" $
    (atStage (Loading 1200 5000) unprimed).primed `shouldBe` False
  it "is so once the indexer follows the node" $
    (atStage Following unprimed).primed `shouldBe` True
  it "stays so when the notifications are lost afterwards, and while the mempool is read again" $
    map (\stage -> (atStage stage (atStage Following unprimed)).primed) [NoChannel SequenceWay "tcp://127.0.0.1:28332: the node closed the connection", Loading 0 5000]
      `shouldBe` [True, True]
  where
    unprimed = NodeState {stage = Starting, facts = Nothing, held = 0, primed = False}

expirySpec :: Spec
expirySpec = describe "the warning of the node's date of expiry" $ do
  -- 1810382400, 2027-05-15 at 12:00 UTC: the date of expiry of Bitcoin
  -- Cash Node 29.2.0 on mainnet
  it "says nothing 30 days or more before the date" $
    -- 1810382400 - 30 × 86400 = 1807790400
    expiryNews RunByUser 1807790400 (Just 1810382400) Nothing `shouldBe` Nothing
  it "says, less than 30 days before, the whole days left and the date" $
    -- 1810382400 - 1807790401 = 2591999 s, 29 days and 86399 s
    expiryNews RunByUser 1807790401 (Just 1810382400) Nothing
      `shouldBe` Just ("The node's release of Bitcoin Cash Node expires in 29 days, on 2027-05-15 at 12:00 UTC: update the node before then. After that date the node refuses the calls of the indexer, which then answers from the last state that it saw, and /health fails.", 29)
  it "says it once a day" $
    -- 1810382400 - 1807794001 = 2588399 s, 29 days and 82799 s
    expiryNews RunByUser 1807794001 (Just 1810382400) (Just 29) `shouldBe` Nothing
  it "says it again the next day" $
    -- 1810382400 - 1807876801 = 2505599 s, 28 days and 86399 s
    snd <$> expiryNews RunByUser 1807876801 (Just 1810382400) (Just 29) `shouldBe` Just 28
  it "says less than a day on the last day" $
    -- 1810382400 - 1810378800 = 3600 s
    expiryNews RunByUser 1810378800 (Just 1810382400) (Just 1)
      `shouldBe` Just ("The node's release of Bitcoin Cash Node expires in less than a day, on 2027-05-15 at 12:00 UTC: update the node before then. After that date the node refuses the calls of the indexer, which then answers from the last state that it saw, and /health fails.", 0)
  it "says that the release expired once the date is past" $
    expiryNews RunByUser 1810382401 (Just 1810382400) (Just 0)
      `shouldBe` Just ("The node's release of Bitcoin Cash Node expired on 2027-05-15 at 12:00 UTC, and may be out of consensus with the network: update the node.", -1)
  it "says nothing of a node with no date of expiry, as Bitcoin Core" $
    expiryNews RunByUser 1807790401 Nothing Nothing `shouldBe` Nothing
  it "tells, for the node that the indexer runs, to give a newer bitcoind or to update the indexer, before the date" $
    -- 1810382400 - 1807790401 = 2591999 s, 29 days and 86399 s
    expiryNews (RunByIndexer ProgramUser) 1807790401 (Just 1810382400) Nothing
      `shouldBe` Just ("The node's release of Bitcoin Cash Node expires in 29 days, on 2027-05-15 at 12:00 UTC: before then, give the indexer the bitcoind of a newer release with --bitcoind PATH, or update the indexer, whose newer releases download a newer Bitcoin Cash Node. After that date the node refuses the calls of the indexer, which then answers from the last state that it saw, and /health fails.", 29)
  it "tells, for the node that the indexer runs, to give a newer bitcoind or to update the indexer, once the date is past" $
    expiryNews (RunByIndexer ProgramUser) 1810382401 (Just 1810382400) (Just 0)
      `shouldBe` Just ("The node's release of Bitcoin Cash Node expired on 2027-05-15 at 12:00 UTC, and may be out of consensus with the network. Give the indexer the bitcoind of a newer release with --bitcoind PATH, or update the indexer, whose newer releases download a newer Bitcoin Cash Node.", -1)
  it "tells a program that embeds the indexer to give a newer bitcoind or to update the indexer, before the date, and names no option" $
    -- 1810382400 - 1807790401 = 2591999 s, 29 days and 86399 s
    expiryNews (RunByIndexer EmbeddingUser) 1807790401 (Just 1810382400) Nothing
      `shouldBe` Just ("The node's release of Bitcoin Cash Node expires in 29 days, on 2027-05-15 at 12:00 UTC: before then, give the indexer the bitcoind of a newer release, or update the indexer, whose newer releases download a newer Bitcoin Cash Node. After that date the node refuses the calls of the indexer, which then answers from the last state that it saw, and /health fails.", 29)
  it "tells a program that embeds the indexer to give a newer bitcoind or to update the indexer, once the date is past, and names no option" $
    expiryNews (RunByIndexer EmbeddingUser) 1810382401 (Just 1810382400) (Just 0)
      `shouldBe` Just ("The node's release of Bitcoin Cash Node expired on 2027-05-15 at 12:00 UTC, and may be out of consensus with the network. Give the indexer the bitcoind of a newer release, or update the indexer, whose newer releases download a newer Bitcoin Cash Node.", -1)

joinedSpec :: Spec
joinedSpec = describe "the head of the queue of the channel, read for blocks that joined the chain in a row" $ do
  it "is taken when it says that a block joined, with its counter" $ do
    (taken, left) <- fromQueue (Just 6) [joined 7]
    taken `shouldBe` Just (blockHash "0f7ea50a6b7994e6b54395d93be0f4dda0b60107e8cda0584657322ac74f07ae", 7)
    left `shouldBe` []
  it "stays in the queue when a transaction came" $ do
    (taken, left) <- fromQueue (Just 6) [came 7]
    taken `shouldBe` Nothing
    left `shouldBe` [7]
  it "stays in the queue when a message before it was lost, so that the next read finds the loss" $ do
    -- 6, then 8: message 7 was lost
    (taken, left) <- fromQueue (Just 6) [joined 8]
    taken `shouldBe` Nothing
    left `shouldBe` [8]
  it "is taken alone: the message after it stays" $ do
    (taken, left) <- fromQueue (Just 6) [joined 7, joined 8]
    fmap snd taken `shouldBe` Just 7
    left `shouldBe` [8]
  it "takes nothing from an empty queue" $
    fromQueue (Just 6) [] `shouldReturn` (Nothing, [])
  where
    -- The body of a message: the hash in the order in which it is written,
    -- then the letter of the change (and for a transaction, its sequence)
    joined counter = ZmqMessage {topic = "sequence", body = hex "0f7ea50a6b7994e6b54395d93be0f4dda0b60107e8cda0584657322ac74f07ae43", counter}
    came counter = ZmqMessage {topic = "sequence", body = hex "0af1038885c68e0021e4e3e61e25ad023e974050ae086b99b3e3fac1565587a9410100000000000000", counter}
    -- What one read takes, and the counters of the messages left, in order
    fromQueue previous messages = do
      queue <- newInbox heardKind Overflowed 100
      atomically (mapM_ (put queue . Message) messages)
      taken <- atomically (takeJoined 0 previous queue)
      left <- atomically (takeAll queue)
      pure (taken, [message.counter | Message message <- left])

-- After its start, a node answers its RPC while it still loads the
-- mempool that it kept on its drive: its list is then the first part of
-- its mempool. The stage 'Loading' makes @\/health@ say that the mempool
-- is not synced and may lack transactions ("Haskoin.Indexer.WebSpec"),
-- and haskoin-wallet waits.
loadingSpec :: Spec
loadingSpec = describe "a node that still loads the mempool of its drive when the indexer connects" $ do
  beforeAll (loadingRun btcRegTest) . describe "of Bitcoin Core" $ do
    it "is shown as a node whose mempool is being read, which the indexer never had whole" $ \run ->
      run.whileLoading `shouldBe` (Loading 0 0, False)
    it "is followed, with its whole mempool, once it says that its mempool is loaded" $ \run ->
      run.onceLoaded `shouldBe` (Following, True)
  beforeAll (loadingRun bchRegTest) . describe "of Bitcoin Cash Node" $ do
    it "is shown as a node whose mempool is being read, which the indexer never had whole" $ \run ->
      run.whileLoading `shouldBe` (Loading 0 0, False)
    it "is followed, with its whole mempool, once it says that its mempool is loaded" $ \run ->
      run.onceLoaded `shouldBe` (Following, True)
  it "is not waited for when its answer does not say whether its mempool is loaded: Bitcoin Core" $
    beside btcRegTest Nothing (\_ stand -> stand) `shouldReturn` (Following, True)
  it "is not waited for when its answer does not say whether its mempool is loaded: Bitcoin Cash Node" $
    beside bchRegTest Nothing (\_ stand -> stand) `shouldReturn` (Following, True)

-- | Where the follower stood with a node, its stage and whether it has
-- had the node's whole mempool: while the node said that its mempool was
-- not loaded, and once it said that it was.
data LoadingRun = LoadingRun
  { whileLoading :: (Stage, Bool),
    onceLoaded :: (Stage, Bool)
  }

-- | See t'LoadingRun'.
loadingRun :: Network n -> IO LoadingRun
loadingRun network = beside network (Just False) $ \served stand -> do
  whileLoading <- stand
  now <- readIORef served.holds
  writeIORef served.holds Holds {best = now.best, mempool = now.mempool, sequence = now.sequence, loaded = Just True}
  onceLoaded <- stand
  pure LoadingRun {whileLoading, onceLoaded}

-- | Runs an action beside the follower of a node of a network, served in
-- the test process, whose mempool is empty and says whether it is
-- loaded as told. The follower keeps no index: its chain ends at the
-- node's best block, and its wakes follow one another as in the loop.
-- The action gets the node, and what gives where the follower stands
-- once it has decided: it follows the node, or it has asked the node
-- two more times whether its mempool is loaded, so that the round of
-- the first question has ended; or after 20 s.
beside :: Network n -> Maybe Bool -> (RpcNode n -> IO (Stage, Bool) -> IO a) -> IO a
beside network loaded action =
  withRpcNode network Holds {best, mempool = [], sequence = 1, loaded} $ \served -> do
    node <- newNode network served.rpc Nothing FromBlockFiles
    let asked = length . filter (== "getmempoolinfo") <$> served.called
        standing = (\state -> (state.stage, state.primed)) <$> readNodeState node
        stand = do
          already <- asked
          let go tries = do
                now <- standing
                again <- asked
                if fst now == Following || again >= already + 2 || tries == 0 then pure now else threadDelay 10000 >> go (tries - 1 :: Int)
          go 2000
    ran <- withNodeTiming (const (pure ())) node keeper (\timing -> withAsync (forever timing.wake) (\_ -> action served stand))
    either fail pure ran
  where
    best = servedBest
    keeper = noIndex network

-- | The best block of a node served with no index beside it: block 0 of
-- the regtest chain of Bitcoin Core.
servedBest :: Text
servedBest = "0f9188f13cb7b2c71f2a335e3a4fc328bf5beb436012afca590b1a11466e2206"

-- | A keeper with no index: its chain ends at 'servedBest', and its
-- mempool is empty.
noIndex :: Network n -> Keeper n ()
noIndex network =
  Keeper
    { current = pure (),
      holding = \run -> run (),
      holdsBlock = \_ hash -> hash == blockHash servedBest,
      bestBlock = \_ -> blockHash servedBest,
      tipHoldsTx = \_ _ -> False,
      mempoolOf = \_ -> emptyMempool network,
      makeChanges = \_ _ _ -> pure Nothing,
      addTxs = \_ _ -> pure Nothing,
      replaceMempool = \_ -> pure (emptyMempool network, 0),
      mendMempool = \_ _ -> pure (emptyMempool network, 0)
    }

-- The loop tells the timing of its node when a call left the index above
-- the block that the node named: the node is behind. The follower of
-- Bitcoin Cash Node compares the mempools again at every wake until the
-- index ends at the node's block, which a node below the settled blocks
-- never names: without a wait it asked the node 78,639 times in 20 s.
behindSpec :: Spec
behindSpec = describe "the wait of a timing that the loop tells that the node is behind" $ do
  it "lasts 5 seconds for Bitcoin Cash Node, whose wake compares the mempools again at once" $
    -- followSeconds is 5
    (\waited -> (waited >= 5, waited < 6)) <$> behindWait bchRegTest `shouldReturn` (True, True)
  it "is no wait for Bitcoin Core, whose wake waits for the next message of the node" $
    (< 1) <$> behindWait btcRegTest `shouldReturn` True

-- | The seconds that the timing of a node of a network waits when it is
-- told that the node is behind.
behindWait :: Network n -> IO Double
behindWait network =
  withRpcNode network Holds {best = servedBest, mempool = [], sequence = 1, loaded = Just True} $ \served -> do
    node <- newNode network served.rpc Nothing FromBlockFiles
    ran <- withNodeTiming (const (pure ())) node (noIndex network) $ \timing -> do
      start <- getMonotonicTime
      timing.behind
      subtract start <$> getMonotonicTime
    either fail pure ran
