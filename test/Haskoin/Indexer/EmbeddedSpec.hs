{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE OverloadedStrings #-}

-- | The interface of a program that embeds the indexer
-- ("Haskoin.Indexer.Embedded"), as hw calls it: section 6 of the request
-- of hw. The calls that set up and run an index run fake-node.sh in the
-- place of @bitcoind@ (@test\/data\/managed@), which never answers its
-- RPC: a run waits for its node until a signal stops it.
module Haskoin.Indexer.EmbeddedSpec (spec) where

import Control.Concurrent.Async (poll, wait, withAsync)
import Control.Exception (bracket, finally)
import Data.ByteString (ByteString)
import Data.Dynamic (toDyn)
import Data.ByteString qualified as BS
import Data.Either (isRight)
import Data.IORef (IORef, atomicModifyIORef', newIORef, readIORef)
import Data.List (isInfixOf)
import Data.Maybe (isNothing)
import Data.Text (Text)
import Data.Text qualified as Text
import Foreign.C.Types (CInt (..))
import Foreign.Ptr (Ptr, nullPtr)
import GHC.Conc.Signal (setHandler)
import Haskoin.Address (addrToText, scriptToAddressBS)
import Haskoin.Indexer.Audience (Audience (..))
import Haskoin.Indexer.Embedded
import Haskoin.Indexer.FolderLock (lockFolder, releaseFolder)
import Haskoin.Indexer.Hex (hex)
import Haskoin.Indexer.Managed.Release (downloadOf)
import Haskoin.Indexer.Managed.Nodes (SystemAction (..), systemAction)
import Haskoin.Indexer.Programs (eventually, fakeNode, freePort, nodesOn, stopNodeIn, tellInto)
import Haskoin.Indexer.Networks (bitcoinCore)
import Haskoin.Indexer.RegtestData (withFolderOf)
import Haskoin.Indexer.Wallet.Derive (chainScript)
import Haskoin.Indexer.Wallet.Descriptor (Branch (..), Chain (..), Descriptor (..), accountLabel)
import Haskoin.Indexer.Wallet.Follow.Course (blocksGoneEnd, deepForkLine)
import Haskoin.Indexer.Wallet.Kept (readKept)
import Haskoin.Indexer.Wallet.Mode.Question (AddFacts (..), Node (..), QuestionFacts (..), addText)
import Haskoin.Indexer.Wallet.Node.Kind (KindRefusal (..), describeKindRefusal)
import Haskoin.Indexer.Wallet.TestKeys (chainOf, testPkhKey)
import Haskoin.Indexer.Wallet.Web.Published (refusedLine, refusedWarning)
import Haskoin.Indexer.Wallet.Web.Refusals (Standing (..), addressRefusal)
import Haskoin.Network.Constants (bch, bchRegTest, bchTest3, bchTest4, btc, btcRegTest, btcTest4)
import Haskoin.Network.Data (Network)
import Network.Socket qualified as Socket
import System.Directory (canonicalizePath, copyFile, createDirectoryIfMissing, createFileLink, doesFileExist, findExecutable, listDirectory, removeFile)
import System.Environment (lookupEnv, setEnv, unsetEnv)
import System.FilePath ((</>))
import System.IO.Error (catchIOError)
import System.Posix.Files (setFileCreationMask)
import System.Posix.IO (closeFd, createPipe, dup, dupTo, stdInput)
import System.Posix.IO.ByteString (fdRead, fdWrite)
import System.Posix.Signals (Handler (..), installHandler, raiseSignal, sigINT, sigTERM)
import System.Timeout (timeout)
import Test.Hspec

spec :: Spec
spec = do
  networkSpec
  roomSpec
  nodeSpec
  descriptorSpec
  stateSpec
  adviceSpec
  optionsSpec
  setUpSpec
  runSpec

networkSpec :: Spec
networkSpec = describe "supportedNetwork" $ do
  it "takes the six networks of hw" $
    map supportedNetwork [btc, bch, btcTest4, bchTest4, btcRegTest, bchRegTest] `shouldBe` replicate 6 True
  it "refuses testnet3 of Bitcoin Cash, which the indexer does not know" $
    supportedNetwork bchTest3 `shouldBe` False

roomSpec :: Spec
roomSpec = describe "the room of a first sync" $ do
  it "is 22 GB for the node and 9 GB for the wallet index on Bitcoin" $
    -- 22 and 9 GB of 1,000,000,000 bytes
    roomNeeded btc `shouldBe` Room {node = 22000000000, index = 9000000000}
  it "is 10 GB for the node and 6 GB for the wallet index on Bitcoin Cash" $
    roomNeeded bch `shouldBe` Room {node = 10000000000, index = 6000000000}
  -- The rule of the drives, a pure function of their free bytes, is in
  -- the cases "wallet" of Haskoin.Indexer.Managed.RoomSpec
  it "is there for regtest, which needs none" $
    withCase $ \c -> checkRoom btcRegTest c.settings.folders `shouldReturn` Right ()

nodeSpec :: Spec
nodeSpec = describe "findNode" $ do
  it "finds the bitcoind kept in the programs folder, with its version, when the PATH has none" $
    withCase $ \c -> withPathOfTools $ do
      let kept = c.settings.folders.programs </> "bitcoin-core-32.1"
      createDirectoryIfMissing True kept
      copyFile "test/data/managed/fake-version.sh" (kept </> "bitcoind")
      writeFile (kept </> "version") "Bitcoin Core daemon version v32.1.0\n"
      findNode c.settings.folders btcRegTest
        `shouldReturn` Just NodeProgram {path = kept </> "bitcoind", place = Downloaded, version = Just "32.1.0"}
  it "finds nothing when neither the PATH nor the programs folder has a bitcoind" $
    withCase $ \c -> withPathOfTools (findNode c.settings.folders btcRegTest `shouldReturn` Nothing)

descriptorSpec :: Spec
descriptorSpec = describe "parseDescriptor" $ do
  it "reads the three accounts of a portfolio of hw on Bitcoin, each with its two chains" $ do
    accounts <- take 3 <$> hwLines
    map (fmap (\d -> (accountLabel d, length d.chains)) . parseDescriptor btc) accounts
      `shouldBe` [ Right ("pkh [bc560f95/44h/0h/0h]", 2),
                   Right ("sh(wpkh) [bc560f95/49h/0h/0h]", 2),
                   Right ("wpkh [bc560f95/84h/0h/0h]", 2)
                 ]
  it "derives the first receiving address of each account that hw's data names" $ do
    accounts <- take 3 <$> hwLines
    map (\line -> either (const Nothing) (firstAddress btc) (parseDescriptor btc line)) accounts
      `shouldBe` map Just ["1KEn7jEXa7KCLeZy59dka5qRJBLnPMmrLj", "3F2meb7rc8H1iij4Z4h7ZW4skSxFvyX6Ks", "bc1qynnywxcvs9dwuqk8h53xzn9kpeyprgqeacxwtc"]
  it "reads each chain of an account of the test networks that Bitcoin Core writes apart" $ do
    chains <- drop 3 <$> hwLines
    map (fmap (map (.branch) . (.chains)) . parseDescriptor btcRegTest) chains `shouldBe` [Right [Receiving], Right [Change]]
  it "refuses a descriptor whose checksum is another, in a sentence" $ do
    line <- take 1 <$> hwLines
    map (\pkh -> parseDescriptor btc (Text.dropEnd 1 pkh <> "9")) line
      `shouldBe` [Left "The checksum after # does not match the descriptor: a character of the descriptor or of its checksum is wrong."]
  where
    hwLines = Text.lines . Text.pack <$> readFile "test/data/wallet/hw-descriptors.txt"

stateSpec :: Spec
stateSpec = describe "indexState" $ do
  it "says NotSetUp for a folder that is not there" $
    withCase $ \c -> indexState c.settings.folders.index `shouldReturn` NotSetUp
  it "says WholeIndex for a folder with the manifest of a whole index" $
    withCase $ \c -> do
      createDirectoryIfMissing True c.settings.folders.index
      writeFile (c.settings.folders.index </> "manifest") ""
      indexState c.settings.folders.index `shouldReturn` WholeIndex
  it "says OtherFormat, with its version, for a wallet index of another version of its format" $
    withCase $ \c -> do
      createDirectoryIfMissing True c.settings.folders.index
      writeFile (c.settings.folders.index </> "wallet") "haskoin-indexer-wallet 2\nnetwork btcreg\nend\n"
      indexState c.settings.folders.index `shouldReturn` OtherFormat "2"
  it "says WalletIndex, with its network, once the folder is set up" $
    withCase $ \c -> do
      setUp c
      indexState c.settings.folders.index `shouldReturn` WalletIndex btcRegTest

-- | The words of hw that start a new first sync.
hwAdvice :: String
hwAdvice = "run hw resyncindexer --network btcreg"

adviceSpec :: Spec
adviceSpec = describe "the sentences that name the remedy of a new first sync" $ do
  it "name the caller's words in a failure of a node that deleted blocks that the index had not read" $
    namesAdvice (describeKindRefusal hwAdvice (UnreadBlocksGone 2002 2000))
  it "name the caller's words in the line of the log of a block that the node deleted before the index read it" $
    namesAdvice (blocksGoneEnd hwAdvice Nothing "The node deleted the block at height 392.")
  it "name the caller's words in the line of the log of a fork below the folds" $
    namesAdvice (deepForkLine hwAdvice Nothing 1037)
  it "name the caller's words in the line of the log of a refused address" $
    namesAdvice (maybe "" Text.unpack (refusedLine hwAdvice 1 ["mzaddress"]))
  it "name the caller's words in the warning of the check wallet of /health" $
    namesAdvice (Text.unpack (refusedWarning hwAdvice 2))
  it "name the caller's words in the lines of the log of an added account that blocks paid before the index followed it" $
    namesAdvice (addText EmbeddingUser hwAdvice AddFacts {followed = ["pkh 0d434833/44'/1'/0'"], added = [("wpkh 0d434833/84'/1'/0'", True)], sync = Just QuestionFacts {accounts = ["pkh 0d434833/44'/1'/0'", "wpkh 0d434833/84'/1'/0'"], node = IndexersNode, chain = 1000}, running = False})
  it "name the caller's words in the answer of a route that refuses an address" $ do
    -- The first receiving address of the account of 'account'
    let address = either error id (scriptToAddressBS btcRegTest (hex "76a914e4a8e4161606ee0ad6ac5cf3a7490d4bc4e733ba88ac"))
    namesAdvice (maybe "" id (addressRefusal hwAdvice btcRegTest [(address, PastUnknown)]))
  where
    namesAdvice sentence = (hwAdvice `isInfixOf` sentence, "--new-sync" `isInfixOf` sentence) `shouldBe` (True, False)

optionsSpec :: Spec
optionsSpec = describe "the sentences of the indexer, which name no option of the program, as the caller's user cannot give one" $ do
  it "name none in the log of a set-up" $
    withCase $ \c -> do
      setUp c
      filter namesOption <$> c.logged `shouldReturn` []
  it "name none in the log of a run that adds an account" $
    withCase $ \c -> withOwnHandler $ \_ -> do
      setUp c
      _ <- whileRunningWith c [account, otherAccount] (\ended -> raiseSignal sigTERM >> ended)
      filter namesOption <$> c.logged `shouldReturn` []
  it "name none in the failure of a program of the node that this user cannot run" $
    describeFailure (CannotRunProgram "/opt/no-bitcoind")
      `shouldBe` "The program given for the node is no program that this user can run: /opt/no-bitcoind."
  it "name none in the failure of a node folder where another indexer runs a node" $
    describeFailure (FolderLocked NodeFolder "/data/node" HeldElsewhere)
      `shouldBe` "Another indexer runs the node in /data/node: two indexers cannot share one node. Stop the other first."
  it "name none in the failure of a folder of a whole index" $
    describeFailure (ModeRefused "/data/index" WholeIndexThere)
      `shouldBe` "The folder /data/index holds a whole index: wallet mode needs a folder of its own."
  it "name none in the failure of a node folder that holds the blocks of another" $
    -- 9,876,543,210 bytes: about 10 GB
    describeFailure (NodeFolderOfAnother "/data/node" "the node of a whole index of haskoin-indexer" 9876543210)
      `shouldBe` "The indexer does not run its node in /data/node, which holds the node of a whole index of haskoin-indexer: the node would delete the blocks of that folder (about 10 GB). Give the indexer another folder for its node."
  it "name none in the failure of a machine for which the release has no archive" $
    describeFailure (NoNodeProgram (downloadOf bitcoinCore) (NoArchiveFor "s390x"))
      `shouldBe` "The indexer knows no archive of Bitcoin Core 32.1 for this machine (s390x). Install Bitcoin Core 32.1 yourself, with its bitcoind on the PATH."
  it "name none in the failure of a download" $
    describeFailure (DownloadFailed (downloadOf bitcoinCore) (NoArchive "https://example.org/a.tar.gz" "the server answered with the status 404"))
      `shouldBe` "The archive of Bitcoin Core cannot be downloaded from https://example.org/a.tar.gz: the server answered with the status 404. Install Bitcoin Core yourself, with its bitcoind on the PATH, or try again."

-- | Whether a line names a long option of the program @haskoin-indexer@,
-- as a whole word: @--network@ of hw is not @--net@, and @--version@ of
-- @bitcoind@ is no option of the indexer.
namesOption :: Text -> Bool
namesOption line = any ((`elem` options) . optionAt) (Text.words line)
  where
    optionAt = Text.takeWhile (\ch -> ch == '-' || ch `elem` ['a' .. 'z']) . Text.dropWhile (/= '-')
    options = ["--bitcoind", "--block-timeout", "--build-cores", "--build-memory", "--cores", "--descriptors", "--dir", "--fingerprint-bits", "--host", "--net", "--new-sync", "--node", "--node-data", "--node-rpc", "--port", "--temp", "--tx-timeout", "--wallet", "--yes"]

setUpSpec :: Spec
setUpSpec = describe "setUpWalletIndex" $ do
  it "leaves no process running on the node folder, and both folders unlocked" $
    withCase $ \c -> do
      setUp c
      nodesOn c.settings.folders.node `shouldReturn` []
      (,) <$> canLock c IndexFolder c.settings.folders.index <*> canLock c NodeFolder c.settings.folders.node `shouldReturn` (True, True)
  it "starts no node: the node folder has no file of a node" $
    withCase $ \c -> do
      setUp c
      doesFileExist (c.settings.folders.node </> "indexer-node") `shouldReturn` False
  it "reads nothing of a standard input that holds a line and has ended" $
    withCase $ \c -> do
      (result, left) <- withLineOnInput (setUpWalletIndex c.settings [account])
      (isRight result, left) `shouldBe` (True, "y\n")
  it "writes nothing in the home folder" $
    withCase $ \c -> do
      let home = c.scratch </> "home"
      createDirectoryIfMissing True home
      result <- withEnv "HOME" (Just home) (setUpWalletIndex c.settings [account])
      (isRight result,) <$> listDirectory home `shouldReturn` (True, [])
  it "puts the caller's mask of files back" $
    withCase $ \c -> bracket (setFileCreationMask 0o022) setFileCreationMask $ \_ -> do
      setUp c
      setFileCreationMask 0o022 `shouldReturn` 0o022
  it "refuses a folder that holds a wallet index already" $
    withCase $ \c -> do
      setUp c
      setUpWalletIndex c.settings [account] `shouldReturn` Left (WalletIndexThere c.settings.folders.index)
  it "finishes a set-up that stopped before its mode file" $
    withCase $ \c -> do
      setUp c
      removeFile (c.settings.folders.index </> "wallet")
      setUpWalletIndex c.settings [account] `shouldReturn` Right ()
  it "refuses a set-up without an account" $
    withCase $ \c ->
      setUpWalletIndex c.settings [] `shouldReturn` Left (AccountsRefused ["The input holds no account of btcreg, the network of the index."])
  it "refuses a program of the node that this user cannot run" $
    withCase $ \c -> do
      let missing = c.scratch </> "no-bitcoind"
      setUpWalletIndex (withProgram missing c.settings) [account] `shouldReturn` Left (CannotRunProgram missing)

runSpec :: Spec
runSpec = describe "runWalletIndex" $ do
  it "refuses a folder that holds no wallet index" $
    withCase $ \c -> runWalletIndex c.settings defaultRunOptions [] `shouldReturn` Left (NoWalletIndex c.settings.folders.index)
  it "fails with the port when a server listens on it, before its node starts" $
    withCase $ \c -> do
      setUp c
      withListener c.settings.port $ do
        result <- runWalletIndex c.settings defaultRunOptions []
        started <- doesFileExist (c.settings.folders.node </> "indexer-node")
        (result, started) `shouldBe` (Left (CannotServe "127.0.0.1" c.settings.port True "Address already in use"), False)
  it "returns Right on SIGTERM, once its node has stopped" $
    withCase $ \c -> withOwnHandler $ \_ -> do
      setUp c
      result <- whileRunning c (\ended -> raiseSignal sigTERM >> ended)
      (result,) <$> nodesOn c.settings.folders.node `shouldReturn` (Right (), [])
  it "refuses at once a second run on the folder of a running one" $
    withCase $ \c -> withOwnHandler $ \_ -> do
      setUp c
      whileRunning c $ \_ ->
        runWalletIndex c.settings defaultRunOptions [] `shouldReturn` Left (FolderLocked IndexFolder c.settings.folders.index HeldElsewhere)
  it "releases the locks of the index and of the node folder before it returns" $
    withCase $ \c -> withOwnHandler $ \_ -> do
      setUp c
      _ <- whileRunning c (\ended -> raiseSignal sigTERM >> ended)
      (,) <$> canLock c IndexFolder c.settings.folders.index <*> canLock c NodeFolder c.settings.folders.node `shouldReturn` (True, True)
  it "puts the caller's handler of SIGTERM back before it returns" $
    withCase $ \c -> withOwnHandler $ \caught -> do
      setUp c
      _ <- whileRunning c (\ended -> raiseSignal sigTERM >> ended)
      -- The first signal went to the run, this one to the caller's handler
      raiseSignal sigTERM
      eventually 5 ((== 1) <$> readIORef caught)
  it "puts GHC's own handler of SIGINT back before it returns: one that the system resets as it runs it, so that a second Ctrl-C ends the process" $
    withCase $ \c -> withOwnHandler $ \_ -> withRuntimeInterrupt $ do
      setUp c
      atStart <- systemAction sigINT
      _ <- whileRunning c (\ended -> raiseSignal sigTERM >> ended)
      (atStart,) <$> systemAction sigINT `shouldReturn` (Just HandlerOnce, Just HandlerOnce)
  it "adds an account that the index does not follow to the accounts of the index" $
    withCase $ \c -> withOwnHandler $ \_ -> do
      setUp c
      _ <- whileRunningWith c [account, otherAccount] (\ended -> raiseSignal sigTERM >> ended)
      -- The accounts of the first generation of the index
      kept <- readKept btcRegTest (c.settings.folders.index </> "wallet-1")
      map accountLabel <$> kept `shouldBe` Right ["pkh [0d434833/44h/1h/0h]", "wpkh [0d434833/84h/1h/0h]"]
  it "says in the log that it adds an account that the index does not follow" $
    withCase $ \c -> withOwnHandler $ \_ -> do
      setUp c
      _ <- whileRunningWith c [account, otherAccount] (\ended -> raiseSignal sigTERM >> ended)
      lines' <- c.logged
      -- The line of an add, and of nothing else
      "The accounts are added." `elem` lines' `shouldBe` True
  it "refuses a count of cores below 1 at once, before its node starts" $
    withCase $ \c -> do
      setUp c
      -- A run that went on would wait for the fake node until the timeout
      result <- timeout 10000000 (runWalletIndex c.settings RunOptions {newSync = False, cores = 0} [])
      started <- doesFileExist (c.settings.folders.node </> "indexer-node")
      (result, started) `shouldBe` (Just (Left (TooFewCores 0)), False)

-- | What a case gets: the settings of a wallet index of regtest in a
-- new scratch folder, with fake-node.sh as the program of its node and
-- a free port, the lines of its log so far, and the scratch folder.
data Case = Case
  { settings :: Settings,
    logged :: IO [Text],
    scratch :: FilePath
  }

-- | Runs a case on a new scratch folder, and stops a node that the case
-- left on its node folder after it.
withCase :: (Case -> IO a) -> IO a
withCase action =
  withFolderOf [] $ \raw -> do
    scratch <- canonicalizePath raw
    fake <- canonicalizePath fakeNode
    port <- freePort
    told <- newIORef []
    let folders = Folders {index = scratch </> "index", node = scratch </> "node", programs = scratch </> "programs"}
        settings = Settings {network = btcRegTest, folders, port, nodeProgram = fake, log = tellInto told, newSyncAdvice = Text.pack hwAdvice}
    action Case {settings, logged = readIORef told, scratch} `finally` stopNodeIn folders.node

-- | The settings with another program of the node.
withProgram :: FilePath -> Settings -> Settings
withProgram program settings = Settings {network = settings.network, folders = settings.folders, port = settings.port, nodeProgram = program, log = settings.log, newSyncAdvice = settings.newSyncAdvice}

-- | The account of the wallet of hw on the test networks, @m/44'/1'/0'@.
account :: Descriptor
account = parsedLine btcRegTest ("pkh([0d434833/44h/1h/0h]" <> testPkhKey <> "/<0;1>/*)")

-- | A second account of the same wallet, @m/84'/1'/0'@.
otherAccount :: Descriptor
otherAccount = parsedLine btcRegTest "wpkh([0d434833/84h/1h/0h]tpubDD7F3M2NNQsKm86zYcfCD8QeTCkYdn92knMsh6AVmro1qkSxbUwrK2QU3p2yysteUPBvFFfxZQQ3zZ8QgkxNC5pntKHL88RW9T8PdVbz53E/<0;1>/*)"

-- | A descriptor of the test, read by the call under test.
parsedLine :: Network -> Text -> Descriptor
parsedLine network line = either (error . ("a line of the test is refused: " <>) . Text.unpack) id (parseDescriptor network line)

-- | Sets the folder of a case up with 'account'.
setUp :: Case -> IO ()
setUp c = setUpWalletIndex c.settings [account] `shouldReturn` Right ()

-- | The first address of the receiving chain of an account.
firstAddress :: Network -> Descriptor -> Maybe Text
firstAddress network descriptor = do
  script <- chainScript (chainOf Receiving descriptor) 0
  either (const Nothing) (addrToText network) (scriptToAddressBS network script)

-- | Whether this process can lock a folder now, as a run does: the lock
-- is released at once.
canLock :: Case -> Guarded -> FilePath -> IO Bool
canLock c guarded folder =
  lockFolder (c.settings.folders.programs </> "locks") guarded folder >>= \case
    Right locked -> True <$ releaseFolder locked
    Left _ -> pure False

-- | Runs a case beside a run of the index with no account given, once
-- the run has started its node; the case gets the wait for the end of
-- the run. A run that still runs after the case is cancelled.
whileRunning :: Case -> (IO (Either Failure ()) -> IO a) -> IO a
whileRunning c = whileRunningWith c []

-- | 'whileRunning', with the accounts given to the run.
whileRunningWith :: Case -> [Descriptor] -> (IO (Either Failure ()) -> IO a) -> IO a
whileRunningWith c accounts action =
  withAsync (runWalletIndex c.settings defaultRunOptions accounts) $ \run -> do
    -- Once the node is noted: the run has caught the signals before
    eventually 20 ((||) <$> doesFileExist (c.settings.folders.node </> "indexer-node") <*> (not . isNothing <$> poll run))
    action (wait run)

-- | Runs a case with a handler of SIGTERM of its own, which counts the
-- signals that reach it, and puts the handler before back after it: a
-- signal that no run catches reaches it, and does not end the specs.
withOwnHandler :: (IORef Int -> IO a) -> IO a
withOwnHandler action = do
  caught <- newIORef 0
  let count = atomicModifyIORef' caught (\n -> (n + 1, ()))
  bracket (installHandler sigTERM (Catch count) Nothing) (\previous -> installHandler sigTERM previous Nothing) (\_ -> action caught)

-- | Runs an action with SIGINT caught as GHC's runtime catches it at the
-- start of a program (@install_interrupt_handler@ of ghc-internal): a
-- handler of type @IO ()@, which the system resets to the default action
-- as it runs it (@STG_SIG_RST@). The specs may have changed the handler
-- of this process before; the one before is put back after.
withRuntimeInterrupt :: IO a -> IO a
withRuntimeInterrupt action =
  bracket (installHandler sigINT Default Nothing) (\previous -> installHandler sigINT previous Nothing) $ \_ -> do
    let ignored = pure () :: IO ()
    _ <- setHandler sigINT (Just (const ignored, toDyn ignored))
    -- STG_SIG_RST of rts/Signals.h
    _ <- stgSigInstall sigINT (-5) nullPtr
    action

-- | The call of GHC's runtime that sets what the system does at a signal.
foreign import ccall unsafe "stg_sig_install"
  stgSigInstall :: CInt -> CInt -> Ptr () -> IO CInt

-- | Runs an action beside a socket that listens on a port of the
-- loopback, as a server of the machine.
withListener :: Int -> IO a -> IO a
withListener port action =
  bracket (Socket.socket Socket.AF_INET Socket.Stream Socket.defaultProtocol) Socket.close $ \sock -> do
    Socket.bind sock (Socket.SockAddrInet (fromIntegral port) (Socket.tupleToHostAddress (127, 0, 0, 1)))
    Socket.listen sock 1
    action

-- | Runs an action with the standard input of the process a pipe that
-- holds the line @y@ and whose writer has closed it: the result, and the
-- bytes that the action left in the pipe. The standard input is put back
-- after.
withLineOnInput :: IO a -> IO (a, ByteString)
withLineOnInput action =
  bracket (dup stdInput) (\saved -> dupTo saved stdInput >> closeFd saved) $ \_ -> do
    (reader, writer) <- createPipe
    _ <- fdWrite writer "y\n"
    closeFd writer
    _ <- dupTo reader stdInput
    closeFd reader
    result <- action
    -- An empty pipe that has ended reads as an error of end of file
    left <- fdRead stdInput 16 `catchIOError` const (pure BS.empty)
    pure (result, left)

-- | Runs an action with an environment variable set, or unset, and puts
-- its value back after.
withEnv :: String -> Maybe String -> IO a -> IO a
withEnv name value action =
  bracket (lookupEnv name) (set name) (\_ -> set name value >> action)
  where
    set key = maybe (unsetEnv key) (setEnv key)

-- | Runs an action with a @PATH@ that has no @bitcoind@: a new folder
-- with links to the programs that fake-version.sh runs.
withPathOfTools :: IO a -> IO a
withPathOfTools action =
  withFolderOf [] $ \folder -> do
    mapM_ (\tool -> findExecutable tool >>= mapM_ (\path -> createFileLink path (folder </> tool))) ["dirname", "mkdir", "cat"]
    withEnv "PATH" (Just folder) action
