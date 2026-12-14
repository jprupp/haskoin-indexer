{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE OverloadedStrings #-}

-- | The program @cash-test-data@: makes the test data of Bitcoin Cash
-- (@test\/data\/bch-regtest@) again with a real Bitcoin Cash Node, then
-- checks it; or checks the files that are there, with no node.
--
-- > cash-test-data --bitcoind FILE     make everything again, then check it
-- > cash-test-data --check             only check the files that are there
--
-- FILE is the @bitcoind@ of Bitcoin Cash Node; another node is refused.
-- Run it from the root of the repository, or name the folder with
-- @--out@. "Trial.Cash.TestData" makes the data,
-- "Trial.Cash.TestData.Check" checks it; the README of the folder says
-- what the chain holds and what the check proves.
module Main (main) where

import Control.Concurrent (myThreadId, throwTo)
import Control.Exception (AsyncException (..), bracket, handle)
import Control.Monad (forM_, unless)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.IO qualified as T
import Options.Applicative
import System.Directory (doesFileExist, getTemporaryDirectory, makeAbsolute, removeDirectoryRecursive)
import System.Exit (exitFailure)
import System.FilePath ((</>))
import System.IO (BufferMode (..), hPutStrLn, hSetBuffering, stderr, stdout)
import System.Posix.Signals (Handler (..), installHandler, sigTERM)
import System.Posix.Temp (mkdtemp)
import Testbed.Process (ProcessError)
import Trial.Cash.TestData (Made (..), generate)
import Trial.Cash.TestData.Check (factLines, verify)
import Trial.Rpc (TrialFailure (..))

-- | The command line.
data Settings = Settings
  { bitcoind :: Maybe FilePath,
    workdir :: Maybe FilePath,
    out :: Maybe FilePath,
    checkOnly :: Bool
  }

-- | The folder of the test data, from the root of the repository.
dataFolder :: FilePath
dataFolder = "test" </> "data" </> "bch-regtest"

main :: IO ()
main = handle (\(TrialFailure why) -> hPutStrLn stderr why >> exitFailure) . handle (\(e :: ProcessError) -> hPutStrLn stderr (show e) >> exitFailure) $ do
  hSetBuffering stdout LineBuffering
  -- SIGTERM stops the program as Ctrl-C does: each bracket runs, and both
  -- nodes stop
  me <- myThreadId
  _ <- installHandler sigTERM (Catch (throwTo me UserInterrupt)) Nothing
  settings <- execParser (info (parser <**> helper) (fullDesc <> progDesc description))
  out <- maybe defaultOut pure settings.out
  connected <-
    if settings.checkOnly
      then pure Nothing
      else case settings.bitcoind of
        Nothing -> hPutStrLn stderr "--bitcoind is needed to make the data" >> exitFailure
        -- absolute: testbed refuses a relative program, and runs each node
        -- in a folder of its own
        Just bitcoind -> do
          program <- makeAbsolute bitcoind
          workdir <- traverse makeAbsolute settings.workdir
          Just <$> withWorkFolder workdir (\work -> generate program work out >>= report)
  verify out connected >>= \case
    Left why -> hPutStrLn stderr ("The check failed: " <> why) >> exitFailure
    Right facts -> do
      T.putStrLn "\nChecked:"
      forM_ (factLines facts) $ \(name, said) -> T.putStrLn ("  " <> name <> ": " <> said)
  where
    description = "Makes the Bitcoin Cash regtest test data of haskoin-indexer with a real Bitcoin Cash Node, then checks it."
    -- the data folder of the repository, which must be there: a run from
    -- another folder would write its files where no test reads them
    defaultOut = do
      there <- doesFileExist (dataFolder </> "README.md")
      unless there $ hPutStrLn stderr ("no " <> dataFolder <> " here: run from the root of the repository, or give --out") >> exitFailure
      pure dataFolder

-- | The options.
parser :: Parser Settings
parser =
  Settings
    <$> optional (strOption (long "bitcoind" <> metavar "FILE" <> help "the bitcoind of Bitcoin Cash Node to run"))
    <*> optional (strOption (long "workdir" <> metavar "DIR" <> help "a folder for the two data directories, which it must not hold yet"))
    <*> optional (strOption (long "out" <> metavar "DIR" <> help ("where the test data goes (default: " <> dataFolder <> ")")))
    <*> switch (long "check" <> help "only check the files that are there")

-- | Runs an action in the work folder given, else in a new temporary one,
-- removed at the end.
withWorkFolder :: Maybe FilePath -> (FilePath -> IO a) -> IO a
withWorkFolder given run = case given of
  Just work -> run work
  Nothing -> do
    temporary <- getTemporaryDirectory
    bracket (mkdtemp (temporary </> "cash-test-data-")) removeDirectoryRecursive run

-- | Prints what a run made, and gives the order in which the recorder
-- connected the blocks.
report :: Made -> IO [Text]
report made = do
  T.putStrLn ("Made by " <> made.version)
  T.putStrLn "\nWhere each case is (height: case):"
  forM_ made.cases $ \(heights, text) -> T.putStrLn ("  " <> T.intercalate ", " (map (T.pack . show) heights) <> ": " <> text)
  pure made.connected
