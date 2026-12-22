{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoFieldSelectors #-}

-- | A stage of the comparison: both servers are asked each request, the
-- differences are counted by kind and by cause ("Trial.Known"), and each
-- new one is written to @WORK\/differences.txt@ under the name of the
-- stage, with both answers and where they differ.
module Trial.Compare
  ( Servers (..),
    Comparison (..),
    compareStage,
    Report,
    reportLines,
  )
where

import Control.Monad (forM)
import Data.ByteString (ByteString)
import Data.ByteString.Char8 qualified as C
import Data.List (nub)
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as T
import Data.Text.IO qualified as T
import System.FilePath ((</>))
import System.IO (IOMode (..), withFile)
import Trial.Ask (Asker, Reply (..), Request (..), Source (..), ask)
import Trial.Json (bytesRepr, textRepr)
import Trial.Known (knownCause, silentCause, silentKind, whereDifferent)
import Trial.Rpc (shown)

-- | The two servers of a run, on ports of the loopback.
data Servers = Servers
  { asker :: !Asker,
    store :: !Int,
    index :: !Int
  }

-- | What a stage of the comparison needs of its run.
data Comparison = Comparison
  { servers :: !Servers,
    -- | the folder of @differences.txt@
    work :: !FilePath,
    cash :: !Bool
  }

-- | One request whose answers differ, and the cause of the difference, or
-- 'Nothing' for a new one.
data Difference = Difference
  { request :: !Request,
    store :: !Reply,
    index :: !Reply,
    cause :: !(Maybe Text)
  }

-- | What a stage asked and found: the requests, by kind, and the
-- differences.
data Report = Report
  { stage :: !Text,
    kinds :: ![(Text, Int)],
    differences :: ![Difference]
  }

-- | Asks both servers each request of a stage, with the hashes of the
-- blocks of other branches, writes its new differences to
-- @differences.txt@ (anew for the first stage of a run, else after the
-- others), and prints its counts. A request of kind @publish@ is asked of
-- the indexer first, which then hands the transaction to the node.
compareStage :: Comparison -> Text -> [Request] -> [Text] -> Bool -> IO ()
compareStage comparison stage asked stale first = do
  found <- forM asked $ \request -> do
    (store, index) <- askBoth comparison.servers request
    pure (if store == index then Nothing else Just Difference {request, store, index, cause = causeOf request store index})
  let report = Report {stage, kinds = countKinds asked, differences = [d | Just d <- found]}
  withFile (comparison.work </> "differences.txt") (if first then WriteMode else AppendMode) $ \out ->
    T.hPutStr out (differencesText report)
  mapM_ T.putStrLn (reportLines report)
  where
    causeOf request store index = case knownCause comparison.cash stale request store index of
      Nothing | silentKind `T.isPrefixOf` request.kind -> Just silentCause
      cause -> cause

-- | Both answers to a request: of haskoin-store, then of the indexer.
askBoth :: Servers -> Request -> IO (Reply, Reply)
askBoth servers request
  | request.kind == "publish" = flip (,) <$> asked servers.index <*> asked servers.store
  | otherwise = (,) <$> asked servers.store <*> asked servers.index
  where
    source = if request.kind == "compression" then FromOther else FromLoopback
    asked port = ask servers.asker source port request

-- | The kinds of requests in the order in which they first come, each with
-- its count.
countKinds :: [Request] -> [(Text, Int)]
countKinds asked = [(kind, length (filter ((== kind) . (.kind)) asked)) | kind <- nub (map (.kind) asked)]

-- | The lines that a stage prints: its counts, by kind and by cause.
reportLines :: Report -> [Text]
reportLines report =
  [ report.stage
      <> ": "
      <> shown (sum (map snd report.kinds))
      <> " requests, "
      <> shown (length report.differences)
      <> " differences, "
      <> shown (length new)
      <> " of them new"
  ]
    <> ["  " <> kind <> ": " <> shown count <> " requests, " <> shown (length (ofKind kind new)) <> " new differences" | (kind, count) <- report.kinds]
    <> ["  known: " <> shown (length (filter ((== Just cause) . (.cause)) report.differences)) <> " differences from " <> cause | cause <- causes]
  where
    new = filter ((== Nothing) . (.cause)) report.differences
    causes = nub [cause | Just cause <- map (.cause) report.differences]
    ofKind kind = filter ((== kind) . (.request.kind))

-- | The new differences of a stage as @differences.txt@ holds them: under a
-- title of each kind, each request with both answers, the bodies cut at
-- 600 bytes but those of /health, and where they differ.
differencesText :: Report -> Text
differencesText report = T.concat (map kindText kinds)
  where
    new = filter ((== Nothing) . (.cause)) report.differences
    kinds = nub (map (.request.kind) new)
    kindText kind =
      let found = filter ((== kind) . (.request.kind)) new
       in "## "
            <> report.stage
            <> ", "
            <> kind
            <> ": "
            <> T.pack (show (length found))
            <> " of "
            <> T.pack (show (fromMaybe 0 (lookup kind report.kinds)))
            <> "\n\n"
            <> T.concat (map differenceText found)
    differenceText d =
      let target = T.decodeUtf8Lenient d.request.target
          cut = if "/health" `T.isPrefixOf` target then id else C.take 600
       in T.decodeUtf8Lenient d.request.method
            <> " "
            <> target
            <> maybe "" (\b -> if C.null b then "" else "\n  body: " <> T.take 200 (T.decodeUtf8Lenient b)) d.request.body
            <> "\n"
            <> "  haskoin-store: "
            <> replyText cut d.store
            <> "\n"
            <> "  indexer:       "
            <> replyText cut d.index
            <> "\n"
            <> "  "
            <> whereDifferent d.request.target d.store d.index
            <> "\n\n"
    replyText cut reply =
      T.unwords [T.pack (show reply.status), maybe "None" T.decodeUtf8Lenient reply.contentType, headersRepr reply.compared, bytesRepr (cut reply.body)]

-- | Headers as Python writes a @dict@ of them.
headersRepr :: [(ByteString, ByteString)] -> Text
headersRepr headers = "{" <> T.intercalate ", " [textRepr (T.decodeUtf8Lenient k) <> ": " <> textRepr (T.decodeUtf8Lenient v) | (k, v) <- headers] <> "}"
