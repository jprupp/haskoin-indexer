{-# LANGUAGE OverloadedStrings #-}

-- | The text of addresses against the vectors of BIP 173 and BIP 350, the
-- examples of the tests of haskoin-core, and the text that haskoin-core
-- gives for any address on any network.
module Haskoin.Indexer.Web.AddressTextSpec (spec) where

import Data.ByteString.Builder (toLazyByteString)
import Data.Maybe (fromJust)
import Data.Persist (decode)
import Data.Text.Encoding (encodeUtf8)
import Haskoin.Address
  ( Address,
    addrToText,
    pubKeyAddress,
    scriptAddress,
    witnessAddress,
    witnessPubKeyAddress,
    witnessScriptAddress,
  )
import Haskoin.Crypto.Hash (Hash160, Hash256)
import Haskoin.Indexer.Hex (hex)
import Haskoin.Indexer.StoreValues (leadingZeros, networks)
import Haskoin.Indexer.Web.AddressText (addressJson, addressJsonBytes, addressText)
import Haskoin.Network.Constants (KnownNetwork, SomeNetwork (..), bchTest4, btc, btcRegTest, btcTest4)
import Haskoin.Util.Arbitrary.Address (arbitraryAddress)
import Test.Hspec
import Test.Hspec.QuickCheck (modifyMaxSuccess, prop)
import Test.QuickCheck (Gen, elements, forAll, oneof, (===))

spec :: Spec
spec = do
  describe "addressText" $ do
    it "writes the hash of a public key in Base58, with the version byte 00 of mainnet" $
      addressText btc (pubKeyAddress hash20) `shouldBe` Just "1BpEi6DfDAUFd7GtittLSdBeYJvcoaVggu"
    it "writes the hash of a script in Base58, with the version byte 05 of mainnet" $
      addressText btc (scriptAddress hash20) `shouldBe` Just "3CWFddi6m4ndiGyKqzYvsFYagqDLPVMTzC"
    it "writes a 1 for each zero byte at the start: the version 00 and a hash of 20 zero bytes are 21 of them" $
      addressText btc (pubKeyAddress zeroHash) `shouldBe` Just "1111111111111111111114oLvT2"
    it "writes the version byte of testnet4 for a public key" $
      addressText btcTest4 (pubKeyAddress hash20) `shouldBe` Just "mrLC19Je2BuWQDkWSTriGYPyQJXKkkBmCx"
    it "writes the version byte of regtest for a script" $
      addressText btcRegTest (scriptAddress hash20) `shouldBe` Just "2N44ThNe8NXHyv4bsX8AoVCXquBRW94Ls7W"
    it "writes the witness of a public key hash in Bech32" $
      addressText btc (witnessPubKeyAddress hash20) `shouldBe` Just "bc1qw6syq5aa5z5ghkj3w7ux59wrk204txrn9k4rmm"
    it "writes the witness of a script hash in Bech32: BIP 173" $
      addressText btc (witnessScriptAddress hash32) `shouldBe` Just "bc1qrp33g0q5c5txsp9arysrx4k6zdkfs4nce4xj0gdcccefvpysxf3qccfmv3"
    it "writes the part bcrt of regtest" $
      addressText btcRegTest (witnessPubKeyAddress hash20) `shouldBe` Just "bcrt1qw6syq5aa5z5ghkj3w7ux59wrk204txrndehahp"
    it "writes a Taproot output in Bech32m: BIP 350" $
      addressText btc (witness 1 "79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798") `shouldBe` Just "bc1p0xlxvlhemja6c4dqv22uapctqupfhlxm9h8z3k2e72q4k9hcz7vqzk5jj0"
    it "writes version 16 with a program of 2 bytes: BIP 350" $
      addressText btc (witness 16 "751e") `shouldBe` Just "bc1sw50qgdz25j"
    it "writes version 2 with a program of 16 bytes: BIP 350" $
      addressText btc (witness 2 "751e76e8199196d454941c45d1b3a323") `shouldBe` Just "bc1zw508d6qejxtdg4y5r3zarvaryvaxxpcs"
    it "writes version 1 with a program of 40 bytes, the longest: BIP 350" $
      addressText btc (witness 1 "751e76e8199196d454941c45d1b3a323f1433bd6751e76e8199196d454941c45d1b3a323f1433bd6")
        `shouldBe` Just "bc1pw508d6qejxtdg4y5r3zarvary0c5xw7kw508d6qejxtdg4y5r3zarvary0c5xw7kt5nd6y"
    it "writes the CashAddr of a network of Bitcoin Cash" $
      addressText bchTest4 (pubKeyAddress hash20) `shouldBe` Just "bchtest:qpm2qsznhks23z7629mms6s4cwef74vcwvqcw003ap"
    it "has no text for a SegWit address on a network of Bitcoin Cash" $
      -- Address 'Bch has no SegWit constructor in haskoin-core 5
      pendingWith unwritable
    it "has no text for the hash of a script of 32 bytes on Bitcoin" $
      -- Address 'Btc has no constructor for a script of 32 bytes in haskoin-core 5
      pendingWith unwritable
    modifyMaxSuccess (const 5000) . prop "gives the text of haskoin-core for any address on any network" $
      forAll (elements networks) $ \(SomeNetwork network) ->
        forAll anyAddress $ \address ->
          addressText network address === Just (encodeUtf8 (addrToText address))

  describe "addressJson" $ do
    it "writes the text between quotes" $
      toLazyByteString (addressJson btc (pubKeyAddress hash20)) `shouldBe` "\"1BpEi6DfDAUFd7GtittLSdBeYJvcoaVggu\""
    it "fails for an address that the network has no text for, as haskoin-core does" $
      pendingWith unwritable

  describe "addressJsonBytes" $ do
    it "writes an address in Base58 between quotes" $
      addressJsonBytes btc (pubKeyAddress hash20) `shouldBe` "\"1BpEi6DfDAUFd7GtittLSdBeYJvcoaVggu\""
    it "writes the CashAddr of haskoin-core between quotes" $
      addressJsonBytes bchTest4 (pubKeyAddress hash20) `shouldBe` "\"bchtest:qpm2qsznhks23z7629mms6s4cwef74vcwvqcw003ap\""
    it "fails for an address that the network has no text for, as haskoin-core does" $
      pendingWith unwritable
    modifyMaxSuccess (const 5000) . prop "gives the text of haskoin-core between quotes for any address that has one" $
      forAll (elements networks) $ \(SomeNetwork network) ->
        forAll anyAddress $ \address ->
          addressJsonBytes network address === "\"" <> encodeUtf8 (addrToText address) <> "\""
  where
    -- The hashes of the tests of haskoin-core: the second is the SHA-256
    -- behind the P2WSH vector of BIP 173
    hash20 = fromJust (decodeHash "76a04053bda0a88bda5177b86a15c3b29f559873") :: Hash160
    hash32 = fromJust (decodeHash "1863143c14c5166804bd19203356da136c985678cd4d27a1b8c6329604903262") :: Hash256
    zeroHash = fromJust (decodeHash "0000000000000000000000000000000000000000") :: Hash160
    decodeHash text = either (const Nothing) Just (decode (hex text))
    witness version program = fromJust (witnessAddress version (hex program))
    -- haskoin-core 5 gives an address the type of its network: a SegWit
    -- address of Bitcoin Cash, or a script of 32 bytes of Bitcoin, is not
    -- a value any more, so the tests of such addresses cannot be written
    unwritable = "haskoin-core 5: the type of an address says its chain, and this address is not a value of it"

-- | Any address of haskoin-core on a network: of Bitcoin or of Bitcoin
-- Cash, as the network is, or a hash that starts with zero bytes.
anyAddress :: (KnownNetwork n) => Gen (Address n)
anyAddress = oneof [arbitraryAddress, pubKeyAddress <$> leadingZeros, scriptAddress <$> leadingZeros]
