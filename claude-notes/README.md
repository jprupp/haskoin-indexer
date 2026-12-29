# Notes on haskoin-indexer

Read a file before any work on what its line names. The `notes` skill of jprupp/haskoin says how
the notes are kept.

- `working.md`: at the start of any task.
- `node-files.md`: the node's block and undo files, their readers in `Node`.
- `scanner.md`: scanning blocks, the scanner kernel in C and its binding.
- `files.md`: a file of the index, `Haskoin.Indexer.Files`, `Kernel.Lookup`.
- `first-build.md`: the first build, `Build`, the router kernel, benchmark `first-build`.
- `answers.md`: the answers, `Settled`, reads not in memory (`Cold`, `FanOut`), benchmark `answers`.
- `tip.md`: the tip layer, folds, base and recent joined, `Layers`, `Follow`, benchmark `follow`.
- `faster-blocks.md`: the one-minute blocks of Bitcoin Cash, the subsidy of a block, `FasterBlocks`, `switched`.
- `web.md`: routes, `Web`, the gate, compression, `app/` and `Run`, timing and load against haskoin-store.
- `compression.md`: the gzip kernel, `Kernel.Gzip`, `Web.Compress`.
- `compare.md`: the trial `store-compare` (`bench/trials`), its stage `--hw`, and their runs; `cash-test-data`, the maker of `test/data/bch-regtest`.
- `hw.md`: a trial of `hw` against the indexer.
- `embedded.md`: `Haskoin.Indexer.Embedded`, the entries of `Run` for a caller that goes on, the deletion of a wallet index (`Run.Delete`), the early bind of the port, `EmbeddedSpec`.
- `managed.md`: the node the indexer runs, `Managed`, node downloads, a start with no `--node`, a spec that runs the program.
- `node.md`: RPC, ZeroMQ, the mempool layer, `Follow.Node`, `/health`, publishing, program options, a run against a node.
- `wallet.md`: wallet mode, `Wallet`, descriptors, the export of `hw`, a pruned regtest node.
- `wallet-store.md`: the wallet index: window, tip layer and its match kernel, store, folds, journal, benchmark `wallet-index`.
- `wallet-follow.md`: the follower of wallet mode, `Wallet.Follow`, its trials.
- `wallet-rest.md`: a node's REST interface, `Node.Rest`, `Wallet.Rest`.
- `wallet-seen.md`: the seen set, `Wallet.Seen`, its coder in C.
- `seen-set-benchmark.md`: a run of the benchmark `seen-set`, a check of a seen set, "same bytes".
- `wallet-web.md`: the answers of wallet mode, `Wallet.Web`, their specs.
- `measuring.md`: a timing, a measure of speed or of allocation.
- `standard-benchmark.md`: is a build faster or slower than another, `bench/standard.py`, `bench/standard_parts`, `ServeIndex`; the time of a first sync of wallet mode.
- `thorough-benchmark.md`: the indexer against haskoin-store, or two commits request by request, in 2 hours, `bench/thorough.py`, `bench/thorough_parts`.
- `tests.md`: a spec and its data, a kernel check, a failure on CI alone.
