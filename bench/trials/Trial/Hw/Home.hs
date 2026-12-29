{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoFieldSelectors #-}

-- | The program @hw@ of haskoin-wallet in the stage of @store-compare@
-- that runs it ("Trial.Hw"): its homes, and its commands.
--
-- @hw@ keeps everything in @~\/.hw@, and has no option for another folder.
-- So each home of the trial is a workspace of testbed, whose folder is
-- the home folder of what runs there: @hw@ never sees the home of the
-- user who runs the trial. testbed removes it after its use, also after a
-- run that was killed.
module Trial.Hw.Home
  ( describeHw,
    Home (..),
    withHome,
    Outcome (..),
    runHw,
  )
where

import Control.Monad (when)
import Crypto.Hash (SHA256 (..), hashWith)
import Data.ByteString qualified as B
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding (decodeUtf8Lenient, encodeUtf8)
import System.Directory (createDirectoryIfMissing)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import Testbed (Workspace, withWorkspace)
import Testbed qualified
import Trial.Rpc (quit)

-- | The SHA-256 of the program and its version, as @hw --version@ gives
-- it in a home: what the log of a run says of the @hw@ that it ran.
describeHw :: Home -> IO Text
describeHw home = do
  digest <- hashWith SHA256 <$> B.readFile home.program
  version <- runHw home ["--version"] ""
  let named = T.intercalate ", " (T.lines (T.strip version.out))
  pure ("hw " <> T.pack home.program <> ": sha256 " <> T.pack (show digest) <> ", " <> named)

-- | A home of @hw@: the program, its name, its folder, the port of the
-- server that its settings name, and its workspace.
data Home = Home
  { program :: !FilePath,
    name :: !String,
    folder :: !FilePath,
    port :: !Int,
    workspace :: !Workspace
  }

-- | Runs an action with a new home of a name for the program @hw@, whose
-- settings name the server on a port, for one network (@btcreg@,
-- @bchreg@). A program that does not run here fails before the action.
withHome :: FilePath -> Text -> Int -> String -> (Home -> IO a) -> IO a
withHome program net port name action = withWorkspace $ \workspace -> do
  let folder = Testbed.folder workspace
      home = Home {program, name, folder, port, workspace}
  createDirectoryIfMissing True (folder </> ".hw")
  writeFile (folder </> ".hw" </> "config.toml") (settingsOf net port)
  version <- runHw home ["--version"] ""
  when (version.code /= ExitSuccess) $ quit (program <> " --version failed: " <> T.unpack version.err)
  action home

-- | The settings of @hw@ for one network and one server, which it would
-- ask for on its first start: the networks, the default network, the
-- type, the journal, the server.
settingsOf :: Text -> Int -> String
settingsOf net port =
  unlines
    [ "version = 1",
      "host-" <> n <> " = \"http://127.0.0.1:" <> show port <> "/\"",
      "default-network = \"" <> n <> "\"",
      "shown-networks = [\"" <> n <> "\"]",
      "default-type = \"bip44\"",
      "journal = false"
    ]
  where
    n = T.unpack net

-- | What a command of @hw@ gave: its exit code, its output, its messages.
data Outcome = Outcome
  { code :: !ExitCode,
    out :: !Text,
    err :: !Text
  }

-- | Runs a command of @hw@ in a home, with a standard input.
runHw :: Home -> [String] -> Text -> IO Outcome
runHw home command input = do
  (code, out, err) <- Testbed.run home.workspace (Testbed.command home.program) command (encodeUtf8 input)
  pure Outcome {code, out = decodeUtf8Lenient out, err = decodeUtf8Lenient err}
