{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE NoFieldSelectors #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE OverloadedStrings #-}

-- | The check of the test data of Bitcoin Cash: the block files and undo
-- files of a folder against its JSON files, which say what the node said
-- of each block. @test\/data\/bch-regtest\/README.md@ says what it proves.
--
-- It reads the bytes with its own reader ("Trial.Cash.TestData.Bytes"),
-- never with the indexer's: the specs of those readers trust this data,
-- and this check is what proves it. Then it measures what the data holds,
-- and requires each case that the data is made for ('coverage').
--
-- The check runs on the files alone, with no node ('verify' with no order
-- of connection), or after a run that made them, which knows the order in
-- which the recorder connected the blocks and checks it too.
module Trial.Cash.TestData.Check
  ( verify,
    Facts,
    factLines,
  )
where

import Control.Monad (foldM, forM, forM_, unless, when)
import Data.ByteString qualified as B
import Data.List (elemIndex, sort)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (isJust, isNothing, mapMaybe)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as T
import System.Directory (doesFileExist)
import System.FilePath ((</>))
import Trial.Cash.TestData.Bytes
import Trial.Cash.TestData.Described
import Trial.Cash.TestData.Files (BlockFile (..), Record (..), readBlockFiles, survey)
import Trial.Json (Json, decodeJson)
import Prelude hiding (readList)

-- | A condition of the check, or its failure with a sentence.
require :: Bool -> String -> Either String ()
require ok message = unless ok (Left message)

-- | A value that must be there, or the failure with a sentence.
needed :: String -> Maybe a -> Either String a
needed message = maybe (Left message) Right

-- | Checks the files of a folder against its JSON files, given the order
-- in which the recorder connected the blocks when a run just made them.
-- Gives what the data holds, or why it is wrong.
verify :: FilePath -> Maybe [Text] -> IO (Either String Facts)
verify folder connected = do
  main <- readJsonFile "chain.json" (readList (readBlockJson False))
  stale <- readJsonFile "stale.json" (readList (readBlockJson True))
  layout <- readJsonFile "files.json" readLayoutJson
  xor <- doesFileExist (folder </> "blocks" </> "xor.dat")
  files <- readBlockFiles (folder </> "blocks")
  pure $ do
    m <- main
    s <- stale
    l <- layout
    require (not xor) "xor.dat: Bitcoin Cash Node writes none"
    checkAll m s l files connected
  where
    readJsonFile :: FilePath -> (Json -> Either String a) -> IO (Either String a)
    readJsonFile name reader = do
      bytes <- B.readFile (folder </> name)
      pure (either (Left . ((name <> ": ") <>)) Right (maybe (Left "not JSON") Right (decodeJson bytes) >>= reader))

-- | The checks, in turn, on what the files hold.
checkAll :: [Block] -> [Block] -> Layout -> [BlockFile] -> Maybe [Text] -> Either String Facts
checkAll main stale layout files connected = do
  let described = Map.fromList [(b.hash, b) | b <- main <> stale]
  checkDescriptions main stale described
  checkPlainFiles files
  checkLayout files layout connected
  fileOf <- checkBlocks layout files described
  spent <- checkUndoRecords layout files described fileOf connected
  coverage main stale layout spent

-- | The two JSON files alone: one chain from the first block, and stale
-- blocks tied to it.
checkDescriptions :: [Block] -> [Block] -> Map Text Block -> Either String ()
checkDescriptions main stale described = do
  require (Map.size described == length main + length stale) "a block is described twice"
  require (map (.height) main == [0 .. length main - 1]) "main chain: heights"
  forM_ (zip main (drop 1 main)) $ \(below, above) ->
    require (above.previous == Just below.hash) ("main chain: block " <> show above.height <> " does not follow")
  forM_ stale $ \block -> do
    parent <- needed ("stale block " <> T.unpack block.hash <> ": no parent") (block.previous >>= (`Map.lookup` described))
    require (parent.height + 1 == block.height) ("stale block " <> T.unpack block.hash <> ": height")
    require (wasConnected parent || block.connected /= Just True) "connected block on a parent that was not"

-- | Whether the recorder connected a block: a block of the main chain, or
-- a stale block that says so.
wasConnected :: Block -> Bool
wasConnected block = block.connected /= Just False

-- | No key masks the files: every record starts with the magic bytes as
-- they are, at the first byte of its file, and the records fill it.
checkPlainFiles :: [BlockFile] -> Either String ()
checkPlainFiles files = forM_ files $ \f ->
  require (take 1 (map (.offset) f.found) == [8] && f.end == B.length f.bytes) (f.name <> ": not plain records from start to end")

-- | @files.json@ against a new survey of the files.
checkLayout :: [BlockFile] -> Layout -> Maybe [Text] -> Either String ()
checkLayout files layout connected = do
  let zerosCut = Map.fromList ([(e.file, e.zerosCut) | e <- layout.blockFiles] <> [(e.file, e.zerosCut) | e <- layout.undoFiles])
  found <- survey files zerosCut (maybe [] id connected)
  -- Two blocks can give the same checksum, and only the run that made the
  -- files knows which was connected first. So with no order, take the
  -- owner that files.json names: 'checkUndoRecords' checks it.
  let owned = if isNothing connected then found {undoFiles = zipWith ownersOf found.undoFiles layout.undoFiles} else found
  require (owned == layout) "files.json does not match the files"
  where
    ownersOf entry written = entry {records = zipWith (\r k -> r {block = k.block}) entry.records written.records}

-- | Each block of the files against its description. Gives the file of
-- each block.
checkBlocks :: Layout -> [BlockFile] -> Map Text Block -> Either String (Map Text Text)
checkBlocks layout files described = do
  fileOf <- foldM checkEntry Map.empty layout.blockFiles
  require (Map.keysSet fileOf == Map.keysSet described) "a described block is not in the files"
  pure fileOf
  where
    checkEntry fileOf entry = do
      bytes <- bytesOf files entry.file
      let one m place = do
            block <- needed (T.unpack entry.file <> ": block " <> T.unpack place.hash <> " is not described") (Map.lookup place.hash described)
            require (Map.notMember place.hash m) ("block " <> T.unpack place.hash <> " is in the files twice")
            checkBlockBytes (slice place.offset place.size bytes) block
            pure (Map.insert place.hash entry.file m)
      foldM one fileOf entry.records

-- | The bytes of a file of the folder.
bytesOf :: [BlockFile] -> Text -> Either String B.ByteString
bytesOf files name = needed (T.unpack name <> ": no such file") (lookup (T.unpack name) [(f.name, f.bytes) | f <- files])

-- | Bytes of a file at an offset.
slice :: Int -> Int -> B.ByteString -> B.ByteString
slice offset size = B.take size . B.drop offset

-- | The bytes of a block against the node's description of it.
checkBlockBytes :: B.ByteString -> Block -> Either String ()
checkBlockBytes raw told = do
  block <- either (Left . ((where_ <> ": ") <>)) Right (readBlock raw)
  let txids = map (hashHex . sha256d . (.bytes)) block.txs
  require (hexOf (B.take 80 raw) == told.header) (where_ <> ": header")
  require (hashHex (slice 4 32 raw) == maybe (T.replicate 64 "0") id told.previous) (where_ <> ": previous hash")
  require (B.length raw == told.size) (where_ <> ": size")
  require (length block.txs == told.txCount && told.txCount == length told.transactions) (where_ <> ": count of transactions")
  require (merkleRoot (map (sha256d . (.bytes)) block.txs) == slice 36 32 raw) (where_ <> ": merkle root")
  when (told.height > 0) $
    require (strictlyRising (drop 1 txids)) (where_ <> ": transactions not in the order of their ids")
  forM_ (zip3 block.txs txids told.transactions) $ \(tx, txid, txTold) -> do
    require ((txid, B.length tx.bytes) == (txTold.txid, txTold.size)) (where_ <> ": ids")
    let outputs = [(amount, fieldAsTold script) | (amount, script) <- tx.outputs]
    require (outputs == [(o.amount, o.field) | o <- txTold.outputs]) (where_ <> ": outputs of " <> T.unpack txid)
    require (tx.inputs == outpointsOf txTold.inputs) (where_ <> ": inputs")
  where
    where_ = "block " <> show told.height <> " " <> T.unpack told.hash
    strictlyRising xs = and (zipWith (<) xs (drop 1 xs))
    -- the input of a coinbase spends no output: its outpoint is null
    outpointsOf = \case
      CoinbaseInput : _ -> [(T.replicate 64 "0", 0xffffffff)]
      inputs -> [(txid, vout) | Spends Spend {txid, vout} <- inputs]

-- | A script field as the node describes it: the locking script, the
-- tokens and their prefix, from the bytes alone.
fieldAsTold :: B.ByteString -> Field
fieldAsTold field = Field {script = hexOf script, token, prefix = if B.null prefix then Nothing else Just (hexOf prefix)}
  where
    (token, prefix, script) = splitTokenPrefix field

-- | The undo data of a block against the spent outputs that the node
-- gave. Gives the spent outputs.
checkUndoBytes :: B.ByteString -> Block -> Either String [SpentCoin]
checkUndoBytes undo told = do
  decoded <- either (Left . ((where_ <> ": ") <>)) Right (readBlockUndo undo)
  let spends = drop 1 told.transactions
      expected = [map prevoutOf tx.inputs | tx <- spends]
  require (map (map (Just . asSpent)) decoded == expected) (where_ <> ": spent outputs")
  forM_ (zip spends decoded) $ \(tx, coins) ->
    require (tx.fee == Just (sum (map (.amount) coins) - sum (map (.amount) tx.outputs))) (where_ <> ": fee")
  pure (concat decoded)
  where
    where_ = "undo of block " <> show told.height <> " " <> T.unpack told.hash
    prevoutOf = \case
      CoinbaseInput -> Nothing
      Spends Spend {prevout} -> prevout
    asSpent c = Spent {height = c.height, fromCoinbase = c.fromCoinbase, amount = c.amount, field = fieldAsTold c.field}

-- | Each undo record against the block that owns it. Gives the spent
-- outputs of all.
checkUndoRecords :: Layout -> [BlockFile] -> Map Text Block -> Map Text Text -> Maybe [Text] -> Either String [SpentCoin]
checkUndoRecords layout files described fileOf connected = do
  checked <- forM layout.undoFiles $ \entry -> do
    bytes <- bytesOf files entry.file
    spent <- forM entry.records $ \record -> do
      block <- needed ("undo record of the block " <> T.unpack record.block <> ", which is not described") (Map.lookup record.block described)
      let where_ = "undo record of block " <> show block.height <> " " <> T.unpack block.hash
          undo = slice record.offset record.size bytes
      require ((T.drop 3 <$> Map.lookup block.hash fileOf) == Just (T.drop 3 entry.file)) (where_ <> ": in a file of another number")
      require (wasConnected block) (where_ <> ": the block was never connected")
      parent <- needed (where_ <> ": no parent") (block.previous >>= unHashHex)
      require (hexOf (sha256d (parent <> undo)) == record.checksum) (where_ <> ": checksum")
      checkUndoBytes undo block
    forM_ connected $ \order -> do
      places <- needed (T.unpack entry.file <> ": a record of a block that was never connected") (mapM (`elemIndex` order) [r.block | r <- entry.records])
      require (places == sort places) (T.unpack entry.file <> ": records not in the order of connection")
    pure (concat spent)
  -- Every block that was connected has one record, but the first block of
  -- the chain.
  let owners = [r.block | e <- layout.undoFiles, r <- e.records]
      expected = Set.fromList [b.hash | b <- Map.elems described, wasConnected b, isJust b.previous]
  require (length owners == Set.size (Set.fromList owners) && Set.fromList owners == expected) "connected blocks and undo records differ"
  pure (concat checked)

-- | What the test data holds, in the order of the report.
data Facts = Facts
  { mainBlocks :: !Int,
    staleBlocks :: !Int,
    staleNeverConnected :: !Int,
    blockFileCount :: !Int,
    undoFileCount :: !Int,
    undoRecords :: !Int,
    outOfOrder :: !Int,
    mainTxs :: !Int,
    coinbaseOnly :: !Int,
    mostTxs :: !Int,
    mostInputs :: !Int,
    mostOutputs :: !Int,
    -- | spends of a transaction later in the same block, and earlier
    inside :: !(Int, Int),
    byForm :: !(Map Text Int),
    byKind :: !(Map Text Int),
    tokensByKind :: !(Map Text Int),
    tokensOnP2sh32 :: !Int,
    fromCoinbases :: !Int,
    longestRaw :: !Int,
    -- | spent amounts of 0 and of 1 satoshi
    tinyAmounts :: !(Int, Int),
    tokenOutputs :: !Int,
    unspentTokenOutputs :: !Int,
    badPrefixes :: !Int,
    unspentByKind :: !(Map Text Int)
  }

-- | The facts, each with its sentence, as the report prints them.
factLines :: Facts -> [(Text, Text)]
factLines f =
  [ ("blocks of the main chain", count f.mainBlocks),
    ("stale blocks", count f.staleBlocks),
    ("stale blocks never connected", count f.staleNeverConnected),
    ("block files", count f.blockFileCount),
    ("undo files", count f.undoFileCount),
    ("undo records", count f.undoRecords),
    ("places where a block file holds a main-chain block before a lower one", count f.outOfOrder),
    ("transactions of the main chain", count f.mainTxs),
    ("blocks with a coinbase only", count f.coinbaseOnly),
    ("most transactions in a block", count f.mostTxs),
    ("most inputs in a transaction", count f.mostInputs),
    ("most outputs in a transaction", count f.mostOutputs),
    ("spends inside one block of a transaction later, and earlier", pair f.inside),
    ("spent outputs in the undo files, by stored form", tally f.byForm),
    ("spent outputs in the undo files, by the node's name for the locking script", tally f.byKind),
    ("spent outputs with tokens in the undo files, by the node's name for the locking script", tally f.tokensByKind),
    ("spent outputs with tokens on p2sh32", count f.tokensOnP2sh32),
    ("spent outputs that come from a coinbase", count f.fromCoinbases),
    ("longest script field stored raw in the undo files", count f.longestRaw),
    ("spent amounts of 0 and of 1 satoshi", pair f.tinyAmounts),
    ("outputs with tokens, of the main chain", count f.tokenOutputs),
    ("unspent outputs with tokens, of the main chain", count f.unspentTokenOutputs),
    ("outputs whose script field starts with 0xef and holds no tokens", count f.badPrefixes),
    ("outputs of the main chain that it never spends, by the node's name for the script", tally f.unspentByKind)
  ]
  where
    count = T.pack . show
    pair (a, b) = "[" <> count a <> ", " <> count b <> "]"
    tally m = "{" <> T.intercalate ", " ["'" <> k <> "': " <> count v | (k, v) <- Map.toAscList m] <> "}"

-- | What the test data holds, with a check that each case it is made for
-- is there.
coverage :: [Block] -> [Block] -> Layout -> [SpentCoin] -> Either String Facts
coverage main stale layout spent = do
  f <- measure main stale layout spent
  require (f.outOfOrder >= 3) "blocks in order"
  require (Map.keys f.byForm == ["0", "1", "2", "3", "4", "5", "raw"]) "a form of the undo data is missing"
  require (all (`Map.member` f.tokensByKind) ["pubkeyhash", "scripthash", "script"]) "a kind of token output is never spent"
  require (f.tokensOnP2sh32 > 0) "no token output on p2sh32 is spent"
  require (fst f.inside > 0 && snd f.inside > 0) "spends inside a block"
  require (f.badPrefixes >= 2) "no bad token prefix"
  require (f.unspentTokenOutputs >= 5) "too few unspent token outputs"
  require (fst f.tinyAmounts > 0 && snd f.tinyAmounts > 0) "no spent amount of 0 or of 1 satoshi"
  require (0 < f.staleNeverConnected && f.staleNeverConnected < f.staleBlocks) "stale blocks of both sorts needed"
  require (f.mostTxs > 252) "no block with more than 252 transactions"
  require (f.mostInputs > 252) "no transaction with more than 252 inputs"
  require (f.mostOutputs > 252) "no transaction with more than 252 outputs"
  pure f

-- | What the test data holds.
measure :: [Block] -> [Block] -> Layout -> [SpentCoin] -> Either String Facts
measure main stale layout spent = do
  coins <- forM spent $ \c -> do
    let field = fieldAsTold c.field
    kind <- needed ("a spent script that no output has: " <> T.unpack field.script) (Map.lookup field.script kindOf)
    pure (c, field, kind)
  let withTokens = [(field, kind) | (_, field, kind) <- coins, isJust field.token]
  let most xs = needed "an empty chain" (if null xs then Nothing else Just (maximum xs))
  longestRaw <- most [T.length field.script `div` 2 + maybe 0 T.length field.prefix `div` 2 | (c, field, _) <- coins, c.form == Raw]
  mostTxs <- most (map (.txCount) main)
  mostInputs <- most (map (length . (.inputs)) txs)
  mostOutputs <- most (map (length . (.outputs)) txs)
  pure
    Facts
      { mainBlocks = length main,
        staleBlocks = length stale,
        staleNeverConnected = length [() | b <- stale, b.connected == Just False],
        blockFileCount = length layout.blockFiles,
        undoFileCount = length layout.undoFiles,
        undoRecords = sum [length e.records | e <- layout.undoFiles],
        outOfOrder,
        mainTxs = length txs,
        coinbaseOnly = length [() | b <- main, b.txCount == 1],
        mostTxs,
        mostInputs,
        mostOutputs,
        inside,
        byForm = tallyOf [formName c.form | (c, _, _) <- coins],
        byKind = tallyOf [kind | (_, _, kind) <- coins],
        tokensByKind = tallyOf (map snd withTokens),
        tokensOnP2sh32 = length [() | (field, _) <- withTokens, "aa20" `T.isPrefixOf` field.script],
        fromCoinbases = length [() | c <- spent, c.fromCoinbase],
        longestRaw,
        tinyAmounts = (length [() | c <- spent, c.amount == 0], length [() | c <- spent, c.amount == 1]),
        tokenOutputs = length [() | o <- outputs, isJust o.field.token],
        unspentTokenOutputs = length [() | o <- unspent, isJust o.field.token],
        badPrefixes = length [() | o <- outputs, isNothing o.field.token, "ef" `T.isPrefixOf` o.field.script],
        unspentByKind = tallyOf (map (.kind) unspent)
      }
  where
    heightOf = Map.fromList [(b.hash, b.height) | b <- main]
    outOfOrder = sum [length [() | (a, b) <- zip hs (drop 1 hs), a > b] | e <- layout.blockFiles, let hs = mapMaybe (\r -> Map.lookup r.hash heightOf) e.records]
    txs = concatMap (.transactions) main
    outputs = concatMap (.outputs) txs
    kindOf = Map.fromList [(o.field.script, o.kind) | b <- main <> stale, tx <- b.transactions, o <- tx.outputs]
    spentOnMain = Set.fromList [(txid, vout) | tx <- txs, Spends Spend {txid, vout} <- tx.inputs]
    unspent = [o | tx <- txs, (vout, o) <- zip [0 ..] tx.outputs, Set.notMember (tx.txid, vout) spentOnMain]
    inside = let earlier = concatMap insideOf main in (length (filter not earlier), length (filter id earlier))
    -- for each spend of a transaction of the same block: whether it comes earlier
    insideOf b =
      let place = Map.fromList (zip (map (.txid) b.transactions) [0 :: Int ..])
       in [p < n | (n, tx) <- zip [0 ..] b.transactions, Spends Spend {txid} <- tx.inputs, Just p <- [Map.lookup txid place]]
    tallyOf = Map.fromListWith (+) . map (,1)

