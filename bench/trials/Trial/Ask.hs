{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE NoFieldSelectors #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE OverloadedStrings #-}

-- | The requests of a trial to a server on the loopback, and what is
-- compared of each answer ('Reply').
--
-- A request goes out as written: its path and query are the bytes of its
-- target, with no encoding of ours, since many are wrong on purpose
-- (@\/\/block\/\/best@, @?notx@). The client asks no compression unless
-- the request does: http-client would ask gzip by itself. A compressed
-- body is given decoded, and its coding stays among the compared headers,
-- so two servers that compress alike, and two that send the same bytes
-- plain, compare equal.
--
-- Both servers listen on 127.0.0.1, and the indexer compresses nothing
-- for a client of the loopback. So a request may also come from an
-- address of this machine that is not of the loopback ('otherAddress',
-- 'FromOther'): its connections are bound to that address.
module Trial.Ask
  ( Request (..),
    get,
    prefixKind,
    Source (..),
    Reply (..),
    comparedHeaders,
    Asker,
    newAsker,
    otherSource,
    ask,
    contentCoding,
  )
where

import Codec.Compression.GZip qualified as GZip
import Codec.Compression.Zstd.Lazy qualified as Zstd
import Control.Exception (IOException, bracket, try)
import Data.ByteString (ByteString)
import Data.ByteString qualified as B
import Data.ByteString.Char8 qualified as C
import Data.ByteString.Lazy qualified as L
import Data.CaseInsensitive qualified as CI
import Data.Maybe (mapMaybe)
import Data.Text (Text)
import Network.HTTP.Client (HttpException, Manager, RequestBody (..), Response, defaultManagerSettings, httpLbs, managerRawConnection, managerResponseTimeout, newManager, rawConnectionModifySocket, responseBody, responseHeaders, responseStatus, responseTimeoutMicro)
import Network.HTTP.Client qualified as H
import Network.HTTP.Types (HeaderName, statusCode)
import Network.Socket qualified as Socket

-- | A request of a trial: its kind, by which the differences are counted,
-- its method, its target (path and query), its body, and its headers.
data Request = Request
  { kind :: !Text,
    method :: !ByteString,
    target :: !ByteString,
    body :: !(Maybe ByteString),
    headers :: ![(HeaderName, ByteString)]
  }

-- | A request whose kind starts with a text: the requests of a stage on
-- the transactions that left the mempool with no message are counted
-- apart.
prefixKind :: Text -> Request -> Request
prefixKind prefix request = request {kind = prefix <> request.kind}

-- | A GET of a kind, with no body and no header.
get :: Text -> ByteString -> Request
get kind target = Request {kind, method = "GET", target, body = Nothing, headers = []}

-- | Where a request comes from.
data Source = FromLoopback | FromOther
  deriving (Eq, Show)

-- | What is compared of an answer: its status, its type, its body
-- (decoded) and the headers of 'comparedHeaders' that it has.
data Reply = Reply
  { status :: !Int,
    contentType :: !(Maybe ByteString),
    body :: !ByteString,
    compared :: ![(ByteString, ByteString)]
  }
  deriving (Eq, Show)

-- | The headers besides the type that both servers must give alike: the
-- methods of a path (405), the wait of a refusal (429, 503), what a client
-- may keep, and the coding of a compressed body.
comparedHeaders :: [HeaderName]
comparedHeaders = ["Allow", "Retry-After", "Cache-Control", "Content-Encoding"]

-- | The connections of a trial: one pool from the loopback, and one from
-- another address of the machine when it has one.
data Asker = Asker
  { loopback :: !Manager,
    other :: !(Maybe (Manager, String))
  }

-- | The connections, with those from 'otherAddress' if there is one.
newAsker :: IO Asker
newAsker = do
  loopback <- newManager settings
  address <- otherAddress
  other <- traverse (\a -> (,show a) <$> newManager settings {managerRawConnection = rawConnectionModifySocket (bindTo a)}) address
  pure Asker {loopback, other}
  where
    -- a request of 200,001 addresses waits for its answer for minutes
    settings = defaultManagerSettings {managerResponseTimeout = responseTimeoutMicro 300000000}
    bindTo a socket = Socket.bind socket (Socket.SockAddrInet 0 a)

-- | The address that requests 'FromOther' come from, as text, if the
-- machine has one.
otherSource :: Asker -> Maybe String
otherSource asker = snd <$> asker.other

-- | An address of this machine that is not of the loopback, as the route
-- to the Internet gives it (no packet is sent), or 'Nothing'.
otherAddress :: IO (Maybe Socket.HostAddress)
otherAddress = do
  found <- try @IOException $ bracket (Socket.socket Socket.AF_INET Socket.Datagram Socket.defaultProtocol) Socket.close $ \probe -> do
    -- TEST-NET-1 of RFC 5737
    Socket.connect probe (Socket.SockAddrInet 9 (Socket.tupleToHostAddress (192, 0, 2, 1)))
    Socket.getSocketName probe
  pure $ case found of
    Right (Socket.SockAddrInet _ address) | (first, _, _, _) <- Socket.hostAddressToTuple address, first /= 127 -> Just address
    _ -> Nothing

-- | Asks a server on a port of 127.0.0.1 a request, from a source, and
-- gives what is compared of its answer. A connection that the server
-- closed is opened again once.
ask :: Asker -> Source -> Int -> Request -> IO Reply
ask asker source port request = attempt `orAgain` attempt
  where
    manager = case (source, asker.other) of
      (FromOther, Just (m, _)) -> m
      _ -> asker.loopback
    attempt = replyOf <$> httpLbs (prepared port request) manager
    orAgain first again = try @HttpException first >>= either (const again) pure

-- | The request as http-client sends it.
prepared :: Int -> Request -> H.Request
prepared port request =
  H.defaultRequest
    { H.host = "127.0.0.1",
      H.port = port,
      H.method = request.method,
      H.path = path,
      H.queryString = query,
      H.requestBody = RequestBodyBS (maybe B.empty id request.body),
      -- an empty Accept-Encoding is left out: http-client asks gzip without it
      H.requestHeaders = request.headers <> [("Accept-Encoding", "") | "Accept-Encoding" `notElem` map fst request.headers],
      H.decompress = const False
    }
  where
    (path, query) = C.break (== '?') request.target

-- | What is compared of an answer, its body decoded.
replyOf :: Response L.ByteString -> Reply
replyOf response =
  Reply
    { status = statusCode (responseStatus response),
      contentType = lookup "Content-Type" found,
      body = decoded (lookup "Content-Encoding" found) (L.toStrict (responseBody response)),
      compared = mapMaybe (\name -> (CI.original name,) <$> lookup name found) comparedHeaders
    }
  where
    found = responseHeaders response

-- | A body as its coding gives it: gzip and zstd decoded, others as they
-- came.
decoded :: Maybe ByteString -> ByteString -> ByteString
decoded coding bytes = case coding of
  Just "gzip" -> L.toStrict (GZip.decompress (L.fromStrict bytes))
  Just "zstd" -> L.toStrict (Zstd.decompress (L.fromStrict bytes))
  _ -> bytes

-- | The coding of a compressed answer, if it has one.
contentCoding :: Reply -> Maybe ByteString
contentCoding reply = lookup "Content-Encoding" reply.compared
