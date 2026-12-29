{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE NoFieldSelectors #-}

-- |
-- Module      : Haskoin.Indexer.Wallet.Derive
-- Copyright   : (c) Haskoin Developers
-- License     : MIT
-- Stability   : experimental
-- Portability : POSIX
--
-- The addresses of a chain of an account: the output script of each
-- index, and its address key.
--
-- == The problem
--
-- Wallet mode watches the addresses of each chain from index 0 to 100,000
-- past the last one used (its window). It finds them in the
-- blocks by their address key, the 12 bytes that the whole index names an
-- address with ("Haskoin.Indexer.Scan.AddressKey"). If wallet mode
-- computed that key in another way, an address of the wallet could be
-- missed, and its history with it.
--
-- == The design
--
-- The script of index @i@ is the one of the address that haskoin-core
-- gives the key @i@ of the chain, for the type of the account: the key is
-- derived with 'pubSubKey', the address with 'xPubAddr', 'xPubWitnessAddr'
-- or, for a nested SegWit address, 'payToScriptAddress' of the witness
-- output of the key, and its script with 'addressToScriptBS'. The address
-- key is 'addressKey' of the whole index, as it is: one function computes
-- the key everywhere.
--
-- The nested SegWit address is not asked of @xPubCompatWitnessAddr@, which
-- wants the network since haskoin-core 4 and gives no address where the
-- network has no SegWit: a chain is derived the same way on every network,
-- and the reader of the descriptors is the one place that refuses a SegWit
-- account on Bitcoin Cash ("Haskoin.Indexer.Wallet.Descriptor").
--
-- An index gives nothing when BIP 32 gives no key there (once in 2^127),
-- as Bitcoin Core and @hw@ skip it, or when it has the hard bit: the
-- chains have 2^31 addresses.
--
-- Each address costs a derivation of an elliptic curve point: 20 µs on
-- one core, so a window of 100,001 addresses takes 2 s (section "The
-- wallet index" of @docs\/design\/wallet\/wallet-index.md@). 'addressKeys' gives the keys of a
-- range as a lazy list, so that its user keeps only what it stores. The
-- functions are pure: the chains of a wallet, or parts of one chain, can
-- be derived on several cores at once with the same code. A faster
-- derivation of its own would be a second one beside haskoin-core's,
-- which could differ from it.
module Haskoin.Indexer.Wallet.Derive
  ( chainScript,
    chainAddressKey,
    addressKeys,
  )
where

import Data.ByteString (ByteString)
import Haskoin.Address (Address, addressToScriptBS, payToScriptAddress)
import Haskoin.Crypto.Keys.Extended (KeyIndex, XPubKey, pathIndex, pubSubKey, xPubAddr, xPubKeyHash, xPubWitnessAddr)
import Haskoin.Indexer.Scan.AddressKey (AddressKey, addressKey, noKeySecret)
import Haskoin.Indexer.Wallet.Descriptor (Chain (..), ScriptType (..))
import Haskoin.Network.Constants (KnownNetwork)
import Haskoin.Network.Data (Net (..), Network)
import Haskoin.Script.Standard (ScriptOutput (..))
import Haskoin.Util (eitherToMaybe)

-- | The output script of an index of a chain, or 'Nothing' where the
-- chain has no key.
chainScript :: Chain -> KeyIndex -> Maybe ByteString
chainScript chain index = do
  step <- pathIndex index
  key <- eitherToMaybe (pubSubKey chain.key step)
  addressToScriptBS =<< address chain.script key
  where
    -- The script of an address is the same on every network: Bitcoin is
    -- named only because its type has the SegWit forms.
    address :: ScriptType -> XPubKey -> Maybe (Address 'Btc)
    address script key = case script of
      Pkh -> Just (xPubAddr key)
      Wpkh -> Just (xPubWitnessAddr key)
      ShWpkh -> eitherToMaybe (payToScriptAddress (PayWitnessPKHash (xPubKeyHash key)))

-- | The address key of an index of a chain on a network, or 'Nothing'
-- where the chain has no key.
chainAddressKey :: (KnownNetwork n) => Network n -> Chain -> KeyIndex -> Maybe AddressKey
chainAddressKey network chain index = addressKey noKeySecret network =<< chainScript chain index

-- | The address keys of the indexes of a range of a chain, the first and
-- the last included, each with its index, in the order of the indexes: a
-- lazy list, which costs memory only for what its user keeps.
addressKeys :: (KnownNetwork n) => Network n -> Chain -> KeyIndex -> KeyIndex -> [(KeyIndex, AddressKey)]
addressKeys network chain from to =
  [(index, key) | index <- [from .. min to 0x7fffffff], Just key <- [chainAddressKey network chain index]]
