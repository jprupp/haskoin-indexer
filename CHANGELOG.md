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
- Readers of the block files, the undo files and `xor.dat` of a Bitcoin Core
  node, and the map of the chain that they give: the main chain, the place
  of each block and of its undo record.
- Scanner of blocks in C: where each transaction is, its sizes, its counts
  of inputs and outputs and its id, with the merkle root of the block as
  the proof.
- Scan of the whole main chain, several block files at once, with each
  block checked against its merkle root.
- Scanner writes the records of the first build: the places and ids of the
  transactions, the spends, and the fundings and histories by address key,
  with the fees of each block, from the block and undo files.
- Step 2 of the first build writes its files: the records go to bucket
  files through a router kernel in C, inside a memory budget, with a marker
  when the step is complete.
- Step 3 of the first build writes the table of blocks, the file of
  spenders and one bit for each unspent output, with every spend checked
  against the chain, through a join kernel in C.
- Step 4 of the first build writes the address file and its table of
  first keys: one record for each address, with its balance, its unspent
  outputs and its history.
- Step 5 of the first build writes the sorted file of transaction ids and
  its table of first keys, with no temporary file.
- The first build as one run: the map of the chain, steps 2 to 5 and the
  manifest, inside one budget of memory and one count of processors that
  it takes from the machine and its memory limit, with typed events of its
  progress. It can be stopped at any point and continues on the chain of
  its first start, deletes each temporary file as soon as no step needs
  it, and builds again when the node's files hold the blocks at other
  places, as after a reindex.
- Formats of the files of the index, with their writers and readers: the
  table of blocks, the flat arrays of transactions and spenders, the
  sorted file of transaction ids, the address file and the manifest.
- Sort kernel in C for the first build: a radix sort in place of
  fixed-size records by a key of bytes.
- SHA-256 with the SHA instructions of x86-64 processors, and in plain C on
  the others.
- Answers of the wallet's questions from a complete index and the node's
  files, as values of haskoin-core's `Haskoin.Store.Data`: the best block, blocks by height
  and the latest blocks, the transactions of a block, transactions by id,
  in full or raw, balances, the history and the unspent outputs of
  addresses. The index is checked when it opens, and a damaged file gives
  a typed failure, never a wrong answer.
- The tip layer: the blocks above the last settled block, summarised in
  memory from the node's files and joined into every answer, so the best
  block is the node's. A follower of the chain, as a library, adds new
  blocks, follows a reorganisation up to the depth of the tip layer,
  refuses a deeper one with a typed result, and folds the oldest 144
  blocks into the settled files once the tip layer holds 244: the flat
  files grow, the spenders of older outputs are written in place, and new
  recent files of ids and addresses are written. The manifest is the one
  commit point: a fold stopped at any point is undone at the next start
  from a small journal, and questions keep a consistent view during a
  fold.
- The program `haskoin-indexer`: the first start builds the index and
  says how far it is, and each start then follows the blocks of the
  node's files, every 5 seconds, and logs each block that joins or
  leaves the chain and each fold. A failure that may pass is tried again;
  one that cannot stops the program with its reason, such as a
  reorganisation that needs a new build. SIGINT or SIGTERM stops it, also
  during a fold. Options for the network, the node's folder, the index,
  the temporary files, the address and port, the memory of the build and
  the cores.
- The HTTP routes of haskoin-store that haskoin-wallet asks, with the
  same parameters, JSON, errors and status codes, answered up to the
  best block of the node's files, with one state of the chain for each
  request, and compared with a real haskoin-store on regtest while both
  follow the chain. Bounds on the items and bytes of a request, and on
  the questions answered at once.
- The connection to the node: an RPC client that reads the node's cookie
  file, and a subscriber of its ZeroMQ channel `sequence`, written without
  a library. The indexer follows each new block as the node announces it,
  and keeps the node's mempool in memory, joined into every answer by the
  rules of haskoin-store: no transaction is counted twice or lost, and
  the whole mempool is read again by RPC when a message was lost or the
  connection came back. Folds run beside the calls, so a new block and
  the mempool reach the answers while a fold writes.
- `POST /transactions` publishes through the node's RPC, with the answers
  of haskoin-store and the node's reason for a refusal. `/health` says
  how the indexer stands with its node, its blocks and its mempool, and
  says in plain words when the node cannot be reached or
  publishes no `sequence` channel, with the line to add to `bitcoin.conf`.
  haskoin-wallet syncs and publishes with the indexer, with no proxy.
