-- |
-- Module      : Haskoin.Indexer.FasterBlocks
-- Copyright   : (c) Haskoin Developers
-- License     : MIT
-- Stability   : experimental
-- Portability : POSIX
--
-- Where a chain of Bitcoin Cash switched to one-minute blocks: what the
-- subsidy of a block answer and the age limit of @\/health@ follow from.
--
-- == The problem
--
-- The blocks of Bitcoin Cash are one minute apart from May 2027, and no
-- longer ten (CHIP-2025-03 \"Faster Blocks\", version 1.3.1). A block
-- then pays a tenth of the subsidy, and the halvings come at other
-- heights, so the subsidy of a block no longer follows from its height
-- alone. It follows from the height of the activation block of its
-- chain: the first block whose median time past is at or after the
-- activation time of the network. That block is still a ten-minute
-- block, and the one after it is the first one-minute block.
--
-- That height is no constant. It depends on the times of the blocks, so
-- two branches may switch at two heights, and a reorganisation around the
-- switch changes the subsidy of the blocks after it. The specification
-- lets a node write the height into its code only in a later release,
-- once the block is buried.
--
-- Two answers need it: the subsidy of each block of @\/block\/best@,
-- @\/block\/latest@ and @\/block\/heights@, and the report of
-- @\/health@, whose limit for the age of the best block is 90 minutes
-- once the next block is a one-minute block
-- ("Haskoin.Indexer.Web.Health").
--
-- == The design
--
-- The rule and the arithmetic are those of haskoin-core
-- ("Haskoin.Network.Ticks"), which Haskoin Store uses too:
-- 'Haskoin.Network.Ticks.fasterBlocksHeight' finds the height from the
-- times of the blocks, and 'Haskoin.Network.Ticks.blockSubsidy' gives
-- the subsidy of a block from it. Nothing of them is written again here.
--
-- This module says when the height is searched: once for each state of
-- the chain that the indexer gives to the questions, and never for a
-- question. The follower of each mode keeps the height in the value that
-- the questions read (@switched@ of t'Haskoin.Indexer.Layers.Layers' and
-- of the follower of wallet mode), next to the chain that it was found
-- from: an answer never joins the chain of one moment with the switch of
-- another, and a new branch gets its own.
--
-- A search ('chainSwitch') reads no time on Bitcoin, the times of 11
-- blocks on a chain that has not switched, and those of 11 blocks at
-- each step of a search by halves on a chain that has: about 230 on
-- mainnet. The whole index has the times in memory. Wallet mode reads
-- the older ones from a file, and gives a state for each block of a
-- first sync, so 230 reads for each block after the switch would slow it.
-- 'switchAfter' therefore keeps the height that the chain before had,
-- while the new chain still holds the activation block: the median time
-- past of a block follows from the times of that block and of the 10
-- below it, so every block up to a block that stays has the median time
-- past that it had, and the first one that reached the activation time
-- is the same. After the switch a new block then costs no read, and only
-- a reorganisation that takes the activation block away searches again.
--
-- == The alternatives
--
-- * A search for each block answered, as Haskoin Store does when it
--   imports a block: 100 searches for @\/block\/latest@.
-- * The height in the manifest of the index: the settled blocks do not
--   change, but the switch may be above them, and a search at each start
--   costs less than a change of the format.
-- * The node's own word (the field @ticks@ of its RPC answers, which the
--   specification recommends): no release has it yet, and the whole
--   index reads the node's files, not its answers.
module Haskoin.Indexer.FasterBlocks
  ( chainSwitch,
    switchAfter,
  )
where

import Data.Word (Word32)
import Haskoin.Block.Common (BlockHeight)
import Haskoin.Network.Data (Network)
import Haskoin.Network.Ticks (fasterBlocksHeight)

-- | The height of the activation block of a chain, or 'Nothing' for a
-- chain that has not switched to one-minute blocks, and always on
-- Bitcoin: given the network, the time of the block of the chain at each
-- height, from 0 to its best block, and the height of the best block. It
-- is 'fasterBlocksHeight' of haskoin-core, under the name that the
-- indexer searches a chain by; the head of the module gives its cost.
--
-- The times are read through an action, so that a chain in memory
-- ('Data.Functor.Identity.Identity', or 'Maybe' for a reader that may
-- lack a block) and a chain in a file are searched by one code.
chainSwitch :: (Monad m) => Network n -> (BlockHeight -> m Word32) -> BlockHeight -> m (Maybe BlockHeight)
chainSwitch = fasterBlocksHeight

-- | 'chainSwitch' for a chain that follows another one, given what
-- 'chainSwitch' gave for the chain before, and the height of the highest
-- block that both chains hold: the same height when the chain before had
-- switched at or below that block, with no read, and a search otherwise
-- (the head of the module says why this is sound). The reader and the
-- height of the best block are those of the new chain.
switchAfter ::
  (Monad m) =>
  Network n ->
  (BlockHeight -> m Word32) ->
  Maybe BlockHeight ->
  BlockHeight ->
  BlockHeight ->
  m (Maybe BlockHeight)
switchAfter network timeAt before kept best = case before of
  Just switched | switched <= kept -> pure before
  _ -> chainSwitch network timeAt best
