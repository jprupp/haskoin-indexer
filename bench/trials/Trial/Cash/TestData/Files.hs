{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE NoFieldSelectors #-}
{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE OverloadedStrings #-}

-- | The block files and undo files of the test data of Bitcoin Cash: the
-- copy of the recorder's files ('copyBlockFiles'), and where each block
-- and each undo record is in them ('survey', the content of
-- @files.json@).
--
-- Nothing here comes from the node: a block is named by the hash of its
-- header, and an undo record by the block whose parent gives its
-- checksum. The check ("Trial.Cash.TestData.Check") surveys the files
-- again and compares.
module Trial.Cash.TestData.Files
  ( Record (..),
    BlockFile (..),
    records,
    readBlockFiles,
    copyBlockFiles,
    survey,
  )
where

import Control.Monad (forM, unless)
import Data.ByteString (ByteString)
import Data.ByteString qualified as B
import Data.Char (isDigit)
import Data.List (isPrefixOf, isSuffixOf, minimumBy, nubBy, sort)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Ord (comparing)
import Data.Text (Text)
import Data.Text qualified as T
import System.Directory (createDirectoryIfMissing, doesDirectoryExist, listDirectory, removeDirectoryRecursive)
import System.FilePath ((</>))
import Trial.Cash.TestData.Bytes (hashHex, hexOf, sha256d)
import Trial.Cash.TestData.Described (BlockPlace (..), FileEntry (..), Layout (..), UndoPlace (..))
import Trial.Rpc (quit)

-- | A record of a file: the offset of its content, and the content's length.
data Record = Record
  { offset :: !Int,
    size :: !Int
  }

-- | A file of the blocks folder, its records, and the offset where they end.
data BlockFile = BlockFile
  { name :: !FilePath,
    bytes :: !ByteString,
    found :: ![Record],
    end :: !Int
  }

-- | The magic bytes that the node writes before each record on regtest.
diskMagic :: ByteString
diskMagic = "\xfa\xbf\xb5\xda"

-- | The records of a file, and the offset where they end. A record is the
-- 4 magic bytes, a length of 4 bytes, the content, and a trailer of fixed
-- size (the checksum of an undo record).
records :: Int -> ByteString -> Either String ([Record], Int)
records trailer bytes = go 0 []
  where
    go pos found
      | B.take 4 (B.drop pos bytes) == diskMagic && pos + 8 <= B.length bytes =
          let size = B.foldr (\byte n -> n * 256 + fromIntegral byte) 0 (B.take 4 (B.drop (pos + 4) bytes))
           in go (pos + 8 + size + trailer) (Record (pos + 8) size : found)
      | pos > B.length bytes || B.take 4 (B.drop pos bytes) == diskMagic = Left "the last record is cut"
      | otherwise = Right (reverse found, pos)

-- | The length of the trailer of each record of a file: the checksum of an
-- undo record.
trailerOf :: FilePath -> Int
trailerOf name = if "rev" `isPrefixOf` name then 32 else 0

-- | A file of the blocks folder with its records.
blockFile :: FilePath -> ByteString -> Either String BlockFile
blockFile name bytes = (\(found, end) -> BlockFile {name, bytes, found, end}) <$> records (trailerOf name) bytes

-- | The files @*.dat@ of a folder, in the order of their names, with their
-- records.
readBlockFiles :: FilePath -> IO [BlockFile]
readBlockFiles folder = do
  names <- sort . filter (".dat" `isSuffixOf`) <$> listDirectory folder
  forM names $ \name -> B.readFile (folder </> name) >>= either (quit . ((name <> ": ") <>)) pure . blockFile name

-- | Copies the block files and the undo files of the recorder's blocks
-- folder into a new folder, in the place of what it held.
--
-- Each file loses the zero bytes that the node reserved after its last
-- record (16 MiB at a time for a block file, 1 MiB for an undo file), and
-- nothing else. Gives the count of bytes cut from each file.
copyBlockFiles :: FilePath -> FilePath -> IO (Map Text Int)
copyBlockFiles source target = do
  there <- doesDirectoryExist target
  if there then removeDirectoryRecursive target else pure ()
  createDirectoryIfMissing True target
  names <- sort <$> listDirectory source
  Map.fromList . concat <$> mapM copy names
  where
    copy name
      | isNodeFile name = do
          bytes <- B.readFile (source </> name)
          file <- either (quit . ((name <> ": ") <>)) pure (blockFile name bytes)
          let (kept, zeros) = B.splitAt file.end bytes
          unless (B.all (== 0) zeros) $ quit (name <> ": bytes that are not zero after the last record")
          B.writeFile (target </> name) kept
          pure [(T.pack name, B.length zeros)]
      | name `elem` ["index", ".lock"] = pure []
      | otherwise = quit ("unexpected file in the blocks folder: " <> name)

-- | Whether a name is that of a block file or an undo file of the node:
-- @blk@ or @rev@, five digits, @.dat@.
isNodeFile :: FilePath -> Bool
isNodeFile name = case splitAt 3 name of
  (kind, rest) -> kind `elem` ["blk", "rev"] && length rest == 9 && all isDigit (take 5 rest) && drop 5 rest == ".dat"

-- | Where each block and each undo record is in the files, given the
-- zero bytes cut from each file and the order in which the recorder
-- connected the blocks (see 'undoOwners'). The block files come first, as
-- their names sort before the others.
survey :: [BlockFile] -> Map Text Int -> [Text] -> Either String Layout
survey files zerosCut connected = do
  entries <- mapM entry files
  pure Layout {blockFiles = [e | Left e <- entries], undoFiles = [e | Right e <- entries]}
  where
    parents = Map.fromList [(number f.name, blockParents f) | f <- files, isBlockFile f]
    entry f = do
      cut <- maybe (Left (f.name <> ": not in files.json")) Right (Map.lookup (T.pack f.name) zerosCut)
      let base = FileEntry {file = T.pack f.name, fileSize = B.length f.bytes, recordsEnd = f.end, zerosCut = cut, records = []}
      if isBlockFile f
        then pure (Left base {records = [BlockPlace {offset = r.offset, size = r.size, hash = h} | (r, (h, _)) <- zip f.found (headers f)]})
        else do
          let undos = [(slice r.offset r.size f.bytes, slice (r.offset + r.size) 32 f.bytes) | r <- f.found]
          owners <- undoOwners undos (Map.findWithDefault [] (number f.name) parents) connected
          pure (Right base {records = [UndoPlace {offset = r.offset, size = r.size, checksum = hexOf sum32, block} | (r, (_, sum32), block) <- zip3 f.found undos owners]})
    isBlockFile f = "blk" `isPrefixOf` f.name
    number = drop 3
    -- each block of a file: its hash, and its parent's hash as bytes
    headers f = [(hashHex (sha256d header), B.take 32 (B.drop 4 header)) | r <- f.found, let header = slice r.offset 80 f.bytes]
    blockParents = nubBy (\a b -> fst a == fst b) . headers

-- | Bytes of a file at an offset.
slice :: Int -> Int -> ByteString -> ByteString
slice offset size = B.take size . B.drop offset

-- | The block of each undo record of a file, given as (undo data,
-- checksum), among the blocks of the block file of the same number, with
-- their parents.
--
-- It is the block whose parent gives the checksum. Two blocks with the
-- same parent and the same spent outputs give the same checksum: the one
-- connected first then owns the first record. When the order of
-- connection is not known (the check of a folder with no node), it is the
-- first in the block file.
undoOwners :: [(ByteString, ByteString)] -> [(Text, ByteString)] -> [Text] -> Either String [Text]
undoOwners undos parents connected = reverse <$> foldl next (Right []) undos
  where
    rank = Map.fromList (zip connected [0 :: Int ..])
    rankOf h = Map.findWithDefault (Map.size rank) h rank
    next owners (undo, checksum) = do
      taken <- owners
      case [h | (h, parent) <- parents, h `notElem` taken, sha256d (parent <> undo) == checksum] of
        [] -> Left "no block gives the checksum of an undo record"
        fits -> Right (minimumBy (comparing rankOf) fits : taken)
