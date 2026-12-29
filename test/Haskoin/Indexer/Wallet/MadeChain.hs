{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedRecordDot #-}

-- | Blocks made in the test, for the cases of wallet mode that the
-- regtest fixtures do not hold: a payment past the window, a key that the
-- seen set holds, a reorganisation below a fold. A block is made of
-- transactions that pay names: a name stands for an address, whose
-- script is a pay to public key hash of the first 20 bytes of the
-- SHA-256 of the name. The block comes with the spent outputs that the
-- REST interface of a node would give for it, and is checked as wallet
-- mode checks the answers of a node.
module Haskoin.Indexer.Wallet.MadeChain
  ( -- * Names
    scriptOf,
    keyOfName,
    addressOfName,
    tokenPrefix,

    -- * Transactions
    coinbaseOf,
    spending,
    outpointsOf,
    Coin,
    paymentBlocks,

    -- * Blocks
    Made (..),
    madeBlock,
    madeAnswers,
    madeChain,
    genesisPrev,

    -- * Blocks of the cases worked by hand
    firstCoinbase,
    secondBlock,
    secondBlockOf,
    paysW0Twice,
    paysNoAddress,
  )
where

import Control.Monad (replicateM)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BC
import Data.Bytewise (decode, encode, put, putByteString, putLE, runPut)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe)
import Data.Word (Word32, Word64)
import Haskoin.Address (Address, scriptToAddressBS)
import Haskoin.Block.Common (BlockHash, BlockHeader (..), headerHash)
import Haskoin.Block.Merkle (buildMerkleRoot)
import Haskoin.Crypto.Hash (sha256)
import Haskoin.Indexer.Kernel.ScanRecords (AddressKinds, addressKinds, outputKey)
import Haskoin.Indexer.Scan.AddressKey (AddressKey, noKeySecret)
import Haskoin.Indexer.Wallet.Rest.Block (CheckedBlock, checkBlock, describeBlockFailure)
import Haskoin.Network.Common (putVarInt, putVarIntList)
import Haskoin.Network.Constants (KnownNetwork, btcRegTest)
import Haskoin.Network.Data (Network)
import Haskoin.Transaction.Common
  ( LockTime (..),
    OutPoint (..),
    Satoshi (..),
    Tx (..),
    TxIn (..),
    TxOut (..),
    encodeTx,
    finalSequence,
    txHash,
  )
import Test.QuickCheck (Gen, chooseInt, elements)

-- | The script of a name: a pay to public key hash.
scriptOf :: String -> ByteString
scriptOf name = BS.concat [BS.pack [0x76, 0xa9, 0x14], BS.take 20 (encode (sha256 (BC.pack name))), BS.pack [0x88, 0xac]]

-- | The address key of a name.
keyOfName :: AddressKinds -> String -> AddressKey
keyOfName kinds name = maybe (error ("no key for " <> name)) fst (outputKey noKeySecret kinds (scriptOf name))

-- | The address of a name.
addressOfName :: (KnownNetwork n) => Network n -> String -> Address n
addressOfName _ name = either error id (scriptToAddressBS (scriptOf name))

-- | The token prefix of Bitcoin Cash of 1 fungible token of the category
-- 11...11, for the script field of an output with tokens: the byte @ef@,
-- the 32 bytes of the category, the bit field @10@ (an amount, no NFT),
-- and the amount 1 in one byte.
tokenPrefix :: ByteString
tokenPrefix = BS.pack ([0xef] <> replicate 32 0x11 <> [0x10, 0x01])

-- | The coinbase of a block at a height, with a tag, which pays a name:
-- the height and the tag in its script make each one its own, also in
-- a rival block at the same height.
coinbaseOf :: Int -> Word32 -> String -> Word64 -> Tx n
coinbaseOf height tag name value =
  Tx
    { version = 1,
      inputs =
        [ TxIn
            { outpoint = OutPoint {hash = nullHash, index = maxBound},
              script = runPut (putLE @Word64 (fromIntegral height) >> putLE @Word32 tag),
              sequence = finalSequence
            }
        ],
      outputs = [TxOut {value = Satoshi value, script = scriptOf name}],
      witness = [],
      locktime = LockTime 0
    }
  where
    nullHash = either error id (decode (BS.replicate 32 0))