- The options `--node-rpc`, `--block-timeout`, `--tx-timeout` and
  `--build-cores`.
- The join of base and recent: when the files that the daily folds write
  hold 2 GiB, the indexer writes them and its base files into new base
  files, the same bytes as a first build at that height, in a few
  minutes on mainnet, while it answers from the files before with most
  of its cores. It first
  checks that the drive has the room for the second copy, and logs what
  it lacks instead of filling the drive. A stop at any point leaves an
  index that answers, and the next start deletes what is left over.
- The indexer is checked against Bitcoin Core 32.1. It asks the node its
  version at its start and while it serves, and warns with one line, but
  goes on, when the node is another release or not Bitcoin Core. The
  README says how to configure the node, with one network or two on one
  machine.
- An indexer of Bitcoin refuses a node of Bitcoin Cash, which keeps the
  folders, the ports and the file formats of Bitcoin Core, and an indexer
  of Bitcoin Cash refuses a node of Bitcoin Core: when the node names
  itself the program of the other chain, at the start or when its RPC
  first answers, and on mainnet when its block files hold the chain of
  the other side of the split at height 478,559, whatever the node says
  of itself.
- An index that `--dir` gives to a start of another network, or of
  another node, is refused with a reason that says which folder to give
  instead, and its files are left as they are. Each start refuses the
  block files of another network by their magic bytes, before it builds
  or opens the index.
- A restart in 0.8 to 1.8 seconds on mainnet, instead of 5 to 16: the
  indexer keeps, in the folder `follower` of the index, its walk of the
  node's files with the stamp of each file, and the summary of each block
  above the settled ones. A start walks again only the files that
  changed, and summarises only the blocks whose file is missing or wrong.
  A file that cannot be read, or that belongs to another node folder or
  another index, costs one slow start, never an error.
- The first build reads the node's files and its own large temporary
  files past the page cache of the system, where the file system allows
  it, so that the system copies no byte through its cache: on mainnet,
  steps 3, 4 and 5 took 9% to 28% less time inside 4 cores and 8 GB.
- A full transaction reads only its group of 16 undo entries, 1.2 kB on
  average, and not the whole undo data of its block, 248 kB on average
  in the last weeks: on mainnet inside 4 cores and 8 GB, 0.06 ms instead
  of 0.16 when the files are in memory, and 1.6 ms instead of 1.8 when
  they are not. A new file of the index, `undo-groups.dat` (0.75 GB on
  mainnet), holds where each group starts and its CRC-32C, which the
  first build computes from the undo data that the node's checksum
  proved, with the instruction of the processor when it has one.
- The large answers are written in JSON by the indexer itself, with the
  same bytes as haskoin-store: the transactions, the unspent outputs,
  the balances and the histories of addresses 3.6 to 9 times as fast as
  with the encoders of haskoin-core, with the text of the
  addresses in Base58 and Bech32 written 4 to 7 times as fast. On
  mainnet inside 4 cores and 8 GB, the transactions of a block take 39
  to 53 ms through HTTP instead of 82 to 94, and 200,000 unspent outputs
  of an address 1.49 s instead of 1.77; on 24 cores 1.19 s instead of
  1.99.
- A raw transaction is the bytes of the node's block file, checked and
  hashed by the scanner kernel, with nothing decoded and written again,
  and the unspent outputs of addresses pass over an offset with no read
  of the transactions before it. On testnet4 inside 4 cores, a raw
  transaction of 198 kB takes 0.46 ms instead of 2.8, and 100 unspent
  outputs of an address after the first 50,000 take 13 ms instead of
  160 to 309: haskoin-store takes 1.2 ms and 28 to 36 ms.
- The indexer runs its own node of Bitcoin Core by default: it starts
  `bitcoind` in the folder `node` of the index, waits until the node has
  downloaded the chain before the first build, starts the node again
  when it ends, and stops it when it stops. It uses the `bitcoind` of
  `--bitcoind` or of the `PATH`, or asks, then downloads Bitcoin Core
  32.1 from bitcoincore.org and keeps it only when the archive has the SHA-256
  that the source holds. It asks before it starts a node on a machine
  that has one in `~/.bitcoin` or a `bitcoind` on its `PATH`, and
  refuses a drive that is too small.
  `--node DIR` now names a node that the user runs, and has no default;
  `--node-data DIR` gives the folder of the node that the indexer runs.
