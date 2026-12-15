-- | A request of a new first sync: the text of its file, byte for byte,
-- and the rule that says whether a start has taken it.
module Haskoin.Indexer.Wallet.Mode.RequestSpec (spec) where

import Haskoin.Indexer.Wallet.Mode.Request
import Test.Hspec

spec :: Spec
spec = do
  pendingSpec
  fileSpec

-- | The id of a request, as the file and the mode file write it.
anId :: RequestId
anId = RequestId "5f0c2e9a41d3b8c76e1f0a9d2b4c6e83"

-- | The id of a later request.
laterId :: RequestId
laterId = RequestId "0a1b2c3d4e5f60718293a4b5c6d7e8f9"

pendingSpec :: Spec
pendingSpec = describe "a request that a start has not taken" $ do
  it "is none when the folder holds no request" $
    pendingRequest (Just anId) Nothing `shouldBe` Nothing
  it "is none when the folder holds no request and the index took none" $
    pendingRequest Nothing Nothing `shouldBe` Nothing
  it "is none when the mode file holds the id of the request" $
    pendingRequest (Just anId) (Just anId) `shouldBe` Nothing
  it "is the request of the folder when its id differs from the one that the index took" $
    pendingRequest (Just anId) (Just laterId) `shouldBe` Just laterId
  it "is the request of the folder when the index took none" $
    pendingRequest Nothing (Just anId) `shouldBe` Just anId

fileSpec :: Spec
fileSpec = describe "the file of a request" $ do
  it "is the file new-sync-request of the folder of the index" $
    requestPath "/data/index" `shouldBe` "/data/index/new-sync-request"
  it "holds the id on one line" $
    renderRequest anId `shouldBe` "5f0c2e9a41d3b8c76e1f0a9d2b4c6e83\n"
  it "is read back as the id of its line" $
    parseRequest "5f0c2e9a41d3b8c76e1f0a9d2b4c6e83\n" `shouldBe` Just anId
  it "is refused when its line has no end of line, as a file cut short" $
    parseRequest "5f0c2e9a41d3b8c76e1f0a9d2b4c6e83" `shouldBe` Nothing
  it "is refused when it is empty" $
    parseRequest "" `shouldBe` Nothing
  it "is refused when it holds two lines" $
    parseRequest "5f0c2e9a41d3b8c76e1f0a9d2b4c6e83\n0a1b2c3d4e5f60718293a4b5c6d7e8f9\n" `shouldBe` Nothing
  it "is refused when its id is in upper case, which would give one request two ids" $
    parseRequest "5F0C2E9A41D3B8C76E1F0A9D2B4C6E83\n" `shouldBe` Nothing
  it "is refused when its id has 31 hex digits" $
    parseRequest "5f0c2e9a41d3b8c76e1f0a9d2b4c6e8\n" `shouldBe` Nothing
  it "is refused when its id has a character that is no hex digit" $
    parseRequest "5f0c2e9a41d3b8c76e1f0a9d2b4c6e8g\n" `shouldBe` Nothing
