{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoFieldSelectors #-}

-- | The requests of the comparison of a whole chain: every route with its
-- errors, forms, wrong methods, more than 5,000 items, and answers asked
-- compressed ('chainRequests'); and on Bitcoin Cash, each address in each
-- of its forms ('formRequests').
--
-- Pure: the facts of the chain come from the node first ('Facts',
-- "Trial.Chain"), with the few values that need a call.
module Trial.Requests
  ( Facts (..),
    Inputs (..),
    chainRequests,
    formRequests,
    compressionRequests,
    publish,
    form,
    gridQuery,
  )
where

import Data.ByteString (ByteString)
import Data.List (sortOn)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Ord (Down (..))
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as T
import Network.HTTP.Types (HeaderName)
import Trial.Addresses (addressForms)
import Trial.Ask (Request (..), get)
import Trial.Rpc (shown)

-- | The blocks, the transactions and the addresses of the main chain, and
-- the blocks of the other branches that the node has, as it gives them.
data Facts = Facts
  { -- | the hash and the time of each block of the main chain, by height
    blocks :: ![(Text, Integer)],
    -- | the ids of the transactions of the main chain, in their order
    txids :: ![Text],
    -- | the ids of the transactions that pay each address, in their order
    paid :: !(Map Text [Text]),
    -- | the hashes of the blocks of other branches
    stale :: ![Text],
    -- | the ids of the transactions of those blocks
    staleTxs :: ![Text]
  }

-- | What the requests need beside the facts of the chain.
data Inputs = Inputs
  { cash :: !Bool,
    -- | an address that no output pays
    unpaid :: !Text,
    -- | an address of mainnet
    mainnet :: !Text,
    -- | the last transaction of the chain, in hex
    lastRaw :: !Text,
    -- | whether requests come from another address of the machine too
    fromOther :: !Bool
  }

-- | A block hash that no chain has.
unknown :: Text
unknown = T.replicate 32 "ab"

-- | The headers of a form.
form :: [(HeaderName, ByteString)]
form = [("Content-Type", "application/x-www-form-urlencoded")]

-- | A request of kind @publish@, which publishes a transaction in hex.
publish :: Text -> Text -> Request
publish kind hex = Request {kind, method = "POST", target = "/transactions", body = Just (T.encodeUtf8 hex), headers = [("Content-Type", "text/plain")]}

-- | A GET of a target that is text.
getT :: Text -> Text -> Request
getT kind = get kind . T.encodeUtf8

-- | A POST of a form.
postForm :: Text -> Text -> Text -> [(HeaderName, ByteString)] -> Request
postForm kind target body headers = Request {kind, method = "POST", target = T.encodeUtf8 target, body = Just (T.encodeUtf8 body), headers}

-- | Groups of at most so many items.
chunks :: Int -> [a] -> [[a]]
chunks size = \case
  [] -> []
  list -> take size list : chunks size (drop size list)

-- | The query of a list of an address: its limit, offset and start, each
-- left out when 'Nothing', joined by @&@.
gridQuery :: Maybe Text -> Maybe Text -> Maybe Text -> Text
gridQuery limit offset start = T.intercalate "&" [k <> "=" <> v | (k, Just v) <- [("limit", limit), ("offset", offset), ("height", start)]]

-- | Every request of the comparison of a chain.
chainRequests :: Facts -> Inputs -> [Request]
chainRequests facts inputs =
  concat
    [ blockRequests facts,
      transactionRequests facts,
      addressRequests facts inputs,
      gridRequests facts,
      otherRequests facts inputs,
      formsAndMethods facts,
      compressionRequests facts inputs.fromOther,
      boundRequests facts,
      publishRequests inputs,
      if inputs.cash then formRequests (Map.keys facts.paid) else []
    ]

-- | The best and latest block, the blocks by height, the transactions of
-- each block, and their errors.
blockRequests :: Facts -> [Request]
blockRequests facts =
  concat [[getT "best" ("/block/best" <> notx), getT "latest" ("/block/latest" <> notx)] | notx <- ["", "?notx=true", "?notx=false", "?notx=yes", "?notx=", "?notx=TRUE", "?foo=1", "?notx=true&notx=false", "?notx"]]
    <> concat [[getT "heights" ("/block/heights?heights=" <> heights group <> "&notx=true"), getT "heights" ("/block/heights?heights=" <> heights group)] | group <- chunks 25 [0 .. top]]
    <> [getT "heights errors" ("/block/heights" <> query) | query <- heightErrors]
    <> [getT "block transactions" ("/transactions/block/" <> h) | h <- hashes]
    <> [getT "block transactions errors" target | target <- blockErrors]
  where
    top = length facts.blocks - 1
    hashes = map fst facts.blocks
    heights = T.intercalate "," . map (T.pack . show)
    heightErrors =
      [ "",
        "?heights=",
        "?heights=a",
        "?heights=1,,2",
        "?heights=-1",
        "?heights=1%2C2",
        "?heights=3,1,3," <> T.pack (show (top + 5)),
        "?heights=4294967296",
        "?heights=0&notx=yes",
        "?heights=1&foo=2",
        "?heights=+1",
        "?heights=01",
        "?heights=1&heights=2"
      ]
    blockErrors =
      [ "/transactions/block/" <> unknown,
        "/transactions/block/zz",
        "/transactions/block/",
        "/transactions/block/" <> (hashes !! 1) <> "?notx=true",
        "/transactions/block/" <> T.toUpper (hashes !! 1)
      ]
        <> ["/transactions/block/" <> h | h <- facts.stale]

-- | The transactions, whole and raw, and their errors.
transactionRequests :: Facts -> [Request]
transactionRequests facts =
  concat [[getT "transactions" ("/transactions?txids=" <> joined), getT "raw transactions" ("/transactions/raw?txids=" <> joined)] | batch <- chunks 100 txids, let joined = T.intercalate "," batch]
    <> concat [[getT "transactions errors" ("/transactions" <> query), getT "raw transactions errors" ("/transactions/raw" <> query)] | query <- errors]
  where
    txids = facts.txids
    t i = txids !! i
    errors =
      [ "",
        "?txids=",
        "?txids=zz",
        "?txids=" <> unknown,
        "?txids=" <> T.intercalate "," [t 5, t 5, unknown, t 3],
        "?txids=" <> t 5 <> "&limit=1",
        "?txids=" <> T.toUpper (t 5)
      ]
        <> ["?txids=" <> s | s <- facts.staleTxs]

-- | The balances, and the lists of each address with a few limits.
addressRequests :: Facts -> Inputs -> [Request]
addressRequests facts inputs =
  [getT "balances" ("/address/balances?addresses=" <> T.intercalate "," batch) | batch <- chunks 100 names]
    <> [getT "balances errors" ("/address/balances" <> query) | query <- balanceErrors]
    <> concat
      [ [getT "address transactions" ("/address/" <> name <> "/transactions" <> query), getT "unspent" ("/address/unspent?addresses=" <> name <> (if T.null query then "" else "&" <> T.drop 1 query))]
      | name <- names,
        query <- ["", "?limit=0", "?limit=1&offset=1", "?limit=3&offset=2"]
      ]
    <> concat
      [ [ getT "unspent of several" ("/address/unspent?limit=0&addresses=" <> T.intercalate "," group),
          getT "unspent of several" ("/address/unspent?limit=7&offset=3&addresses=" <> T.intercalate "," (reverse group))
        ]
      | group <- chunks 50 names
      ]
  where
    names = Map.keys facts.paid
    first = (names !! 0)
    balanceErrors =
      [ "",
        "?addresses=",
        "?addresses=zz",
        "?addresses=" <> inputs.mainnet,
        "?addresses=" <> T.intercalate "," [first, first, inputs.unpaid],
        "?addresses=" <> first <> "&limit=1",
        "?addresses=" <> T.toUpper first
      ]

-- | The grid of limits, offsets and starts, on the busiest addresses and
-- on four others spread over the sorted list: every start that a list
-- reads (a height, a time, a block, a transaction), and numbers past
-- every bound.
gridRequests :: Facts -> [Request]
gridRequests facts =
  concat
    [ [ getT "address transactions grid" ("/address/" <> name <> "/transactions" <> prefixed "?" query),
        getT "unspent grid" ("/address/unspent?addresses=" <> name <> prefixed "&" query)
      ]
    | name <- busiest,
      let own = Map.findWithDefault [] name facts.paid
          -- the first, middle and last transactions of the address
          cases = starts <> map Just (take 1 own <> [own !! (length own `div` 2)] <> drop (length own - 1) own <> [facts.txids !! (length facts.txids `div` 3)]),
      limit <- Nothing : map Just ["0", "1", "2", "50", "101", "1000", "4294967296", "200001"],
      offset <- Nothing : map Just ["0", "1", "7", "100", "999", "50000", "50001", "4294967296"],
      start <- cases,
      let query = gridQuery limit offset start
    ]
  where
    names = Map.keys facts.paid
    top = length facts.blocks - 1
    busiest = take 4 (sortOn (Down . length . (facts.paid Map.!)) names) <> spread 4 names
    times = [snd (facts.blocks !! h) | h <- [0, 1, top `div` 2, top - 2, top]]
    starts =
      Nothing
        : map Just (["0", "1", shown (top `div` 2), shown top, shown (top + 5), "1230768000", "1230768001", "99999999999"] <> map shown times <> map (shown . (+ 1)) times <> map (shown . subtract 1) times)
          <> map Just ([fst (facts.blocks !! (top `div` 2)), unknown] <> facts.stale <> facts.staleTxs)

-- | Text joined after a separator, or nothing when it is empty.
prefixed :: Text -> Text -> Text
prefixed separator query = if T.null query then "" else separator <> query

-- | So many items spread evenly over a list: the Python trial took them at
-- random with a fixed seed.
spread :: Int -> [a] -> [a]
spread count list = [list !! ((i * length list) `div` (count + 1)) | i <- [1 .. count], not (null list)]

-- | The errors of the lists, and the other paths.
otherRequests :: Facts -> Inputs -> [Request]
otherRequests facts inputs =
  concat
    [ [getT "list errors" ("/address/" <> first <> "/transactions" <> query), getT "list errors" ("/address/unspent?addresses=" <> first <> "&" <> T.drop 1 query)]
    | query <- ["?limit=-1", "?limit=abc", "?offset=-1", "?offset=x", "?height=abc", "?height=-5", "?limit=", "?offset=", "?height=", "?limit=1&foo=1", "?limit=1.5", "?height=" <> T.take 63 unknown]
    ]
    <> [getT "other" target | target <- others]
  where
    names = Map.keys facts.paid
    first = (names !! 0)
    others =
      [ "/address/zz/transactions",
        "/address/" <> inputs.mainnet <> "/transactions",
        "/address/" <> inputs.unpaid <> "/transactions",
        "/address/" <> first <> "," <> (names !! 1) <> "/transactions",
        "/address/unspent",
        "/address/unspent?addresses=" <> inputs.unpaid,
        "/nowhere",
        "/",
        "/block",
        "/block/best/",
        "//block//best",
        "/address/balances/"
      ]

-- | The same under POST, with a form, and the methods that a path does not
-- have: 405, with the methods of the path in Allow, and 404 on a path that
-- no route has.
formsAndMethods :: Facts -> [Request]
formsAndMethods facts =
  concat [[postForm "forms" target body form, postForm "forms" target body utf8Form] | (target, body) <- forms]
    <> [postForm "forms" "/transactions" ("txids=" <> (txids !! 0)) form, postForm "forms" "/block/best" "" form]
    <> [Request {kind = "methods", method, target = T.encodeUtf8 target, body = Nothing, headers = []} | target <- methodTargets, method <- ["HEAD", "PUT", "DELETE", "PATCH", "OPTIONS"]]
    <> [postForm "methods" target "" form | target <- postTargets]
  where
    names = Map.keys facts.paid
    txids = facts.txids
    hashes = map fst facts.blocks
    utf8Form = [("Content-Type", "application/x-www-form-urlencoded; charset=utf-8")]
    forms =
      [ ("/address/balances", "addresses=" <> T.intercalate "," (take 30 names)),
        ("/block/heights", "heights=1,2,3&notx=true"),
        ("/transactions/raw", "txids=" <> T.intercalate "," (take 20 txids)),
        ("/address/unspent", "addresses=" <> (names !! 0) <> "&limit=2"),
        ("/address/balances", "addresses=" <> (names !! 0) <> "%2C" <> (names !! 1)),
        ("/address/balances?addresses=" <> (names !! 2), "addresses=" <> (names !! 0))
      ]
    methodTargets =
      [ "/block/best",
        "/address/balances?addresses=" <> (names !! 0),
        "/nowhere",
        "/transactions",
        "/transactions/block/" <> (hashes !! 1),
        "/health",
        "/address/" <> (names !! 0) <> "/transactions",
        "/block/heights?heights=1",
        "/transactions/raw?txids=" <> (txids !! 0)
      ]
    postTargets = ["/block/best", "/block/latest", "/health", "/transactions/block/" <> (hashes !! 1), "/address/" <> (names !! 0) <> "/transactions"]

-- | Answers of every size asked compressed, in each coding: from the
-- loopback, for which the indexer compresses nothing, and from another
-- address of this machine (kind @compression@), when it has one.
compressionRequests :: Facts -> Bool -> [Request]
compressionRequests facts fromOther =
  [ (getT kind target) {headers = [("Accept-Encoding", coding)]}
  | kind <- "compression, loopback" : ["compression" | fromOther],
    target <- targets,
    coding <- ["gzip", "zstd", "gzip, zstd", "zstd;q=0, gzip", "br", "identity", "*"]
  ]
  where
    txids = facts.txids
    targets =
      [ "/block/best?notx=true",
        "/transactions?txids=" <> (txids !! 1),
        "/transactions?txids=" <> T.intercalate "," (take 4 txids),
        "/block/heights?heights=" <> T.intercalate "," (map (T.pack . show) [0 .. 24 :: Int]),
        "/address/balances?addresses=" <> T.intercalate "," (take 100 (Map.keys facts.paid)),
        "/block/heights?heights=zz",
        "/health"
      ]

-- | Past the bound of the items of a request: 5,000 in haskoin-store,
-- 200,000 in the indexer (5,000 for full transactions and blocks).
boundRequests :: Facts -> [Request]
boundRequests facts =
  concat
    [ [ postForm "bounds" "/address/balances" ("addresses=" <> repeated count first) form,
        postForm "bounds" "/block/heights" ("notx=true&heights=" <> repeated count "1") form
      ]
    | count <- [5000, 5001, 200001]
    ]
    <> concat
      [ [ postForm "bounds" "/address/unspent" ("limit=1&addresses=" <> repeated count first) form,
          postForm "bounds" "/transactions" ("txids=" <> repeated count (facts.txids !! 0)) form,
          postForm "bounds" "/block/heights" ("heights=" <> repeated count "1") form
        ]
      | count <- [5000, 5001]
      ]
  where
    first = Map.keys facts.paid !! 0
    repeated count item = T.intercalate "," (replicate count item)

-- | A transaction to publish: one in a block, and bodies that are not one.
publishRequests :: Inputs -> [Request]
publishRequests inputs =
  [publish "publish" body | body <- [raw, raw <> "\n", T.unwords (T.chunksOf 64 raw), raw <> "00", "zz", "", T.dropEnd 2 raw]]
    <> [(publish "publish" raw) {target = "/transactions?foo=1"}]
  where
    raw = inputs.lastRaw

-- | The routes of an address, of each address in each of its forms, and of
-- the first five forms of an address at once.
formRequests :: [Text] -> [Request]
formRequests names =
  concat
    [ concat
        [ [ getT "address forms" ("/address/balances?addresses=" <> t),
            getT "address forms" ("/address/unspent?addresses=" <> t <> "&limit=0"),
            getT "address forms" ("/address/" <> t <> "/transactions?limit=10")
          ]
        | t <- forms
        ]
        <> [ getT "address forms" ("/address/balances?addresses=" <> T.intercalate "," (take 5 forms)),
             getT "address forms" ("/address/unspent?limit=0&addresses=" <> T.intercalate "," (take 5 forms))
           ]
    | name <- names,
      let forms = map snd (addressForms name)
    ]
