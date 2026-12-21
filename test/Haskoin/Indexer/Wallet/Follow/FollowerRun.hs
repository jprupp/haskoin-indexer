{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedRecordDot #-}

-- | The follower of wallet mode driven through its steps, as its chain
-- part runs them, on blocks made in the test and a node that the test
-- plays: for the specs of the follower, with no node. The wallet
-- watches the names w0, w1... with the small settings of
-- "Haskoin.Indexer.Wallet.WalletRun": a lookahead of 3, a fold of the 3
-- oldest blocks when the tip layer holds 6 (of the 6 oldest when it holds
-- 9, while the newest block is more than 10 blocks below the node's best
-- block), a journal of the 7 newest.
--
-- The merges of the seen set run beside the steps, in a worker, while
-- the follower reads a range of several blocks
-- ("Haskoin.Indexer.Wallet.Follow.SeenMerges"). A spec runs them in a
-- fixed order with a t'Schedule'.
module Haskoin.Indexer.Wallet.Follow.FollowerRun
  ( followerIn,
    followerWith,
    followerOn,
    noLookups,
    coinsOf,
    entriesOf,
    follows,
    followsTo,
    readsTo,
    undoes,
    chainPaying,
    madeSource,

    -- * The merges beside the steps
    Schedule (..),
    scheduled,
    within,
    mergingSettings,
    mergingChain,
    mergingRanges,
    besideChain,
    besideRanges,
    readsUpTo,
  )
where

import Control.Concurrent.MVar (newEmptyMVar, takeMVar, tryPutMVar)
import Control.Monad (forM_, unless, void)
import Data.ByteString (ByteString)
import Data.ByteString.Short (toShort)
import Data.IORef (newIORef, readIORef, writeIORef)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Word (Word64)
import Haskoin.Indexer.Kernel.ScanRecords (addressKinds)
import Haskoin.Indexer.Layers.Mempool (Coin (..))
import Haskoin.Indexer.Wallet.Follow (shareWallet)
import Haskoin.Indexer.Wallet.Follow.SeenMerges (afterBlock, rangeEnds, withWorker)
import Haskoin.Indexer.Wallet.Follow.Steps
import Haskoin.Indexer.Wallet.Index
import Haskoin.Indexer.Wallet.MadeChain hiding (Coin)
import Haskoin.Indexer.Wallet.Rest.Block (CheckedBlock)
import Haskoin.Indexer.Wallet.Seen.State (Policy (..))
import Haskoin.Indexer.Wallet.WalletRun
import Haskoin.Network.Constants (KnownNetwork, btcRegTest)
import Haskoin.Network.Data (KnownChain, Net (..), Network)
import Haskoin.Transaction.Common (OutPoint, Satoshi (..), Tx, TxHash, TxOut (..), encodeTx, txHash)
import System.Timeout (timeout)

-- | The context of a follower of a wallet just opened in a folder, on
-- Bitcoin's regtest, given how the played node answers, the action at
-- each point of a write, and the blocks that it reads again: with the
-- small settings, which log nothing, and whose merges run in any order.
followerIn :: FilePath -> Lookups -> (Point -> IO ()) -> BlockSource -> IO (Context 'BtcRegTest)
followerIn = followerWith (smallSettings btcRegTest) (\_ -> pure ()) (\_ -> pure ())

-- | 'followerIn' with settings of the wallet, the gate of the merges of
-- the seen set beside the steps ('scheduled'), and the action that logs
-- a line.
followerWith ::
  WalletSettings 'BtcRegTest ->
  (Gate -> IO ()) ->
  (String -> IO ()) ->
  FilePath ->
  Lookups ->
  (Point -> IO ()) ->
  BlockSource ->
  IO (Context 'BtcRegTest)
followerWith = followerOn btcRegTest

-- | 'followerWith' on a network: the one whose rules the follower reads
-- the chain of its blocks with.
followerOn ::
  (KnownChain n) =>
  Network n ->
  WalletSettings n ->
  (Gate -> IO ()) ->
  (String -> IO ()) ->
  FilePath ->
  Lookups ->
  (Point -> IO ()) ->
  BlockSource ->
  IO (Context n)
followerOn network settings gate logLine folder lookups point source = do
  wallet <- openedWallet settings folder [namedChain settings.kinds "w"] quietHooks
  readers <- shareWallet network wallet >>= orFail
  mergeRefused <- newIORef False
  pure Context {readers, point, source, lookups, logLine, gate, mergeRefused}

-- | A node whose mempool is empty: it gives no spent output, and holds
-- no transaction.
noLookups :: Lookups
noLookups = Lookups {coins = \_ -> pure (Right Map.empty), stillHeld = \_ -> pure (Right Map.empty)}

-- | The outputs of transactions, as the node gives them to 'coins'.
coinsOf :: [Tx n] -> Map OutPoint Coin
coinsOf txs = Map.fromList [(outpoint, Coin {value = output.value.get, script = toShort output.script}) | (outpoint, output) <- Map.toList (outpointsOf txs)]

-- | Transactions as the node gives them: their bytes, and a second.
entriesOf :: [Tx n] -> Map TxHash (ByteString, Word64)
entriesOf txs = Map.fromList [(txHash tx, (encodeTx tx, 1750000000)) | tx <- txs]

-- | A block, then the folds that it made due, each step given to the
-- readers: as the follower reads a block of the node, which is the
-- node's best block, so the index is never far behind.
follows :: (KnownNetwork n) => Context n -> CheckedBlock -> IO ()
follows context block = currentState context >>= \follower -> followsTo context (newestHeight follower.wallet + 1) block

-- | 'follows' in a read up to the node's best block at a height: the
-- folds are those of an index far behind it, when the block is far below.
followsTo :: (KnownNetwork n) => Context n -> Int -> CheckedBlock -> IO ()
followsTo context best block = readsTo context best [block]

-- | Blocks that follow the newest one read in one range, up to the
-- node's best block at a height, as the follower reads a range: after
-- each block, the folds and the merges of the seen set
-- ('Haskoin.Indexer.Wallet.Follow.SeenMerges.afterBlock'), the block at
-- that height being the last of the range; then the end of the range,
-- level with the node when the newest block is at that height.
readsTo :: (KnownNetwork n) => Context n -> Int -> [CheckedBlock] -> IO ()
readsTo context best blocks = withWorker context $ \worker -> do
  forM_ blocks $ \block -> do
    connected <- currentState context >>= \follower -> connectStep context follower block >>= orFail
    () <$ (afterBlock context worker best (newestHeight connected.wallet == best) >>= orFail)
  final <- currentState context
  rangeEnds context worker (newestHeight final.wallet == best)

-- | The newest block leaves, and the state after is given to the
-- readers: as the follower undoes a block that the node left.
undoes :: Context n -> IO ()
undoes context = currentState context >>= disconnectStep context >>= orFail >>= \_ -> pure ()

-- | Blocks from height 0, whose coinbase of 50 coins pays each name in
-- turn.
chainPaying :: [String] -> [Made]
chainPaying names = madeChain (addressKinds btcRegTest) Map.empty genesisPrev 0 0 [[coinbaseOf height 0 name 5000000000] | (height, name) <- zip [0 ..] names]

-- | The blocks that a follower reads again, from made blocks.
madeSource :: [Made] -> BlockSource
madeSource made = sourceOf (Map.fromList [(one.hash, one.checked) | one <- made])

-- | A fixed order of the merges of the seen set beside the steps, so that
-- the n-th point of a write is the same write in each run of a spec.
data Schedule
  = -- | the thread of the steps takes each step as soon as it gave it:
    -- the order of the merges run in line
    Early
  | -- | the worker writes a step only once the thread of the steps waits
    -- for it, at a fold or at the end of a range: every block between
    -- two folds is connected with a step in flight
    Late
  | -- | the worker writes a step as soon as it is given, and the thread
    -- of the steps goes on once the file is whole; the worker puts its
    -- result only once the thread of the steps waits for it: every block
    -- between two folds is connected with the whole file of a step that
    -- no state names
    Held
  | -- | the worker writes a step as soon as it is given, and puts its
    -- result once the next fold has committed beside it, or once the
    -- thread of the steps waits for it, if that comes first: each step
    -- in flight sees one fold, when one comes before the end of the
    -- range, and is then taken at once
    Beside
  deriving (Eq, Show)

-- | The gate of a schedule, for one follower.
scheduled :: Schedule -> IO (Gate -> IO ())
scheduled = \case
  Early -> pure $ \case
    StepGiven ended -> within "the worker to write the step that it was given" ended
    _ -> pure ()
  Late -> do
    waits <- newEmptyMVar
    pure $ \case
      StepAwaited -> void (tryPutMVar waits ())
      BeforeWrite -> within "the thread of the steps to wait for the step in flight" (takeMVar waits)
      _ -> pure ()
  Held -> do
    written <- newEmptyMVar
    waits <- newEmptyMVar
    pure $ \case
      StepGiven _ -> within "the worker to write the file of the step that it was given" (takeMVar written)
      AfterWrite -> void (tryPutMVar written ()) >> within "the thread of the steps to wait for the step in flight" (takeMVar waits)
      StepAwaited -> void (tryPutMVar waits ())
      _ -> pure ()
  Beside -> do
    folded <- newEmptyMVar
    -- Whether a fold released the step in flight: the thread of the
    -- steps then takes it, and must not release the next step
    released <- newIORef False
    pure $ \case
      AfterWrite -> within "a fold beside the step in flight" (takeMVar folded)
      FoldBeside ended -> do
        writeIORef released True
        void (tryPutMVar folded ())
        within "the worker to put the result of the step in flight" ended
      StepAwaited -> do
        done <- readIORef released
        unless done (void (tryPutMVar folded ()))
        writeIORef released False
      _ -> pure ()

-- | The small settings, with a policy of the seen set that makes every
-- kind of merge in a few blocks: a fold writes runs of 2 keys at most,
-- 3 runs of a tier merge, a part holds 3 blocks of 4,104 bytes (4,096
-- and a first fingerprint of 8 bytes), and the base is flushed once the
-- other runs hold more bytes than it.
mergingSettings :: WalletSettings 'BtcRegTest
mergingSettings = (smallSettings btcRegTest) {seenPolicy = Policy {fanIn = 3, flushShare = 1, partBytes = 3 * 4104, foldKeys = 2}}

-- | Blocks 0 to 26, whose coinbase pays w0 at height 0, w1 at height 25,
-- and a stranger x1, x2... at each other height.
mergingChain :: [Made]
mergingChain = take 27 besideChain

-- | 'mergingChain' and blocks 27 to 29, which pay x27 to x29: long enough
-- for a flush of the base whose last step commits beside a fold.
besideChain :: [Made]
besideChain = chainPaying (map payee [0 .. 29 :: Int])
  where
    payee 0 = "w0"
    payee 25 = "w1"
    payee height = "x" <> show height

-- | The node's best block as it moves while the follower reads
-- 'mergingChain', each a range: up to height 5, then 10, then 26. With
-- 'mergingSettings', the folds of 3 blocks at blocks 5, 8, 17, 20, 23
-- and 26, and of 6 at block 14 (more than 10 below 26), make merges of
-- one step, flushes of the base in 2 and 4 parts, and a merge of 2 parts
-- of the runs of tier 0, in the order of either schedule.
mergingRanges :: [Int]
mergingRanges = [5, 10, 26]

-- | The node's best block as it moves while the follower reads
-- 'besideChain' under the schedule 'Beside': up to height 5, then 29.
-- Of the folds at blocks 5, 11 and 17 (of 6 blocks from 11, more than 10
-- below 29), 20, 23, 26 and 29, those from block 17 on commit beside the
-- step in flight: the first and the last step of a flush of the base, a
-- merge of one step, then the first and a middle step of a flush.
besideRanges :: [Int]
besideRanges = [5, 29]

-- | Reads the blocks of a chain above the follower's newest one in one
-- range, up to the node's best block at a height ('readsTo').
readsUpTo :: (KnownNetwork n) => Context n -> [Made] -> Int -> IO ()
readsUpTo context chain best = do
  follower <- currentState context
  readsTo context best [one.checked | one <- take (best - newestHeight follower.wallet) (drop (newestHeight follower.wallet + 1) chain)]

-- | Runs an action that waits, and fails when it waited 20 seconds, with
-- what it waited for.
within :: String -> IO a -> IO a
within what action = timeout 20000000 action >>= maybe (fail ("A spec waited 20 seconds for " <> what <> ".")) pure
