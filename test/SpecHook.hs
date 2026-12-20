-- | What every spec needs before it runs, which hspec-discover runs around
-- the whole suite.
--
-- The specs start @test\/data\/managed\/fake-node.sh@ and copy
-- @fake-version.sh@ in the place of a @bitcoind@ (@test\/data\/managed\/README.md@).
-- The system runs them only if they are executable. Git keeps that bit, but
-- the source archive of @cabal sdist@ does not: from a package of Hackage,
-- every spec that starts a node failed with "permission denied". The hook
-- gives the two programs the bit back, so that the specs do not depend on
-- how the files came.
module SpecHook (hook) where

import System.Directory (getPermissions, setOwnerExecutable, setPermissions)
import Test.Hspec (Spec, beforeAll_)

-- | Makes the programs of the test data executable, once, before the first spec.
hook :: Spec -> Spec
hook = beforeAll_ (mapM_ executable programs)
  where
    programs = ["test/data/managed/fake-node.sh", "test/data/managed/fake-version.sh"]
    executable file = getPermissions file >>= setPermissions file . setOwnerExecutable True
