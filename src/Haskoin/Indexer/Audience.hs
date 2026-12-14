{-# LANGUAGE OverloadedRecordDot #-}

-- |
-- Module      : Haskoin.Indexer.Audience
-- Copyright   : (c) Haskoin Developers
-- License     : MIT
-- Stability   : experimental
-- Portability : POSIX
--
-- Who reads the sentences of the indexer, which decides how a sentence
-- names what the user can do.
--
-- == The problem
--
-- Many sentences of the indexer end with a remedy: "give another folder
-- with --dir", "give its program with --bitcoind PATH". The user of the
-- program @haskoin-indexer@ types these options. The user of a program
-- that embeds the indexer ("Haskoin.Indexer.Embedded"), such as hw,
-- cannot: hw gives the folders, the program of the node and the accounts
-- itself, and its user knows none of the options of @haskoin-indexer@.
--
-- == The design
--
-- The run is told who reads its lines
-- ('Haskoin.Indexer.Run.Caller.Tell'), and each sentence that names an
-- option takes the t'Audience': the program's words for 'ProgramUser',
-- word for word what the program has always said, and words without an
-- option for 'EmbeddingUser'. A sentence that names no option takes no
-- t'Audience'.
--
-- The words for an embedding are the indexer's own, not the caller's:
-- what the caller's user can do about a folder, a program or a node is
-- the caller's affair, and a caller that wants its own sentence has the
-- data of each failure, a t'Haskoin.Indexer.Run.Failure.Failure'. The one
-- remedy that the caller words is the start of a new first sync
-- ('Haskoin.Indexer.Wallet.Node.Kind.newSyncAdvice'), which its user asks
-- for in its own way.
module Haskoin.Indexer.Audience
  ( Audience (..),
    byAudience,
    networkNamed,
  )
where

import Haskoin.Network.Data (Network (..))

-- | Who reads the sentences of a run.
data Audience
  = -- | the user of the program @haskoin-indexer@, who gives its options
    ProgramUser
  | -- | the user of a program that embeds the indexer, who cannot give
    -- the options of @haskoin-indexer@
    EmbeddingUser
  deriving (Eq, Show)

-- | The words of the program, or the words for a program that embeds
-- the indexer, which name no option.
byAudience :: Audience -> a -> a -> a
byAudience audience program embedding = case audience of
  ProgramUser -> program
  EmbeddingUser -> embedding

-- | How a sentence names the network of the run: by the option that
-- gives it (@--net btc@), or as @the network btc@.
networkNamed :: Audience -> Network -> String
networkNamed audience network = byAudience audience "--net " "the network " <> network.name
