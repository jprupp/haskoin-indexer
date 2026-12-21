{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE OverloadedStrings #-}

-- | A block read through REST, and the outputs that it spends, against
-- the regtest data: the amounts, the scripts, the ids and the outpoints
-- are the node's, from the @chain.json@ of each fixture, and each address
-- key is the start of the SHA-256 of a locking script, from Python's
-- hashlib. @test\/data\/regtest\/README.md@ and
-- @test\/data\/bch-regtest\/README.md@ say which block spends each kind
-- of script. The comparison of every block with the scan of the whole
-- index is in "Haskoin.Indexer.Wallet.Rest.RangeSpec".
--
-- The walk in C that reads the outputs and the inputs against the walk
-- in Haskell, "Haskoin.Indexer.Wallet.Rest.Reference": on the blocks of
-- both fixtures, on blocks made at random, and on both, damaged.
module Haskoin.Indexer.Wallet.Rest.BlockSpec (spec) where

import Control.Monad (forM, forM_)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.Either (isLeft, isRight)
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Vector.Storable qualified as VS
import Data.Vector.Unboxed qualified as VU
import Data.Word (Word64, Word8)
import Haskoin.Block.Common (BlockHash)
import Haskoin.Indexer.Hex (blockHash, hex, txHash)
import Haskoin.Indexer.Kernel.Scan (Refusal (..), ScanError (..))
import Haskoin.Indexer.Kernel.ScanRecords (AddressKinds, addressKinds)
import Haskoin.Indexer.RegtestData (Fixture (..), bitcoinRegtest, cashRegtest)
import Haskoin.Indexer.RestNode (RestChain (..), hashOfHeight, loadRestChain)
import Haskoin.Indexer.Scan.AddressKey (AddressKey)
import Haskoin.Indexer.Scan.ScriptFields (anyField, changed)
import Haskoin.Indexer.Scan.ScriptFields qualified as ScriptFields
import Haskoin.Indexer.Wallet.MadeChain (firstCoinbase, genesisPrev, madeAnswers, spending)
import Haskoin.Indexer.Wallet.Rest.Block
import Haskoin.Indexer.Wallet.Rest.Reference qualified as Reference
import Haskoin.Network.Constants (SomeNetwork (..))
import Haskoin.Network.Constants qualified as Constants
import Haskoin.Network.Data (Net (..))
import Haskoin.Transaction.Common (OutPoint (..), Satoshi (..), Tx (..), TxIn (..), TxOut (..))
import Haskoin.Util.Arbitrary.Block (arbitraryBlockHash)
import Haskoin.Util.Arbitrary.Transaction (arbitraryTx)
import Test.Hspec
import Test.Hspec.QuickCheck (modifyMaxSuccess, prop)
import Test.QuickCheck (Gen, Property, arbitrary, chooseInt, counterexample, elements, forAll, frequency, oneof, property, vectorOf, (.&&.), (===))

spec :: Spec
spec = do
  describe "spentOutputs" $ do
    it "gives the amount, the address key and the script field of the output that each input of blocks 121 to 125 of Bitcoin Core spends: kinds 0 to 16" $
      spentOf bitcoinRegtest [121 .. 125]
        `shouldReturn` [ -- Kind 0, pay to public key hash. Each is the
                         -- output of a coinbase of height 1 to 17, 50 coins
                         (5000000000, Just "25789d94d149e1744e764691", False, hex "76a91449f6432bcd4b9ea228756810bd715be31273105688ac"),
                         -- Kind 1, of an uncompressed key
                         (5000000000, Just "7958612b3d0f7ce16857014c", False, hex "76a91446903d2c15130139e932206efe0166a62d573b3788ac"),
                         -- Kinds 2 and 3, pay to script hash
                         (5000000000, Just "baf3e6018197507338ce2272", False, hex "a914fb55c4bfcbb961950a137289074e28d2e847d70e87"),
                         (5000000000, Just "208bacab984bfad4563a3242", False, hex "a914daa141d86e8d979784657ab0f19a4509b43d02d287"),
                         -- Kinds 4 to 7, pay to a public key: no address
                         (5000000000, Nothing, False, hex "2102b965f915a4ff8b476f86c0290299574ce67483380bf9254bbfa88364773ed313ac"),
                         (5000000000, Nothing, False, hex "21032f2cf20b0c7883d6bad6b3227f21cd60c4b2170cb6530bacaa91fee2edc01cf9ac"),
                         (5000000000, Nothing, False, hex "4104f0c56edcb0ec067ddb75e05e9ccc65be28362b611c7bbd4ae701f358c28668b84cbce242ef7d0d632923feeadb9f02f30d75eb745e513cf93b6cad3b13b4d40aac"),
                         (5000000000, Nothing, False, hex "41041cbfd7838f325d7a0fdb4fcd734b1d3ddd37ffff552c2a18d08a1f7128ec578aebf172e6e15b12a2f774130d161e299d4b5a435feda6a0a55fe4d443aa249519ac"),
                         -- Kinds 8 to 10: P2WPKH, P2WSH, P2TR
                         (5000000000, Just "81b2b2708d8abf16b0fb9ac7", False, hex "001449f6432bcd4b9ea228756810bd715be312731056"),
                         (5000000000, Just "d348adb1a5aab5aa8c20b815", False, hex "002005ff8a2108da650bc0a6bd1c0bc1e658a4b19be119fe6884de6b46ba4b5e325c"),
                         (5000000000, Just "5d323a2d04f7e73e5df2df98", False, hex "512098a4637449d7e3cd71324d78b6823241b94eb167d8fb06f34ca0ea7e09432c44"),
                         -- Kinds 11 and 13, bare multisig: no address
                         (5000000000, Nothing, False, hex "5121029b7dd13d14be15770ae498efbeac59bd89e7ca34d221e44f017cd00364aee14d2102f5884dfa39f46e804f5efc9387857285560e7c8909797c4fc7e3ee06f4024a7e52ae"),
                         (5000000000, Nothing, False, hex "514104f0c56edcb0ec067ddb75e05e9ccc65be28362b611c7bbd4ae701f358c28668b84cbce242ef7d0d632923feeadb9f02f30d75eb745e513cf93b6cad3b13b4d40a41041cbfd7838f325d7a0fdb4fcd734b1d3ddd37ffff552c2a18d08a1f7128ec578aebf172e6e15b12a2f774130d161e299d4b5a435feda6a0a55fe4d443aa24951941046df5549a7fd7a1f731b849cd12ca4ecaf741929240fd67fd9cd4ad0d2a0ea8c90833279697fcb4e794f07805e345bba42e893a1290415b3d4f19a14f0f1065fd4104960e6fffd65eb448224ebff16a3b910e348117d83df1e7a45e487b3db980d73909afa0540c07251fc2e28342584f2ac4936117d0cb30ac4c45511d2973d1e9aa54ae"),
                         -- Kind 12, OP_TRUE: no address
                         (5000000000, Nothing, False, hex "51"),
                         -- Kind 14, pay to anchor
                         (5000000000, Just "a6fe0f77b8f1ea889782e640", False, hex "51024e73"),
                         -- Kind 15, witness version 2
                         (5000000000, Just "a1ef8cda689170360426a97d", False, hex "522055b989d7501347a6f67c6d02cb4fb7aedf5eb95e3c3d0b52c8decff37864ab8b"),
                         -- Kind 16, the empty script: no address
                         (5000000000, Nothing, False, "")
                       ]
    it "gives the outputs of kinds 17 and 18, that inputs 17 and 18 of tx 1 of block 130 of Bitcoin Core spend" $
      -- Input N spends output N of tx 1 of block 126, which pays kind N:
      -- pay to script hash of a 1-of-15 multisig, then P2WSH of one
      (take 2 . drop 17 <$> spentOf bitcoinRegtest [130])
        `shouldReturn` [ (2500000000, Just "4a2b680cbe48804e84277348", False, hex "a914ec0cbea2ffd924dddb6ccf4abde6e217e794a44e87"),
                         (123456789, Just "eb0aa8f67bbe40a743e0ece8", False, hex "002094a6fc47739c500633ae72bda964d8e4adaff8210588f512a56aa6a933ceae1b")
                       ]
    it "gives the amount, the address key and the script field of the output that each input of blocks 111, 112 and 116 of Bitcoin Cash Node spends: kinds 0 to 12" $
      spentOf cashRegtest [111, 112, 116]
        `shouldReturn` [ -- Kinds 0 and 1, pay to public key hash, then
                         -- kind 2, pay to script hash. Each is the output
                         -- of a coinbase of height 1 to 13, 50 coins
                         (5000000000, Just "3d66ea2c9b71fd4d3261e519", False, hex "76a91478b8631025b0ec39874015419cd6b2a940bfee1088ac"),
                         (5000000000, Just "fd63a0deb7681c422931c6d1", False, hex "76a914d83055c3327bdcee931755ebea1bbbaa2c9b703f88ac"),
                         (5000000000, Just "669266d265776f1553da8f72", False, hex "a9143471010f93cb0ae25f75d323415cf3862fa0a0fd87"),
                         -- Kind 6, then kinds 3 and 4, pay to a public key:
                         -- no address
                         (5000000000, Nothing, False, hex "41043397cd86706f4a30ed9c051c752ffac384ed086bf2220df67d2f01ec8f7f7a76b721f5d3da6c68e1012f2de97b1c34efe7efb9a831bb42dc6f681ecba95dc5adac"),
                         (5000000000, Nothing, False, hex "21028adaaa50bcdda72a54dcfa9830ddb4b87633dd3fa97a8e7f2ac3074371c7ee27ac"),
                         (5000000000, Nothing, False, hex "2103885b2bc121201099d38c1e97c626f026540c13e7a2d994b4812acb6537400f29ac"),
                         -- Kinds 7 to 10: bare multisig, OP_TRUE, bare
                         -- multisig, the empty script: no address
                         (5000000000, Nothing, False, hex "51210390ed02309585cb41641920d5c7277ab738a1f5105c12ac7acdc8d72a86b1ac072103e83b03c5ab4f082d29587925698298671a33536786e42ffdb172c09d4e916d6052ae"),
                         (5000000000, Nothing, False, hex "51"),
                         (5000000000, Nothing, False, hex "5141045089b084bc2e47266b53d0e4517f2cb8b3461f26127a63b35048bcc6dc1eba99ab71805efa9748f7221a53c51cbc731828f488e395c0e1ac2a8e23640e4abb0841043397cd86706f4a30ed9c051c752ffac384ed086bf2220df67d2f01ec8f7f7a76b721f5d3da6c68e1012f2de97b1c34efe7efb9a831bb42dc6f681ecba95dc5ad4104356919bf842f94a078840c42c63261c53b0ce91209858a36041562f1d1f46cd74215c32a35b47033abd63b4ae263dfd905005668e2cdef7877b5af2d06f6a36a41044db5f03bd9454912d3d662515cc17690c36b9b96509c7391cf8ebf5672dc3387f9b77d361bcc219c80df6e33ab1eac5f9cc09ef5d108a1ca6ef955067c707b9f54ae"),
                         (5000000000, Nothing, False, ""),
                         -- Kind 5, an uncompressed public key, y even
                         (5000000000, Nothing, False, hex "41045089b084bc2e47266b53d0e4517f2cb8b3461f26127a63b35048bcc6dc1eba99ab71805efa9748f7221a53c51cbc731828f488e395c0e1ac2a8e23640e4abb08ac"),
                         -- Kind 11, P2SH32, then kind 12, pay to public
                         -- key hash
                         (5000000000, Just "d909e191c98289c31abffe9e", False, hex "aa202e279821d03ae1f122ebb0372ed7fa0045efeeb446cbc12c4972f1e6fd357a9b87"),
                         (5000000000, Just "68e77f5f0b3aefde76765c92", False, hex "76a914ca8060a93f07ecedc19966fef191550c0174ec5b88ac")
                       ]
    it "gives an output with tokens of Bitcoin Cash its whole script field, and the key of the locking script after the token prefix: block 118 of Bitcoin Cash Node" $
      spentOf cashRegtest [118]
        `shouldReturn` [ -- Tx 1: a minting NFT on P2SH32, prefix ef, the
                         -- category (32 bytes) and 22; then no token
                         (10000, Just "d909e191c98289c31abffe9e", True, hex "efcffce2e27909504017a6f7a8ca4e8e038d2b31c2a028358c39307b2330334ca722aa202e279821d03ae1f122ebb0372ed7fa0045efeeb446cbc12c4972f1e6fd357a9b87"),
                         (19999990000, Just "3d66ea2c9b71fd4d3261e519", False, hex "76a91478b8631025b0ec39874015419cd6b2a940bfee1088ac"),
                         -- Tx 2: 600 fungible tokens, 10 fd5802
                         (6000, Just "68e77f5f0b3aefde76765c92", True, hex "efcffce2e27909504017a6f7a8ca4e8e038d2b31c2a028358c39307b2330334ca710fd580276a914ca8060a93f07ecedc19966fef191550c0174ec5b88ac"),
                         -- Tx 3: 2^32 tokens and a mutable NFT
                         (10000, Just "669266d265776f1553da8f72", True, hex "efcffce2e27909504017a6f7a8ca4e8e038d2b31c2a028358c39307b2330334ca7710101ff0000000001000000a9143471010f93cb0ae25f75d323415cf3862fa0a0fd87"),
                         -- Tx 4: 1,000 tokens, then an NFT of commitment
                         -- c0ffee
                         (10000, Just "3d66ea2c9b71fd4d3261e519", True, hex "efcffce2e27909504017a6f7a8ca4e8e038d2b31c2a028358c39307b2330334ca710fde80376a91478b8631025b0ec39874015419cd6b2a940bfee1088ac"),
                         (10000, Just "68e77f5f0b3aefde76765c92", True, hex "efcffce2e27909504017a6f7a8ca4e8e038d2b31c2a028358c39307b2330334ca76003c0ffee76a914ca8060a93f07ecedc19966fef191550c0174ec5b88ac"),
                         -- Tx 5: an NFT of a 40-byte commitment on OP_TRUE,
                         -- which has no address: no key, so no mark of
                         -- tokens, as the whole index marks only outputs
                         -- with an address
                         (10000, Nothing, False, hex "efcffce2e27909504017a6f7a8ca4e8e038d2b31c2a028358c39307b2330334ca76028000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f202122232425262751"),
                         -- Tx 6: minting NFTs of another category
                         (10000, Just "3d66ea2c9b71fd4d3261e519", True, hex "efba61edc59df9e9b8e4408df6e38af76185e879bcaac3f66e9a373c7427d9e3426201b076a91478b8631025b0ec39874015419cd6b2a940bfee1088ac"),
                         (10000, Just "d909e191c98289c31abffe9e", True, hex "efba61edc59df9e9b8e4408df6e38af76185e879bcaac3f66e9a373c7427d9e34210fd2c01aa202e279821d03ae1f122ebb0372ed7fa0045efeeb446cbc12c4972f1e6fd357a9b87")
                       ]
    it "gives the count of the outputs that each transaction spends, 0 for the coinbase" $ do
      -- Block 125: tx 1 and tx 2 spend one output, tx 3 four
      rest <- loadRestChain bitcoinRegtest
      fmap (VU.toList . fst) (spentOutputs (addressKinds bitcoinRegtest.network) (rest.spent Map.! hashOfHeight rest 125)) `shouldBe` Right [0, 1, 1, 4]

  describe "largestSpent" $ do
    it "allows 5 bytes for each count of the spent outputs and 10,300 for each input after the coinbase" $ do
      -- Block 125: 4 transactions; 1 + 1 + 4 = 6 inputs after the
      -- coinbase. 5 × (4 + 1) + 10,300 × 6 = 25 + 61,800 = 61,825
      rest <- loadRestChain bitcoinRegtest
      fmap largestSpent (checkBytes (hashOfHeight rest 125) (blockOf rest 125)) `shouldBe` Right 61825
    it "never allows more than the 4,294,967,295 bytes that the check of the spent outputs takes" $ do
      -- A block of the coinbase and one transaction of 417,000 inputs:
      -- 5 × (2 + 1) + 10,300 × 417,000 = 4,295,100,015 bytes could be
      -- spent, more than 2^32 - 1 = 4,294,967,295
      let spends = [OutPoint (txHash "1111111111111111111111111111111111111111111111111111111111111111") n | n <- [0 .. 416999]]
          (hash, bytes, _) = madeAnswers Map.empty genesisPrev 1 [firstCoinbase, spending spends [("w0", 1)]]
      fmap largestSpent (checkBytes hash bytes) `shouldBe` Right 4294967295

  describe "checkBlock" $ do
    it "gives the ids of the transactions of the block, in its order" $ do
      checked <- block121
      fmap txIds checked
        `shouldBe` Right [txHash "7ac5da973ad196d907d850065195b7164c1153c127486c78a5239e07218333e2", txHash "97f612f2be1b6a6055a1ecfbbb1faa15258a69eb809a8e5bfff561301cd3dd81"]
    it "gives each output of the block its amount, its address key and its script field, in the order of the block" $ do
      checked <- block121
      fmap (\block -> [(output.value, output.key, output.tokens, outputScript block output) | output <- VS.toList block.outputs]) checked
        `shouldBe` Right
          [ -- The coinbase
            (5000000000, Just "25789d94d149e1744e764691", False, hex "76a91449f6432bcd4b9ea228756810bd715be31273105688ac"),
            -- Tx 1: a key hash, a public key, OP_RETURN, a bare multisig,
            -- a script hash, and the change on the key hash of the coinbase
            (1000000000, Just "046351c919a81ecf8b96ffc8", False, hex "76a9147290b1f3b73e06d05ba2ee5334b1a3e65e8e7cb388ac"),
            (100000000, Nothing, False, hex "2102b965f915a4ff8b476f86c0290299574ce67483380bf9254bbfa88364773ed313ac"),
            (0, Nothing, False, hex "6a0f6861736b6f696e2d696e6465786572"),
            (150000000, Nothing, False, hex "5121029b7dd13d14be15770ae498efbeac59bd89e7ca34d221e44f017cd00364aee14d2102f5884dfa39f46e804f5efc9387857285560e7c8909797c4fc7e3ee06f4024a7e52ae"),
            (200000000, Just "baf3e6018197507338ce2272", False, hex "a914fb55c4bfcbb961950a137289074e28d2e847d70e87"),
            (3549990000, Just "25789d94d149e1744e764691", False, hex "76a91449f6432bcd4b9ea228756810bd715be31273105688ac")
          ]
    it "gives the first output of each transaction among the outputs of the block, and their count at the end" $ do
      -- One output in the coinbase, six in tx 1
      checked <- block121
      fmap (VU.toList . (.outputStarts)) checked `shouldBe` Right [0, 1, 7]
    it "gives the outpoint that each input spends, in the order of the block" $ do
      -- Tx 1 of block 123 spends the coinbases of heights 5 and 6
      rest <- loadRestChain bitcoinRegtest
      let checked = checkOf rest 123
      fmap (\block -> map (outpointOf block) (VS.toList (inputsOf block 1))) checked
        `shouldBe` Right [OutPoint (txHash "961095bc954dc407dc68d2d7336b1d6e7729d1daa7705026e1219918bc5ed905") 0, OutPoint (txHash "003fe7260fd5f32ec08fbfd6f175c6d7f6940e59636e8373e7b70ca8459e8a74") 0]
    it "refuses bytes whose header is the one of another block than the one asked, and names that block" $ do
      rest <- loadRestChain bitcoinRegtest
      fmap (.hash) (checkBlock btc (hashOfHeight rest 122) (blockOf rest 121) (spentOf' rest 121))
        `shouldBe` Left (HashDiffers (blockHash "31eaea562cc5b03e88c3affcff3496e46ac2532e026ebe5e3fa1fcc4aa7db0ac"))
    it "refuses a block whose transactions are not those that its merkle root commits to" $ do
      rest <- loadRestChain bitcoinRegtest
      -- The last byte of the 575 of block 121 is the last byte of the
      -- lock time of tx 1: the block still reads, its root differs
      fmap (.hash) (checkBlock btc (hashOfHeight rest 121) (changeLastByte (blockOf rest 121)) (spentOf' rest 121)) `shouldBe` Left RootDiffers
    it "refuses a block that the scanner refuses, with its refusal" $ do
      rest <- loadRestChain bitcoinRegtest
      -- Without its last byte, the lock time of tx 1, at byte 575 - 4 =
      -- 571, is cut
      fmap (.hash) (checkBlock btc (hashOfHeight rest 121) (BS.init (blockOf rest 121)) (spentOf' rest 121)) `shouldBe` Left (ScanRefused (ScanError Truncated 571))
    it "refuses bytes shorter than a header and a count" $ do
      rest <- loadRestChain bitcoinRegtest
      fmap (.hash) (checkBlock btc (hashOfHeight rest 121) (BS.take 80 (blockOf rest 121)) (spentOf' rest 121)) `shouldBe` Left NoHeader
    it "refuses spent outputs of fewer transactions than the block has" $ do
      rest <- loadRestChain bitcoinRegtest
      -- One transaction, which spends nothing: block 121 has two
      fmap (.hash) (checkBlock btc (hashOfHeight rest 121) (blockOf rest 121) (hex "0100")) `shouldBe` Left (SpentTxCount 1 2)
    it "refuses spent outputs that give a transaction another count of outputs than it has inputs" $ do
      rest <- loadRestChain bitcoinRegtest
      -- Two transactions; the coinbase spends nothing, tx 1 two outputs of
      -- 50 coins on an empty script, where it has one input
      fmap (.hash) (checkBlock btc (hashOfHeight rest 121) (blockOf rest 121) (hex "02000200f2052a010000000000f2052a0100000000")) `shouldBe` Left (SpentInputCount 1 2 1)
    it "refuses spent outputs followed by more bytes" $ do
      rest <- loadRestChain bitcoinRegtest
      fmap (.hash) (checkBlock btc (hashOfHeight rest 121) (blockOf rest 121) (spentOf' rest 121 <> "\0"))
        `shouldBe` Left (SpentUnreadable "bytes follow the last transaction")
    it "refuses spent outputs cut inside their last script" $ do
      rest <- loadRestChain bitcoinRegtest
      fmap (.hash) (checkBlock btc (hashOfHeight rest 121) (blockOf rest 121) (BS.init (spentOf' rest 121)))
        `shouldBe` Left (SpentUnreadable "the bytes end inside an output")

  describe "checkSpent" $ do
    -- Block 121 of Bitcoin Core has 575 bytes: tx 0 from byte 81 to 168,
    -- with the size of its input script at byte 122 (2); tx 1 from 168 to
    -- 575, with its count of inputs at 172 (1), its count of outputs at
    -- 320 (6), and the size of the script of its last output at 545 (25,
    -- from 546 to 571, then the lock time). Its spent outputs have 37
    -- bytes: 2 transactions, 0 outputs for the coinbase, 1 for tx 1, an
    -- amount of 8 bytes, and the size of its script at byte 11 (25).
    describe "refuses, with the words of the walk in Haskell" $ do
      it "spent outputs with no byte" $
        spentOf121 (const BS.empty) `shouldReturn` Left (SpentUnreadable "the bytes end inside the count of transactions")
      it "spent outputs that name more transactions than they have bytes" $
        -- fd0001: 256 transactions, in 3 bytes
        spentOf121 (const (hex "fd0001")) `shouldReturn` Left (SpentUnreadable "more transactions than bytes")
      it "spent outputs that end before the count of outputs of their second transaction" $
        spentOf121 (const (hex "0200")) `shouldReturn` Left (SpentUnreadable "the bytes end inside a count of outputs")
      it "spent outputs whose count of outputs is not in its shortest form" $
        -- The 0 outputs of the coinbase, byte 1, as fd0000
        spentOf121 (\spent -> BS.take 1 spent <> hex "fd0000" <> BS.drop 2 spent) `shouldReturn` Left (SpentUnreadable "the bytes end inside a count of outputs")
      it "spent outputs whose size of a script is not in its shortest form" $
        -- The size 25 (19) as fd1900
        spentOf121 (\spent -> BS.take 11 spent <> hex "fd1900" <> BS.drop 12 spent) `shouldReturn` Left (SpentUnreadable "the bytes end inside an output")
      it "a block cut before the end that its scan names: block 121 cut after the version of tx 1" $
        bytesOf121 (BS.take 172) `shouldReturn` Left (TxUnreadable 1 "its count of inputs ends past it")
      it "a transaction whose count of inputs is not in its shortest form" $
        -- The count 1 of tx 1 as fd0100
        bytesOf121 (\bytes -> BS.take 172 bytes <> hex "fd0100" <> BS.drop 173 bytes) `shouldReturn` Left (TxUnreadable 1 "its count of inputs ends past it")
      it "a transaction whose count of inputs is not the scan's" $
        bytesOf121 (setByte 172 2) `shouldReturn` Left (TxUnreadable 1 "another count of inputs than the scan's")
      it "an input whose script ends past its transaction" $
        -- A script of 80 bytes at byte 123: 123 + 80 + 4 = 207, past 168
        bytesOf121 (setByte 122 80) `shouldReturn` Left (TxUnreadable 0 "an input ends past it")
      it "a transaction whose count of outputs is not the scan's" $
        bytesOf121 (setByte 320 5) `shouldReturn` Left (TxUnreadable 1 "another count of outputs than the scan's")
      it "an output whose script ends past its transaction" $
        -- A script of 30 bytes at byte 546: 546 + 30 = 576, past 575
        bytesOf121 (setByte 545 30) `shouldReturn` Left (TxUnreadable 1 "an output ends past it")

    describe "against the walk in Haskell" $ do
      it "gives every block of both regtest chains, with its spent outputs, the records of the walk in Haskell, byte for byte" $
        forM_ [AnyFixture bitcoinRegtest, AnyFixture cashRegtest] $ \(AnyFixture fixture) -> do
          rest <- loadRestChain fixture
          [ hash
            | (hash, spent) <- Map.toList rest.spent,
              let (new, reference) = bothWalks (addressKinds fixture.network) (scannedOf rest hash) spent,
              isLeft new || new /= reference
            ]
            `shouldBe` []
      it "gives the spent outputs of every block of both regtest chains the records of the walk in Haskell, byte for byte" $
        forM_ [AnyFixture bitcoinRegtest, AnyFixture cashRegtest] $ \(AnyFixture fixture) -> do
          rest <- loadRestChain fixture
          let kinds = addressKinds fixture.network
          [ hash
            | (hash, spent) <- Map.toList rest.spent,
              let new = spentOutputs kinds spent
                  reference = Reference.spentOutputs kinds spent,
              isLeft new || fmap spentFacts new /= fmap spentFacts reference
            ]
            `shouldBe` []
      it "gives the bytes of every block of both regtest chains, checked with the scan and the spent outputs of each other block of its chain, the answer of the walk in Haskell: the same records, or the same refusal" $
        forM_ [AnyFixture bitcoinRegtest, AnyFixture cashRegtest] $ \(AnyFixture fixture) -> do
          rest <- loadRestChain fixture
          let kinds = addressKinds fixture.network
              blocks = [(scannedOf rest hash, spent) | (hash, spent) <- Map.toList rest.spent]
          [ (scanned.hash, other.hash)
            | (scanned, spent) <- blocks,
              (other, _) <- blocks,
              other.hash /= scanned.hash,
              let (new, reference) = bothWalks kinds (withBytes other.bytes scanned) spent,
              new /= reference
            ]
            `shouldBe` []
      modifyMaxSuccess (const 200) $
        prop "gives blocks made at random, with script fields of every kind in their outputs and in their spent outputs, the records of the walk in Haskell, on Bitcoin and on Bitcoin Cash" $
          forAll ((,) <$> elements [SomeNetwork Constants.btc, SomeNetwork Constants.bch] <*> restBlock) $
            \(SomeNetwork network, (hash, bytes, spent)) ->
              withScan hash bytes $ \scanned ->
                let (new, reference) = bothWalks (addressKinds network) scanned spent
                 in property (isRight new) .&&. new === reference
      modifyMaxSuccess (const 300) $
        prop "gives blocks made at random, with a damage of their bytes or of their spent outputs, the answer of the walk in Haskell: the same records, or the same refusal" $
          forAll ((,) <$> elements [SomeNetwork Constants.btc, SomeNetwork Constants.bch] <*> restBlock) $
            \(SomeNetwork network, (hash, bytes, spent)) ->
              withScan hash bytes $ \scanned ->
                forAll (oneof [(True,) <$> damageOf bytes, (False,) <$> damageOf spent]) $
                  \(inBlock, (damage, damaged)) ->
                    counterexample damage $
                      uncurry (===) $
                        if inBlock
                          then bothWalks (addressKinds network) (withBytes damaged scanned) spent
                          else bothWalks (addressKinds network) scanned damaged

    describe "on blocks damaged at every byte" $ beforeAll damagedSmallBlocks $ do
      it "gives blocks 121 and 125 of Bitcoin Core with each damage at each byte of their bytes or of their spent outputs, and block 118 of Bitcoin Cash Node with each damage of its spent outputs, the answer of the walk in Haskell" $ \outcomes ->
        [(height, damage) | (height, damage, new, reference) <- outcomes, new /= reference] `shouldBe` []
      it "gives these damages every refusal of the walk in C that a block read with its scan can have" $ \outcomes ->
        -- All but "more inputs than spent outputs" and "more outputs than
        -- the array holds", which the checks of the counts before the
        -- walk of the block leave no way to reach, and the refusal of 4
        -- GiB or more
        Set.fromList [kind | (_, _, Left failure, _) <- outcomes, Just kind <- [walkRefusal failure]]
          `shouldBe` Set.fromList
            [ "SpentUnreadable the bytes end inside the count of transactions",
              "SpentUnreadable more transactions than bytes",
              "SpentUnreadable the bytes end inside a count of outputs",
              "SpentUnreadable the bytes end inside an output",
              "SpentUnreadable bytes follow the last transaction",
              "TxUnreadable its count of inputs ends past it",
              "TxUnreadable another count of inputs than the scan's",
              "TxUnreadable an input ends past it",
              "TxUnreadable another count of outputs than the scan's",
              "TxUnreadable an output ends past it"
            ]

    describe "on large blocks damaged at a byte drawn at random"
      $ forM_
        [ (AnyFixture bitcoinRegtest, 130),
          (AnyFixture bitcoinRegtest, 131),
          (AnyFixture bitcoinRegtest, 209),
          (AnyFixture cashRegtest, 119)
        ]
      $ \(AnyFixture fixture, height) ->
        beforeAll (loadRestChain fixture) $
          modifyMaxSuccess (const 200) $
            it ("gives block " <> show height <> " of " <> fixture.folder <> " with a damage of its bytes or of its spent outputs the answer of the walk in Haskell") $ \rest ->
              let hash = hashOfHeight rest height
                  scanned = scannedOf rest hash
                  spent = rest.spent Map.! hash
                  kinds = addressKinds fixture.network
               in forAll (oneof [(True,) <$> damageOf scanned.bytes, (False,) <$> damageOf spent]) $ \(inBlock, (damage, damaged)) ->
                    counterexample damage $
                      uncurry (===) $
                        if inBlock
                          then bothWalks kinds (withBytes damaged scanned) spent
                          else bothWalks kinds scanned damaged
  where
    btc = addressKinds bitcoinRegtest.network
    blockOf rest height = rest.blocks Map.! hashOfHeight rest height
    spentOf' rest height = rest.spent Map.! hashOfHeight rest height
    checkOf rest height = checkBlock btc (hashOfHeight rest height) (blockOf rest height) (spentOf' rest height)
    block121 = (`checkOf` 121) <$> loadRestChain bitcoinRegtest
    changeLastByte bytes = BS.init bytes <> BS.singleton (BS.last bytes + 1)
    -- Block 121 of Bitcoin Core, checked with its spent outputs changed
    spentOf121 change = do
      rest <- loadRestChain bitcoinRegtest
      pure (fmap (.hash) (checkSpent btc (scannedOf rest (hashOfHeight rest 121)) (change (spentOf' rest 121))))
    -- The same block, with its bytes changed after their scan
    bytesOf121 change = do
      rest <- loadRestChain bitcoinRegtest
      let scanned = scannedOf rest (hashOfHeight rest 121)
      pure (fmap (.hash) (checkSpent btc (withBytes (change scanned.bytes) scanned) (spentOf' rest 121)))
    setByte at byte bytes = BS.take at bytes <> BS.singleton byte <> BS.drop (at + 1) bytes

-- | The fixture of a node of any network: a list holds those of both chains.
data AnyFixture = forall n. AnyFixture (Fixture n)

-- | The amount, the address key, whether it holds tokens and the script
-- field of each output that the blocks of the main chain at these heights
-- spend, in order, from the recorded answers of the node.
spentOf :: Fixture n -> [Int] -> IO [(Word64, Maybe AddressKey, Bool, ByteString)]
spentOf fixture heights = do
  rest <- loadRestChain fixture
  pure . concat $
    [ [(output.value, output.key, output.tokens, BS.take output.scriptSize (BS.drop output.scriptAt answer)) | output <- VS.toList outputs]
    | height <- heights,
      let answer = rest.spent Map.! hashOfHeight rest height
          outputs = either error snd (spentOutputs (addressKinds fixture.network) answer)
    ]

-- | What a walk gives of a block, for a comparison of two walks: every
-- record as a value, every record as the bytes that other code of wallet
-- mode reads, and where the records of each transaction start. The other
-- fields of a checked block are the arguments of the walk.
type Walked = (VS.Vector BlockOutput, VS.Vector BlockInput, VS.Vector Word8, VS.Vector Word8, VU.Vector Int, VU.Vector Int)

-- | What a walk gives of a block: 'Walked'.
walked :: CheckedBlock -> Walked
walked block = (block.outputs, block.inputs, VS.unsafeCast block.outputs, VS.unsafeCast block.inputs, block.outputStarts, block.inputStarts)

-- | The answers of the walk in C ('checkSpent') and of the walk in
-- Haskell for a block and its spent outputs.
bothWalks :: AddressKinds -> ScannedBlock -> ByteString -> (Either BlockFailure Walked, Either BlockFailure Walked)
bothWalks kinds scanned spent = (walked <$> checkSpent kinds scanned spent, walked <$> Reference.checkSpent kinds scanned spent)

-- | The spent outputs that 'spentOutputs' gives, as values and as bytes.
spentFacts :: (VU.Vector Int, VS.Vector BlockOutput) -> (VU.Vector Int, VS.Vector BlockOutput, VS.Vector Word8)
spentFacts (counts, outputs) = (counts, outputs, VS.unsafeCast outputs)

-- | The block of a recorded chain with this hash, whose bytes pass
-- 'checkBytes'.
scannedOf :: RestChain n -> BlockHash -> ScannedBlock
scannedOf rest hash = either (error . describeBlockFailure) id (checkBytes hash (rest.blocks Map.! hash))

-- | A block with other bytes than those that it was scanned from.
withBytes :: ByteString -> ScannedBlock -> ScannedBlock
withBytes bytes scanned = ScannedBlock {hash = scanned.hash, header = scanned.header, bytes, scan = scanned.scan}

-- | A property of the block of these answers, which the checks of its
-- bytes must take.
withScan :: BlockHash -> ByteString -> (ScannedBlock -> Property) -> Property
withScan hash bytes check = either (\failure -> counterexample (describeBlockFailure failure) False) check (checkBytes hash bytes)

-- | A refusal of the walk in C, without the place that it names: its
-- constructor and its words.
walkRefusal :: BlockFailure -> Maybe String
walkRefusal = \case
  SpentUnreadable why -> Just ("SpentUnreadable " <> why)
  TxUnreadable _ why -> Just ("TxUnreadable " <> why)
  _ -> Nothing

-- | The damages of bytes at a place, each with its name: cut there; the
-- byte with its low bit or its high bit changed; the byte set to 0, to
-- 252, or to the first byte of a compact size of 3, 5 or 9 bytes; the
-- byte written as a compact size of 3 or of 5 bytes, a longer form than
-- its shortest; and a byte of 0 put before it. On a count or a size, they
-- make another count, a script longer than what is left, a number in a
-- longer form, bytes cut or bytes added.
damagesAt :: ByteString -> Int -> [(String, ByteString)]
damagesAt bytes at =
  [ ("cut at byte " <> show at, kept),
    ("byte " <> show at <> " with its low bit changed", changed at 0x01 bytes),
    ("byte " <> show at <> " with its high bit changed", changed at 0x80 bytes)
  ]
    <> [("byte " <> show at <> " set to " <> show new, with [new]) | new <- [0x00, 0xfc, 0xfd, 0xfe, 0xff]]
    <> [ ("byte " <> show at <> " as a compact size of 3 bytes", with [0xfd, byte, 0]),
         ("byte " <> show at <> " as a compact size of 5 bytes", with [0xfe, byte, 0, 0, 0]),
         ("a byte put before byte " <> show at, with [0, byte])
       ]
  where
    byte = BS.index bytes at
    kept = BS.take at bytes
    with new = kept <> BS.pack new <> BS.drop (at + 1) bytes

-- | Every damage of 'damagesAt' at every byte, and a byte added after the
-- last.
everyDamage :: ByteString -> [(String, ByteString)]
everyDamage bytes = ("a byte added at the end", BS.snoc bytes 0) : concatMap (damagesAt bytes) [0 .. BS.length bytes - 1]

-- | One damage of 'everyDamage', drawn at random.
damageOf :: ByteString -> Gen (String, ByteString)
damageOf bytes
  | BS.null bytes = pure ("a byte added at the end", BS.singleton 0)
  | otherwise = frequency [(1, pure ("a byte added at the end", BS.snoc bytes 0)), (20, chooseInt (0, BS.length bytes - 1) >>= elements . damagesAt bytes)]

-- | Blocks 121 and 125 of Bitcoin Core with each damage of each byte of
-- their bytes and of their spent outputs, block 118 of Bitcoin Cash Node
-- with each damage of its spent outputs, and the answers of both walks.
-- Block 121 has no witness and an @OP_RETURN@ output, 125 spends bare
-- multisig, @OP_TRUE@, an anchor, a witness program of version 2 and an
-- empty script, and 118 spends outputs with tokens (the @README.md@ of
-- each fixture). The larger blocks are damaged at random.
damagedSmallBlocks :: IO [(Int, String, Either BlockFailure Walked, Either BlockFailure Walked)]
damagedSmallBlocks = do
  core <- loadRestChain bitcoinRegtest
  cash <- loadRestChain cashRegtest
  pure (damagesOf core 121 True <> damagesOf core 125 True <> damagesOf cash 118 False)

-- | Block of a height of a chain with each damage of its bytes, when asked,
-- then with each damage of its spent outputs, and the answers of both walks.
damagesOf :: RestChain n -> Int -> Bool -> [(Int, String, Either BlockFailure Walked, Either BlockFailure Walked)]
damagesOf rest height ofBlock =
  [ (height, damage, new, reference)
  | let hash = hashOfHeight rest height
        scanned = scannedOf rest hash
        spent = rest.spent Map.! hash
        kinds = addressKinds rest.fixture.network,
    (damage, (new, reference)) <-
      [ ("block: " <> name, bothWalks kinds (withBytes damaged scanned) spent)
      | ofBlock,
        (name, damaged) <- everyDamage scanned.bytes
      ]
        <> [("spent: " <> name, bothWalks kinds scanned damaged) | (name, damaged) <- everyDamage spent]
  ]

-- | A block of 1 to 10 transactions of the generators of haskoin-core,
-- whose outputs have script fields of every kind, and its spent outputs:
-- for each input after the coinbase, an output of any amount with a
-- script field of every kind. A field has 65,536 bytes or more now and
-- then, so that its size takes 5 bytes; the token prefixes of the fields
-- have commitments of 253 bytes or more, whose sizes take 3. The answers
-- of a node for it: its hash, its bytes and its spent outputs.
restBlock :: Gen (BlockHash, ByteString, ByteString)
restBlock = do
  count <- chooseInt (1, 10)
  txs <- vectorOf count (arbitraryTx @'Btc >>= withFields)
  spent <- forM [input.outpoint | tx <- drop 1 txs, input <- tx.inputs] $ \outpoint ->
    (outpoint,) <$> (TxOut . Satoshi <$> arbitrary <*> field)
  prev <- arbitraryBlockHash
  nonce <- arbitrary
  pure (madeAnswers (Map.fromList spent) prev nonce txs)
  where
    -- About one block in ten has a field of 65,536 bytes or more
    field = frequency [(300, anyField), (1, chooseInt (65536, 66000) >>= ScriptFields.bytes)]
    withFields tx = do
      outputs <- forM tx.outputs $ \output -> TxOut output.value <$> field
      pure Tx {version = tx.version, inputs = tx.inputs, outputs, witness = tx.witness, locktime = tx.locktime}
