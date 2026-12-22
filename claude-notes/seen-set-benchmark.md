# The benchmark `seen-set`

What to know before a run of the benchmark `seen-set` (`bench/SeenSet.hs`):
its commands `keys`, `build` and `check`, their memory, and the checks of a
seen set that they give. The modules and their specs: `wallet-seen.md`.

## Running it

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
  needs no decoder of records (`Sediment.Vlq.vlqAt`).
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
- "Same bytes" after a change to the coder, the merge or the runs of a
  fold: `keys BLOCKS INDEX --to 330000 > FILE` once (16 s, 1.7 GB), `build
  FOLDER +RTS -N4 < FILE` with each binary (80 to 100 s), then compare the
  checksums of the two folders. `build --join 8` gives folds of many runs.
- `build` writes `runsAtOnce` of the cores of `+RTS -N` runs at once, as
  wallet mode does with `--cores`.
