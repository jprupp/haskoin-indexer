{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoFieldSelectors #-}

-- | The bytes of the files of a Bitcoin Cash Node, read by the check of the
-- test data of Bitcoin Cash ("Trial.Cash.TestData.Check"): blocks,
-- transactions, token prefixes and undo records.
--
-- The check proves the data that the specs of the indexer's own readers
-- ("Haskoin.Indexer.Node") trust, so it reads the bytes with nothing of
-- theirs: this module is a reader of its own, written from the node's
-- sources (@serialize.h@, @compressor.cpp@, @primitives\/token.h@), and as
-- strict as the node. A compact size that is not in its shortest form, a
-- transaction with no input, or bytes left after a value are refused.
module Trial.Cash.TestData.Bytes
  ( -- * Hashes
    sha256d,
    hashHex,
    unHashHex,
    hexOf,

    -- * Blocks and transactions
    RawBlock (..),
    RawTx (..),
    readBlock,
    merkleRoot,

    -- * Tokens
    Token (..),
    Nft (..),
    splitTokenPrefix,
    tokenPrefix,

    -- * Undo records
    SpentCoin (..),
    Form (..),
    formName,
    readBlockUndo,
  )
where

import Control.Monad (replicateM, unless, when)
import Data.Bits (shiftL, testBit, (.&.), (.|.))
import Data.ByteString (ByteString)
import Data.ByteString qualified as B
import Data.Persist (Get, encode, getBytes, getLE, remaining, runGet)
import Data.Persist qualified as Persist
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Read qualified as T
import Data.Word (Word32, Word64, Word8)
import Haskoin.Crypto.Hash (doubleSHA256)
import Haskoin.Util (decodeHex, encodeHex)

-- | The double SHA-256 of bytes, as bytes.
sha256d :: ByteString -> ByteString
sha256d = encode . doubleSHA256

-- | A hash as the node prints it: its bytes in reverse order, in hex.
hashHex :: ByteString -> Text
hashHex = encodeHex . B.reverse

-- | The bytes of a hash that the node printed, or 'Nothing' when the text
-- is not one.
unHashHex :: Text -> Maybe ByteString
unHashHex t = B.reverse <$> (decodeHex t >>= \b -> if B.length b == 32 then Just b else Nothing)

-- | Bytes in hex, in their order.
hexOf :: ByteString -> Text
hexOf = encodeHex

-- | A block as its bytes give it.
data RawBlock = RawBlock
  { header :: !ByteString,
    txs :: ![RawTx]
  }

-- | A transaction as its bytes give it: the fields that the check compares.
data RawTx = RawTx
  { -- | its bytes, whose double hash is its id
    bytes :: !ByteString,
    -- | the outpoint of each input: an id as the node prints it, an index
    inputs :: ![(Text, Integer)],
    -- | each output: its amount, its script field
    outputs :: ![(Integer, ByteString)]
  }

-- | The bytes of a block, with none left after it.
readBlock :: ByteString -> Either String RawBlock
readBlock raw = decoded (whole block) raw
  where
    block = do
      header <- getBytes 80
      count <- compactSize
      RawBlock header <$> replicateM (fromInteger count) placedTx
    -- a transaction with its bytes, cut from the block where it lies
    placedTx = do
      start <- offset
      (inputs, outputs) <- txFields
      end <- offset
      pure RawTx {bytes = B.take (end - start) (B.drop start raw), inputs, outputs}
    -- the bytes read so far: persist counts those left
    offset = (B.length raw -) <$> remaining

-- | The inputs and outputs of a transaction; Bitcoin Cash has no witness.
txFields :: Get ([(Text, Integer)], [(Integer, ByteString)])
txFields = do
  _version <- getLE @Word32
  count <- compactSize
  when (count == 0) $ fail "a transaction with no input (or the marker of a witness)"
  inputs <- replicateM (fromInteger count) input
  outputs <- compactSize >>= \n -> replicateM (fromInteger n) output
  _locktime <- getLE @Word32
  pure (inputs, outputs)
  where
    input = do
      txid <- hashHex <$> getBytes 32
      vout <- toInteger <$> getLE @Word32
      _script <- sized
      _sequence <- getLE @Word32
      pure (txid, vout)
    output = (,) . toInteger <$> getLE @Word64 <*> sized

-- | A value of bytes, or why it is not one, in one line: persist names the
-- kind of the failure, its offset in the bytes and its message.
decoded :: Get a -> ByteString -> Either String a
decoded get = either (Left . takeWhile (/= '\n')) Right . runGet get

-- | A value with no bytes left after it.
whole :: Get a -> Get a
whole get = do
  value <- get
  left <- remaining
  unless (left == 0) $ fail "bytes left after the value"
  pure value

-- | A compact size, which the node refuses in any but its shortest form.
compactSize :: Get Integer
compactSize =
  word8 >>= \case
    0xfd -> wide 2 0xfd
    0xfe -> wide 4 0x10000
    0xff -> wide 8 0x100000000
    small -> pure (toInteger small)
  where
    wide width least = do
      n <- littleEndian <$> getBytes width
      when (n < least) $ fail "a compact size that is not in its shortest form"
      pure n

-- | One byte.
word8 :: Get Word8
word8 = Persist.get

-- | Bytes that a compact size counts.
sized :: Get ByteString
sized = compactSize >>= getBytes . fromInteger

-- | An unsigned number of bytes in little-endian order.
littleEndian :: ByteString -> Integer
littleEndian = B.foldr (\byte n -> n `shiftL` 8 .|. toInteger byte) 0

-- | The VARINT of the node's @serialize.h@, which the undo data uses.
coreVarint :: Get Integer
coreVarint = go 0
  where
    go n = do
      b <- word8
      let n' = n `shiftL` 7 .|. toInteger (b .&. 0x7f)
      if testBit b 7 then go (n' + 1) else pure n'

-- | The merkle root of the ids of transactions, as bytes.
merkleRoot :: [ByteString] -> ByteString
merkleRoot = \case
  [] -> error "a merkle root of no transaction"
  [root] -> root
  row -> merkleRoot (pairs (if odd (length row) then row <> [last row] else row))
  where
    pairs = \case
      a : b : rest -> sha256d (a <> b) : pairs rest
      _ -> []

-- | The tokens of an output, as the node describes them: the numbers as
-- the texts it gives.
data Token = Token
  { -- | an id, as the node prints it
    category :: !Text,
    -- | the fungible tokens, in decimal; @"0"@ when there are none
    amount :: !Text,
    nft :: !(Maybe Nft)
  }
  deriving (Eq, Show)

-- | The non-fungible token of an output.
data Nft = Nft
  { -- | @none@, @mutable@ or @minting@
    capability :: !Text,
    -- | in hex; empty when there is none
    commitment :: !Text
  }
  deriving (Eq, Show)

-- | The names of the capabilities, in the order of their numbers.
capabilities :: [Text]
capabilities = ["none", "mutable", "minting"]

-- | The byte that starts a token prefix.
prefixByte :: Word8
prefixByte = 0xef

-- | The most fungible tokens of a category.
maxTokenAmount :: Integer
maxTokenAmount = 2 ^ (63 :: Int) - 1

-- | The tokens, the prefix and the locking script of a script field.
--
-- The rules are those of the node (@primitives\/token.h@). A field whose
-- first byte is 0xef but that breaks a rule holds no tokens: the node then
-- takes the whole field as the locking script, and so does this.
splitTokenPrefix :: ByteString -> (Maybe Token, ByteString, ByteString)
splitTokenPrefix field = case B.uncons field of
  Just (first, rest) | first == prefixByte, Right (token, used) <- runGet (prefixed (B.length rest)) rest -> (Just token, B.take (used + 1) field, B.drop (used + 1) field)
  _ -> (Nothing, "", field)
  where
    prefixed total = do
      category <- hashHex <$> getBytes 32
      bits <- word8
      let hasNft = testBit bits 5
          hasAmount = testBit bits 4
          hasCommitment = testBit bits 6
          capability = fromIntegral (bits .&. 0x0f) :: Int
          structure = bits .&. 0xf0
      when (testBit structure 7 || structure == 0 || capability > 2 || not (hasNft || hasAmount)) $ fail "bit field"
      when (not hasNft && (capability /= 0 || hasCommitment)) $ fail "bit field"
      commitment <- if hasCommitment then sized else pure ""
      when (hasCommitment && B.null commitment) $ fail "empty commitment"
      amount <- if hasAmount then compactSize else pure 0
      when (hasAmount && not (0 < amount && amount <= maxTokenAmount)) $ fail "amount"
      left <- remaining
      let nft = if hasNft then Just Nft {capability = capabilities !! capability, commitment = hexOf commitment} else Nothing
      pure (Token {category, amount = T.pack (show amount), nft}, total - left)

-- | The bytes that come before the locking script in the script field of
-- an output with these tokens, or why the tokens are not of a form that
-- the node gives.
tokenPrefix :: Token -> Either String ByteString
tokenPrefix token = do
  category <- maybe (Left "a category that is not an id") Right (unHashHex token.category)
  amount <- case T.decimal token.amount of
    Right (n, "") -> Right n
    _ -> Left ("an amount that is not a number: " <> T.unpack token.amount)
  (nftBits, commitment) <- case token.nft of
    Nothing -> Right (0, "")
    Just nft -> do
      capability <- maybe (Left ("a capability of no name: " <> T.unpack nft.capability)) Right (lookup nft.capability (zip capabilities [0 ..]))
      bytes <- maybe (Left "a commitment that is not hex") Right (decodeHex nft.commitment)
      Right (0x20 .|. capability, bytes)
  let bits = (if B.null commitment then 0 else 0x40) .|. (if amount /= 0 then 0x10 else 0) .|. nftBits
  pure $
    B.singleton prefixByte
      <> category
      <> B.singleton bits
      <> (if B.null commitment then "" else compactBytes (toInteger (B.length commitment)) <> commitment)
      <> (if amount /= 0 then compactBytes amount else "")

-- | A number as a compact size, in its shortest form.
compactBytes :: Integer -> ByteString
compactBytes n
  | n < 0xfd = B.singleton (fromInteger n)
  | n <= 0xffff = B.cons 0xfd (littleBytes 2 n)
  | n <= 0xffffffff = B.cons 0xfe (littleBytes 4 n)
  | otherwise = B.cons 0xff (littleBytes 8 n)
  where
    littleBytes width m = B.pack [fromInteger (m `div` 256 ^ i `mod` 256) | i <- [0 .. width - 1 :: Int]]

-- | An output that a block spent, as its undo record stores it.
data SpentCoin = SpentCoin
  { height :: !Integer,
    fromCoinbase :: !Bool,
    amount :: !Integer,
    -- | the script field: the token prefix, if any, then the locking script
    field :: !ByteString,
    form :: !Form
  }

-- | How the undo data stores a script field: one of the special forms 0
-- to 5 of the node's @compressor.cpp@, or raw.
data Form = Special !Integer | Raw
  deriving (Eq, Ord)

-- | The name of a form in the report of the check: its number, or @raw@.
formName :: Form -> Text
formName = \case
  Special n -> T.pack (show n)
  Raw -> "raw"

-- | The spent outputs of an undo record: one list for each transaction of
-- the block but the coinbase.
readBlockUndo :: ByteString -> Either String [[SpentCoin]]
readBlockUndo = decoded (whole (counted (counted spentCoin)))
  where
    counted get = compactSize >>= \n -> replicateM (fromInteger n) get

-- | One spent output of the undo data.
spentCoin :: Get SpentCoin
spentCoin = do
  code <- coreVarint
  let height = code `div` 2
  -- a version field that old nodes wrote
  when (height > 0) $ coreVarint >>= \v -> unless (v == 0) (fail "the undo data has a version that is not 0")
  amount <- decompressAmount <$> coreVarint
  (form, field) <- compressedScript
  pure SpentCoin {height, fromCoinbase = odd code, amount, field, form}

-- | The inverse of @CompressAmount@, of the node's @compressor.cpp@.
decompressAmount :: Integer -> Integer
decompressAmount 0 = 0
decompressAmount code = significant * 10 ^ power
  where
    (rest, power) = (code - 1) `divMod` 10
    significant
      | power < 9 = let (high, digit) = rest `divMod` 9 in high * 10 + digit + 1
      | otherwise = rest + 1

-- | A script field of the undo data: the form it is stored in, the field.
compressedScript :: Get (Form, ByteString)
compressedScript =
  coreVarint >>= \case
    0 -> (Special 0,) . (\h -> "\x76\xa9\x14" <> h <> "\x88\xac") <$> getBytes 20
    1 -> (Special 1,) . (\h -> "\xa9\x14" <> h <> "\x87") <$> getBytes 20
    form | form == 2 || form == 3 -> (Special form,) . (\x -> pushed (B.cons (fromInteger form) x)) <$> getBytes 32
    form | form == 4 || form == 5 -> (Special form,) . pushed . uncompressed form <$> getBytes 32
    -- forms 0 to 5 are taken, so the length is stored plus 6
    form -> (Raw,) <$> getBytes (fromInteger (form - 6))
  where
    -- a push of a public key of fewer than 76 bytes, then OP_CHECKSIG
    pushed key = B.cons (fromIntegral (B.length key)) key <> "\xac"

-- | The uncompressed public key of an x and the parity of its y (form 4:
-- even, 5: odd), on secp256k1, whose prime is 3 modulo 4.
uncompressed :: Integer -> ByteString -> ByteString
uncompressed form x = "\x04" <> x <> bigEndian (if even y == even form then y else p - y)
  where
    p = 2 ^ (256 :: Int) - 2 ^ (32 :: Int) - 977
    xn = B.foldl' (\n byte -> n * 256 + toInteger byte) 0 x
    y = powMod ((xn ^ (3 :: Int) + 7) `mod` p) ((p + 1) `div` 4)
    powMod base e
      | e == 0 = 1
      | even e = let half = powMod base (e `div` 2) in half * half `mod` p
      | otherwise = base * powMod base (e - 1) `mod` p
    bigEndian n = B.pack [fromInteger (n `div` 256 ^ i `mod` 256) | i <- [31, 30 .. 0 :: Int]]
