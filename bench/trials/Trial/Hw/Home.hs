{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoFieldSelectors #-}

-- | The program @hw@ of haskoin-wallet in the stage of @store-compare@
-- that runs it ("Trial.Hw"): its homes, each in a container of testbed,
-- and its commands.
--
-- @hw@ keeps everything in @~\/.hw@, and has no option for another folder.
-- So each home of the trial is a folder of WORK, mounted as @\/root@ in a
-- container of its own, beside the program, mounted read-only as
-- @\/usr\/local\/bin\/hw@: @hw@ never sees the home of the user who runs
-- the trial. The container runs @sleep@ for as long as the home is in use,
-- and each command of @hw@ runs in it through the engine's @exec@, which
-- takes a standard input (the mnemonic) as testbed's 'exec' does not. It
-- is on the network of the machine, so that @hw@ reaches the servers on
-- the loopback. testbed removes it with its group, also after a run that
-- was killed.
--
-- __The image.__ The program is a build of the machine, linked against
-- the machine's own C libraries (glibc, libsecp256k1, GMP, zlib): it runs
-- only beside those very libraries. So by default the image is built here,
-- on testbed's base of BusyBox, with the libraries that @ldd@ finds for the
-- program put in @\/lib@ over those of BusyBox, executable (testbed writes
-- the files of a recipe without that mode, and the loader needs it, as
-- BusyBox's own @sleep@ does once its loader is replaced): it fits any build of @hw@
-- on any Linux with glibc, and its tag, a hash of its files, changes with
-- them. @--hw-image@ names another image instead, which must hold those
-- libraries and @sleep@.
module Trial.Hw.Home
  ( Hw (..),
    newHw,
    describeHw,
    Home (..),
    withHome,
    Outcome (..),
    runHw,
  )
where

import Crypto.Hash (SHA256 (..), hashWith)
import Data.ByteString qualified as B
import Data.ByteString.Char8 qualified as C
import Data.Text (Text)
import Data.Text qualified as T
import System.Directory (createDirectoryIfMissing, removePathForcibly)
import System.Exit (ExitCode (..))
import System.FilePath (takeFileName, (</>))
import System.Process (readProcessWithExitCode)
import Testbed.Container
import Testbed.Container.Image (flakeBase)
import Trial.Rpc (quit)

-- | The program @hw@ of a run, and the image that runs it.
data Hw = Hw
  { program :: !FilePath,
    image :: !Image,
    -- | the start of the names of the groups of its containers
    names :: !String
  }

-- | The program, in the image named, or in one of its libraries; the
-- groups are named after a prefix.
newHw :: FilePath -> Maybe String -> String -> IO Hw
newHw program named names = do
  image <- maybe (librariesImage program) (pure . Registry) named
  pure Hw {program, image, names}

-- | An image of BusyBox with the libraries that a program loads, as @ldd@
-- of this machine finds them: none for a program linked statically.
librariesImage :: FilePath -> IO Image
librariesImage program = do
  (_, out, _) <- readProcessWithExitCode "ldd" [program] ""
  libraries <- either quit pure (traverse libraryOf (concatMap (librarySource . words) (lines out)))
  files <- traverse (\(name, path) -> (("lib" </> name),) <$> B.readFile path) libraries
  pure (Built ImageSpec {name = "hw-trial", containerfile = C.pack ("FROM " <> flakeBase <> "\nCOPY --chmod=755 lib/ /lib/\n"), files})
  where
    -- @name => path (address)@, or @path (address)@ for the loader;
    -- the kernel's vDSO has no file
    librarySource = \case
      [name, "=>", "not", "found"] -> [Left name]
      [name, "=>", path, _] -> [Right (name, path)]
      [path@('/' : _), _] -> [Right (takeFileName path, path)]
      _ -> []
    libraryOf = either (\name -> Left ("hw loads " <> name <> ", which ldd does not find on this machine")) Right

-- | The SHA-256 of the program and its version, as @hw --version@ gives
-- it in a home: what the log of a run says of the @hw@ that it ran.
describeHw :: Hw -> Home -> IO Text
describeHw hw home = do
  digest <- hashWith SHA256 <$> B.readFile hw.program
  version <- runHw home ["--version"] ""
  pure ("hw " <> T.pack hw.program <> ": sha256 " <> T.pack (show digest) <> ", " <> T.intercalate ", " (T.lines (T.strip version.out)))

-- | A home of @hw@: its name, its folder in WORK, the port of the server
-- that its settings name, and its container.
data Home = Home
  { name :: !String,
    folder :: !FilePath,
    port :: !Int,
    container :: !String
  }

-- | Runs an action with a new home of a name in WORK, whose settings
-- name the server on a port, for one network (@btcreg@, @bchreg@): a home
-- of an earlier run of that name is deleted. Its container runs for the
-- length of the action.
withHome :: Hw -> FilePath -> Text -> Int -> String -> (Home -> IO a) -> IO a
withHome hw work net port name action = do
  let folder = work </> name
  removePathForcibly folder
  createDirectoryIfMissing True (folder </> ".hw")
  writeFile (folder </> ".hw" </> "config.toml") (settingsOf net port)
  -- ready once hw runs in it: an image without hw's libraries, or a
  -- container that stopped, fails here, with its log, and not at the
  -- first step
  let ready = [Succeeds "hw" ["/usr/local/bin/hw", "--version"]]
  withGroup (containerGroup (hw.names <> "-" <> name) [spec folder]) {ready} $ \group ->
    action Home {name, folder, port, container = containerName group "hw"}
  where
    spec folder =
      (container "hw" hw.image)
        { entrypoint = Just "sleep",
          command = ["infinity"],
          memory = Just "2g",
          options = ["--network=host", "--volume", hw.program <> ":/usr/local/bin/hw:ro", "--volume", folder <> ":/root"]
        }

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
  podman <- enginePath >>= maybe (quit "no container engine runs here, for hw") pure
  (code, out, err) <- readProcessWithExitCode podman (["exec", "-i", home.container, "/usr/local/bin/hw"] <> command) (T.unpack input)
  pure Outcome {code, out = T.pack out, err = T.pack err}
