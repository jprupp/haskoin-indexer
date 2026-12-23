# Changelog
All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](http://keepachangelog.com/en/1.0.0/)
and this project adheres to [Semantic Versioning](http://semver.org/spec/v2.0.0.html)

## [Unreleased]

### Added
- Checksums (XXH64) of the sorted files of the index and of their tables of
  first keys, in the manifest. A fold and a join compare the files that they
  read with them first, and write nothing from a damaged file. A damaged
  file, of the index or of a wallet index, ends the program with a line
  that names it and the exit code 78 (`EX_CONFIG`), on which a service
  manager should not start it again. An index of before has none. A whole
  index is built again at the next start, which first deletes its old files
  and keeps the folder of the node. A wallet index is refused with the exit
  code 78 and a line that says how to build it again with its accounts.
- `--check-database`: compares these files with their checksums, prints each
  damaged file, and ends with 0 when all are sound; it starts no node and is
  safe beside a running indexer. The flat files, which each fold changes,
  have no checksum and are not covered. In a folder of wallet mode it
  checks the wallet index of the live generation.
- The program `haskoin-indexer`: it builds an index of a Bitcoin or Bitcoin
  Cash chain from the block and undo files of a node on the same machine,
  says how far the first build is, then follows the node's blocks, and
  answers the questions of haskoin-wallet with the HTTP routes of
  haskoin-store: same parameters, JSON, errors and status codes, compared
  with a real haskoin-store on regtest. The first build can be stopped at
  any point and continues, and builds again when the node's files hold the
  blocks at other places (a reindex). A failure that may pass is tried
  again; one that cannot stops the program with its reason. SIGINT or
  SIGTERM stops it, also during a fold. Bounds on the items and bytes of a
  request, and on the questions answered at once (answer 429).
- The tip layer and the mempool: the blocks above the last settled block
  are summarised in memory and joined into every answer, so the best block
  is the node's; a reorganisation is followed up to the depth of the tip
  layer and a deeper one is refused with its reason. The oldest 144 blocks
  are folded into the settled files once the tip layer holds 244; a fold
  stopped at any point is undone at the next start. The node's mempool is
  kept in memory by its ZeroMQ `sequence` channel (a subscriber written
  without a library) and read again whole when a message was lost, joined
  by the rules of haskoin-store. Folds run beside the calls.
- When the files that the daily folds write hold 2 GiB, the indexer joins
  them with its base files into new base files, the same bytes as a first
  build at that height, in a few minutes on mainnet, while it answers. It
  checks first that the drive has the room, and logs what it lacks. A stop
  leaves an index that answers.
- The node: by default the indexer runs its own (`--bitcoind`, or the one of
  the `PATH`, or it asks and downloads Bitcoin Core 32.1 and keeps the
  archive only when its SHA-256 is the one that the source holds), waits for
  its download, restarts it when it ends and stops it when it stops. It asks
  before it starts a node on a machine that has one, and refuses a drive that
  is too small. `--node DIR` names a node that the user runs, and has no
  default; `--node-data DIR` gives the folder of the node that the indexer
  runs; `--node-rpc`, `--block-timeout`, `--tx-timeout` and `--build-cores`
  are options too. The node that the indexer runs is confined (Landlock and a
  filter of system calls: it writes only in its folder and has no Unix
  sockets); without Landlock it starts unconfined, with a warning; a node
  given with `--node` is not confined. The program warns, and goes on, when
  the node is another release than Bitcoin Core 32.1. How to configure a node
  of your own, with one network or two on one machine: `docs/own-node.md`.
- Bitcoin Cash: `--net bch`, `bchtest4` and `bchreg`, on a Bitcoin Cash Node
  29.2.0 that the indexer runs or that the user runs. The indexer asks each
  `bitcoind` which program it is and never runs the one of the other chain;
  an indexer of one chain refuses a node of the other, by what the node says
  of itself and, on mainnet, by the chain of its block files at height
  478,559. Answers are those of haskoin-store for Bitcoin Cash: CashAddr,
  CashTokens, and the legacy Base58 form of a P2SH32 address. The mempool is
  followed by `hashtx` and `hashblock` and a comparison with the node's
  whole mempool every 30 seconds; the indexer says when the node's release
  nears its date of expiry. The subsidy of a block after the one-minute
  switch of May 2027 (CHIP-2025-03) is answered as Haskoin Store 3 does.
- An index that `--dir` gives to a start of another network or node is
  refused with a reason that names the folder to give instead, and its
  files are left as they are. Block files of another network are refused by
  their magic bytes.
- One indexer at a time on a folder: a start locks the folder of its index,
  the data folder of its node and a `--temp` folder, with the locks of the
  system (in the folder and in `~/.haskoin-indexer/locks`, released also
  after `kill -9`). A second start is refused with a line that names the
  folder. The port of the server is taken before the node starts: a port in
  use fails the start in a second, with no node started.
- Wallet mode, `--wallet` with a file of descriptors: the index keeps only
  the history of the user's own accounts, a few gigabytes on mainnet. The
  node that the indexer runs prunes each block once it has read it; a node
  given with `--node` may keep or prune its blocks, and one that prunes on
  request serves one wallet index (the index notes its id in the node's
  folder; another index, or a copy while the index runs, is refused). The
  first start asks before its first sync; a later start needs no option of
  the mode. A node loaded from a snapshot of the unspent outputs is refused
  until it has validated its chain; a node of another network is refused at
  each start and when it restarts under a running indexer.
- `--new-sync`: after a question, the wallet index reads the whole chain
  again (the node that the indexer runs downloads it again with `-reindex`),
  the way out of a reorganisation too deep, of blocks that the node deleted
  before the index read them, and of an address refused because a block that
  paid it was read before it was watched. A stop leaves the old index or
  the new one, whole; it does not answer until the sync ends (a second
  indexer in another folder can answer meanwhile: `docs/running.md`).
  Accounts can be added at a later start with `--descriptors`, after a
  question: a never-used account is answered whole; one that paid blocks
  already read has its paid addresses refused until a new first sync, and the
  question says so first.
- `/health` in the format of Haskoin Store 3 (checks `service`, `node`,
  `blocks`, `mempool`, and in wallet mode `preparation` and `wallet`), with
  the plain-words reason when the node cannot be reached or publishes no
  `sequence` channel, and the line for `bitcoin.conf`. `restoring` of
  `mempool` is true whenever the answers may lack a mempool transaction.
  Without `--block-timeout` the age limit of the best block is the store's
  (4 hours on Bitcoin, 8 on Bitcoin Cash, 90 minutes after the one-minute
  switch, none on regtest); `--block-timeout -1` gives none. Every answer has
  `Cache-Control: no-store`. The report is made once a second at most.
- The errors of Haskoin Store 3, so that haskoin-wallet reads both servers
  alike: 405 with `Allow` (and `OPTIONS`) for a method that a path lacks;
  an unknown parameter names only those the route does not take; too many
  items are refused in the store's words with the indexer's bounds; every
  parameter is parsed before the bounds are checked. `POST /transactions`
  publishes through the node's RPC with the store's answers and the node's
  reason for a refusal; a transaction that a block already holds is answered
  200 with its id alone (it was 202), and the node's error is read by its
  code, not its words.
- Speed of the answers, all with the same bytes as before or as
  haskoin-store: the large answers are written in JSON by the indexer itself
  (3.6 to 9 times as fast); answers go compressed (zstd, else gzip) to a
  client of another machine that asks, and plain on the loopback; a
  transaction, its spenders, the unspent outputs and the history of an
  address come from the index alone, from new files `ids.dat` (the table of
  ids, 48 GB on mainnet), `undo-groups.dat` and a wider `spenders.dat`
  (152 GB in all on mainnet; the first build takes 338 GB of the drive at its
  peak); block and undo files stay open between reads; a page of unspent
  outputs from a height is found by a search; requests about many items run
  in turns and huge ones on a thread of their own, so a light request is not
  held behind them; the time slice is 1 ms (`+RTS -C0.02 -RTS` gives GHC's
  back); `/health` and the search of an address are cheaper; a major
  collection every 10 seconds and a copy of recv in `vendor/` keep the
  memory bounded under a load of small requests; time-manager 0.4.2 is pinned
  for more clients than cores. Measures: `docs/design/cost-of-questions.md`.
- A restart in 0.8 to 1.8 seconds on mainnet instead of 5 to 16: the folder
  `follower` of the index keeps the walk of the node's files and the
  summaries of the blocks above the settled ones; a file that cannot be read,
  or belongs to another node folder or index, costs one slow start, never an
  error. An index of an earlier layout is built again.
- The first build reads the node's files and its large temporary files past
  the page cache where the file system allows (9 to 28% less time in steps 3
  to 5), and takes its memory and cores from the machine and its limit.
- The run of the indexer is in the library (`Haskoin.Indexer.Run`), so that a
  program can embed it: settings, folders, lines and questions come from the
  caller, and it ends on a typed failure. `Haskoin.Indexer.Embedded` is the
  interface of a program that runs a wallet index of its own, as hw:
  `supportedNetwork`, `indexState`, `roomNeeded`, `checkRoom`, `findNode`,
  `downloadNode`, `parseDescriptor`, `setUpWalletIndex`, `runWalletIndex`,
  `deleteWalletIndex`, `indexInUse` and `requestNewSync` (which keeps its
  request in the file `new-sync-request` and the field `request` of the
  mode file, so that no failure loses it). Its log and failures name no
  option of the program. [Using the indexer as a library](docs/library.md);
  [Deleting an index](docs/library.md#deleting-an-index).

### Changed
- The machinery of the files that knows nothing of Bitcoin (the sort and its
  kernel in C, the sorted files and their table of first keys, the safe
  writes, the page-cache-first reads, the bucket files, the tasks) is in the
  library sediment (`Sediment.*`), pinned at a commit until it is on
  Hackage. Formats, messages and file bytes are the same.
- The package moves from haskoin-core 4 to haskoin-core 5 and depends on
  haskoin-client, which took `Haskoin.Store.*` out of core. The build of
  `stack.yaml` uses the resolver of haskoin-core (`nightly-2026-12-18`, GHC
  9.12.5) so that haskoin-wallet can link the indexer, and pins by git
  commit, until they are on Hackage: haskoin-core, haskoin-client, bytewise,
  sediment, secp256k1-haskell, murmur3, warpy and warpy-server (marked
  TEMPORARY). Binary serialisation is `Data.Bytewise` only; `cereal`,
  `bytes` and `persist` are gone. The address text in the JSON is written by
  haskoin-core 5. File formats keep their bytes (a golden test pins 34), and
  for a user of the program no route, output or file format changes, except
  that a failed binary read shows bytewise's `Failed reading: MSG (at byte
  OFFSET)`.
- `haskoin-indexer.cabal` is committed on purpose: regenerate it from
  `package.yaml` with `nix develop --accept-flake-config -c hpack --force`.
- **Breaking, for a program that embeds the library:** the networks of
  `Haskoin.Indexer.Embedded` are typed, as in haskoin-core 5. `Settings` is
  now `Settings n`, with `network :: Network n`; `supportedNetwork`,
  `roomNeeded`, `checkRoom`, `findNode`, `downloadNode` and `parseDescriptor`
  take a `Network n`; `setUpWalletIndex` and `runWalletIndex` ask for
  `KnownNetwork n`; `WalletIndex` of `IndexState` carries a `SomeNetwork`.
  To adapt, use a constant such as `btc`, or open a network read at run time
  (a `SomeNetwork`) once with `withNetwork` or a pattern match.
  `Options.network` of the program is a `SomeNetwork`.