- A new file of the index, `ids.dat`, the table of ids: the whole id of
  each settled transaction, by its number (48 GB on mainnet), which step 2
  of the first build writes from the scanner and each fold extends. It is
  for the answers that list transactions by number. On mainnet the first
  build takes 8% longer, and 323 GB of the drive at its peak in place of
  275.
- The history of an address, the ids of a block and the spenders of a
  transaction take their ids from the table of ids, where they read and
  hashed each transaction: on mainnet, on 4 cores, a page of 200,000
  transactions takes 76 ms instead of 1.16 s, a block of 12,239 ids
  1.3 ms instead of 3.3, and a payout with 1,298 spenders 12.5 ms
  instead of 51. The reads of a question run at a smaller cost each, so
  a page of 200,000 unspent outputs takes 0.74 s instead of 1.35 s.
- The server keeps its pace with more clients than cores. Warp's
  timeouts of time-manager 0.3.2, the version of the snapshot, made the
  requests wait for each other in the timer queue of GHC's runtime: on
  4 cores, `/health` fell from 131,000 answers a second with 4 clients
  to 43,000 with 16. time-manager 0.4.2 is pinned in `stack.yaml` and
  bounded in `package.yaml`: with 16 clients, 282,000 answers of
  `/health` a second, 35,800 full transactions instead of 18,000, and
  1,799 answers of the sync of a wallet instead of 1,651.
- A page of unspent outputs from a height or a transaction finds where
  it starts by a search of a few reads of 4,096 bytes, where it read
  every unspent output of the address. On testnet4 inside 4 cores, 100
  unspent outputs of the busiest address from a height take 0.73 ms
  instead of 27.5 (haskoin-store: 1.1 ms), and 16 clients get 2,826
  such answers a second instead of 61. On mainnet inside 4 cores and
  8 GB, 100 unspent outputs of the largest record, 1.5 million outputs,
  take 0.43 ms instead of 17 when the files are in memory, and 1.5 to
  1.8 ms instead of 35 to 37 when they are not.
- The server runs the requests about many items in turns, one a core,
  and a huge request, about more than 5,000 items, in two turns; the
  others wait in the order in which they came. A request about one item
  runs as soon as it is in. The bound of 100 requests and the answer 429
  stay as before. On 4 cores, 100 full transactions with 16 clients: 407
  answers a second instead of 357, and with 64 clients 406 instead of
  302. Beside 8 clients that ask pages of 200,000 transactions, the
  server answers all of 12,666 small requests a second, instead of 290.
- The server's memory stays bounded under a load of small requests
  without a pause. Warp receives the requests in memory that only a major
  collection of GHC's heap frees, and such a load brings one too seldom:
  on testnet4, 16 clients that asked `/health` took the server from 150
  to 1,852 MiB in 90 s, while its answers a second fell from 283,000 to
  224,000. The server now makes a major collection every 10 seconds: the
  same load holds it at 330 MiB, with 283,000 answers a second to the end.
  The build of `stack.yaml` also links a copy of recv, in `vendor/`, that
  takes this memory in GHC's heap, where the collector counts it: through
  5 minutes of that load, the server stays at the 152 MiB of an idle one,
  with 1.3 to 1.7 % more answers a second.
- The unspent outputs of an address come from the index alone: the id
  of each transaction from the table of ids, where its outputs start
  from `txs.dat`, and the script from the address asked, with no read of
  the node's block files. On testnet4 inside 4 cores, all the unspent
  outputs of 100 addresses take 3.7 ms instead of 11.1 (haskoin-store:
  11 ms), and a page of 200,000 unspent outputs 0.20 s instead of 0.91
  (haskoin-store: 0.84 s), with 760 MiB resident at most instead of
  1,021; with 1 to 16 clients the server answers 2.7 to 3.5 times as
  many of these requests a second, with 27 to 29 % of the processor
  time. On mainnet, all 1.5 million unspent outputs of the largest
  address take 1.2 to 1.5 s instead of 6.1 to 9.9.
- A transaction by its id is found in its block of the file of ids by a
  search by halves, where each record of the block was compared. On
  testnet4 inside 4 cores, 100 raw transactions take 26 % less processor
  time, and 16 clients get 2,385 such answers a second instead of 1,768;
  one full transaction and 100 take 3 to 5 % less.
