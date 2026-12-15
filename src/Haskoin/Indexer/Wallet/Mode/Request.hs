-- |
-- Module      : Haskoin.Indexer.Wallet.Mode.Request
-- Copyright   : (c) Haskoin Developers
-- License     : MIT
-- Stability   : experimental
-- Portability : POSIX
--
-- A request of a new first sync that the folder of a wallet index keeps
-- until a start takes it: the file @new-sync-request@, and the rule that
-- says whether a start has taken it.
--
-- == The problem
--
-- A program that embeds the indexer, as hw, asks for a new first sync
-- at one moment, and the next start of the index begins it. The new
-- sync is durable only once a start has made the next generation live,
-- by a rewrite of the mode file ("Haskoin.Indexer.Wallet.NewSync"). A
-- caller that keeps its request itself and drops it as the start begins
-- loses it at every failure before that rewrite: a folder that a run
-- which has not stopped yet still holds, a drive without the room of
-- the new generation, a write that fails, a signal or a loss of power.
-- The next start then follows the old index, and the addresses that it
-- refuses stay refused. A caller that dropped its request only after the
-- rewrite would begin the sync again after a crash between the two.
-- Only the indexer knows when the rewrite is done.
--
-- == The design
--
-- The request is a file of the folder of the index: one line, the id of
-- the request, the 32 hex digits of 16 random bytes, new at each request
-- ("Haskoin.Indexer.Embedded.requestNewSync"). It is written with no
-- lock, so that a caller can write it while a run holds the folder, and
-- then start the run again. The mode file keeps the id of the last
-- request that the index took (its field @request@,
-- "Haskoin.Indexer.Wallet.Mode.File"), and the rewrite that makes the
-- next generation live writes it. A start reads the file once, after
-- the lock of the folder, and a request is pending when the file is
-- there and its id differs from the one of the mode file
-- ('pendingRequest'): the start then begins a new first sync. So:
--
-- * every failure before the rewrite leaves the mode file with the id
--   before, and the next start finds the request pending again;
-- * every start after the rewrite finds the two ids equal, and begins
--   nothing;
-- * two requests before a start are one new first sync: the second id
--   replaces the first in the file;
-- * a request made during a run waits for the next start: a run reads
--   the file at its start only;
-- * a request made while a new first sync runs has a new id, and the
--   next start begins another, with every account.
--
-- No start deletes the file. Since a request takes no lock, a start that
-- deleted the request that it took could delete one written between its
-- read and its deletion, unseen: the fault that the file is for. The file
-- stays, a few bytes, until the next request replaces it or the index is
-- deleted.
--
-- A file that is there and cannot be read, or that does not hold one id,
-- fails the start with its reason: taken for no request, it would lose
-- one, as the mode file is never taken for no file.
--
-- This module is pure: the bytes and their meaning. The folder reads and
-- writes the file ("Haskoin.Indexer.Wallet.Mode.Folder").
module Haskoin.Indexer.Wallet.Mode.Request
  ( RequestId (..),
    requestIdText,
    parseRequestId,
    requestPath,
    renderRequest,
    parseRequest,
    pendingRequest,
  )
where

import Data.Char (isDigit)
import Data.List (unsnoc)
import System.FilePath ((</>))

-- | The id of a request of a new first sync: 32 hex digits in lower
-- case, of 16 random bytes. A text read from a file goes through
-- 'parseRequestId'.
newtype RequestId = RequestId String
  deriving (Eq, Show)

-- | The id as the file of the request and the mode file write it.
requestIdText :: RequestId -> String
requestIdText (RequestId text) = text

-- | An id from its text: 32 hex digits in lower case, and nothing else.
parseRequestId :: String -> Maybe RequestId
parseRequestId text
  | length text == 32, all lowerHex text = Just (RequestId text)
  | otherwise = Nothing
  where
    lowerHex c = isDigit c || c `elem` ['a' .. 'f']

-- | The file of the request, in the folder of the index.
requestPath :: FilePath -> FilePath
requestPath folder = folder </> "new-sync-request"

-- | The text of the file of a request: its id on one line.
renderRequest :: RequestId -> String
renderRequest request = requestIdText request <> "\n"

-- | The request of the text of its file: one id on one line, with its
-- end of line, as 'renderRequest' writes it; 'Nothing' for any other
-- text.
parseRequest :: String -> Maybe RequestId
parseRequest text = case unsnoc text of
  Just (line, '\n') -> parseRequestId line
  _ -> Nothing

-- | The request that a start has not taken, given the id of the last
-- request that the index took, from its mode file, and the request of
-- the file, if any: the request of the file when its id differs.
pendingRequest :: Maybe RequestId -> Maybe RequestId -> Maybe RequestId
pendingRequest taken = \case
  Just request | Just request /= taken -> Just request
  _ -> Nothing
