{-# LANGUAGE OverloadedRecordDot #-}

-- | Programs that a spec or a trial starts as plain processes, with their
-- outputs in files of a folder, and their end: the program
-- @haskoin-indexer@ above all.
--
-- Apart from "Haskoin.Indexer.Programs", which re-exports it, because it
-- needs neither hspec nor the data of the specs: the trials of
-- @bench\/trials@ (@store-compare@) start the indexer with these same
-- functions, and build this module without the specs.
module Haskoin.Indexer.Started
  ( Started (..),
    startIndexer,
    startLogged,
    startWith,
    startFrom,
    stopStarted,
    endStarted,
    terminate,
  )
where

import Control.Exception (IOException, try)
import Control.Monad (void)
import System.Environment (getEnvironment)
import System.Exit (ExitCode)
import System.FilePath ((</>))
import System.IO (Handle, IOMode (..), withFile)
import System.Posix.Signals (sigTERM, signalProcess)
import System.Posix.Types (ProcessID)
import System.Process (CreateProcess (..), ProcessHandle, StdStream (..), createProcess, getPid, proc, waitForProcess)

-- | A program that a spec started, and the files of its two outputs.
data Started = Started
  { process :: ProcessHandle,
    output :: FilePath,
    errors :: FilePath
  }

-- | Starts a program with these arguments and this home folder, its
-- outputs to new files of a folder, named after a word: @WORD.out@ and
-- @WORD.err@.
startIndexer :: FilePath -> FilePath -> FilePath -> String -> [String] -> IO Started
startIndexer = startLogged WriteMode

-- | 'startIndexer', with the files of the outputs opened in a mode:
-- 'AppendMode' keeps what an earlier start wrote, as a trial does that
-- starts the indexer again on a folder that it keeps, and then reads the
-- whole log.
startLogged :: IOMode -> FilePath -> FilePath -> FilePath -> String -> [String] -> IO Started
startLogged mode program home folder word arguments = do
  let output = folder </> (word <> ".out")
      errors = folder </> (word <> ".err")
  process <- withFile output mode $ \out -> withFile errors mode $ \err -> startWith program home arguments out err
  pure Started {process, output, errors}

-- | Starts a program with these arguments and this home folder, its
-- standard output and its standard error to handles.
startWith :: FilePath -> FilePath -> [String] -> Handle -> Handle -> IO ProcessHandle
startWith program home arguments out err =
  -- No terminal: the program asks nothing
  withFile "/dev/null" ReadMode $ \none -> startFrom (UseHandle none) program home arguments out err

-- | 'startWith', with a standard input.
startFrom :: StdStream -> FilePath -> FilePath -> [String] -> Handle -> Handle -> IO ProcessHandle
startFrom input program home arguments out err = do
  environment <- getEnvironment
  (_, _, _, process) <-
    createProcess
      (proc program arguments)
        { env = Just (("HOME", home) : filter ((/= "HOME") . fst) environment),
          std_in = input,
          std_out = UseHandle out,
          std_err = UseHandle err
        }
  pure process

-- | Ends a program that a spec started, if it still runs, as a user
-- does, with SIGTERM: the indexer then stops the node that it runs. The
-- end of a case that failed.
stopStarted :: Started -> IO ()
stopStarted = void . endStarted

-- | 'stopStarted', and the exit code of the program: a trial checks that
-- the program ends well on SIGTERM.
endStarted :: Started -> IO ExitCode
endStarted started = getPid started.process >>= mapM_ terminate >> waitForProcess started.process

-- | Sends SIGTERM to a process that a look found running. It may have
-- ended since, by itself or stopped by the code under test, and been
-- reaped: the signal then finds no process, which is no failure.
terminate :: ProcessID -> IO ()
terminate pid = void (try @IOException (signalProcess sigTERM pid))