- The unspent outputs of one address in a row share the text of their
  address, written once, where each wrote it again. On testnet4 inside
  4 cores, a page of 200,000 unspent outputs of one address takes 0.15 s
  instead of 0.20 with one client, and 16 to 20 % less processor time;
  a page of 100 of them from a height takes 10 to 13 % less, and 4
  clients get 18,261 such answers a second instead of 16,544. On
  mainnet, the JSON of the 200,000 unspent outputs of an address in
  Base58 takes 23 ms instead of 72.
- The answers go compressed to a client of another machine that asks for
  it, as Haskoin Store 3 compresses them, with its own middleware: zstd
  for a client that reads it, else gzip, as haskoin-wallet asks, for
  every answer of 860 bytes or more, with the same bytes as the store.
  With gzip, the answers of the sync of a wallet are 2.8 times smaller,
  and arrive 2.3 to 2.6 times sooner through a link of 10 to 100 Mbit/s;
  zstd makes a page of 200,000 transactions 3.3 times smaller in a
  quarter of the processor time of gzip. A client on the loopback of the
  machine gets them plain, as before: there compression would only cost
  the server time. Every answer to a client of another machine says
  `Vary: Accept-Encoding`. The middleware sizes its buffers for the
  answer and keeps its compressors from one answer to the next: under a load of
  short compressed answers, the server holds the memory that it holds
  without compression, where it held 60 to 135 MiB more, and gives a
  third more of them a second with gzip and over a half more with zstd.
- A question reads the bytes that are in memory in its own thread, and
  starts threads only for the reads that wait for the drive: each read
  asks the page cache first (`preadv2` with `RWF_NOWAIT`), and a part of
  a question whose read would wait runs again on threads, as before.
  Each connection of the server is held on a core, the next in turn: the
  runtime moved it to cores that slept, and one client that asks one
  transaction at a time lost two thirds of its answers. On testnet4
  inside 4 cores, one full transaction gets 14,600 answers a second
  instead of 12,400 with 1 client and 56,600 instead of 37,800 with 16;
  100 full transactions 574 instead of 358 and 631 instead of 430; the
  sync of a wallet 20 to 28 % more answers with 1 to 64 clients; light
  requests beside pages of 200,000 a median of 3.2 to 4.4 ms instead of
  7.2 to 7.6. On mainnet inside 4 cores and 8 GB, 64 clients get 10,000
  to 10,800 single transactions a second instead of 4,750 to 8,700 when
  the files are in memory, and as many as before when they are not. A
  page of the 200,000 newest transactions of an address, alone, takes 4
  to 12 % longer.
- A question about more than 5,000 items runs on a thread of its own,
  which the runtime can move to a free core: on the held thread of its
  connection, a page of 200,000 items kept the light requests of that
  core waiting. On testnet4 inside 4 cores, beside 4 clients that ask
  such pages, light requests have a median of 3.9 ms instead of 5.4
  beside pages of transactions, and 1.4 ms instead of 4.3 beside pages
  of unspent outputs.
- A page of the transactions of an address reads its ids and works out
  their places run by run, on every core, where it worked out all the
  places on one thread while it read the ids on the others.
  On testnet4 inside 4 cores, a page of 200,000 transactions takes
  48 to 49 ms instead of 61 to 63, and light requests beside 2 to 8
  clients that ask such pages wait 1.2 to 1.5 ms at the median instead
  of 3.1 to 3.5. At the same rate of pages, the server uses a quarter
  less processor time.
- The spenders of a full transaction come from the index alone:
  `spenders.dat` holds, with the number of the transaction that spends
  each output, the index of its input, in 6 bytes in place of 4. An
  answer reads nothing of a spender any more, where it read the spender
  in the node's block file and walked its inputs. With the files in
  memory, one full transaction with its JSON takes 30 to 32 µs instead
  of 42 to 44 on testnet4 and on recent transactions of mainnet, and a
  payout of mainnet with 1,298 spenders 1.7 ms instead of 7.2. Through
  HTTP on testnet4, the sync of a wallet gets 49 to 83% more answers a
  second, and single transactions 22 to 30% more. On mainnet the index
  takes 8.1 GB more, 152 GB, and its first build 338 GB of the drive at
  its peak in place of 323. An index of an earlier layout is built
  again.
