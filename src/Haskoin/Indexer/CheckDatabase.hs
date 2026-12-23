{-# LANGUAGE NamedFieldPuns #-}

-- |
-- Module      : Haskoin.Indexer.CheckDatabase
-- Copyright   : (c) Haskoin Developers
-- License     : MIT
-- Stability   : experimental
-- Portability : POSIX
--
-- The command @--check-database@: reads the files of the index that never
-- change once written, and compares each with the checksum that the
-- manifest names ("Sediment.Verify"). It starts nothing else and needs no
-- node, so it also runs beside an indexer that is running: it only reads.
--
-- It prints one line for each damaged file, then one last line with the
-- result, and the program ends with the code 0 when every file is sound
-- and 1 otherwise. A damaged file is not repaired: the index is built
-- again.
--
-- __What it does not cover.__ Only the files that are never changed once
-- written have a checksum. A file that a fold changes in place (the flat
-- arrays, the slots, the list of undo entries) has none, so a flipped bit
-- in it goes unseen. A check reads the files as they are now: it finds
-- damage that is already there, not damage that comes later, and it does
-- not say that an answer of the server is right.
module Haskoin.Indexer.CheckDatabase
  ( checkDatabase,
    reportOf,
  )
where

import Data.ByteString.Char8 qualified as BC
import Sediment.Checksum (checksumHex)
import Sediment.Verify (Damaged (..), Verified (..), VerifyFailure (..), verify)
import System.Exit (ExitCode (..))

-- | Checks the files of the index in a folder, prints the lines of
-- 'reportOf' on standard output, and gives the exit code of the program.
checkDatabase :: FilePath -> IO ExitCode
checkDatabase folder = do
  (output, code) <- reportOf folder <$> verify folder
  mapM_ putStrLn output
  pure code

-- | The lines to print, and the exit code, for the result of a check of
-- the folder: a line for each damaged file, then the line of the result.
reportOf :: FilePath -> Either VerifyFailure Verified -> ([String], ExitCode)
reportOf folder = \case
  Right Verified {files, bytes} ->
    ( ["All " <> show files <> " files checked (" <> show bytes <> " bytes) are sound."],
      ExitSuccess
    )
  Left (CannotVerify why) ->
    ( ["The files of " <> folder <> " cannot be checked: " <> why <> ". The index must be built again."],
      ExitFailure 1
    )
  Left (DamagedFiles damaged) ->
    ( map damagedLine damaged
        <> [show (length damaged) <> " damaged " <> noun (length damaged) <> " in " <> folder <> ". The index must be built again."],
      ExitFailure 1
    )
  where
    damagedLine Damaged {file, wanted, found} =
      "Damaged: " <> file <> " (the manifest says " <> hex wanted <> ", the file has " <> hex found <> ")"
    hex = BC.unpack . checksumHex
    noun 1 = "file"
    noun _ = "files"
