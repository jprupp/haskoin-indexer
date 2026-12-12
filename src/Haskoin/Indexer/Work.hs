{-# LANGUAGE OverloadedRecordDot #-}

-- |
-- Module      : Haskoin.Indexer.Work
-- Copyright   : (c) Haskoin Developers
-- License     : MIT
-- Stability   : experimental
-- Portability : POSIX
--
-- The work of a block header: what the indexer adds up along a chain to
-- know which of two chains of the node's files is the best one, and to
-- answer the field @work@ of a block.
--
-- haskoin-core gave it until its version 3 (@headerWork@ of
-- @Haskoin.Block.Headers@). Version 4 leaves the chain of headers and its
-- proof of work to a node, and keeps only the reader of the compact form
-- of a target ('decodeCompact'): the division is here, the one of the
-- nodes and of haskoin-core 3, so that the work of a chain, which the
-- file of the blocks keeps, is the number it always was.
module Haskoin.Indexer.Work
  ( headerWork,
  )
where

import Data.Bits (shiftL)
import Haskoin.Block.Common (BlockHeader (..), decodeCompact)

-- | The work of a header, from its target in compact form (the field
-- @bits@): 2^256 divided by the target plus one, the tries that a block
-- at that target takes on average. Bits that are negative, overflow or
-- are zero give no work. It is @GetBlockProof@ of @chain.cpp@, the same
-- in Bitcoin Core and Bitcoin Cash Node. Plain arithmetic: no header is
-- checked against its target, which the node did.
headerWork :: BlockHeader -> Integer
headerWork header
  | target <= 0 || over = 0
  | otherwise = (1 `shiftL` 256) `div` (target + 1)
  where
    (target, over) = decodeCompact header.bits
