# Working notes

What helps whatever the feature.

### The package

- Specs that wait for something poll with `test/Haskoin/Indexer/Backoff.hs` (20 to 250 ms) where no event can be
  heard.
- `README.md` holds the requirements, the install and a first start; each topic has a file of `docs/`, which the list
  at the end of `README.md` names. A new file goes in that list, and a reference to a section is a link to its file
  and anchor. The `console` blocks hold what the build prints, word for word: check them against the test that pins
  them, or a run on a regtest node with its files in a scratch folder.
- `CHANGELOG.md`, under `[Unreleased]`, holds high-level features only.
- A measured number replaces an estimate in `docs/design/`.

### The packages around this one

- What `hw` asks: the record `Store` of
  `../haskoin-wallet/src/Haskoin/Wallet/Store.hs`. `webStore` there gives the
  request of haskoin-store for each question.
- In `../haskoin-client`: the routes in `Haskoin/Store/Api/*.hs`, the
  parameters (`Param`) in `Haskoin/Store/Api/Params.hs`, and the JSON of each
  answer and of `/health` in `Haskoin/Store/Data.hs` and `Haskoin/Store/Api/Json`.
- How Haskoin Store 3 fills its `/health`: `Web/Health.hs`, `NodeHealth.hs`
  and `Web/State.hs` of `../haskoin-store/src/Haskoin/Store`.
- How the mempool changes a balance: `applySummary` of
  `../haskoin-store/src/Haskoin/Store/Database/Query/Pooled.hs`.
- How haskoin-store listens to its node: `NodeZmq.hs`, a ZeroMQ subscriber
  written without a library, and `NodeRpc.hs`, in
  `../haskoin-store/src/Haskoin/Store`.
- Stack builds haskoin-core 5, haskoin-client, bytewise, sediment,
  secp256k1-haskell, murmur3, warpy and warpy-server at the git commits that
  `stack.yaml` names (TEMPORARY, until they are on Hackage); `../haskoin-core`
  and `../haskoin-client` are their masters, which may be ahead
  (`git -C ../haskoin-core show COMMIT:PATH`).
- `haskoin-indexer.cabal` is in git on purpose, and hpack writes it from
  `package.yaml`: change `package.yaml`, build, and commit both.
- Binary serialisation is `Data.Bytewise` (package bytewise), never cereal or
  persist, and JSON is `Data.Bytewise.Json`, never aeson.
- The sort, the sorted files, the safe writes and the reads from the page
  cache are `Sediment.*`, the library that `stack.yaml` pins: a fix there
  is a change to jprupp/sediment, then a new pin.

### Traps

- haskoin-core records have no field selectors: a module that reads
  `header.prev` needs `OverloadedRecordDot` and the import `BlockHeader (..)`.
- A record update of a field name that several types share is ambiguous:
  build the value with its constructor. A module that reads `.field` of a
  type of this library imports the type with `(..)`.
- A haskoin-core hash has no exported constructor: `decode` its 32 bytes, or
  read hex (`Hash256` in the order of the hash, `TxHash` reversed).
- `OverloadedStrings`, `DerivingVia`, `TypeFamilies` and `PatternSynonyms`
  are not part of GHC2024: a module that needs one names it in a pragma.
- `haskell-dev docs` refuses an instance that names a constructor which its
  module does not export (export it with `pattern`); `(t'Name')` after a
  parenthesis, a slash, for emphasis or alone (write `Mbit\/s`); a `t'Name'`
  link in a grid table; one capitalised word in double quotes: a module link.
- Two benchmarks in one `source-dirs` need explicit `other-modules` in
  `package.yaml`, or hpack makes each main a module of the other.
- Stack does not compile a file again after `touch`: prove "no warning" in
  a copy with `--ghc-options=-fforce-recomp`. `stack path --dist-dir` is relative.
- Stack compiles a `.c` file again only if it is newer than its `.o`: touch
  the `.c` files after new `cc-options`, or an `rsync -a` into a release tree.
- After a change of `stack.yaml` that brings back an older set of packages,
  a tree that built that set before can fail at `wai-extra`: "installed
  package instance does not exist" (warp is in the old folder, its
  dependents are not). Move `.stack-work/install/x86_64-linux/HASH` aside.
- A local binding without arguments, such as `stop = Left . Stopped rank`,
  is not generalised under GHC2024: give it a signature.
- `pkill -f` and `pgrep -f` match the shell that runs them: stop a program
  by the pid of `$!`, kept in a file. `(cd X && cmd) &` gives the subshell's.
- A strict `Map` whose values look up the map loops: use `Data.Map.Lazy`.
  Under `-threaded` the spec then hangs with an idle processor, silently.
- An `IORef` that every request changes with `atomicModifyIORef'` blocks them
  all on a black hole when one is pre-empted: `readIORef` an evaluated value.
- A `try` of `SomeException` takes a stop (Ctrl-C, SIGTERM), which comes
  from another thread, for a failure: `trySync` of `Haskoin.Indexer.Exceptions`.
  A `finally` whose cleanup throws turns a stop into its failure: see
  `SeenMerges.withWorker`, or `finallyEach`.
- haskoin-core hashes SHA-256 with a C kernel of its own
  (`haskoin_sha256*`); ours (`haskoin_indexer_sha256*`) links beside it,
  and the scan kernel calls it in C. Its other hashes are `crypton`'s.
- A worktree made for an agent starts from `origin/master` as last fetched,
  not from local `master`: the agent runs `git merge --ff-only COMMIT` first.
- A `haskell-dev build` while `haskell-dev test` runs replaces the program
  that the specs start: `posix_spawnp: permission denied`. Wait for its end.
- As root, no password (`claude-notes/measuring.md`): `sudo -n /usr/local/sbin/trim-as-root`
  trims the drive between long runs; `… /profile-as-root WHAT PID SECONDS`: perf, bpftrace.
