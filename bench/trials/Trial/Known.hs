{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE NoFieldSelectors #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE OverloadedStrings #-}

-- | Why two answers of a request differ: a cause that
-- @docs\/design\/decisions.md@ lists (decision 4, "The comparison with Haskoin Store 3"), which the
-- trial counts ('knownCause'), or a new difference, for which the report
-- says where the answers differ ('whereDifferent').
--
-- Pure: each judgement reads the request and the two replies alone, and
-- the facts of the run that it names (the chain, the blocks of other
-- branches).
module Trial.Known
  ( knownCause,
    silentKind,
    silentCause,
    whereDifferent,
    firstDifference,
    HealthView (..),
    CheckView (..),
    healthViews,
  )
where

import Data.ByteString (ByteString)
import Data.ByteString qualified as B
import Data.ByteString.Char8 qualified as C
import Data.List (find, sort)
import Data.Maybe (fromMaybe, isJust, isNothing)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as T
import Network.HTTP.Types (parseQuery)
import Trial.Ask (Reply (..), Request (..), contentCoding)
import Trial.Json

-- | The cause of a difference between the replies of haskoin-store and of
-- the indexer to a request, on Bitcoin Cash or not, with the hashes of the
-- blocks of other branches; 'Nothing' for a new difference.
knownCause :: Bool -> [Text] -> Request -> Reply -> Reply -> Maybe Text
knownCause cash stale request store index = fst <$> find snd causes
  where
    (path, query) = C.break (== '?') request.target
    params = [(name, value) | (name, Just value) <- parseQuery query, not (B.null value)]
    get = request.method == "GET"
    alike = store.status == index.status && store.compared == index.compared
    causes =
      [ ( "the facts of /health that are of each server: its version, the moment, the ages, the texts, and the checks of \
          \haskoin-store that the indexer does not have, of its database and its fleet",
          get && path == "/health" && alike && sameHealth store.body index.body
        ),
        ( "OPTIONS, which haskoin-store answers for the pages of other sites and names among the methods of a path, and the indexer does not",
          request.method == "OPTIONS" || store.status == 405 && withoutOptions store == index
        ),
        ( "a request of more than 5,000 items, which the indexer answers up to 200,000",
          store.status == 400 && " > 5000\"" `B.isInfixOf` store.body && (index.status == 200 || " > 200000\"" `B.isInfixOf` index.body)
        ),
        ( "a transaction that a reorganisation gave back to the mempool of Bitcoin Cash Node, which haskoin-store 3.0.0 \
          \gives the second that it first entered, and the node and the indexer the second of its return",
          cash && alike && returnedLate store.body index.body
        ),
        ( "an answer that the indexer does not compress for a client of the loopback",
          request.kind == "compression, loopback" && isJust (contentCoding store) && isNothing (contentCoding index)
        ),
        ( "a number of 2^32 or more, which haskoin-store cuts to 32 bits",
          any (\(name, value) -> name `elem` ["offset", "heights"] && C.all (`elem` ['0' .. '9']) value && read (C.unpack value) >= (2 ^ (32 :: Int) :: Integer)) params
        ),
        ( "a block of another branch, which the indexer does not know",
          any ((`B.isInfixOf` request.target) . T.encodeUtf8) stale || path == "/block/heights" && mainChainOnly store `sameMainChain` mainChainOnly index
        ),
        ( "the page of the reference of haskoin-store, which the indexer does not serve",
          get && request.target == "/"
        )
      ]

-- | The prefix of the kinds of the requests about a transaction that left
-- the node's mempool with no message.
silentKind :: Text
silentKind = "left with no message: "

-- | The cause of the differences of the requests of 'silentKind':
-- haskoin-store 3 reads the node's mempool again only after its next
-- block, and keeps the transaction unconfirmed until then (its
-- @docs\/mempool-mirror.md@); the indexer compares its mempool with the
-- node's within seconds.
silentCause :: Text
silentCause =
  "a transaction that left the node's mempool with no message, evicted or expired, which haskoin-store keeps \
  \unconfirmed until its next block and the indexer removes"

-- | Whether two reports of /health agree on what both must agree on
-- ('healthViews').
sameHealth :: ByteString -> ByteString -> Bool
sameHealth store index = maybe False (\(a, b) -> sameJson (viewJson a) (viewJson b)) (healthViews store index)

-- | A refusal 405 of haskoin-store as the indexer gives it: without
-- OPTIONS among the methods of the path, in Allow and in the body.
withoutOptions :: Reply -> Reply
withoutOptions reply
  | B.null reply.body = reply {compared = headers}
  | otherwise = reply {body = maybe reply.body (T.encodeUtf8 . dumpsCompact . rewritten) (decodeJson reply.body), compared = headers}
  where
    allow = filter (`notElem` ["OPTIONS", ""]) (splitOn ", " (fromMaybe "" (lookup "Allow" reply.compared)))
    headers = [(name, if name == "Allow" then B.intercalate ", " allow else value) | (name, value) <- reply.compared]
    methods = map T.decodeUtf8 allow
    rewritten json =
      setKey "allow" (JArray (map JString methods)) $
        setKey "message" (JString ("Method not allowed: the path has " <> T.intercalate ", " methods)) json

-- | An object with a key set: in its place if it has it, else last, as
-- Python's @{**object, key: value}@.
setKey :: Text -> Json -> Json -> Json
setKey key value = \case
  JObject pairs
    | any ((== key) . fst) pairs -> JObject [(k, if k == key then value else v) | (k, v) <- pairs]
    | otherwise -> JObject (pairs <> [(key, value)])
  other -> other

-- | The parts of a text between a separator.
splitOn :: ByteString -> ByteString -> [ByteString]
splitOn separator whole = case B.breakSubstring separator whole of
  (before, after)
    | B.null after -> [before]
    | otherwise -> before : splitOn separator (B.drop (B.length separator) after)

-- | Whether two bodies differ only in seconds of the mempool, each earlier
-- in haskoin-store's: the time of a transaction that a reorganisation gave
-- back, which Bitcoin Cash Node sets to the second of its return
-- (@getmempoolentry@), and which haskoin-store 3.0.0 keeps from its first
-- entry, against its own rule (@docs\/mempool-mirror.md@, "The time of a
-- transaction of the pool"). The second is @block.mempool@ of an
-- unconfirmed item, and the @time@ of a whole unconfirmed transaction.
returnedLate :: ByteString -> ByteString -> Bool
returnedLate storeBody indexBody = case (decodeJson storeBody, decodeJson indexBody) of
  (Just a, Just b) ->
    let (changed, late) = unlate a b
     in sameJson changed b && any (\(x, y) -> not (sameJson x y)) late && all (\(x, y) -> number x <= number y) late
  _ -> False
  where
    -- each unconfirmed item of the store with the seconds of the indexer's
    unlate a b = case (a, b) of
      (JArray xs, JArray ys) | length xs == length ys -> let parts = zipWith unlate xs ys in (JArray (map fst parts), concatMap snd parts)
      (JObject _, JObject _)
        | Just x <- mempoolOf a,
          Just y <- mempoolOf b ->
            let withBlock = setKey "block" (fromMaybe JNull (lookupKey "block" b)) a
                withTime = case (lookupKey "time" a, lookupKey "time" b) of
                  (Just _, Just t) -> setKey "time" t withBlock
                  _ -> withBlock
             in (withTime, [(x, y)])
      _ -> (a, [])
    mempoolOf json = lookupKey "block" json >>= lookupKey "mempool"
    number = \case
      JInt n -> fromInteger n
      JFloat x -> x
      _ -> 0 / 0 :: Double

-- | The value of a key of an object.
lookupKey :: Text -> Json -> Maybe Json
lookupKey key = \case
  JObject pairs -> lookup key pairs
  _ -> Nothing

-- | An answer of /block/heights without the blocks of other branches: its
-- status, type and headers, and its blocks, or its body when it is no list.
mainChainOnly :: Reply -> (Int, Maybe ByteString, Either ByteString [Json], [(ByteString, ByteString)])
mainChainOnly reply = (reply.status, reply.contentType, blocks, reply.compared)
  where
    blocks = case decodeJson reply.body of
      Just (JArray all') | reply.status == 200 -> Right (filter mainChain all')
      _ -> Left reply.body
    mainChain block = case lookupKey "mainchain" block of
      Just (JBool True) -> True
      _ -> False

-- | Two answers of 'mainChainOnly' alike.
sameMainChain :: (Int, Maybe ByteString, Either ByteString [Json], [(ByteString, ByteString)]) -> (Int, Maybe ByteString, Either ByteString [Json], [(ByteString, ByteString)]) -> Bool
sameMainChain (s, t, a, h) (s', t', b, h') = s == s' && t == t' && h == h' && sameBlocks a b
  where
    sameBlocks (Right xs) (Right ys) = sameJson (JArray xs) (JArray ys)
    sameBlocks (Left x) (Left y) = x == y
    sameBlocks _ _ = False

-- | The facts of /health that are of each server: its version, the moment
-- of the answer, and the ages, which each takes at the moment of its
-- answer; the age of the mempool is the time since haskoin-store heard a
-- transaction or a block, and since the newest of their times for the
-- indexer, which keeps no time of its own.
ownFacts :: [(Text, Text)]
ownFacts = [("service", "version"), ("service", "time"), ("blocks", "age"), ("mempool", "age")]

-- | What one report of /health must agree on with another: its state, and
-- the checks that both have ('healthViews').
data HealthView = HealthView
  { ok :: !Json,
    degraded :: !Json,
    -- | by the type of the check
    checks :: ![(Text, CheckView)]
  }

-- | What a check of a report must agree on: its state, and the fields of
-- its data that both reports have.
data CheckView = CheckView
  { ok :: !Json,
    degraded :: !Json,
    fields :: ![(Text, Json)]
  }

-- | A view as JSON, to compare two whatever their order.
viewJson :: HealthView -> Json
viewJson view = JArray [view.ok, view.degraded, JObject [(name, JArray [c.ok, c.degraded, JObject c.fields]) | (name, c) <- view.checks]]

-- | What two answers of /health in the format of Haskoin Store 3 must
-- agree on, one view of each: the state of the report, and of each check
-- that both have, its state and each field of its data that both have,
-- but the facts of each server ('ownFacts'), and the @held@ of a store
-- that counts more than it has on their way ('uncountedHeld'). The texts
-- are each server's own words. 'Nothing' when one is not such a report.
healthViews :: ByteString -> ByteString -> Maybe (HealthView, HealthView)
healthViews storeBody indexBody = do
  store <- decodeJson storeBody
  index <- decodeJson indexBody
  storeChecks <- checksOf store
  indexChecks <- checksOf index
  let leftOut = ownFacts <> [("mempool", "held") | uncountedHeld storeChecks]
      shared = [name | (name, _) <- storeChecks, isJust (lookup name indexChecks)]
      dataOf checks name = maybe [] objectPairs (lookup name checks >>= lookupKey "data")
      fieldsOf name = [field | (field, _) <- dataOf storeChecks name, isJust (lookup field (dataOf indexChecks name)), (name, field) `notElem` leftOut]
      view health checks =
        HealthView
          { ok = keyOr "ok" health,
            degraded = keyOr "degraded" health,
            checks =
              [ (name, CheckView {ok = keyOr "ok" check, degraded = keyOr "degraded" check, fields = [(f, fromMaybe JNull (lookup f (dataOf checks name))) | f <- fieldsOf name]})
              | name <- shared,
                Just check <- [lookup name checks]
              ]
          }
  pure (view store storeChecks, view index indexChecks)
  where
    keyOr key json = fromMaybe JNull (lookupKey key json)
    objectPairs = \case
      JObject pairs -> pairs
      _ -> []
    checksOf health = case lookupKey "checks" health of
      Just (JArray checks) -> Just [(name, check) | check <- checks, Just (JString name) <- [lookupKey "type" check]]
      _ -> Nothing

-- | Whether the check of the mempool of haskoin-store counts as held more
-- transactions than it has on their way. haskoin-core defines @held@ as
-- transactions being offered, or waiting for one that they spend from,
-- which @known@ counts too; the mirror of haskoin-store 3 counts every id
-- of its lists, also one that a block of its view held, which it keeps
-- until the tip moves (@docs\/mempool-mirror.md@, "What it remembers").
-- After the reorganisation and replacement at the end of the chain of
-- Bitcoin, one such id stays held with nothing known, until the next
-- block, as the store's mirror heard the ids and the blocks: a count of
-- the store's lists, which hw does not read, and not a count of the
-- indexer's, whose held are transactions that it leaves out.
uncountedHeld :: [(Text, Json)] -> Bool
uncountedHeld checks = count "held" > count "known"
  where
    count key = case lookup "mempool" checks >>= lookupKey "data" >>= lookupKey key of
      Just (JInt n) -> n
      _ -> 0

-- | A line that says where two answers differ: for two reports of
-- /health, each part of their views that differs, with both values; for
-- others, the first difference of their bodies.
whereDifferent :: ByteString -> Reply -> Reply -> Text
whereDifferent target store index
  | "/health" `B.isPrefixOf` target,
    store.status == index.status,
    store.contentType == Just "application/json",
    index.contentType == Just "application/json",
    Just (a, b) <- healthViews store.body index.body =
      case viewParts a b of
        [] -> "the views of /health agree: the difference is in the headers or a fact of each server"
        parts -> "the views of /health differ: " <> T.intercalate "; " parts
  | otherwise = "first difference: " <> firstDifference store.body index.body

-- | Each part of two views of /health that differs, in words.
viewParts :: HealthView -> HealthView -> [Text]
viewParts a b =
  states "the report is" a.ok a.degraded b.ok b.degraded
    <> concat
      [ states ("check " <> name <> " is") x.ok x.degraded y.ok y.degraded
          <> [ "check " <> name <> ", " <> field <> ": haskoin-store " <> dumps v <> ", indexer " <> dumps w
             | (field, v) <- sortOn' x.fields,
               let w = fromMaybe JNull (lookup field y.fields),
               not (sameJson v w)
             ]
      | (name, x) <- sortOn' a.checks,
        Just y <- [lookup name b.checks]
      ]
  where
    states what okA degradedA okB degradedB =
      [ what <> " " <> state <> ": haskoin-store " <> python u <> ", indexer " <> python v
      | (state, u, v) <- [("ok", okA, okB), ("degraded", degradedA, degradedB)],
        not (sameJson u v)
      ]
    sortOn' pairs = [(k, v) | k <- sort (map fst pairs), Just v <- [lookup k pairs]]

-- | A value as Python's @format@ writes it: @True@, @None@.
python :: Json -> Text
python = \case
  JBool True -> "True"
  JBool False -> "False"
  JNull -> "None"
  JString t -> t
  other -> dumps other

-- | Where two bodies of JSON first differ, as a path and the value of each
-- server there; the bytes from where they differ, for others; @None@ when
-- they do not differ.
firstDifference :: ByteString -> ByteString -> Text
firstDifference store index = case (decodeJson store, decodeJson index) of
  (Just a, Just b) -> fromMaybe "None" (walk a b "")
  _ -> "byte " <> T.pack (show at) <> ": haskoin-store " <> bytesRepr (slice store) <> ", indexer " <> bytesRepr (slice index)
  where
    at = length (takeWhile id (B.zipWith (==) store index))
    slice = B.take 100 . B.drop at
    walk a b path = case (a, b) of
      (JObject xs, JObject ys)
        | map fst xs /= map fst ys -> Just (place path <> ": haskoin-store has the keys " <> keys xs <> ", the indexer " <> keys ys)
        | otherwise -> firstJust [walk x y (path <> "/" <> k) | ((k, x), (_, y)) <- zip xs ys]
      (JArray xs, JArray ys)
        | length xs /= length ys -> Just (place path <> ": haskoin-store has " <> count xs <> " items, the indexer " <> count ys)
        | otherwise -> firstJust [walk x y (path <> "/" <> T.pack (show i)) | (i, x, y) <- zip3 [0 :: Int ..] xs ys]
      _
        | sameJson a b -> Nothing
        | otherwise -> Just (place path <> ": haskoin-store " <> T.take 300 (dumps a) <> ", indexer " <> T.take 300 (dumps b))
    place path = if T.null path then "." else path
    keys pairs = "[" <> T.intercalate ", " (map (textRepr . fst) pairs) <> "]"
    count list = T.pack (show (length list))
    firstJust found = case [x | Just x <- found] of
      x : _ -> Just x
      [] -> Nothing
