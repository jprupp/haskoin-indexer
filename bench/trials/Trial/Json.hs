{-# LANGUAGE OverloadedStrings #-}

-- | JSON as the Python trial read it: the keys of each object in the
-- order of the body, and written back as Python's @json.dumps@ writes.
--
-- aeson's 'Value' sorts the keys of an object. The report of a difference
-- says where two bodies first differ, and "the keys differ" when two
-- objects hold the same keys in another order; so the trial keeps the
-- order ('Json'), and compares values as aeson does, without it
-- ('sameJson', as Python compares two @dict@s).
module Trial.Json
  ( Json (..),
    decodeJson,
    toValue,
    sameJson,
    dumps,
    dumpsCompact,
    dumpsIndented,
    textRepr,
    bytesRepr,
  )
where

import Data.Aeson (Value (..))
import Data.Aeson.Decoding.ByteString (bsToTokens)
import Data.Aeson.Decoding.Tokens (Lit (..), Number (..), TkArray (..), TkRecord (..), Tokens (..))
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString (ByteString)
import Data.ByteString.Char8 qualified as C
import Data.Char (isSpace, ord)
import Data.Scientific (Scientific, floatingOrInteger, fromFloatDigits, toRealFloat)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Vector qualified as V
import Numeric (showEFloat, showFFloat, showHex)

-- | A JSON value whose objects keep the order of their keys. A number
-- written with a point or an exponent is a 'JFloat', as Python reads it.
data Json
  = JObject [(Text, Json)]
  | JArray [Json]
  | JString Text
  | JInt Integer
  | JFloat Double
  | JBool Bool
  | JNull
  deriving (Show)

-- | The JSON of a body, or 'Nothing' when it is none.
decodeJson :: ByteString -> Maybe Json
decodeJson bytes = case parsed (bsToTokens bytes) of
  Right (json, rest) | C.all isSpace rest -> Just json
  _ -> Nothing

-- | A value and what follows it.
parsed :: Tokens k e -> Either () (Json, k)
parsed = \case
  TkLit literal k -> Right (literalOf literal, k)
  TkText text k -> Right (JString text, k)
  TkNumber number k -> Right (numberOf number, k)
  TkArrayOpen array -> items [] array
  TkRecordOpen record -> fields [] record
  TkErr _ -> Left ()
  where
    items :: [Json] -> TkArray k e -> Either () (Json, k)
    items seen = \case
      TkItem tokens -> parsed tokens >>= \(item, rest) -> items (item : seen) rest
      TkArrayEnd k -> Right (JArray (reverse seen), k)
      TkArrayErr _ -> Left ()
    fields :: [(Text, Json)] -> TkRecord k e -> Either () (Json, k)
    fields seen = \case
      TkPair key tokens -> parsed tokens >>= \(field, rest) -> fields ((Key.toText key, field) : seen) rest
      TkRecordEnd k -> Right (JObject (reverse seen), k)
      TkRecordErr _ -> Left ()
    literalOf = \case
      LitNull -> JNull
      LitTrue -> JBool True
      LitFalse -> JBool False
    numberOf = \case
      NumInteger n -> JInt n
      NumDecimal s -> JFloat (toRealFloat s)
      NumScientific s -> JFloat (toRealFloat s)

-- | The value as aeson has it, without the order of the keys.
toValue :: Json -> Value
toValue = \case
  JObject pairs -> Object (KeyMap.fromList [(Key.fromText k, toValue v) | (k, v) <- pairs])
  JArray items -> Array (V.fromList (map toValue items))
  JString text -> String text
  JInt n -> Number (fromInteger n)
  JFloat x -> Number (fromFloatDigits x)
  JBool b -> Bool b
  JNull -> Null

-- | Whether two values are equal as Python's @==@ finds them: whatever the
-- order of the keys, and 1 equal to 1.0.
sameJson :: Json -> Json -> Bool
sameJson a b = toValue a == toValue b

-- | The text that Python's @json.dumps@ writes for a value: @", "@ and
-- @": "@ between the parts, every character past ASCII escaped.
dumps :: Json -> Text
dumps = dumpsWith ", " ": "

-- | The text of @json.dumps@ with the separators @","@ and @":"@: the
-- bytes of a body of the indexer.
dumpsCompact :: Json -> Text
dumpsCompact = dumpsWith "," ":"

-- | The text that Python's @json.dumps(value, indent=1)@ writes: each
-- item of a list or an object on a line of its own, one space deeper than
-- its parent; an empty list or object on one line. The JSON files of the
-- test data of Bitcoin Cash have this form ("Trial.Cash.TestData").
dumpsIndented :: Json -> Text
dumpsIndented = go 0
  where
    go level = \case
      JObject pairs | not (null pairs) -> nested level "{" "}" [quoted k <> ": " <> go (level + 1) v | (k, v) <- pairs]
      JArray items | not (null items) -> nested level "[" "]" (map (go (level + 1)) items)
      other -> dumps other
    nested level open close parts =
      open <> "\n" <> T.intercalate ",\n" (map (indent (level + 1) <>) parts) <> "\n" <> indent level <> close
    indent n = T.replicate n " "

-- | The text of @json.dumps@ with these separators between items and
-- after a key.
dumpsWith :: Text -> Text -> Json -> Text
dumpsWith comma colon = go
  where
    go = \case
      JObject pairs -> "{" <> T.intercalate comma [quoted k <> colon <> go v | (k, v) <- pairs] <> "}"
      JArray items -> "[" <> T.intercalate comma (map go items) <> "]"
      JString text -> quoted text
      JInt n -> T.pack (show n)
      JFloat x -> T.pack (pythonFloat x)
      JBool b -> if b then "true" else "false"
      JNull -> "null"

-- | A text as Python's @repr@ writes it: in single quotes, or in double
-- quotes when it holds a single quote and no double one.
textRepr :: Text -> Text
textRepr t = pythonQuoted (T.any (== '\'') t && not (T.any (== '"') t)) (map ord (T.unpack t)) False

-- | Bytes as Python's @repr@ writes them: @b'...'@.
bytesRepr :: ByteString -> Text
bytesRepr b = "b" <> pythonQuoted (C.elem '\'' b && not (C.elem '"' b)) (map ord (C.unpack b)) True

-- | Characters, or bytes, between the quotes of Python's @repr@.
pythonQuoted :: Bool -> [Int] -> Bool -> Text
pythonQuoted double codes bytes = T.pack ([quote] <> concatMap escape codes <> [quote])
  where
    quote = if double then '"' else '\''
    escape c
      | c == ord quote || c == ord '\\' = ['\\', toEnum c]
      | c == 9 = "\\t"
      | c == 10 = "\\n"
      | c == 13 = "\\r"
      | c < 0x20 || c == 0x7f || (bytes && c > 0x7f) = "\\x" <> pad 2 (showHex c "")
      | otherwise = [toEnum c]
    pad n digits = replicate (n - length digits) '0' <> digits

-- | A string of JSON as Python writes it, with @ensure_ascii@.
quoted :: Text -> Text
quoted text = "\"" <> T.concatMap escape text <> "\""
  where
    escape c = case c of
      '"' -> "\\\""
      '\\' -> "\\\\"
      '\n' -> "\\n"
      '\r' -> "\\r"
      '\t' -> "\\t"
      '\b' -> "\\b"
      '\f' -> "\\f"
      _
        | ord c < 0x20 || (ord c > 0x7f && ord c < 0x10000) -> unicode (ord c)
        | ord c >= 0x10000 -> let n = ord c - 0x10000 in unicode (0xd800 + n `div` 0x400) <> unicode (0xdc00 + n `mod` 0x400)
        | otherwise -> T.singleton c
    unicode n = "\\u" <> T.justifyRight 4 '0' (T.pack (showHex n ""))

-- | A float as Python's @repr@ writes it: positional between 1e-4 and
-- 1e16, else with an exponent of two digits at least (@1e-05@).
pythonFloat :: Double -> String
pythonFloat x
  | isInfinite x || isNaN x = show x
  | x /= 0 && (abs x < 1e-4 || abs x >= 1e16) = exponentForm (showEFloat Nothing x "")
  | otherwise = case floatingOrInteger (fromFloatDigits x :: Scientific) :: Either Double Integer of
      Right whole -> show whole <> ".0"
      Left _ -> showFFloat Nothing x ""
  where
    exponentForm shown =
      let (mantissa, rest) = break (== 'e') shown
          digits = if ".0" `isSuffix` mantissa then take (length mantissa - 2) mantissa else mantissa
          power = drop 1 rest
          (sign, number) = case power of
            '-' : n -> ("-", n)
            n -> ("+", n)
       in digits <> "e" <> sign <> (if length number < 2 then '0' : number else number)
    isSuffix suffix whole = drop (length whole - length suffix) whole == suffix
