{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedRecordDot #-}

-- | The pass of a block of the tip layer of wallet mode with the match
-- kernel in front of it: the kernel says no match only for a block where
-- the exact pass finds nothing, and the pass gives what the exact pass
-- gives, on the blocks of the regtest fixtures and on made blocks.
module Haskoin.Indexer.Wallet.TipSpec (spec) where

import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.IntMap.Strict qualified as IntMap
import Data.List (intercalate)
import Data.Map.Strict qualified as Map
import Data.Serialize (encode)
import Data.Vector.Storable qualified as VS
import Data.Word (Word32)
import Haskoin.Indexer.Kernel.ScanRecords (AddressKinds, addressKinds)
import Haskoin.Indexer.RegtestData (Fixture, bitcoinRegtest, cashRegtest)
import Haskoin.Indexer.RestNode (RestChain (..), loadRestChain)
import Haskoin.Indexer.Scan.AddressKey (AddressKey (..))
import Haskoin.Indexer.Wallet.Followed (checkedOf)
import Haskoin.Indexer.Wallet.KeyTable (KeyTable, bytesWords, emptyTable, insertKeys, keyWords)
import Haskoin.Indexer.Wallet.MadeChain
import Haskoin.Indexer.Wallet.Record (RecordKind (..))
import Haskoin.Indexer.Wallet.Rest.Block (BlockInput (..), BlockOutput (..), CheckedBlock (..), outputScript, spentScript, txCount)
import Haskoin.Indexer.Wallet.Tip (Kinds, exactPass, passBlock)
import Haskoin.Indexer.Wallet.Tip.Match (Match (..), blockMatch)
import Haskoin.Indexer.Wallet.WalletRun (watching)
import Haskoin.Indexer.Wallet.Window (Window, windowTable)
import Haskoin.Network.Constants (btcRegTest)
import Haskoin.Script.CashToken (splitTokenData)
import Haskoin.Transaction.Common (OutPoint (..), txHash)
import Test.Hspec
import Test.Hspec.QuickCheck (modifyMaxSuccess)
import Test.QuickCheck (Gen, Property, arbitrary, checkCoverage, chooseInt, cover, forAll, frequency, sublistOf, vectorOf, (===))

spec :: Spec
spec = do
  describe "blockMatch" $ do
    -- Block 1 of the cases worked by hand: its coinbase pays w0, and its
    -- transaction 1 spends the coinbase of block 0, which paid x0, and
    -- pays w0 and w1
    it "says that a block that pays a watched key may match: block 1 pays w1" $
      blockMatch (tableOfNames ["w1"]) [] paysW0Twice `shouldBe` MayMatch
    it "says that a block that spends an output of a watched key may match: block 1 spends the coinbase of block 0, which paid x0" $
      blockMatch (tableOfNames ["x0"]) [] paysW0Twice `shouldBe` MayMatch
    it "says that a block whose input spends a wallet transaction may match: the first 12 bytes of the id of the coinbase of block 0 in the first or the second table of ids" $
      (blockMatch (tableOfNames []) [firstCoinbaseIds, emptyTable] paysW0Twice, blockMatch (tableOfNames []) [emptyTable, firstCoinbaseIds] paysW0Twice)
        `shouldBe` (MayMatch, MayMatch)
    it "says that a block that pays a key added to the window after its first keys may match: w1 after n0 to n9" $
      blockMatch (insertKeys (tableOfNames ["n" <> show i | i <- [0 .. 9 :: Int]]) [keyWords (keyOfName kinds "w1")]) [] paysW0Twice `shouldBe` MayMatch
    it "says that a block that pays a watched key after 40 outputs that pay none may match: w1 after n0 to n39" $
      blockMatch (tableOfNames ["w1"]) [] paysW1Last `shouldBe` MayMatch
    it "says that a block that pays and spends no watched key, and spends from no wallet transaction, is no match: block 1 against n0 to n9" $
      blockMatch (tableOfNames ["n" <> show i | i <- [0 .. 9 :: Int]]) [emptyTable] paysW0Twice `shouldBe` NoMatch
    it "says that a key that shares only its bits of filter with a watched key is no match: the key of w1 with its byte 3 changed" $
      -- The word of a key in the filter comes from its bytes 4 to 11, and
      -- its 3 bits from the low 18 bits of bytes 0 to 3, the least
      -- significant first: byte 3 changes neither
      blockMatch (windowTable nearW1) [] paysW0Twice `shouldBe` NoMatch
    it "says that an output with no address is no match, whatever the 12 bytes at the place of a key: zeros for the output of OP_RETURN of block 1" $
      blockMatch (windowTable (watching [(AddressKey (SBS.pack (replicate 12 0)), BS.pack [0x6a])])) [] paysNoAddress `shouldBe` NoMatch

  describe "passBlock" $ do
    it "gives the kinds of the exact pass for a key that shares only its bits of filter with a watched key: none" $
      (passBlock nearW1 [] paysW0Twice IntMap.empty, exactPass nearW1 [] paysW0Twice IntMap.empty)
        `shouldBe` (IntMap.empty, IntMap.empty)
    it "gives the spender of a wallet transaction of the kinds before, which no table holds: transaction 1 a wallet transaction, transaction 2 a spender record" $
      passBlock (watching []) [] spendsOwn (IntMap.singleton 1 WalletTx)
        `shouldBe` IntMap.fromList [(1, WalletTx), (2, SpenderRecord)]
    -- Each of these gives the window and the tables of ids none, some or
    -- all of the keys and ids of the block, and kinds before
    beforeAll (blocksOf bitcoinRegtest) . modifyMaxSuccess (const 400) $
      it "gives at each pass the kinds of the exact pass on the blocks of Bitcoin Core's fixture" $ \blocks ->
        asExact (askedOf "Bitcoin Core" blocks)
    beforeAll (blocksOf cashRegtest) . modifyMaxSuccess (const 400) $
      it "gives at each pass the kinds of the exact pass on the blocks of Bitcoin Cash Node's fixture" $ \blocks ->
        asExact (askedOf "Bitcoin Cash Node" blocks)
    modifyMaxSuccess (const 400) $ do
      it "gives at each pass the kinds of the exact pass on made blocks that pay and spend named addresses" $
        asExact (madeBlocks False >>= askedOf "made")
      it "gives at each pass the kinds of the exact pass on made blocks whose children come before their parents, as on Bitcoin Cash" $
        asExact (madeBlocks True >>= askedOf "made, children first")

-- | 'passBlock' gives at each pass the kinds of 'exactPass', from the kinds
-- before until a pass changes nothing, as the tip layer passes a block of
-- Bitcoin Cash. At least 1 case in 10 has no key of the block in a table
-- and no wallet transaction before, 1 in 10 has one or the other, and 1
-- in 10 has a pass that finds more: each property tries both answers of
-- the kernel, and blocks that pay the wallet.
asExact :: Gen Asked -> Property
asExact cases = checkCoverage . forAll cases $ \asked ->
  let passes pass = passesOf (pass asked.window asked.tables asked.block) asked.before
      untouched = blockMatch (windowTable asked.window) asked.tables asked.block == NoMatch && WalletTx `notElem` asked.before
      exact = passes exactPass
   in cover 10 untouched "no key of the block in a table, no wallet transaction before" $
        cover 10 (not untouched) "a key of the block in a table, or a wallet transaction before" $
          cover 10 (length exact > 1) "a pass that finds more" $
            passes passBlock === exact

-- | A block and what a pass of it is given: a window, tables of ids and
-- the kinds of the passes before. Shown by what it holds of the block.
data Asked = Asked
  { label :: String,
    block :: CheckedBlock,
    window :: Window,
    tables :: [KeyTable],
    before :: Kinds
  }

instance Show Asked where
  show asked = asked.label

-- | How much of the keys or of the ids of a block a window or a table
-- holds.
data Share = NoneOf | SomeOf | AllOf
  deriving (Eq, Show)

-- | A block of a list, with a window that holds none, some or all of the
-- keys of its outputs, and apart none, some or all of those of the
-- outputs that it spends, each with its script; keys that only share
-- their bits of filter with a key of the block, and random keys, with an
-- empty script; two tables of ids that hold none, some or all of the first 12
-- bytes of the ids that its inputs spend from, and random ones; and kinds
-- before, more often spender records than wallet transactions. Each
-- share is none half of the time, so that a block of no match comes
-- often.
askedOf :: String -> [CheckedBlock] -> Gen Asked
askedOf name blocks = do
  at <- chooseInt (0, length blocks - 1)
  let block = blocks !! at
  (outputShare, outputs) <- sharedOf (outputKeys block)
  (spentShare, spent) <- sharedOf (spentKeys block)
  (idShare, ids) <- sharedOf (spentIds block)
  near <- sublistOf [(nearKey key, BS.empty) | (key, _) <- outputKeys block <> spentKeys block]
  strangers <- chooseInt (0, 20) >>= \count -> vectorOf count ((\bytes -> (AddressKey (SBS.pack bytes), BS.empty)) <$> vectorOf 12 arbitrary)
  randomIds <- chooseInt (0, 20) >>= \count -> vectorOf count ((\bytes -> bytesWords (BS.pack bytes) 0) <$> vectorOf 12 arbitrary)
  (storeIds, tipIds) <- (`splitAt` ids) <$> chooseInt (0, length ids)
  kindsBefore <- sublistOf [0 .. txCount block - 1] >>= mapM (\tx -> (tx,) <$> frequency [(3, pure SpenderRecord), (1, pure WalletTx)])
  pure
    Asked
      { label = intercalate ", " [name <> " block " <> show at, "outputs " <> show outputShare, "spent " <> show spentShare, "ids " <> show idShare, "before " <> show kindsBefore],
        block,
        window = watching (outputs <> spent <> near <> strangers),
        tables = [insertKeys emptyTable (storeIds <> randomIds), insertKeys emptyTable tipIds],
        before = IntMap.fromList kindsBefore
      }
  where
    sharedOf xs = do
      share <- frequency [(2, pure NoneOf), (1, pure SomeOf), (1, pure AllOf)]
      (share,) <$> case share of
        NoneOf -> pure []
        SomeOf -> sublistOf xs
        AllOf -> pure xs

-- | The keys of the outputs of a block that have one, with their
-- scripts, the token prefix off.
outputKeys :: CheckedBlock -> [(AddressKey, ByteString)]
outputKeys block = [(key, plain output (outputScript block output)) | output <- VS.toList block.outputs, Just key <- [output.key]]

-- | The keys of the outputs that a block spends, with their scripts.
spentKeys :: CheckedBlock -> [(AddressKey, ByteString)]
spentKeys block = [(key, plain input.spent (spentScript block input)) | input <- VS.toList block.inputs, Just key <- [input.spent.key]]

-- | The script of a script field, after its token prefix when it has one.
plain :: BlockOutput -> ByteString -> ByteString
plain output field
  | output.tokens = either (const field) snd (splitTokenData field)
  | otherwise = field

-- | The first 12 bytes of the id of the transaction that each input of a
-- block spends from, as words.
spentIds :: CheckedBlock -> [(Word32, Word32, Word32)]
spentIds block = [bytesWords block.bytes input.outpointAt | input <- VS.toList block.inputs]

-- | A key with its byte 3 changed: the same word and bits of filter.
nearKey :: AddressKey -> AddressKey
nearKey (AddressKey key) = AddressKey (SBS.pack [if i == 3 then byte + 1 else byte | (i, byte) <- zip [0 :: Int ..] (SBS.unpack key)])

-- | The table of a window that watches names, each with its script.
tableOfNames :: [String] -> KeyTable
tableOfNames names = windowTable (watching [(keyOfName kinds name, scriptOf name) | name <- names])

-- | The kinds of each pass, from the kinds before, until a pass changes
-- nothing. A pass only raises kinds, so the passes end.
passesOf :: (Kinds -> Kinds) -> Kinds -> [Kinds]
passesOf pass from = let next = pass from in if next == from then [from] else from : passesOf pass next

-- | The blocks of the main chain and of the branches of a fixture, as
-- the node's REST interface gives them, checked.
blocksOf :: Fixture -> IO [CheckedBlock]
blocksOf fixture = do
  rest <- loadRestChain fixture
  pure [checkedOf rest hash | hash <- Map.keys rest.spent]

-- | Four made blocks that pay six names and spend what the blocks before
-- and the transaction before paid ('paymentBlocks'); with the
-- transactions after the coinbase in reverse order, so that a child
-- comes before its parent, as Bitcoin Cash allows.
madeBlocks :: Bool -> Gen [CheckedBlock]
madeBlocks childrenFirst = do
  (blocks, _) <- paymentBlocks ["n" <> show i | i <- [0 .. 5 :: Int]] 0 0 [] 4
  let ordered = if childrenFirst then [coinbase : reverse rest | coinbase : rest <- blocks] else blocks
  pure [made.checked | made <- madeChain kinds Map.empty genesisPrev 0 0 ordered]

-- | The kinds of address of the made blocks.
kinds :: AddressKinds
kinds = addressKinds btcRegTest

-- | Block 1 of the cases worked by hand, whose transaction 1 spends the
-- coinbase of block 0 and pays x1, and whose transaction 2 spends that
-- output of transaction 1.
spendsOwn :: CheckedBlock
spendsOwn = secondBlock [parent, spending [OutPoint (txHash parent) 0] [("x2", 4999980000)]]
  where
    parent = spending [OutPoint (txHash firstCoinbase) 0] [("x1", 4999990000)]

-- | Block 1 of the cases worked by hand, whose transaction 1 spends the
-- coinbase of block 0 and pays n0 to n39, then w1.
paysW1Last :: CheckedBlock
paysW1Last = secondBlock [spending [OutPoint (txHash firstCoinbase) 0] ([("n" <> show i, 100000000) | i <- [0 .. 39 :: Int]] <> [("w1", 100000000)])]

-- | A table of ids that holds the first 12 bytes of the id of the
-- coinbase of block 0.
firstCoinbaseIds :: KeyTable
firstCoinbaseIds = insertKeys emptyTable [bytesWords (encode (txHash firstCoinbase)) 0]

-- | A window that watches the key of w1 with its byte 3 changed, with
-- the script of w1.
nearW1 :: Window
nearW1 = watching [(nearKey (keyOfName kinds "w1"), scriptOf "w1")]
