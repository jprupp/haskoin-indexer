# The seen set of wallet mode

What to know before work on the modules of `Haskoin.Indexer.Wallet.Seen`,
the coder in C (`cbits/haskoin_indexer_seen.*`) or the benchmark
`seen-set`. The C header gives the format of a block, `State` the
manifest and the plan of merges, and `architecture.md`, "The seen set",
says why.

## Using the modules

- A change is three parts: `writeFold` or `writeStep` writes, the caller
  commits the state (`commitAlone` in the tests and the benchmark), then
  `applyChange` deletes. Never delete before the commit.
- `writeFoldUnsynced` leaves the syncs of its runs to its caller: only the
  fold of the store uses it (`Store.commitFold` syncs them with its other
  files). `writeFold` is durable by itself, and `writeRunFile` keeps its
  syncs for a merge step, which another thread writes: never take them out.
- After each fold, call `writeStep` until it gives `Nothing`, or a few
  times only: a merge of several steps goes on at the next call.
- A step written in another thread: `Store.writeSeenStep`, then
  `commitSeenStep` on the current store, or `discardStep` of a step that never
  commits. Their specs: `StoreSpec.withPlannedStep` gives the wallets before
  and after the plan, the planned and the written step (file `seen-0-4`).
- A snapshot shares the tables of its writer and holds its files open:
  close it, or its deleted files stay on the drive.
- The record update of a field that `Step`, `RunFile` and `Merging` share
  (`part`, `output`, `inputs`, `bits`) is ambiguous: build the value with
  its constructor.
- The memory of a batch check (`seenMask`): `VU.filter` and
  `VU.findIndices` give a slice of an array of the size of their input,
  so `VU.force` what is kept to the end (200,000 keys on testnet4: 32 MB
  above the store, 4.4 MB forced). Measure it with a probe, `+RTS -hT`.

## Tests

- `haskell-dev test Seen` runs the three specs. The crash tests of
  `WriterSpec` take most of its time: one run of the folds for each point.
- A crash test needs a point between the write of a change and its
  commit (`Written`): without it, a deletion before the commit passes.
- `crashes` fails unless its folds pass a merge of several steps: 6 folds
  of 300 keys lost it at 48 and 56 bits with one step a fold. Keep 8, and
  one run a fold there (`foldKeys = 300`): with two, the merges of one
  step take every step.
- Mutations that the specs catch, worth trying again after a change: the
  drop rule of `afterStep` (`partLow < end`), its keep of `state.merging`
  after a merge of one step, the block of `placeOf` (`below - 2`), a
  deletion of the dropped files inside `writeStep`.
- Mutations of a step beside the folds that the specs catch: each comparison
  of `onlyFoldsSince` (only a linked lineage reads `planned.lineage`), each
  check of `discardStep`, `checkState` in `Store.Manifest.checkedManifest`.
- A fixture that reaches merges of every kind, and the counts of
  `SeenMergesSpec`: model `plan`, `reserve`, the folds, `decide` and the
  schedules in a script, and search policies and ranges (fanIn 3, part 3
  blocks). `Late` and `Held` merge otherwise: 14 commits, no merge of tier 1.
- The writer may hold the numbers of a step in flight (`reserve`) that the
  manifest lacks: tell what a commit made from the manifests on the drive
  before and after it (`SeenMergesSpec.stepOf`), never from `writerState`.
- The property of `settle` (`StateSpec.modelCases`) goes on with each step
  committed alone: a fold beside every step flushes so often that no merge
  ends early. Early ends need fanIn 3, flushShare 1, keys in a 64th.
- The `writeStep` spec of `WriterSpec` (a flush with merges of one step
  between its steps) counts on folds of 50 keys being one block at 56
  bits, and on the order of `plan`: a change to either moves its steps.
  Its comment gives the arithmetic to redo.
- A width of 8 bytes is a second path in the C (`load8`, `store8`,
  `merge8`): a change to the coder needs its literal case at 64 bits beside
  the one at another width. Mutations of `merge8` that the specs catch: a
  start value for `last`, an end mark of 2^64 - 1, the rest copied without
  checks, a descent ignored in the common loop. Caught by
  `cbits/check/run.sh` only: a load at index `count`, a `memcpy` from a
  null pointer. Caught by nothing here: a pointer sum on a null pointer
  with a count of 0 (GCC does not report it; clang would).
- "Same bytes" after a change to the coder or the merge: `seen-set keys
  BLOCKS INDEX --to 330000 > FILE` once (16 s, 1.7 GB), `seen-set build
  FOLDER +RTS -N4 < FILE` with each binary (80 to 100 s), then compare the
  checksums of the two folders.
- The literals of `CoderSpec` are computed by hand in their comments. A
  block exactly full: 32,745 fingerprints of gap 0 (k = 0), or 4,094 of
  gap 99 (k = 7, codes of 8 bits).

## The benchmark

- `seen-set keys BLOCKS INDEX | seen-set build FOLDER`: two programs, so
  that the memory of `build` is the seen set's alone. Run each in its own
  `systemd-run --scope`; a scope passes the pipe through.
- `keys` needs the undo data: the kernel refuses a block of several
  transactions without it. It reads the whole blocks folder (836 GB on
  Bitcoin).
- State kept from fold to fold, chunk to chunk or block to block must be
  a record of strict fields or an unboxed vector, forced as it is made:
  a tuple, a lazy list or a lazy field holds the bytes it is computed
  from. Three kills on mainnet came from this (writer, check, batch).
- `check` walks the address file of the index: a record is its key, a
  variable-length count of the bytes after it, then those bytes, so a walk
  needs no decoder of records (`Files.Vlq.vlqAt`).
- Run `build` with `+RTS -N4`: with all 24 cores the runtime alone takes
  some 40 MB more. Its resident memory is 3 to 7 times its live heap
  (40 MB on Bitcoin, 279 MB resident): `+RTS -s` shows the fragmentation.
  `largest live data` is sampled at major collections and misses peaks.
- Before a run on the whole chain, run it short (`build` from `keys
  --to`, `check --walk --probes --checks`) under the same limit.
- A whole check of Bitcoin takes 10 to 11 minutes (walk 430 to 470 s,
  2·10⁹ probes 215 to 245 s): in holds of 10 minutes, run it twice,
  `--probes 4096` (the walk), then `--walk 0 --checks 1 --probes 2000000000`.
- `check` also takes the seen set of a wallet index after a first sync:
  a new folder with `ln WALLET/seen-* FOLDER/` and `seen-manifest` made of
  the lines of `WALLET/manifest` after its line `seen`. Against the whole
  index of the same node it must print 0 fingerprints that the set does
  not hold (the wallet's chain is the longer one).
- Several settings share one read of the blocks: `keys ... | tee FIFO1
  FIFO2 | build A`, with `build B < FIFO1` and `build C < FIFO2` started
  first (`mkfifo`). The slowest builder sets the pace of all: compare them
  by `busy`, not by `elapsed`.
- A builder killed by its limit kills `tee`, and the others then end
  early as if the chain ended. Raise a limit while it runs: `systemctl
  --user set-property --runtime SCOPE MemoryMax=1G`, the scope from
  `/proc/PID/cgroup`.
- The writes when following: `keys --from` the last 365 folds into a copy
  of a whole set (`cp -al`): its files are never written again, so the
  copy costs no room until a merge.