- The block and undo files of the node stay open between the reads of the
  answers, a bounded count of them, and their bytes are unmasked where
  they are read: a read of a transaction took 2.6 µs, of which 1.7 to
  open and close its file and 0.7 to write its name, and takes 0.6. A
  file that the node deletes or replaces is closed and opened again by
  its name. On testnet4 inside 4 cores, full transactions get 22 to 48 %
  more answers a second with 1 to 16 clients, and the sync of a wallet 5
  to 18 %, for 12 to 32 % less processor time an answer; on mainnet
  inside 4 cores and 8 GB, full transactions get 6 to 31 % more with 64
  clients and up to 11 % with one. One client that asks one transaction
  at a time on testnet4 waits 8 % longer at its 99th centile. The
  program raises its limit of open files to the most that the system
  allows, as the first build did.
- The program runs with a time slice of 1 ms, in place of GHC's 20 ms, so
  that a light request waits less behind a request of 200,000 items: the
  99th percentile of light requests beside such pages fell from 25 ms to
  8 ms on testnet4. `+RTS -C0.02 -RTS` gives GHC's slice back.
- Bitcoin Cash: `--net bch`, `bchtest4` and `bchreg`, on a node of
  Bitcoin Cash Node 29.2.0 that the indexer runs, as it runs Bitcoin Core
  on Bitcoin, or that the user runs, given with `--node`. The indexer
  takes the `bitcoind` of Bitcoin Cash Node of `--bitcoind` or of the
  `PATH`, or asks, then downloads Bitcoin Cash Node 29.2.0 from its
  release on GitHub and keeps it only when the archive has the SHA-256
  that the source holds. It asks each `bitcoind` which program it is, and
  never runs the one of the other chain. The answers are
  those of haskoin-store for Bitcoin Cash, with the addresses in CashAddr
  and the tokens of each output that holds CashTokens. The indexer
  follows the node's mempool through its notifications `hashtx` and
  `hashblock` and a comparison with the node's whole mempool every 30
  seconds, and says when the node's release nears or passes its date of
  expiry. On testnet4, an index built up to block 335,501 holds the
  474,996 unspent outputs and the total amount that the node gives.
- One indexer at a time on a folder of this machine: a start locks the
  folder of its index, the data folder of the node that it runs, and a
  `--temp` folder that is not the folder of the index for the time of
  the first build. A second start on one of them is refused, with a line
  that names it, and changes nothing: two indexers no longer share one
  node, and two first builds no longer delete each other's temporary
  files. The locks are those of the system, in the folder and in
  `~/.haskoin-indexer/locks`, so that a folder on a filesystem that
  cannot lock is still locked, and the system releases them when the
  program ends, even after `kill -9`.
- The node that the indexer runs starts confined, so that a peer that
  takes it over does not get the user's files: Landlock lets it write
  only in its folder, and read only there and in the folders of the
  system, and a filter of system calls refuses it Unix sockets, through
  which the user's session would start a command for it. A line says so
  at the start. On a system without Landlock, such as a container whose
  filter refuses its calls, the node starts unconfined, with a warning;
  a system that has Landlock but refuses a later step does not start
  it. A node given with `--node` is not confined by the indexer.
- Wallet mode, with `--wallet` and a file of descriptors: the indexer
  keeps only the history of the user's own accounts, in an index of a
  few gigabytes on mainnet, and answers haskoin-wallet for them. The node that it runs prunes each
  block once the indexer has read it, so that a whole node is not
  needed; a node given with `--node` may keep or prune its blocks. The
  first start asks before its first sync, and a later start opens the
  same index with no option of wallet mode, also in a copy of its
  folder, such as a backup that is restored. A node loaded from a
  snapshot of the unspent outputs is refused until it has validated its
  whole chain. A node of another network than `--net` is refused at each
  start, and again when the node restarts under a running indexer, with
  its kind: wallet mode never prunes it or turns its network off or on.
  A node given with `--node` that prunes on request (`prune=1`) serves one
  wallet index: the index notes its id in the node's folder before it
  prunes the node, and another index is refused there, as is a copy of
  the index while the index runs on it.
- A new first sync of a wallet index in its folder, with
  `--new-sync`: after a question, the index reads the whole
  chain again, which the node that the indexer runs downloads again
  with `-reindex`, once, whatever the stops. It is the way out of a
  reorganisation deeper than the index can undo, of a node that deleted
  blocks that the index had not read, and of an address refused because
  the index read a block that paid it before it watched it. A stop at
  any moment leaves the old index or the new one, whole. The index does
  not answer until the sync ends; the README tells how a second indexer
  in another folder keeps the answers meanwhile.
