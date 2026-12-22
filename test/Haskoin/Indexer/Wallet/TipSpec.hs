{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE OverloadedStrings #-}

-- | The pass of a block of the tip layer of wallet mode with the match
-- kernel in front of it: the kernel says no match only for a block where
-- the exact pass finds nothing, and the pass gives what the exact pass
-- gives, on the blocks of the regtest fixtures and on made blocks.
module Haskoin.Indexer.Wallet.TipSpec (spec) where

import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.Bytewise (encode)
import Data.IntMap.Strict qualified as IntMap
import Data.List (intercalate)
import Data.Map.Strict qualified as Map
import Data.Vector.Storable qualified as VS
import Data.Word (Word32)
import Haskoin.Indexer.Hex (hex)
import Haskoin.Indexer.Kernel.ScanRecords (AddressKinds, addressKinds)
import Haskoin.Indexer.RegtestData (Fixture, bitcoinRegtest, cashRegtest)
import Haskoin.Indexer.RestNode (RestChain (..), hashOfHeight, loadRestChain)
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
import Haskoin.Network.Constants (bchRegTest, btcRegTest)
import Haskoin.Script.CashToken (splitTokenData)
import Haskoin.Transaction.Common (LockTime (..), OutPoint (..), Satoshi (..), Tx (..), TxIn (..), TxOut (..), finalSequence, txHash)
import Test.Hspec
import Test.Hspec.QuickCheck (modifyMaxSuccess)
import Test.QuickCheck (Gen, Property, arbitrary, checkCoverage, chooseInt, cover, elements, forAll, frequency, sublistOf, vectorOf, (===))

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
    it "says that a block that pays a watched key behind a key of the same second word may match: w1 after its key with byte 3 changed" $
      -- Both keys have the same second word and start their path at the
      -- same slot: the key of w1 lies one slot behind the other
      blockMatch (windowTable (watching [(nearKey (keyOfName kinds "w1"), BS.empty), (keyOfName kinds "w1", scriptOf "w1")])) [] paysW0Twice `shouldBe` MayMatch
    it "says that a block of Bitcoin Cash that pays a watched key with tokens may match: w1 after a token prefix" $
      blockMatch (windowTable (watching [(keyOfName cashKinds "w1", scriptOf "w1")])) [] paysW1Tokens `shouldBe` MayMatch
    it "says that a block that pays a key added to a table of one key may match: w1 after n0" $
      blockMatch (insertKeys (tableOfNames ["n0"]) [keyWords (keyOfName kinds "w1")]) [] paysW0Twice `shouldBe` MayMatch
    it "says that a block that pays a watched key after 40 outputs that pay none may match: w1 after n0 to n39" $
      blockMatch (tableOfNames ["w1"]) [] paysW1Last `shouldBe` MayMatch
    beforeAll (loadRestChain bitcoinRegtest) $
      it "says that a block that spends a watched key whose path of slots passes the last slot may match: block 130 of Bitcoin Core's fixture" $ \rest ->
        -- Input 18 of tx 1 of block 130 spends a P2WSH output whose key ends
        -- with the byte e8. A table of 2 keys has 8 slots, and a key whose
        -- byte 11 is e0 or more starts its path at the last one: the key
        -- with byte 3 changed takes slot 7, so the key spent goes on to
        -- slot 0
        let spent = AddressKey (SBS.toShort (hex "eb0aa8f67bbe40a743e0ece8"))
         in blockMatch (windowTable (watching [(nearKey spent, BS.empty), (spent, BS.empty)])) [] (checkedOf rest (hashOfHeight rest 130)) `shouldBe` MayMatch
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
-- and no wallet transaction before, and 1 in 10 has one or the other:
-- each property tries both answers of the kernel. At least 1 case in 10
-- asks the kernel (no wallet transaction before) of a block where the
-- exact pass finds more, so that a wrong "no match" would show; and 1 in
-- 50 each does so where only one of the three lookups of the kernel can
-- find the block: a key of an output, a key of a spent output, or an id.
asExact :: Gen Asked -> Property
asExact cases = checkCoverage . forAll cases $ \asked ->
  let passes pass = passesOf (pass asked.window asked.tables asked.block) asked.before
      untouched = blockMatch (windowTable asked.window) asked.tables asked.block == NoMatch && WalletTx `notElem` asked.before
      exact = passes exactPass
      decisive = WalletTx `notElem` asked.before && length exact > 1
      alone held = decisive && (asked.holdsPaid, asked.holdsSpent, asked.holdsIds) == held
   in cover 10 untouched "no key of the block in a table, no wallet transaction before" $
        cover 10 (not untouched) "a key of the block in a table, or a wallet transaction before" $
          cover 10 decisive "the kernel is asked, and a pass finds more" $
            cover 2 (alone (True, False, False)) "the kernel is asked, and a pass finds more, by a key of an output alone" $
              cover 2 (alone (False, True, False)) "the kernel is asked, and a pass finds more, by a key of a spent output alone" $
                cover 2 (alone (False, False, True)) "the kernel is asked, and a pass finds more, by an id alone" $
                  passes passBlock === exact

-- | A block and what a pass of it is given: a window, tables of ids and
-- the kinds of the passes before; and whether the window holds a key of
-- an output of the block, a key of an output that it spends, and whether
-- a table holds an id that it spends from. Shown by what it holds of the
-- block.
data Asked = Asked
  { label :: String,
    block :: CheckedBlock,
    window :: Window,
    tables :: [KeyTable],
    before :: Kinds,
    holdsPaid :: Bool,
    holdsSpent :: Bool,
    holdsIds :: Bool
  }

instance Show Asked where
  show asked = asked.label

-- | How much of the keys or of the ids of a block a window or a table
-- holds.
data Share = NoneOf | SomeOf | AllOf
  deriving (Eq, Show)

-- | What a case is made for: the keys of the outputs of its block alone
-- in the window, the keys of the outputs that it spends alone, the ids
-- that it spends from alone in a table, or a share of each.
data Aim = PaidAlone | SpentAlone | IdsAlone | Mixed
  deriving (Eq, Show)

-- | A block of a list, with a window that holds none, some or all of the
-- keys of its outputs, and apart none, some or all of those of the
-- outputs that it spends, each with its script; keys that only share
-- their bits of filter with a key of the block, and random keys, with an
-- empty script, placed first, so that a key of the block may lie behind
-- one of them in the slots; two tables of ids that hold none, some or all
-- of the first 12 bytes of the ids that its inputs spend from, and random
-- ones; and kinds before, more often spender records than wallet
-- transactions. Each share is none half of the time, so that a block of
-- no match comes often. One case in two is made for one lookup of the
-- kernel alone: some or all of the keys or ids of one kind, of a block
-- with inputs for the spent keys and the ids, and none of the others; a
-- key of a spent output alone is one that no output of the block pays,
-- and the other way round.
askedOf :: String -> [CheckedBlock] -> Gen Asked
askedOf name blocks = do
  aim <- frequency [(1, pure PaidAlone), (1, pure SpentAlone), (1, pure IdsAlone), (3, pure Mixed)]
  at <- case [at | (at, block) <- zip [0 ..] blocks, not (VS.null block.inputs)] of
    withInputs@(_ : _) | aim == SpentAlone || aim == IdsAlone -> elements withInputs
    _ -> chooseInt (0, length blocks - 1)
  let block = blocks !! at
      paid = map fst (outputKeys block)
      spentKeysOf = map fst (spentKeys block)
      pick :: Aim -> [x] -> [x] -> Gen (Share, [x])
      pick target mixed alone
        | aim == Mixed = sharedOf [(2, NoneOf), (1, SomeOf), (1, AllOf)] mixed
        | aim == target = sharedOf [(1, SomeOf), (1, AllOf)] alone
        | otherwise = pure (NoneOf, [])
  (outputShare, outputs) <- pick PaidAlone (outputKeys block) [key | key <- outputKeys block, fst key `notElem` spentKeysOf]
  (spentShare, spent) <- pick SpentAlone (spentKeys block) [key | key <- spentKeys block, fst key `notElem` paid]
  (idShare, ids) <- pick IdsAlone (spentIds block) (spentIds block)
  near <- sublistOf [(nearKey key, BS.empty) | (key, _) <- outputKeys block <> spentKeys block]
  strangers <- chooseInt (0, 20) >>= \count -> vectorOf count ((\bytes -> (AddressKey (SBS.pack bytes), BS.empty)) <$> vectorOf 12 arbitrary)
  randomIds <- chooseInt (0, 20) >>= \count -> vectorOf count ((\bytes -> bytesWords (BS.pack bytes) 0) <$> vectorOf 12 arbitrary)
  (storeIds, tipIds) <- (`splitAt` ids) <$> chooseInt (0, length ids)
  kindsBefore <- sublistOf [0 .. txCount block - 1] >>= mapM (\tx -> (tx,) <$> frequency [(3, pure SpenderRecord), (1, pure WalletTx)])
  let watched = map fst (outputs <> spent)
  pure
    Asked
      { label = intercalate ", " [name <> " block " <> show at, show aim, "outputs " <> show outputShare, "spent " <> show spentShare, "ids " <> show idShare, "before " <> show kindsBefore],
        block,
        window = watching (near <> strangers <> outputs <> spent),
        tables = [insertKeys emptyTable (storeIds <> randomIds), insertKeys emptyTable tipIds],
        before = IntMap.fromList kindsBefore,
        holdsPaid = any (`elem` watched) paid,
        holdsSpent = any (`elem` watched) spentKeysOf,
        holdsIds = not (null ids)
      }
  where
    sharedOf shares xs = do
      share <- frequency [(weight, pure share) | (weight, share) <- shares]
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
blocksOf :: Fixture n -> IO [CheckedBlock]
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

-- | The kinds of address of Bitcoin Cash.
cashKinds :: AddressKinds
cashKinds = addressKinds bchRegTest

-- | Block 1 of the cases worked by hand on Bitcoin Cash, whose transaction
-- 1 spends the coinbase of block 0 and pays w1 with 1 token, and x1.
paysW1Tokens :: CheckedBlock
paysW1Tokens =
  secondBlockOf
    cashKinds
    [ Tx
        { version = 2,
          inputs = [TxIn {outpoint = OutPoint (txHash firstCoinbase) 0, script = BS.empty, sequence = finalSequence}],
          outputs = [TxOut {value = Satoshi 1000000000, script = tokenPrefix <> scriptOf "w1"}, TxOut {value = Satoshi 3999990000, script = scriptOf "x1"}],
          witness = [],
          locktime = LockTime 0
        }
    ]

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
