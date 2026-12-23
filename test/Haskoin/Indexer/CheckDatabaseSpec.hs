{-# LANGUAGE NamedFieldPuns #-}

-- | The lines and the exit code of the check of the database, from each
-- kind of result of "Sediment.Verify".
module Haskoin.Indexer.CheckDatabaseSpec (spec) where

import Haskoin.Indexer.CheckDatabase (reportOf)
import Sediment.Checksum (checksumFromHex)
import Sediment.Verify (Damaged (..), Verified (..), VerifyFailure (..))
import System.Exit (ExitCode (..))
import Test.Hspec

spec :: Spec
spec = describe "the report of a check of the database" $ do
  it "says how many files and bytes are sound, and ends with 0" $
    reportOf "/i" (Right Verified {files = 12, bytes = 3456})
      `shouldBe` (["All 12 files checked (3456 bytes) are sound."], ExitSuccess)
  it "names each damaged file on a line of its own, then says to build again, and ends with 1" $ do
    let Just wanted = checksumFromHex "0123456789abcdef"
        Just found = checksumFromHex "fedcba9876543210"
        damaged name = Damaged {file = name, wanted, found}
    reportOf "/i" (Left (DamagedFiles [damaged "txids.1.run", damaged "addresses.2.idx"]))
      `shouldBe` ( [ "Damaged: txids.1.run (the manifest says 0123456789abcdef, the file has fedcba9876543210)",
                     "Damaged: addresses.2.idx (the manifest says 0123456789abcdef, the file has fedcba9876543210)",
                     "2 damaged files in /i. The index must be built again."
                   ],
                   ExitFailure 1
                 )
  it "says why a folder cannot be checked, and ends with 1" $
    reportOf "/i" (Left (CannotVerify "no manifest"))
      `shouldBe` (["The files of /i cannot be checked: no manifest. The index must be built again."], ExitFailure 1)
