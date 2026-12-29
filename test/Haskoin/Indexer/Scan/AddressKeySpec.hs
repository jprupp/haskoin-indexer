{-# LANGUAGE OverloadedStrings #-}

-- | The address key of a script as haskoin-core decides it, on scripts
-- written out and on the outputs of the regtest node.
module Haskoin.Indexer.Scan.AddressKeySpec (spec) where

import Control.Monad (replicateM)
import Data.ByteString qualified as BS
import Data.ByteString.Short (toShort)
import Data.List (nub)
import Data.Maybe (fromJust, isJust)
import Haskoin.Address (Address, scriptToAddressBS)
import Haskoin.Indexer.Hex (hex)
import Haskoin.Indexer.RegtestAddresses (namedAs)
import Haskoin.Indexer.Scan.AddressKey
import Haskoin.Indexer.Scan.KeyCases
import Haskoin.Network.Constants (KnownNetwork, SomeNetwork (..), allNets, btc)
import Haskoin.Network.Data (Network)
import Haskoin.Util.Arbitrary.Address (arbitraryAddress)
import Test.Hspec
import Test.Hspec.QuickCheck (modifyMaxSuccess, prop)
import Test.QuickCheck (Gen, elements, forAll, (===))

spec :: Spec
spec = do
  describe "addressKey" $ keysOfExamples (addressKey noKeySecret)
  describe "keyOfAddress" $ do
    -- The first 12 bytes of the SHA-256 of the script of the address, as
    -- Python's hashlib gives them
    it "gives an address of a public key hash the key of its script 76a914...88ac" $
      keyOfAddress noKeySecret (namedAs btc "1BpEi6DfDAUFd7GtittLSdBeYJvcoaVggu") `shouldBe` Just (AddressKey (toShort (hex "934ca89c56a6d97fa89a0015")))
    it "gives a SegWit address the key of its script 0014..." $
      keyOfAddress noKeySecret (namedAs btc "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4") `shouldBe` Just (AddressKey (toShort (hex "8838f796bf4970b148779c05")))
    modifyMaxSuccess (const 1000) . prop "gives any address of any network the key of its output script, and none to an address without one" $
      forAll (elements allNets) $ \(SomeNetwork network) ->
        forAll (addressIn network) $ \address ->
          forAll keySecrets $ \secret ->
            keyOfAddress secret address === (scriptKey secret <$> addressScript address)
  describe "the secret of the keys" $ do
    -- The SHA-256 of the secret, then the script, from Python's hashlib
    it "goes in front of the script in the hash" $
      scriptKey (secretOf [0 .. 15]) (hex "0014751e76e8199196d454941c45d1b3a323f1433bd6")
        `shouldBe` AddressKey (toShort (hex "85dccb45cb97922afbf816d7"))
    it "is 16 bytes, or none" $
      [n | n <- [0 .. 40], isJust (keySecretFromBytes (BS.replicate n 7))] `shouldBe` [0, keySecretSize]
    it "is another one each time a new one is made" $ do
      secrets <- replicateM 4 newKeySecret
      map (BS.length . keySecretBytes) secrets `shouldBe` replicate 4 keySecretSize
      length (nub secrets) `shouldBe` 4
    it "is not shown" $
      show (secretOf [0 .. 15]) `shouldBe` show (secretOf [16 .. 31])
  describe "addressScript" $
    -- The answers name the owner of an output by the address of the question
    modifyMaxSuccess (const 1000) . prop "gives an address of any network a script whose address is that address" $
      forAll (elements allNets) $ \(SomeNetwork network) ->
        forAll (addressIn network) $ \address ->
          maybe (Right address) scriptToAddressBS (addressScript address) === Right address
  where
    addressIn :: (KnownNetwork n) => Network n -> Gen (Address n)
    addressIn _ = arbitraryAddress
    secretOf = fromJust . keySecretFromBytes . BS.pack