-- | A transaction that spends outputs and pays names.
spending :: [OutPoint] -> [(String, Word64)] -> Tx n
spending outpoints paid =
  Tx
    { version = 2,
      inputs = [TxIn {outpoint, script = BS.empty, sequence = finalSequence} | outpoint <- outpoints],
      outputs = [TxOut {value = Satoshi value, script = scriptOf name} | (name, value) <- paid],
      witness = [],
      locktime = LockTime 0
    }

-- | The outputs of transactions, by their outpoints.
outpointsOf :: [Tx n] -> Map OutPoint TxOut
outpointsOf txs = Map.fromList [(OutPoint {hash = txHash tx, index}, output) | tx <- txs, (index, output) <- zip [0 ..] tx.outputs]

-- | A block made in the test: its hash, and the block checked as wallet
-- mode checks what a node sends.
data Made = Made
  { hash :: BlockHash,
    checked :: CheckedBlock
  }

-- | The parent of the first block of a made chain.
genesisPrev :: BlockHash
genesisPrev = either error id (decode (BS.replicate 32 0))

-- | A block on a parent, with a number of its own (which makes rival
-- blocks differ) and its transactions, the coinbase first, given the
-- outputs that its inputs spend.
madeBlock :: AddressKinds -> Map OutPoint TxOut -> BlockHash -> Word32 -> [Tx n] -> Made
madeBlock kinds spendable prev nonce txs =
  Made {hash, checked = either (error . describeBlockFailure) id (checkBlock kinds hash bytes spent)}
  where
    (hash, bytes, spent) = madeAnswers spendable prev nonce txs

-- | What the REST interface of a node answers for the block that
-- 'madeBlock' makes, before any check: its hash, its bytes, and the
-- outputs that it spends.
madeAnswers :: Map OutPoint TxOut -> BlockHash -> Word32 -> [Tx n] -> (BlockHash, ByteString, ByteString)
madeAnswers spendable prev nonce txs = (headerHash header, block, spent)
  where
    -- The bytes of the block, as haskoin-core writes a block of any network: the header, the count of the
    -- transactions, then each transaction
    block = runPut (put header >> putVarIntList (putByteString . encodeTx) txs)
    header = BlockHeader {version = 0x20000000, prev, merkle = either error id (buildMerkleRoot (map txHash txs)), timestamp = 1700000000 + nonce, bits = 0x207fffff, nonce}
    -- The spent outputs: none for the coinbase
    spent = runPut $ do
      putVarInt (length txs)
      putVarInt (0 :: Int)
      mapM_ (\tx -> putVarInt (length tx.inputs) >> mapM_ (spentOutput . (.outpoint)) tx.inputs) (drop 1 txs)
    spentOutput outpoint = put (fromMaybe (error ("no output " <> show outpoint)) (Map.lookup outpoint spendable))

-- | Blocks on a parent, one after the other from a height, each with a
-- number of its own: each block may spend the outputs of the blocks
-- before it and of the transactions before it in the block, and those of
-- a map of outputs.
madeChain :: AddressKinds -> Map OutPoint TxOut -> BlockHash -> Int -> Word32 -> [[Tx n]] -> [Made]
madeChain kinds before prev height salt blocks = go prev (zip [height ..] blocks)
  where
    spendable = outpointsOf (concat blocks) <> before
    go _ [] = []
    go parent ((h, txs) : rest) =
      let made = madeBlock kinds spendable parent (fromIntegral h * 1000 + salt) txs
       in made : go made.hash rest

-- | An output that a block may spend, with its amount.
type Coin = (OutPoint, Word64)

