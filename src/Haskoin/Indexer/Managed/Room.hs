{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE NoFieldSelectors #-}

-- |
-- Module      : Haskoin.Indexer.Managed.Room
-- Copyright   : (c) Haskoin Developers
-- License     : MIT
-- Stability   : experimental
-- Portability : POSIX
--
-- The room on the drive that a node of the indexer and its index need,
-- asked before the node downloads anything.
--
-- == The problem
--
-- A node of mainnet downloads 900 GB over hours or days on Bitcoin, and
-- 250 GB on Bitcoin Cash. On a drive that
-- is too small, it stops when the drive is full, and the user has
-- waited for nothing. The first build then needs room of its own.
--
-- == The design
--
-- 'needOf' gives, for a network, the room that its node and the first
-- build of its index took on the dates given, as measured. The chain
-- only grows, so they are the least that a later start needs: a drive
-- with less is refused for certain, and a drive with a little more may
-- still fill up. 'shortOf' compares them with the room of the drives of
-- the two folders, which may be one drive. The indexer asks only before
-- the first start of its node: later, the node holds part of the chain
-- already.
--
-- Wallet mode checks the same way, with the room of its pruned node and
-- of the wallet index ('walletShortOf'), measured or estimated in
-- "Haskoin.Indexer.Networks"; with a node that the user runs, the room of
-- the wallet index alone ('walletIndexShortOf').
--
-- Each check gives a t'Short': the folder whose drive lacks room, what
-- needs it, the bytes free and needed, and the sentence of the indexer,
-- so that a program that embeds the indexer can write its own. The
-- functions that end in @Of@ give the sentence alone.
module Haskoin.Indexer.Managed.Room
  ( Need (..),
    needOf,
    Drives (..),
    Short (..),
    ShortFor (..),
    shortage,
    walletShortage,
    walletIndexShortage,
    shortOf,
    walletShortOf,
    walletIndexShortOf,
  )
where

import Data.Word (Word64)
import Haskoin.Indexer.Audience (Audience (..), byAudience)
import Haskoin.Indexer.Networks (Need (..), NetworkFacts (..), OwnNode (..), WalletNode (..), factsOf)
import Haskoin.Network.Data (Network)

-- | The room that a network took, as measured: see the head of the
-- module, and the measures in "Haskoin.Indexer.Networks".
needOf :: Network n -> Need
needOf network = (factsOf network).ownNode.room

-- | The room that is free for the two folders, in bytes.
data Drives = Drives
  { -- | on the drive of the data folder of the node
    node :: !Word64,
    -- | on the drive of the folder of the index
    index :: !Word64,
    -- | whether the two are one drive
    same :: !Bool
  }
  deriving (Eq, Show)

-- | A drive with too little room for a first start: see the head of the
-- module.
data Short = Short
  { -- | the folder whose drive lacks room
    folder :: !FilePath,
    -- | what needs the room there
    for :: !ShortFor,
    -- | the bytes free on the drive
    free :: !Word64,
    -- | the bytes that the start needs there at least
    needed :: !Word64,
    -- | the sentence of the indexer that refuses the start
    sentence :: !String
  }
  deriving (Eq, Show)

-- | What needs the room of a drive that has too little.
data ShortFor
  = -- | the node and the index, whose folders are on one drive
    NodeAndIndex
  | -- | the node
    NodeOnly
  | -- | the index
    IndexOnly
  deriving (Eq, Show)

-- | The drive that lacks room for a first start, given the two folders,
-- or 'Nothing' when the drives have the room of 'needOf'. In the words
-- of the program, which alone builds a whole index.
shortage :: Network n -> FilePath -> FilePath -> Drives -> Maybe Short
shortage network = shortFor ProgramUser "the first build of the index" network (needOf network)

-- | The drive that lacks room for the first start of wallet mode with
-- the node that the indexer runs, as 'shortage' finds it, with the room
-- of the pruned node and of the wallet index, for a reader.
walletShortage :: Audience -> Network n -> FilePath -> FilePath -> Drives -> Maybe Short
walletShortage audience network = shortFor audience "the wallet index" network (factsOf network).walletNode.room

-- | The drive that lacks room for the first start of wallet mode with a
-- node that the user runs, given the folder of the index and the bytes
-- free on its drive.
walletIndexShortage :: Network n -> FilePath -> Word64 -> Maybe Short
walletIndexShortage network indexFolder free
  | gb free < need = Just (Short indexFolder IndexOnly free (bytes need) ("The drive of " <> indexFolder <> " has " <> show (gb free) <> " GB free, and the wallet index needs " <> show need <> " GB there or more. Free some room, or give a folder on another drive with --dir."))
  | otherwise = Nothing
  where
    need = (factsOf network).walletNode.room.build

-- | The sentence of 'shortage'.
shortOf :: Network n -> FilePath -> FilePath -> Drives -> Maybe String
shortOf network nodeFolder indexFolder drives = (.sentence) <$> shortage network nodeFolder indexFolder drives

-- | The sentence of 'walletShortage'.
walletShortOf :: Audience -> Network n -> FilePath -> FilePath -> Drives -> Maybe String
walletShortOf audience network nodeFolder indexFolder drives = (.sentence) <$> walletShortage audience network nodeFolder indexFolder drives

-- | The sentence of 'walletIndexShortage'.
walletIndexShortOf :: Network n -> FilePath -> Word64 -> Maybe String
walletIndexShortOf network indexFolder free = (.sentence) <$> walletIndexShortage network indexFolder free

-- | 'shortage', given the reader, what the folder of the index holds, in
-- a few words, and the room needed.
shortFor :: Audience -> String -> Network n -> Need -> FilePath -> FilePath -> Drives -> Maybe Short
shortFor audience what network need nodeFolder indexFolder drives
  | drives.same,
    gb drives.node < need.node + need.build =
      Just . Short nodeFolder NodeAndIndex drives.node (bytes (need.node + need.build)) $
        "The drive of " <> nodeFolder <> " has " <> show (gb drives.node) <> " GB free. The node of " <> network.name <> " needs " <> show need.node <> " GB there or more, and " <> what <> " " <> show need.build <> " GB: " <> show (need.node + need.build) <> " GB in all. " <> advice
  | gb drives.node < need.node =
      Just . Short nodeFolder NodeOnly drives.node (bytes need.node) $
        "The drive of " <> nodeFolder <> " has " <> show (gb drives.node) <> " GB free, and the node of " <> network.name <> " needs " <> show need.node <> " GB there or more. " <> advice
  | not drives.same,
    gb drives.index < need.build =
      Just . Short indexFolder IndexOnly drives.index (bytes need.build) $
        "The drive of " <> indexFolder <> " has " <> show (gb drives.index) <> " GB free, and " <> what <> " needs " <> show need.build <> " GB there or more. " <> advice
  | otherwise = Nothing
  where
    -- A program that embeds the indexer chooses the folders itself
    advice = byAudience audience "Free some room, or give folders on other drives with --node-data and --dir." "Free some room on that drive."

-- | Whole gigabytes in bytes.
bytes :: Word64 -> Word64
bytes whole = whole * 1000000000

-- | Bytes in whole gigabytes, rounded down.
gb :: Word64 -> Word64
gb count = count `div` 1000000000
