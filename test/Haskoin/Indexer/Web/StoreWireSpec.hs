{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE OverloadedStrings #-}

-- | The refusals of Haskoin Store 3, asked again of the indexer: each
-- request that the store answered with an error, on a route that the
-- indexer serves, must get the same status, the same headers
-- @Content-Type@, @Allow@ and @Retry-After@, and the same body, so that
-- haskoin-wallet reads both servers alike.
--
-- The records are those of the store's own test of its refusals, copied
-- in @test\/data\/store-wire\/@ (the head of each file says from where).
-- None depends on the chain: a wrong method, a parameter that the route
-- does not take, a value that does not parse, a bound, a path whose part
-- does not parse, a block that no chain has. The store wrote @*@ in place
-- of each long value; 'starValues' gives the value that the indexer is
-- asked with in each place, and a test checks that the store writes each
-- request so asked as it was recorded.
--
-- The indexer answers some records otherwise on purpose: 'onPurpose'
-- lists each, with the answer of the indexer and the reason.
module Haskoin.Indexer.Web.StoreWireSpec (spec) where

import Data.ByteString (ByteString)
import Data.ByteString.Lazy qualified as L
import Data.CaseInsensitive qualified as CI
import Data.Char (isAlphaNum, isDigit)
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding (decodeUtf8Lenient, encodeUtf8)
import Data.Text.IO qualified as T
import Haskoin.Indexer.Layers (Layers)
import Haskoin.Indexer.RegtestIndex
import Haskoin.Indexer.Web.Limits (defaultLimits)
import Haskoin.Indexer.WebCalls (Reply (..), call, serveLayers, serveLayersOn)
import Haskoin.Network.Constants (bchRegTest)
import Network.Wai (Application)
import Test.Hspec

spec :: Spec
spec = do
  core <- runIO (records "test/data/store-wire/BitcoinCore.txt")
  cash <- runIO (records "test/data/store-wire/BitcoinCashNode.txt")
  aroundAll withRegtestIndex . describe "the refusals of Haskoin Store 3 on Bitcoin Core" $
    replay (serveLayers defaultLimits) coreValues core
  aroundAll withCashRegtestIndex . describe "the refusals of Haskoin Store 3 on Bitcoin Cash Node" $
    replay (serveLayersOn bchRegTest defaultLimits) cashValues cash
  describe "the answers that differ on purpose" $
    it "name only requests of the records of the store" $
      [request | (request, _) <- onPurpose, request `notElem` map (.request) (core <> cash)] `shouldBe` []

-- | A request that the store refused, and its answer, as the store wrote
-- them.
data Record = Record
  { request :: Text,
    answer :: Text
  }

-- | The records of a file: a request, then its answer indented by two
-- spaces; a line that starts with @#@ is a comment.
records :: FilePath -> IO [Record]
records file = pairs . filter (not . T.isPrefixOf "#") . T.lines <$> T.readFile file
  where
    pairs = \case
      request : answer : rest -> Record request (T.drop 2 answer) : pairs rest
      _ -> []

-- | Asks the indexer each request of the records, and compares its answer
-- with the store's, or with the one that 'onPurpose' gives.
replay :: (Layers -> IO Application) -> [(Text, Text)] -> [Record] -> SpecWith Regtest
replay serveOn values recorded = do
  it "asks each request with values that the store writes as it recorded them" $ \_ ->
    [r.request | r <- recorded, blurRequest (asked values r.request) /= r.request] `shouldBe` []
  mapM_ answers recorded
  where
    answers r = case lookup r.request onPurpose of
      Nothing -> it ("answers " <> T.unpack r.request <> " as Haskoin Store 3") (check r.answer)
      Just ours -> it ("answers " <> T.unpack r.request <> " with no OPTIONS in Allow") (check ours)
      where
        check expected regtest = do
          app <- serveOn regtest.layers
          rendered <$> send app (asked values r.request) `shouldReturn` expected

-- | The request of a record with each @*@ written as the value of its
-- place: the first pair whose text holds it, in order.
asked :: [(Text, Text)] -> Text -> Text
asked values request = foldl (\text (star, value) -> T.replace star value text) request values

-- | Sends a request written as a record writes it: the method, the target,
-- and @with a body@ for a body, which the store does not record. The body
-- sent is @zz@ of type @text\/plain@, one that the store's test sends to
-- every route that it sends a body to. The answer of @HEAD@ has no body:
-- Warp sends none, as the store sends none.
send :: Application -> Text -> IO (ByteString, Reply)
send app request = do
  let (line, body) = maybe (request, Nothing) (,Just "zz") (T.stripSuffix " with a body" request)
      (method, target) = T.breakOn " " line
  reply <- call app (encodeUtf8 method) (encodeUtf8 (T.drop 1 target)) [("Content-Type", "text/plain") | Just _ <- [body]] (fromMaybe "" body)
  pure (encodeUtf8 method, reply)

-- | An answer as the store records it: the status, the headers that count
-- in their order, and the body, with each long value written @*@.
rendered :: (ByteString, Reply) -> Text
rendered (method, reply) =
  T.unwords (T.pack (show reply.status) : [text (CI.original name) <> ": " <> text value | (name, value) <- reply.headers, name `elem` ["Content-Type", "Allow", "Retry-After"]])
    <> " "
    <> blur (const False) (if method == "HEAD" then "" else text (L.toStrict reply.body))
  where
    text = decodeUtf8Lenient

-- | A request as the store records it: also a number of 9 to 13 digits,
-- such as a time, is written @*@.
blurRequest :: Text -> Text
blurRequest = blur (\t -> T.length t >= 9 && T.length t <= 13 && T.all isDigit t)

-- | Writes @*@ in place of each run of more than 20 letters, digits and
-- colons, and of each run that a test picks, as the store does
-- (@expectation@ of its @Haskoin.Store.Wire@).
blur :: (Text -> Bool) -> Text -> Text
blur also = T.concat . map star . T.groupBy (\x y -> keep x == keep y)
  where
    star t
      | T.length t > 20 && T.all keep t = "*"
      | also t = "*"
      | otherwise = t
    keep c = isAlphaNum c || c == ':'

-- | The values of the places of @*@ in the records of Bitcoin Core: an
-- address of regtest, a block that the chain does not have, the id of a
-- transaction, and, for any other parameter, the number of 23 digits that
-- the store's test sends as a wrong value.
coreValues :: [(Text, Text)]
coreValues =
  [ ("/address/*/", "/address/mqxifWtrBAqDkQv2eh1jaPCKcqnLapRtGx/"),
    ("/transactions/block/*", "/transactions/block/abababababababababababababababababababababababababababababababab"),
    ("addresses=*%*", "addresses=mqxifWtrBAqDkQv2eh1jaPCKcqnLapRtGx%2CmqxifWtrBAqDkQv2eh1jaPCKcqnLapRtGx"),
    (txidsStar, txidsValue),
    ("=*", "=99999999999999999999999")
  ]

-- | The values of the places of @*@ in the records of Bitcoin Cash Node:
-- those of 'coreValues', with a CashAddr of regtest, whose colon a query
-- writes @%3A@, so that the store kept its prefix.
cashValues :: [(Text, Text)]
cashValues =
  [ ("/address/*/", "/address/bchreg:qrvrq4wrxfaaem5nza27h6smhw4zexms8uyu0kf8jj/"),
    ("/transactions/block/*", "/transactions/block/abababababababababababababababababababababababababababababababab"),
    ("bchreg%*", "bchreg%3Aqrvrq4wrxfaaem5nza27h6smhw4zexms8uyu0kf8jj"),
    (txidsStar, txidsValue),
    ("=*", "=99999999999999999999999")
  ]

-- | Three ids of transactions, as the records write them, and as they are
-- asked: the id of the coinbase of block 240, three times.
txidsStar, txidsValue :: Text
txidsStar = "txids=*%*%*"
txidsValue = "txids=61cbe72c4f3cc9e66fd6ae6c00ca0d646050409588381f4ee595cc697f1d43c0%2C61cbe72c4f3cc9e66fd6ae6c00ca0d646050409588381f4ee595cc697f1d43c0%2C61cbe72c4f3cc9e66fd6ae6c00ca0d646050409588381f4ee595cc697f1d43c0"

-- | The records that the indexer answers otherwise on purpose, with its
-- answer. Each is a method that the path does not have. The store names
-- @OPTIONS@ among the methods of every path, since it answers the
-- question that a browser asks before a page of another site sends a
-- request (a preflight). The indexer answers none, so that no page of
-- another site reads what a wallet asks ("Haskoin.Indexer.Web.Application"),
-- and names only the methods that it answers.
onPurpose :: [(Text, Text)]
onPurpose =
  [ ("DELETE /address/*/transactions?limit=2&offset=1", getHead),
    ("DELETE /address/balances?addresses=*%*", getHeadPost),
    ("DELETE /address/balances?addresses=bchreg%*%2Cbchreg%*", getHeadPost),
    ("DELETE /address/unspent?addresses=*%*&limit=2&offset=1", getHeadPost),
    ("DELETE /address/unspent?addresses=bchreg%*%2Cbchreg%*&limit=2&offset=1", getHeadPost),
    ("DELETE /block/best", getHead),
    ("DELETE /block/heights?heights=1%2C100%2C1100", getHeadPost),
    ("DELETE /block/latest", getHead),
    ("DELETE /health", getHead),
    ("DELETE /transactions with a body", postGetHead),
    ("DELETE /transactions/block/*", getHead),
    ("DELETE /transactions/raw?txids=*%*%*", getHeadPost),
    ("DELETE /transactions?txids=*%*%*", postGetHead),
    ("POST /address/*/transactions?limit=2&offset=1", getHead),
    ("POST /block/best", getHead),
    ("POST /block/latest", getHead),
    ("POST /health", getHead),
    ("POST /transactions/block/*", getHead),
    ("PUT /address/*/transactions?limit=2&offset=1", getHead),
    ("PUT /address/balances?addresses=*%*", getHeadPost),
    ("PUT /address/balances?addresses=bchreg%*%2Cbchreg%*", getHeadPost),
    ("PUT /address/unspent?addresses=*%*&limit=2&offset=1", getHeadPost),
    ("PUT /address/unspent?addresses=bchreg%*%2Cbchreg%*&limit=2&offset=1", getHeadPost),
    ("PUT /block/best", getHead),
    ("PUT /block/heights?heights=1%2C100%2C1100", getHeadPost),
    ("PUT /block/latest", getHead),
    ("PUT /health", getHead),
    ("PUT /transactions with a body", postGetHead),
    ("PUT /transactions/block/*", getHead),
    ("PUT /transactions/raw?txids=*%*%*", getHeadPost),
    ("PUT /transactions?txids=*%*%*", postGetHead)
  ]
  where
    getHead = "405 Allow: GET, HEAD Content-Type: application/json {\"error\":\"method-not-allowed\",\"message\":\"Method not allowed: the path has GET, HEAD\",\"allow\":[\"GET\",\"HEAD\"]}"
    getHeadPost = "405 Allow: GET, HEAD, POST Content-Type: application/json {\"error\":\"method-not-allowed\",\"message\":\"Method not allowed: the path has GET, HEAD, POST\",\"allow\":[\"GET\",\"HEAD\",\"POST\"]}"
    postGetHead = "405 Allow: POST, GET, HEAD Content-Type: application/json {\"error\":\"method-not-allowed\",\"message\":\"Method not allowed: the path has POST, GET, HEAD\",\"allow\":[\"POST\",\"GET\",\"HEAD\"]}"