- Accounts added to a wallet index at a later start, with
  `--descriptors`, after a question: an account never used is answered
  whole at once. One that blocks already read paid is answered too, but
  the addresses that they paid are refused until a new first sync, and
  the question says so before the account is added. While a new first
  sync runs, such an account starts it again with every account, after
  a yes at the terminal.
- `/health` in the format of Haskoin Store 3, with haskoin-core 4.0.0,
  which now holds the types of the answers (the package
  haskoin-store-data is gone): a list of checks (`service`, `node`,
  `blocks`, `mempool`), each with its state, a text and its data, so that
  haskoin-wallet reads the indexer and Haskoin Store with the same code
  and says in its own words why it waits. The report stays healthy while
  the indexer reads the node's mempool, and says that the mempool is not
  synced. Wallet mode answers a check `preparation` until its first
  sync has ended, and a check of its own, `wallet`, for the addresses
  that it refuses and the height of the index in every state. Every answer has `Cache-Control: no-store`. Without
  `--block-timeout`, the limit of the age of the best block is the one
  of Haskoin Store for the network: 4 hours on Bitcoin, 8 hours on
  Bitcoin Cash, 90 minutes there once its blocks are one minute apart,
  and none on regtest; `--block-timeout -1` gives no limit on any
  network, and `max-age` is then `-1`. A regtest node counts as past its
  first download, as in Haskoin Store.
