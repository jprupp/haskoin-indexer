{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedRecordDot #-}

-- | The folder of a wallet index at a start: the mode file read and
-- written, its one writer, the request of a new first sync read and
-- written, the generation folders that the mode file no longer names,
-- and the test of hard links.
module Haskoin.Indexer.Wallet.Mode.FolderSpec (spec) where

import Control.Concurrent.Async (concurrently_)
import Data.Bits ((.&.))
import Data.IORef (newIORef, readIORef, writeIORef)
import Data.List (sort)
import GHC.IO.Exception (IOErrorType (..), IOException (..))
import Haskoin.Indexer.ModeFiles (firstWalletFile, firstWalletIndex, generation)
import Haskoin.Indexer.RegtestData (withFolderOf)
import Haskoin.Indexer.Wallet.Mode.File (ModeFile (..), ModeFileError (..), Reindex (..))
import Haskoin.Indexer.Wallet.Mode.Folder
import Haskoin.Indexer.Wallet.Mode.Request (RequestId (..))
import Haskoin.Indexer.Wallet.Mode.Start (Holds (..))
import System.Directory (copyFile, createDirectory, doesFileExist, listDirectory)
import System.FilePath ((</>))
import System.IO (readFile')
import System.Posix.Files (fileMode, getFileStatus)
import Test.Hspec

spec :: Spec
spec = do
  readSpec
  writerSpec
  requestSpec
  unnamedSpec
  linksSpec

readSpec :: Spec
readSpec = describe "the mode file of a folder" $ do
  it "is none in a folder without one" $
    withFolderOf [] $ \folder ->
      readModeFile folder `shouldReturn` Nothing
  it "is written as its text, in the file wallet" $
    withFolderOf [] $ \folder -> do
      writeModeFile folder firstWalletIndex
      readFile' (folder </> "wallet") `shouldReturn` firstWalletFile
  it "is read back as written" $
    withFolderOf [] $ \folder -> do
      writeModeFile folder firstWalletIndex
      readModeFile folder `shouldReturn` Just (Right firstWalletIndex)
  it "is refused with the reason of the system when it cannot be read, as a folder in its place, and never taken for no file" $
    withFolderOf [] $ \folder -> do
      createDirectory (folder </> "wallet")
      readModeFile folder `shouldReturn` Just (Left (Unreadable "is a directory"))
  it "is given with whether the folder holds a manifest" $
    withFolderOf [] $ \folder -> do
      writeFile (folder </> "manifest") ""
      writeModeFile folder firstWalletIndex
      readHolds folder `shouldReturn` Holds {manifest = True, modeFile = Just (Right firstWalletIndex)}

unnamedSpec :: Spec
unnamedSpec = describe "the generation folders that the mode file does not name" $ do
  it "are deleted, and named in the order of their names, and nothing else of the folder is" $
    withFolderOf [] $ \folder -> do
      mapM_ (createDirectory . (folder </>)) ["wallet-3", "wallet-1", "wallet-2", "wallet-x", "node"]
      writeFile (folder </> "wallet-2" </> "descriptors") ""
      let mode = firstWalletIndex {live = generation 2}
      writeModeFile folder mode
      removed <- removeUnnamed folder mode
      kept <- sort <$> listDirectory folder
      (removed, kept) `shouldBe` (["wallet-1", "wallet-3"], ["node", "wallet", "wallet-2", "wallet-x"])

writerSpec :: Spec
writerSpec = describe "a change of the mode file" $ do
  it "writes the whole file, changed, when its check holds" $
    withFolderOf [] $ \folder -> do
      writer <- newModeWriter folder firstWalletIndex
      changeMode writer (const (pure True)) (\mode -> mode {reindex = Just ReindexWanted}) `shouldReturn` True
      readFile' (folder </> "wallet") `shouldReturn` "haskoin-indexer-wallet 1\nnetwork btcreg\nwidth 64\nlive wallet-1\nreindex wanted\nend\n"
  it "changes nothing, and writes nothing, when its check does not hold" $
    withFolderOf [] $ \folder -> do
      writer <- newModeWriter folder firstWalletIndex
      changeMode writer (const (pure False)) (\mode -> mode {reindex = Just ReindexWanted}) `shouldReturn` False
      (,) <$> currentMode writer <*> doesFileExist (folder </> "wallet") `shouldReturn` (firstWalletIndex, False)
  it "runs its check on the fields as the change before it left them" $
    withFolderOf [] $ \folder -> do
      writer <- newModeWriter folder firstWalletIndex
      _ <- changeMode writer (const (pure True)) (\mode -> mode {offline = True})
      seen <- newIORef False
      _ <- changeMode writer (\mode -> True <$ writeIORef seen mode.offline) id
      readIORef seen `shouldReturn` True
  it "keeps the changes of two threads that change their own fields at once" $
    withFolderOf [] $ \folder -> do
      writer <- newModeWriter folder firstWalletIndex
      concurrently_
        (changeMode writer (const (pure True)) (\mode -> mode {reindex = Just ReindexStarted}))
        (changeMode writer (const (pure True)) (\mode -> mode {offline = True}))
      readFile' (folder </> "wallet") `shouldReturn` "haskoin-indexer-wallet 1\nnetwork btcreg\nwidth 64\nlive wallet-1\nreindex started\noffline first\nend\n"
  it "keeps the id of the request that the index took when it changes another field" $
    withFolderOf [] $ \folder -> do
      writer <- newModeWriter folder firstWalletIndex {request = Just (RequestId "5f0c2e9a41d3b8c76e1f0a9d2b4c6e83")}
      _ <- changeMode writer (const (pure True)) (\mode -> mode {offline = True})
      readFile' (folder </> "wallet") `shouldReturn` "haskoin-indexer-wallet 1\nnetwork btcreg\nwidth 64\nlive wallet-1\noffline first\nrequest 5f0c2e9a41d3b8c76e1f0a9d2b4c6e83\nend\n"
  it "writes nothing when it changes nothing" $
    withFolderOf [] $ \folder -> do
      writer <- newModeWriter folder firstWalletIndex
      changeMode writer (const (pure True)) id `shouldReturn` True
      doesFileExist (folder </> "wallet") `shouldReturn` False

requestSpec :: Spec
requestSpec = describe "the request of a new first sync of a folder" $ do
  it "is none in a folder without one" $
    withFolderOf [] $ \folder ->
      readRequest folder `shouldReturn` Nothing
  it "is read as the id of the line of its file" $
    withFolderOf [] $ \folder -> do
      writeFile (folder </> "new-sync-request") "5f0c2e9a41d3b8c76e1f0a9d2b4c6e83\n"
      readRequest folder `shouldReturn` Just (Right (RequestId "5f0c2e9a41d3b8c76e1f0a9d2b4c6e83"))
  it "is refused when its file does not hold one id, and never taken for no request" $
    withFolderOf [] $ \folder -> do
      writeFile (folder </> "new-sync-request") "yes\n"
      readRequest folder `shouldReturn` Just (Left "does not hold the id of a request, 32 hex digits on one line")
  it "is refused with the reason of the system when it cannot be read, as a folder in its place" $
    withFolderOf [] $ \folder -> do
      createDirectory (folder </> "new-sync-request")
      readRequest folder `shouldReturn` Just (Left "cannot be read: is a directory")
  it "is written as one id that the folder reads back, in a file of its owner's only, and nothing else" $
    withFolderOf [] $ \folder -> do
      writeRequest folder
      read' <- readRequest folder
      permissions <- (.&. 0o777) . fileMode <$> getFileStatus (folder </> "new-sync-request")
      names <- listDirectory folder
      (fmap (either (const "refused") (const "an id")) read', permissions, names) `shouldBe` (Just "an id", 0o600, ["new-sync-request"])
  it "is a new id at each request, in the place of the one before" $
    withFolderOf [] $ \folder -> do
      writeFile (folder </> "new-sync-request") "5f0c2e9a41d3b8c76e1f0a9d2b4c6e83\n"
      writeRequest folder
      read' <- readRequest folder
      -- 16 random bytes: the old id again has odds of 2^-128
      let which = either (const "refused") (\(RequestId text) -> if text == "5f0c2e9a41d3b8c76e1f0a9d2b4c6e83" then "the old id" else "a new id")
      fmap which read' `shouldBe` Just "a new id"

linksSpec :: Spec
linksSpec = describe "the test of hard links" $ do
  it "finds that the filesystem of the temporary folder makes them, and leaves no file" $
    withFolderOf [] $ \folder -> do
      hardLinksWork folder `shouldReturn` Right ()
      listDirectory folder `shouldReturn` []
  it "refuses a filesystem that refuses the link, with the reason of the system, and leaves no file" $
    withFolderOf [] $ \folder -> do
      linksWork (\_ _ -> ioError (IOError Nothing PermissionDenied "createLink" "Operation not permitted" Nothing Nothing)) folder
        `shouldReturn` Left "Operation not permitted"
      listDirectory folder `shouldReturn` []
  it "refuses a filesystem that makes a copy in the place of a link, and leaves no file" $
    withFolderOf [] $ \folder -> do
      linksWork copyFile folder `shouldReturn` Left "the second name is a copy of the file, not a link to it"
      listDirectory folder `shouldReturn` []
  it "removes what a test that stopped left before it, and leaves no file" $
    withFolderOf [] $ \folder -> do
      writeFile (folder </> "link-test") "left"
      writeFile (folder </> "link-test-link") "left"
      hardLinksWork folder `shouldReturn` Right ()
      listDirectory folder `shouldReturn` []
