{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE NoFieldSelectors #-}

-- |
-- Module      : Haskoin.Indexer.Run.Caller
-- Copyright   : (c) Haskoin Developers
-- License     : MIT
-- Stability   : experimental
-- Portability : POSIX
--
-- What the caller of a run of the indexer gives it: where its lines go,
-- a t'Tell', and who answers its questions, a t'Questions'.
--
-- == The problem
--
-- The run of the indexer says what it does, warns, logs what happens
-- while it serves, and asks the user before a first sync or a download.
-- The program writes these lines on its standard output and standard
-- error, and asks at its terminal. A program that embeds the indexer, as
-- hw, has no terminal to share: it writes the lines in its own log, and
-- asks its questions itself, before it calls the indexer.
--
-- == The design
--
-- The run never writes on a standard output or error, and never reads
-- the standard input: each line goes through t'Tell', and each question
-- through t'Questions'. The program gives the functions of its terminal,
-- which give a line up when the output does not take it (@app\/Lines.hs@),
-- so that its lines stay what they were, on the same streams. The rules
-- of each question stay in the library ("Haskoin.Indexer.Wallet.Mode.Question",
-- "Haskoin.Indexer.Managed.Choice"): the caller says only whether a person
-- can answer, whether the questions that may be answered in advance are,
-- and how a question is shown and its answer read. A caller with no
-- person to ask gives 'canAsk' as false, and the run then goes on where
-- the program goes on without a terminal, or ends with the failure that
-- says why it cannot.
module Haskoin.Indexer.Run.Caller
  ( Tell (..),
    Questions (..),
    askedAnswer,
  )
where

import Haskoin.Indexer.Audience (Audience)

-- | Where the lines of a run go, one whole line at a time. The run calls
-- them from any of its threads: each must take a line at any time, never
-- hold the run up for long, as the program gives a line up after a
-- second, and never throw. A line that threw in the action of a signal,
-- on a standard output whose reader had ended, left the program serving
-- with no signal left to stop it.
data Tell = Tell
  { -- | What the run does: its start, the build, the first sync, the
    -- download of its node, its stop. The program writes it on its
    -- standard output.
    said :: String -> IO (),
    -- | A warning of the start, or the sentence of a failure. The program
    -- writes it on its standard error.
    warned :: String -> IO (),
    -- | What happens while the indexer serves: the follower, the node,
    -- the requests. The program writes it on its standard error too.
    logged :: String -> IO (),
    -- | Who reads the lines: the program gives
    -- 'Haskoin.Indexer.Audience.ProgramUser', whose
    -- sentences name its options; a program that embeds the indexer
    -- gives 'Haskoin.Indexer.Audience.EmbeddingUser', whose sentences name none
    -- ("Haskoin.Indexer.Audience").
    audience :: Audience
  }

-- | Who answers the questions of a run.
data Questions = Questions
  { -- | Whether a person can answer a question now: for the program,
    -- whether its standard input is a terminal.
    canAsk :: IO Bool,
    -- | Whether the questions that may be answered in advance are
    -- answered yes: @--yes@ for the program
    -- ("Haskoin.Indexer.Wallet.Mode.Question").
    yes :: Bool,
    -- | Shows a question, whose last line waits for the answer, and reads
    -- the answer on that line: 'Nothing' when none comes, as when the
    -- input ends.
    ask :: String -> IO (Maybe String)
  }

-- | The answer to a question, the empty one when none comes: a no for a
-- question whose default is no.
askedAnswer :: Questions -> String -> IO String
askedAnswer questions text = maybe "" id <$> questions.ask text
