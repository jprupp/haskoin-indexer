{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE NoFieldSelectors #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE OverloadedStrings #-}

-- | The JSON files of the test data of Bitcoin Cash, as values: the
-- blocks as the recorder described them (@chain.json@, @stale.json@), and
-- where each block and undo record is in the files (@files.json@).
--
-- Each value is written as the files have it, its keys in their order
-- ('blockJson', 'layoutJson'), with "Trial.Json", which writes the text of
-- Python's @json.dumps@: the generator in Python made the files, and a new
-- run must give the same bytes. Each is read back from the files
-- ('readBlockJson', 'readLayoutJson') for the check, which refuses an
-- object whose keys are not those it expects: a file of another form is a
-- failure, not a value with a part left out.
module Trial.Cash.TestData.Described
  ( -- * The blocks
    Block (..),
    Tx (..),
    Input (..),
    Spend (..),
    Output (..),
    Spent (..),
    Field (..),
    blockJson,
    readBlockJson,

    -- * The places in the files
    Layout (..),
    FileEntry (..),
    BlockPlace (..),
    UndoPlace (..),
    layoutJson,
    readLayoutJson,

    -- * Lists
    listJson,
    readList,
  )
where

import Data.List (sort)
import Data.Text (Text)
import Trial.Cash.TestData.Bytes (Nft (..), Token (..))
import Trial.Json (Json (..))
import Prelude hiding (readList)

-- | A block as the recorder described it.
data Block = Block
  { -- | of a stale block only: whether the recorder connected it once
    connected :: !(Maybe Bool),
    height :: !Int,
    hash :: !Text,
    -- | 'Nothing' for the first block of the chain
    previous :: !(Maybe Text),
    -- | the 80 bytes of the header, in hex
    header :: !Text,
    txCount :: !Int,
    size :: !Int,
    transactions :: ![Tx]
  }

-- | A transaction of a block.
data Tx = Tx
  { txid :: !Text,
    size :: !Int,
    -- | 'Nothing' for a coinbase, and when the node has no undo data
    fee :: !(Maybe Integer),
    inputs :: ![Input],
    outputs :: ![Output]
  }

-- | An input: the coinbase's, or a spend of an outpoint.
data Input = CoinbaseInput | Spends !Spend

-- | The input of a transaction that is not a coinbase.
data Spend = Spend
  { txid :: !Text,
    vout :: !Integer,
    -- | 'Nothing' when the node has no undo data for the block
    prevout :: !(Maybe Spent)
  }

-- | An output of a transaction.
data Output = Output
  { amount :: !Integer,
    field :: !Field,
    -- | the node's name for the kind of the locking script
    kind :: !Text,
    addresses :: ![Text]
  }

-- | The output that an input spends.
data Spent = Spent
  { height :: !Integer,
    fromCoinbase :: !Bool,
    amount :: !Integer,
    field :: !Field
  }
  deriving (Eq)

-- | A script field, as the node describes it: the locking script, the
-- tokens, and the prefix that stands for them.
data Field = Field
  { -- | the locking script, without the token prefix, in hex
    script :: !Text,
    token :: !(Maybe Token),
    -- | the bytes before the locking script, in hex
    prefix :: !(Maybe Text)
  }
  deriving (Eq, Show)

-- | Where the blocks and the undo records are in the files.
data Layout = Layout
  { blockFiles :: ![FileEntry BlockPlace],
    undoFiles :: ![FileEntry UndoPlace]
  }
  deriving (Eq)

-- | A file of the blocks folder, and its records.
data FileEntry r = FileEntry
  { file :: !Text,
    fileSize :: !Int,
    recordsEnd :: !Int,
    -- | the zero bytes cut from the end of the node's file
    zerosCut :: !Int,
    records :: ![r]
  }
  deriving (Eq)

-- | Where a block is in its file.
data BlockPlace = BlockPlace
  { offset :: !Int,
    size :: !Int,
    hash :: !Text
  }
  deriving (Eq)

-- | Where an undo record is in its file, and the block that owns it.
data UndoPlace = UndoPlace
  { offset :: !Int,
    size :: !Int,
    -- | the 32 bytes after the record, in hex, in their order
    checksum :: !Text,
    block :: !Text
  }
  deriving (Eq)

-- | A list as JSON.
listJson :: (a -> Json) -> [a] -> Json
listJson f = JArray . map f

-- | A list of JSON.
readList :: (Json -> Either String a) -> Json -> Either String [a]
readList f = \case
  JArray items -> mapM f items
  other -> Left ("not a list: " <> take 200 (show other))

-- | A block, with the key @connected@ first for a stale block.
blockJson :: Block -> Json
blockJson b =
  JObject $
    [("connected", JBool c) | Just c <- [b.connected]]
      <> [ ("height", int b.height),
           ("hash", JString b.hash),
           ("previous", maybe JNull JString b.previous),
           ("header", JString b.header),
           ("tx_count", int b.txCount),
           ("size", int b.size),
           ("transactions", listJson txJson b.transactions)
         ]

-- | A transaction.
txJson :: Tx -> Json
txJson t =
  JObject
    [ ("txid", JString t.txid),
      ("size", int t.size),
      ("fee", maybe JNull JInt t.fee),
      ("inputs", listJson inputJson t.inputs),
      ("outputs", listJson outputJson t.outputs)
    ]

-- | An input.
inputJson :: Input -> Json
inputJson = \case
  CoinbaseInput -> JObject [("coinbase", JBool True)]
  Spends Spend {txid, vout, prevout} ->
    JObject [("coinbase", JBool False), ("txid", JString txid), ("vout", JInt vout), ("prevout", maybe JNull spentJson prevout)]

-- | An output.
outputJson :: Output -> Json
outputJson o =
  JObject ([("amount", JInt o.amount)] <> fieldPairs o.field <> [("type", JString o.kind), ("addresses", listJson JString o.addresses)])

-- | A spent output.
spentJson :: Spent -> Json
spentJson s = JObject ([("height", JInt s.height), ("from_coinbase", JBool s.fromCoinbase), ("amount", JInt s.amount)] <> fieldPairs s.field)

-- | The keys of a script field.
fieldPairs :: Field -> [(Text, Json)]
fieldPairs f = [("script", JString f.script), ("token", maybe JNull tokenJson f.token), ("token_prefix", maybe JNull JString f.prefix)]

-- | Tokens, in the node's own form.
tokenJson :: Token -> Json
tokenJson t =
  JObject $
    [("category", JString t.category), ("amount", JString t.amount)]
      <> [("nft", JObject [("capability", JString n.capability), ("commitment", JString n.commitment)]) | Just n <- [t.nft]]

-- | Where the blocks and the undo records are.
layoutJson :: Layout -> Json
layoutJson l = JObject [("block_files", listJson (entryJson "blocks" blockPlaceJson) l.blockFiles), ("undo_files", listJson (entryJson "records" undoPlaceJson) l.undoFiles)]

-- | A file, its records under a key.
entryJson :: Text -> (r -> Json) -> FileEntry r -> Json
entryJson key f e =
  JObject [("file", JString e.file), ("file_size", int e.fileSize), ("records_end", int e.recordsEnd), ("zeros_cut", int e.zerosCut), (key, listJson f e.records)]

-- | Where a block is.
blockPlaceJson :: BlockPlace -> Json
blockPlaceJson p = JObject [("offset", int p.offset), ("size", int p.size), ("hash", JString p.hash)]

-- | Where an undo record is.
undoPlaceJson :: UndoPlace -> Json
undoPlaceJson p = JObject [("offset", int p.offset), ("size", int p.size), ("checksum", JString p.checksum), ("block", JString p.block)]

-- | A whole number of the JSON.
int :: Int -> Json
int = JInt . toInteger

-- | The value of each key of an object that has exactly these keys.
type Keys = Text -> Json

-- | The keys of an object, which must be exactly these, in any order.
objectOf :: [Text] -> Json -> Either String Keys
objectOf expected = \case
  JObject pairs
    | sort (map fst pairs) == sort expected -> Right (\k -> maybe JNull id (lookup k pairs))
    | otherwise -> Left ("an object with the keys " <> show (map fst pairs) <> ", not " <> show expected)
  other -> Left ("not an object: " <> take 200 (show other))

-- | A text.
readText :: Json -> Either String Text
readText = \case
  JString t -> Right t
  other -> Left ("not a text: " <> take 200 (show other))

-- | A whole number.
readInteger :: Json -> Either String Integer
readInteger = \case
  JInt n -> Right n
  other -> Left ("not a whole number: " <> take 200 (show other))

-- | A whole number of the size of an 'Int'.
readInt :: Json -> Either String Int
readInt json = readInteger json >>= \n -> if abs n < 2 ^ (62 :: Int) then Right (fromInteger n) else Left ("too large: " <> show n)

-- | A truth value.
readBool :: Json -> Either String Bool
readBool = \case
  JBool b -> Right b
  other -> Left ("not true or false: " <> take 200 (show other))

-- | A value, or null.
readMaybe :: (Json -> Either String a) -> Json -> Either String (Maybe a)
readMaybe f = \case
  JNull -> Right Nothing
  json -> Just <$> f json

-- | The keys of a block, without @connected@.
blockKeys :: [Text]
blockKeys = ["height", "hash", "previous", "header", "tx_count", "size", "transactions"]

-- | A block of @chain.json@, which has no key @connected@ ('False'), or of
-- @stale.json@, which has it ('True').
readBlockJson :: Bool -> Json -> Either String Block
readBlockJson stale json = do
  k <- objectOf (["connected" | stale] <> blockKeys) json
  connected <- if stale then Just <$> readBool (k "connected") else Right Nothing
  Block connected
    <$> readInt (k "height")
    <*> readText (k "hash")
    <*> readMaybe readText (k "previous")
    <*> readText (k "header")
    <*> readInt (k "tx_count")
    <*> readInt (k "size")
    <*> readList readTx (k "transactions")

-- | A transaction.
readTx :: Json -> Either String Tx
readTx json = do
  k <- objectOf ["txid", "size", "fee", "inputs", "outputs"] json
  Tx <$> readText (k "txid") <*> readInt (k "size") <*> readMaybe readInteger (k "fee") <*> readList readInput (k "inputs") <*> readList readOutput (k "outputs")

-- | An input.
readInput :: Json -> Either String Input
readInput json = case objectOf ["coinbase"] json of
  Right k -> readBool (k "coinbase") >>= \b -> if b then Right CoinbaseInput else Left "an input that is not a coinbase's with no outpoint"
  Left _ -> do
    k <- objectOf ["coinbase", "txid", "vout", "prevout"] json
    coinbase <- readBool (k "coinbase")
    if coinbase then Left "a coinbase input with an outpoint" else fmap Spends (Spend <$> readText (k "txid") <*> readInteger (k "vout") <*> readMaybe readSpent (k "prevout"))

-- | An output.
readOutput :: Json -> Either String Output
readOutput json = do
  k <- objectOf ["amount", "script", "token", "token_prefix", "type", "addresses"] json
  Output <$> readInteger (k "amount") <*> readField k <*> readText (k "type") <*> readList readText (k "addresses")

-- | A spent output.
readSpent :: Json -> Either String Spent
readSpent json = do
  k <- objectOf ["height", "from_coinbase", "amount", "script", "token", "token_prefix"] json
  Spent <$> readInteger (k "height") <*> readBool (k "from_coinbase") <*> readInteger (k "amount") <*> readField k

-- | The script field of an object.
readField :: Keys -> Either String Field
readField k = Field <$> readText (k "script") <*> readMaybe readToken (k "token") <*> readMaybe readText (k "token_prefix")

-- | Tokens.
readToken :: Json -> Either String Token
readToken json = case objectOf ["category", "amount"] json of
  Right k -> Token <$> readText (k "category") <*> readText (k "amount") <*> pure Nothing
  Left _ -> do
    k <- objectOf ["category", "amount", "nft"] json
    n <- objectOf ["capability", "commitment"] (k "nft")
    nft <- Nft <$> readText (n "capability") <*> readText (n "commitment")
    Token <$> readText (k "category") <*> readText (k "amount") <*> pure (Just nft)

-- | @files.json@.
readLayoutJson :: Json -> Either String Layout
readLayoutJson json = do
  k <- objectOf ["block_files", "undo_files"] json
  Layout <$> readList (readEntry "blocks" readBlockPlace) (k "block_files") <*> readList (readEntry "records" readUndoPlace) (k "undo_files")

-- | A file, its records under a key.
readEntry :: Text -> (Json -> Either String r) -> Json -> Either String (FileEntry r)
readEntry key f json = do
  k <- objectOf ["file", "file_size", "records_end", "zeros_cut", key] json
  FileEntry <$> readText (k "file") <*> readInt (k "file_size") <*> readInt (k "records_end") <*> readInt (k "zeros_cut") <*> readList f (k key)

-- | Where a block is.
readBlockPlace :: Json -> Either String BlockPlace
readBlockPlace json = do
  k <- objectOf ["offset", "size", "hash"] json
  BlockPlace <$> readInt (k "offset") <*> readInt (k "size") <*> readText (k "hash")

-- | Where an undo record is.
readUndoPlace :: Json -> Either String UndoPlace
readUndoPlace json = do
  k <- objectOf ["offset", "size", "checksum", "block"] json
  UndoPlace <$> readInt (k "offset") <*> readInt (k "size") <*> readText (k "checksum") <*> readText (k "block")