-- | Blocks from a height, each with a coinbase of 50 coins to one of the
-- names and up to two transactions that spend one or two coins of the
-- blocks before or of the transaction before, and pay one to three of
-- the names: the blocks, and the coins after them. The tag goes into
-- each coinbase, so that rival blocks differ.
paymentBlocks :: [String] -> Word32 -> Int -> [Coin] -> Int -> Gen ([[Tx n]], [Coin])
paymentBlocks names tag height coins count
  | count <= 0 = pure ([], coins)
  | otherwise = do
      paid <- elements names
      let coinbase = coinbaseOf height tag paid 5000000000
      spends <- chooseInt (0, 2)
      (txs, coins') <- spendsFrom spends coins []
      (rest, final) <- paymentBlocks names tag (height + 1) (coins' <> coinsOf coinbase) (count - 1)
      pure ((coinbase : txs) : rest, final)
  where
    spendsFrom :: Int -> [Coin] -> [Tx m] -> Gen ([Tx m], [Coin])
    spendsFrom 0 left made = pure (reverse made, left)
    spendsFrom n left made
      | null left = pure (reverse made, left)
      | otherwise = do
          inputs <- chooseInt (1, min 2 (length left))
          picks <- pickFrom inputs left
          outputs <- chooseInt (1, 3)
          payees <- replicateM outputs (elements names)
          let total = sum (map snd picks) - 1000
              share = total `div` fromIntegral outputs
              tx = spending (map fst picks) [(payee, share) | payee <- payees]
              left' = [coin | coin <- left, fst coin `notElem` map fst picks] <> coinsOf tx
          spendsFrom (n - 1) left' (tx : made)
    pickFrom :: Int -> [Coin] -> Gen [Coin]
    pickFrom 0 _ = pure []
    pickFrom n left = do
      at <- chooseInt (0, length left - 1)
      case splitAt at left of
        (before, picked : after) -> (picked :) <$> pickFrom (n - 1) (before <> after)
        _ -> pure []
    coinsOf tx = [(outpoint, output.value.get) | (outpoint, output) <- Map.toList (outpointsOf [tx])]

-- | The coinbase of block 0 of the cases worked by hand, which pays x0.
firstCoinbase :: Tx n
firstCoinbase = coinbaseOf 0 0 "x0" 5000000000

-- | Block 1 of a chain of Bitcoin's regtest whose block 0 has only
-- 'firstCoinbase': its coinbase pays w0, then transactions.
secondBlock :: [Tx n] -> CheckedBlock
secondBlock = secondBlockOf (addressKinds btcRegTest)

-- | 'secondBlock', checked with the kinds of address of a network: those
-- of Bitcoin Cash for an output with tokens.
secondBlockOf :: AddressKinds -> [Tx n] -> CheckedBlock
secondBlockOf kinds txs = (madeChain kinds Map.empty genesisPrev 0 0 [[firstCoinbase], coinbaseOf 1 0 "w0" 5000000000 : txs] !! 1).checked

-- | Block 1 of a chain: its coinbase pays w0, and a transaction spends the
-- coinbase of block 0, which paid x0, and pays w0 and w1.
paysW0Twice :: CheckedBlock
paysW0Twice = secondBlock [spending [OutPoint (txHash firstCoinbase) 0] [("w0", 1000000000), ("w1", 3999990000)]]

-- | Block 1 of a chain: its coinbase pays w0, and a transaction spends the
-- coinbase of block 0, which paid x0, with an output of @OP_RETURN@,
-- which has no address, and one to w1.
paysNoAddress :: CheckedBlock
paysNoAddress =
  secondBlock
    [ Tx
        { version = 2,
          inputs = [TxIn {outpoint = OutPoint (txHash firstCoinbase) 0, script = BS.empty, sequence = finalSequence}],
          outputs =
            [ TxOut {value = Satoshi 0, script = BS.pack [0x6a]},
              TxOut {value = Satoshi 3999990000, script = scriptOf "w1"}
            ],
          witness = [],
          locktime = LockTime 0
        }
    ]
