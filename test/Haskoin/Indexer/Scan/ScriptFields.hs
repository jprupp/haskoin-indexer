{-# LANGUAGE OverloadedRecordDot #-}

-- | Script fields made at random, for the properties that hold code in C
-- that reads them to its definition in Haskell: the address key of the
-- scanner kernel against haskoin-core, and the walk of a block of wallet
-- mode against its walk in Haskell. Scripts of every kind that has an
-- address on some network, scripts one step away from one, token
-- prefixes of Bitcoin Cash, and random bytes; and the two helpers that
-- they need, random bytes and a byte changed.
module Haskoin.Indexer.Scan.ScriptFields
  ( anyScript,
    anyField,
    tokenPrefix,
    withAddress,
    nearly,
    bytes,
    changed,
  )
where

import Data.Bits (xor, (.|.))
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.Bytewise (encode)
import Data.Word (Word8)
import Haskoin.Network.Common (VarInt (..))
import Haskoin.Network.Data (Net (..))
import Haskoin.Transaction.Common (Tx (..), TxOut (..))
import Haskoin.Util.Arbitrary.Transaction (arbitraryTx)
import Test.QuickCheck (Gen, arbitrary, choose, chooseInt, elements, frequency, oneof, vectorOf)

-- | A script of any kind: one that has an address on some network, one
-- that is one step away from such a script, a script of an output of the
-- generators of haskoin-core, or random bytes.
anyScript :: Gen ByteString
anyScript =
  frequency
    [ (3, withAddress),
      (6, withAddress >>= nearly),
      (1, (.script) <$> (arbitraryTx @'Btc >>= elements . (.outputs))),
      (1, chooseInt (0, 50) >>= bytes),
      -- A first byte that starts a kind of script, then random bytes
      (1, BS.cons <$> elements [0x00, 0x51, 0x60, 0x76, 0xa9, 0xaa, 0xef] <*> (elements [1, 3, 21, 22, 24, 33, 34] >>= bytes))
    ]

-- | A script field of Bitcoin Cash: a script of 'anyScript', or a token
-- prefix of any kind before a script, as it is, one step away, or cut at
-- any byte.
anyField :: Gen ByteString
anyField =
  frequency
    [ (1, anyScript),
      (2, withTokens),
      (2, withTokens >>= nearly),
      (1, withTokens >>= \field -> (`BS.take` field) <$> chooseInt (0, BS.length field))
    ]
  where
    withTokens = (<>) <$> tokenPrefix <*> frequency [(4, withAddress), (1, anyScript)]

-- | A valid token prefix of Bitcoin Cash: the byte ef, a category, the
-- flags, a commitment of 1 to 40 bytes or of 253 to 300 bytes when it has
-- one, and an amount of each size of compact size up to 2^63 - 1 when it
-- has one. The prefix has an NFT, an amount or both.
tokenPrefix :: Gen ByteString
tokenPrefix = do
  category <- bytes 32
  nft <- arbitrary
  capability <- if nft then choose (0, 2) else pure 0
  commitment <- if nft then oneof [pure BS.empty, chooseInt (1, 40) >>= bytes, chooseInt (253, 300) >>= bytes] else pure BS.empty
  amount <- oneof ([pure 0 | nft] <> [choose (1, 252), choose (253, 0xffff), choose (0x10000, 0xffffffff), choose (0x100000000, 0x7fffffffffffffff)])
  let flags = (if BS.null commitment then 0 else 0x40) .|. (if nft then 0x20 else 0) .|. (if amount > 0 then 0x10 else 0) .|. capability :: Word8
      compact = encode . VarInt
  pure $
    BS.singleton 0xef
      <> category
      <> BS.singleton flags
      <> (if BS.null commitment then BS.empty else compact (fromIntegral (BS.length commitment)) <> commitment)
      <> (if amount > 0 then compact amount else BS.empty)

-- | A script that has an address on Bitcoin or on Bitcoin Cash: a key
-- hash, a script hash of 20 or of 32 bytes, or a witness program of
-- version 0 to 16.
withAddress :: Gen ByteString
withAddress =
  oneof
    [ (\hash -> BS.pack [0x76, 0xa9, 20] <> hash <> BS.pack [0x88, 0xac]) <$> bytes 20,
      (\hash -> BS.pack [0xa9, 20] <> hash <> BS.singleton 0x87) <$> bytes 20,
      (\hash -> BS.pack [0xaa, 32] <> hash <> BS.singleton 0x87) <$> bytes 32,
      program 0x00 <$> (elements [20, 32] >>= bytes),
      program <$> choose (0x51, 0x60) <*> (chooseInt (2, 40) >>= bytes),
      pure (BS.pack [0x51, 0x02, 0x4e, 0x73])
    ]
  where
    program version pushed = BS.pack [version, fromIntegral (BS.length pushed)] <> pushed

-- | A script that is one step away from this one: a byte changed, a byte
-- taken off or put in at any place, a program of another size or of
-- another version, or the same script.
nearly :: ByteString -> Gen ByteString
nearly script =
  oneof
    [ do
        at <- chooseInt (0, BS.length script - 1)
        change <- oneof [elements [0x01, 0x80, 0xff], choose (1, 255)]
        pure (changed at change script),
      do
        at <- chooseInt (0, BS.length script - 1)
        pure (BS.take at script <> BS.drop (at + 1) script),
      do
        at <- chooseInt (0, BS.length script)
        byte <- arbitrary
        pure (BS.take at script <> BS.singleton byte <> BS.drop at script),
      -- A witness program of any size from 0 to 75 bytes, after any byte
      -- that pushes a small number or is beside one
      do
        version <- elements [0x00, 0x4f, 0x50, 0x51, 0x52, 0x60, 0x61]
        size <- chooseInt (0, 75)
        pushed <- bytes size
        pure (BS.pack [version, fromIntegral size] <> pushed),
      pure script
    ]

-- | This count of random bytes.
bytes :: Int -> Gen ByteString
bytes count = BS.pack <$> vectorOf count arbitrary

-- | Bytes with the byte at this place combined by exclusive or with a
-- change.
changed :: Int -> Word8 -> ByteString -> ByteString
changed at change whole = BS.take at whole <> BS.singleton (BS.index whole at `xor` change) <> BS.drop (at + 1) whole