- `restoring` of the check `mempool` of `/health` is true whenever the
  answers may lack a transaction of the node's mempool: while the whole
  mempool is read, while transactions are held, and in wallet mode while
  the node is behind the index or disagrees with itself; so no state is
  only not `synced`, and a haskoin-wallet that refuses `restoring` does
  not sync from such answers (docs/routes.md, "What haskoin-wallet does
  with the report").
- `POST /transactions` of a transaction that a block of the node's chain
  holds, which the index has not read or wallet mode does not keep, is
  answered 200 with its id alone, as Haskoin Store 3 answers it, where it
  was 202 with "A full node took the transaction.". The indexer reads the
  error of the node by its code, not by its words: another error that
  says "already" is a refusal.
- On Bitcoin Cash, an address may be asked in the legacy Base58 form of a
  script hash of 32 bytes (P2SH32), which Bitcoin Cash Node reads and
  writes; the answer names it in CashAddr, as Haskoin Store 3 does.
- The errors of Haskoin Store 3, so that haskoin-wallet reads both
  servers alike: a method that a path does not have gets 405 with the
  methods of the path in `Allow`, and `OPTIONS` is such a method; an unknown
  parameter names only the parameters that the route does not take; too
  many items named are refused in the store's words (`addresses
  exceeded: 200001 > 200000`), with the indexer's bounds; and every
  parameter is parsed before the bounds are checked. A test asks the
  indexer the store's own record of its refusals.
- Bitcoin Cash: the subsidy of a block after the switch to one-minute
  blocks of May 2027 (CHIP-2025-03 "Faster Blocks"), in `/block/best`,
  `/block/heights` and `/block/latest`, in both modes, as Haskoin Store 3
  answers it: a tenth of the subsidy for a one-minute block, and halvings
  that follow the time of the chain. The indexer finds the block that
  switches from the times of the chain that it follows, also after a
  reorganisation around it. Every block before the switch, and every
  block of Bitcoin, is answered as before.
- The run of the indexer is in the library (`Haskoin.Indexer.Run`), so
  that a program can embed it: its settings, its folders (no path from the
  home folder), its lines and its questions come from the caller, and it
  ends on a typed failure. The words that tell the user how to start a new
  first sync are a setting, in every sentence of the log, of `/health` and
  of a refused address; the program keeps `--new-sync` in them.
- `Haskoin.Indexer.Embedded`, the interface of a program that runs a
  wallet index of its own, as hw: `supportedNetwork`, `indexState`,
  `roomNeeded`, `checkRoom`, `findNode`, `downloadNode` (with its
  progress), `parseDescriptor`, `setUpWalletIndex`, which writes the first
  start of a wallet index and returns with no node and no port, and
  `runWalletIndex`, a later start that adds the accounts given, serves
  until SIGTERM or SIGINT, and puts back the signal handlers, the locks,
  the mask of files and the capabilities that it took. Each returns a
  typed failure; `needsPerson` marks those that come again at each start.
  Its log and its failures name no option of the program, which the
  caller's user cannot give. The format of the folders does not change ([Using the indexer as a
  library](docs/library.md)).
- `deleteWalletIndex` and `indexInUse` of `Haskoin.Indexer.Embedded`: the
  deletion of a wallet index and of its node folder under the locks that
  a run takes, after a stop of a node that a killed run left running;
  every start refuses a folder whose deletion stopped half way, and a
  second call finishes it ([Deleting an
  index](docs/library.md#deleting-an-index)).
- `requestNewSync` of `Haskoin.Indexer.Embedded` asks for a new first sync
  of a wallet index, also while a run holds its folder: the index keeps
  the request (the file `new-sync-request`) until a start has made the
  sync durable, and records the request that it took in its mode file
  (the field `request`), so that no failure loses it and no start begins
  it twice. It replaces the field `newSync` of `RunOptions`.

### Changed
- The machinery of the files that knows nothing of Bitcoin (the sort and its
  kernel in C, the sorted files and their table of first keys, packed records,
  the safe writes, the reads from the page cache first, the bucket files, the
  tasks and the files opened at their place) is in the library sediment
  (`Sediment.*`), pinned at a commit of its branch until it is on Hackage.
  The indexer keeps its formats and its messages, and the files it writes
  are the same bytes.
- `/health` makes a report once and gives it again until the second, the
  state of the node or the best block changes: its text and JSON were half
  of the time of an answer.
- The search of an address in its block compares keys eight bytes at a time
  (`Sediment.Key`) and makes no value for each record that it passes.
- The build of `stack.yaml` uses the resolver of haskoin-core
  (`nightly-2026-12-18`, with GHC 9.12.5), so that haskoin-wallet can link
  the indexer in a build of its own, which has one resolver. It links the
  releases of Hackage of secp256k1-haskell (3.2.0), warpy and warpy-server
  (0.1.0). haskoin-core and haskoin-client are the exception: see the next
  entry.
- The indexer takes the port of its server before it starts its node, in
  both modes, or before the build with a node of yours: a port where a
  server listens fails the start in a second, with `Cannot serve on
  ADDRESS:PORT: Address already in use.`, and no node is started. The
  port listens once the server runs.
- The package moves from haskoin-core 4 to haskoin-core 5, and depends on
  haskoin-client, which took `Haskoin.Store.*` (the types and the JSON of
  the answers) out of haskoin-core. Until haskoin-core 5.0.0 and
  haskoin-client 1.0.0 are on Hackage, `stack.yaml` and `flake.nix` pin
  both at commits of their masters, marked TEMPORARY. Binary serialisation
  is the `bytewise` package only (`Data.Bytewise`, its `Serial` class):
  `cereal`, `bytes` and `persist` are gone. Every file format keeps its
  bytes (a golden test pins 34 of them). The file
  `haskoin-indexer.cabal` is no longer kept in git: hpack writes it from
  `package.yaml`, as Stack, Nix and `haskell-dev` do by themselves.
- The text of the addresses in the JSON is written by haskoin-core 5, which
  took the encoder of the indexer. The indexer has none of its own any
  more, and the bytes are the same.
- The text of a failed binary read changed with the library. Where the
  indexer shows one, cereal's `Failed reading: MSG\nEmpty call stack\n` is
  now bytewise's `Failed reading: MSG (at byte OFFSET)`, with the same
  MSG. An example is the "the unspent outputs: ..." of a node that the
  indexer reads.
- For a user of the program nothing changes: no route, no output and no
  file format.
- **Breaking, for a program that embeds the library:** the networks of
  `Haskoin.Indexer.Embedded` are typed, as in haskoin-core 5.
  `Settings` is now `Settings n`, with `network :: Network n`;
  `supportedNetwork`, `roomNeeded`, `checkRoom`, `findNode`,
  `downloadNode` and `parseDescriptor` take a `Network n`;
  `setUpWalletIndex` and `runWalletIndex` ask for `KnownNetwork n`;
  `WalletIndex` of `IndexState` carries a `SomeNetwork`. To adapt, use a
  constant such as `btc` (it is a `Network n`), or open a network that is
  read at run time (a `SomeNetwork`) once with `withNetwork` or a pattern
  match, and carry the `Network n` from there. `Options.network` of the
  program is a `SomeNetwork`.
