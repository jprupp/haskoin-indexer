# Decisions for you

1. **The interface. Made on 2026-11-30: the one of haskoin-store.** The
   same routes, parameters, JSON, errors and status codes as haskoin-store,
   for the 11 routes above, so that `hw` needs no change.
   `Haskoin.Indexer.Web.Routes` follows the router of haskoin-store step
   by step. The large answers are written by `Haskoin.Indexer.Web.Json`
   in the bytes of the encoders of haskoin-store-data, which a property
   of the tests compares on generated values of every network, in a
   fraction of their time ("Through HTTP"); the small ones use those
   encoders. The alternative was a new binary interface, which is faster
   to encode but needs a second client in `hw`.

   The library kept haskoin-store-data. It took from it the
   records of the answers, which the readers of the files, the layers
   and the routes share, the fee and the replacement flag of a
   transaction (`toTransactionWithId`), the parsing of the parameters,
   the errors with their messages, and the report of `/health`: 30 names
   in 10 modules. Without it, the program would have built 39 packages
   fewer (146 instead of 185), lens, wreq, tls and http-client-tls among
   them, but the tests would still have needed it as the reference of
   the bytes, and the indexer would have kept its own copy of these
   parts, whose bytes must stay those of haskoin-store, for no gain of
   speed. Since 2026-12-12 the question is closed: haskoin-core 4.0.0
   holds these parts itself (`Haskoin.Store.Data`,
   `Haskoin.Store.WebCommon`), and the package haskoin-store-data is
   gone. The indexer takes them from haskoin-core, with the report of
   `/health` in the format of Haskoin Store 3.
2. **The dependency on the node's undo files. Made on 2026-12-01: Bitcoin
   Core 32.1, and a warning for any other node.** The undo files make the
   first build parallel. Their format, and those of the block files and
   `xor.dat`, are internal to Bitcoin Core and can change with a release.
   The indexer is checked against Bitcoin Core 32.1 only: the readers are
   tested on files that 32.1.0 wrote, and the trial on testnet4 ran on
   32.1.0. The README guarantees that release and no other. Two versions
   are the same release when their major and minor numbers are: 32.1.0 and
   32.1.1 are 32.1. The indexer asks the node its version
   (`getnetworkinfo`) at its start and every 10 seconds while it serves,
   and writes one line when the node is another release or another client
   than Bitcoin Core, once for each version that the node gives
   (`Haskoin.Indexer.Node.Version`). It goes on: another release may keep
   the formats, and the checksum of each undo record and the checks of the
   readers would stop it on most changes. A refusal would stop a user who
   upgrades the node before the indexer is checked against the new
   release. To support a new release: run the checks of
   `test/data/regtest/README.md` on a node of that release, then change
   the checked release of `bitcoinCore` in `Haskoin.Indexer.Networks` and
   the README and `docs/own-node.md` together, with the archives of the release and their
   SHA-256 in `Haskoin.Indexer.Managed.Release`, which the indexer
   downloads. Bitcoin Cash Node is checked against 29.2 in the
   same way (`test/data/bch-regtest/README.md`, `bitcoinCashNode`), and a
   node of the other chain is refused (edge cases 24 and 26). While the indexer
   serves, the version that the node gives is compared with the program
   of the network. The alternative to the undo
   files, all unspent outputs in memory, works with any node but reads the
   blocks one after the other: hours, not minutes.
3. **Bitcoin first.** Bitcoin Cash Node writes the block and undo files of
   Bitcoin Core, with no `xor.dat`: the readers read them with no
   unmasking, and compare each record with the magic bytes of the files
   of the network (`Haskoin.Indexer.Networks`), which are not those of
   its messages. Its undo data keeps a coin with a token, and a P2SH32
   script, whole (`test/data/bch-regtest/README.md`). On a mainnet node of
   Bitcoin Cash Node 29.2.0 at height 980,542, the map found every block
   linked to the first one, no stale block, no strange end of a file, and
   the best block of the node. Every undo record of the main chain
   decoded: 1,031,323,344 spent outputs, none refused, 11,546,207 of them
   with a token. The scan with the kernels read the 218 GB of blocks and
   the 30 GB of undo data in 43 s, 5.0 GB/s, with no failed block. The
   scanner gives an output with a token the address of its locking script
   (edge case 11). It has no `sequence` channel: the indexer follows its
   mempool by its hints and by comparisons with the whole mempool of the
   node ("Following a node of Bitcoin Cash").
   The first build of that node at height 980,550 (2026-12-06, 24 cores,
   a budget of 34 GB) took 137 seconds on a drive trimmed that day: the
   map 4.1, step 2 87, step 3 20, step 5 4.3 and step 4 20. It held 13.3
   GB at most, in step 2. Before the trim, the same build took 268
   seconds, step 2 184 of them, and 113.3 GB of the drive at its peak,
   with its temporary files kept to the end. The two builds, the second
   with the final code of the Bitcoin Cash work, gave the same bytes. The
   index is 41.0 GB, for 418,487,947 transactions,
   1,156,696,240 outputs and 368,626,339 address keys. Its unspent
   outputs are those of `gettxoutsetinfo` at that block, 58,784,019
   outputs for 20,126,444.32740003 coins (`bench/check/totals_check.c
   --cash`), of which 908,523 hold tokens; 12,454,983 funding records
   have the mark of the tokens. The unspent outputs of 267 addresses paid
   in its last 60 blocks, 1,325 outputs of which 502 hold tokens, are
   those of `scantxoutset`, script fields and tokens included, and 300 of
   their transactions in full, 5,790 outputs and 2,801 inputs, those of
   `getrawtransaction`.
4. **Answers that differ from haskoin-store.** Step 3 found these, in
   `Haskoin.Indexer.Answers`:
   - The indexer returns only blocks of the main chain at a height.
     haskoin-store also returns the blocks of other branches that it saw.
     `hw` keeps only the main chain.
   - It never returns a deleted transaction. `hw` treats a missing
     transaction as a dead one.
   - The two pairs of coinbases with the same id (edge case 6): an id
     gives the later one, as in haskoin-store. haskoin-store also moves
     the earlier one to the later block, so the transactions of the
     earlier block give the later transaction there. The indexer gives
     each in its own block. `hw` asks the transactions of its own
     addresses, and these four pay to a public key, which has no address.

   The routes were then compared with a real haskoin-store
   (`bench/check/store_compare.py`): haskoin-store 2.0.0 of the image of
   the regtest of haskoin-wallet, built from its commit f46f35ab, on a
   regtest chain of 287 blocks with every kind of output, a busy address,
   a transaction of 300 outputs, one of 300 inputs, times that go back,
   and a reorganisation that left a stale block and a deleted
   transaction. Both servers follow the chain while the script makes it:
   the first build of the indexer takes blocks 0 to 23, the program
   serves from block 123 on, folds blocks 24 to 167 into its files, and
   sees the stale block leave the chain. At the same best block, both
   servers got 56,035 requests: every route, method and error, forms, and
   a grid of limits, offsets and starts on 8 addresses. 51,188 answers are
   the same bytes, with the same status and type, as when the indexer
   served one first build of the whole chain. The 4,847 others have three
   causes, which the script counts apart:
   - **A block of another branch** (93 answers), the first item above.
     `/block/heights` also gives the stale block at its height.
     `/transactions/block/HASH` of a stale block is `[]` in haskoin-store
     and 404 in the indexer. A list that starts at the hash of a stale
     block starts at its height in haskoin-store, and at its newest item
     in the indexer, as for any hash it does not know.
   - **A number of 2^32 or more** (4,753 answers). haskoin-store cuts
     `offset` and `heights` to 32 bits before it checks them: an offset
     of 2^32 is 0, and a height of 2^32 is block 0. The indexer refuses
     that offset as above 50,000, and has no block at that height. A
     limit of 2^32 gives the most items in both. Haskoin Store 3 refuses
     that offset too, and still takes a height of 2^32 for block 0: a
     defect of the store, which the indexer does not copy.
   - **The page of the reference of the API**, `GET /` (1 answer). The
     indexer serves only the routes that `hw` asks: the other routes of
     haskoin-store are 404.

   Two defects that the comparison found are fixed: `POST /transactions`
   was read as a list of ids, and an unknown parameter of `/block/heights`
   did not name `heights` as haskoin-store does. Haskoin Store 3 names
   only the parameters that the route does not take, and the indexer too
   since 2026-12-12.

   The comparison then makes unconfirmed transactions in three stages,
   with the node's ZeroMQ channel and RPC given to both servers: a chain
   of three, a replacement by fee, a transaction that the next block
   confirms, one that a conflict in that block removes, and one that a
   reorganisation returns to the mempool. At each stage it waits until
   both servers agree with the node on each transaction, and asks both
   every route of these transactions and their addresses, with the grid of
   limits, offsets and starts, `/health`, and in the first stage `POST
   /transactions` of a transaction that the node takes, one with no fee,
   one that spends an output that a block spent, one in conflict with a
   smaller fee, and one in the mempool already. In the last run, the
   5,274 requests of the three stages gave 441 differences, none new, of
   three causes:
   - **The second that a transaction entered the mempool** (437 answers).
     The indexer gives the node's time (`getmempoolentry`), haskoin-store
     its own clock when it heard of the transaction. The script spaces
     the transactions 8 s apart, so the order is the same, and compares
     the answers without these seconds: they are then the same.
   - **The facts of `/health` that each server has of its own** (3
     answers): the version, the time, the ages, the database and Redis of
     haskoin-store, the sources of a whole mempool, the warnings. The
     status, the checks and their limits are the same. That run was of
     the format before haskoin-core 4.0.0, against Haskoin Store 2. In
     the format of Haskoin Store 3, the indexer has no check of a
     database, a fleet or prices, and differs in the cases that "The
     mempool and the node" lists under "Health"; the run against Haskoin
     Store 3 is below.
   - **A transaction that haskoin-store refuses before the node does**
     (1 answer): both answer 400, haskoin-store with the words of its own
     checks, the indexer with the node's reason, `A node refused the
     transaction: REASON`. The indexer does not check a transaction
     itself: the node does, and says why.

   The run before it found one defect, now fixed: after the
   reorganisation, `/health` gave a best header 2 below its best block,
   the node's header of 10 s before.

   haskoin-store keeps a transaction that left the mempool without a
   block, marked deleted, and the indexer forgets it. Both answered the
   same for each such transaction of the stages; the script counts the
   case apart should they differ.

   `POST /transactions` was then read against the code of Haskoin Store 3
   (`Web/Publish.hs` and `Web/ToNode.hs`, commit a79e7343), not run. Both
   answer 200 with `{"txid":ID}` for a transaction that a block holds, of
   the server or of the node's chain; 202 with `A full node took the
   transaction.` for one that the node takes or has in its mempool; 400
   with `A node refused the transaction: REASON`; 400 `Failed to parse
   request body`; 413 for a body that is too long; 500 when the node
   cannot be asked. hw reads 200 and 202 alike. Three cases differ on
   purpose:
   - **A Bitcoin Cash Node past its date of expiry** (error −100): 400
     `A node refused the transaction: RPC is disabled…` in haskoin-store,
     500 in the indexer. The node judged nothing, and hw then says that
     the server could not hand the transaction to a node, which is true.
   - **The words "already"**: haskoin-store reads the node's words alone,
     a success for any message with "already", the indexer the code of
     the error (above). Both answer the same for every message that the
     two nodes give today; a later refusal that says "already" would be
     a success in haskoin-store.
   - **`txn-already-known`** (−26): 202 in haskoin-store, 200 in the
     indexer. The reason says that the outputs of the transaction are in
     the coins of the chain. Neither node gives it through
     `sendrawtransaction` today.

   In wallet mode, a confirmed transaction that the wallet does not keep,
   and whose outputs are all spent, gets 400 with the node's reason (−25,
   `Missing inputs` or `bad-txns-inputs-missingorspent`), where
   haskoin-store, which has every block, answers 200: the wallet index
   cannot tell it from a transaction that no block holds.

   `hw` then used the indexer with no proxy. On regtest, beside the
   comparison, a throwaway wallet synced, saw a payment unconfirmed and
   then confirmed, and sent a payment, which the indexer gave to the node
   and `hw` saw unconfirmed, then confirmed after the next block. On
   mainnet, the wallet of the public test mnemonic of BIP 39 synced at
   block 978,231 from the indexer inside 4 cores and 8 GB: 413
   transactions on 89 addresses, in 0.9 s with the start of its
   container. On testnet4, a wallet with test coins synced, published two
   payments to itself, the second on the unconfirmed change of the first,
   saw both unconfirmed and then confirmed, and sent every coin back
   ("The trial on testnet4").

   On 2026-12-06 the image held haskoin-store 2.1.0. With it, the run on
   Bitcoin gave the same 56,035 requests and 4,847 differences, and its
   stages 5,274 requests and 311 differences, none new.

   **On Bitcoin Cash** (`--chain bch`), haskoin-store 2.1.0 and the
   indexer followed a regtest Bitcoin Cash Node 29.2.0 while it made the
   chain of the test data of Bitcoin Cash: tokens of every kind on each
   kind of script, blocks whose transactions spend a later transaction of
   the same block, stale blocks and blocks out of order. With the cases in
   the tip layer of the indexer, at block 131, both servers got 57,874
   requests, each address also in every form that haskoin-store reads or
   refuses; at block 280, once the indexer had folded the cases into its
   files, 58,037. In both, 7,425 answers differ, by the causes above:
   1,087 from blocks of other branches, which the cases hold more of,
   6,337 from numbers of 2^32 or more, and 1 from the page of the
   reference. The five stages of unconfirmed transactions with tokens
   (the head of the script) gave 8,229 requests and 820 differences, none
   new: 416 from the second that a transaction entered the mempool, 7 from
   the facts of `/health`, 2 from transactions that haskoin-store refuses
   before the node does, and one cause of Bitcoin Cash.
   - **A transaction that left the node's mempool with no message** (395
     answers): the node evicted it from its full mempool, or let it
     expire. haskoin-store keeps it unconfirmed, and the indexer forgets
     it ("Following a node of Bitcoin Cash"). In these two stages, the
     script also checks that the indexer gives the unspent outputs and
     balances of the node's `scantxoutset` for the addresses concerned.

   **Against Haskoin Store 3**, on 2026-12-12: the 3.0.0 of the regtest
   images of haskoin-store (`ghcr.io/jprupp/haskoin-pod-btcreg` and
   `-bchreg`, database version 31), with Valkey, followed the script's
   node by RPC, its block files and ZeroMQ, beside the indexer at commit
   4768e2e. The script now also asks every method of nine paths, `POST`
   with an empty form, compression with each coding from the loopback
   and from another address, more than 5,000 items, the Base58 form of a
   P2SH32 address on Bitcoin Cash, and the subsidy of every block across
   the switch to one-minute blocks; it compares `/health` check by check,
   on the fields that both servers have.
   - On Bitcoin, at block 287: 56,189 requests, 56,012 answers the same
     bytes, with the same status, type and headers. The stages of the
     mempool: 5,274 requests, 3 differences, all of `/health`. With zstd
     in the indexer (the final run, at commit 4764d31): 56,016 the same,
     173 differences, none new, and the same 3 in the stages.
   - On Bitcoin Cash, at block 131 and at block 280 once folded: 58,037
     and 58,200 requests, 1,171 differences each. The five stages: 8,274
     requests, 446 differences. With zstd in the indexer (the final run,
     at commit 4764d31): 1,162 differences each, none new, and 402 in the
     stages, none new. Across the switch to one-minute blocks,
     both servers give a tenth of the subsidy from the block after the
     switch, at block 309 and, after a reorganisation of 9 blocks that
     moved the switch, at block 318; once the blocks of 2027 left the
     chain, at none.

   The differences of the chain, on both: 93 (Bitcoin) or 1,087 (Bitcoin
   Cash) from blocks of other branches; 1 from a height of 2^32 (Haskoin
   Store 3 refuses an offset of 2^32 as the indexer does); 1 from the
   page of the reference; 6 from `/health`; and these, new with
   Haskoin Store 3:
   - **`OPTIONS`** (39 answers): the store answers it with 204 and the
     headers of the pages of other sites, and names it in `Allow` and in
     the body of a 405. The indexer serves no page of other sites.
   - **Compression for the loopback** (20 answers): the store compresses
     for every client, the indexer never for the loopback (above).
   - **More than 5,000 items** (5 answers): the bound above.
   - **zstd** (12 answers, not counted as known): the store answers zstd
     when a client asks for it, the indexer gzip or plain. They are the
     same bytes once decoded. Since commit 6a57051 the indexer answers
     zstd too, and these 12 are the same.

   The stages of Bitcoin Cash add two causes, both of the store:
   - **A transaction that left the node's mempool with no message** (395
     answers, above).
   - **A transaction that a reorganisation gave back** (44 answers):
     Bitcoin Cash Node gives it the second of its return
     (`getmempoolentry`), and so does the indexer; the store keeps the
     second that it first entered, against its own rule
     (`docs/mempool-mirror.md`, "The time of a transaction of the pool").
     It depends on the order in which the store hears the node: the
     final run had none.

   `/health` differs by one more fault of the store, which the
   comparison leaves out: after the reorganisation and the replacement at
   the end of the chain of Bitcoin, the store's check of the mempool may
   say `held` 1 with `known` 0, until the next block. haskoin-core counts
   in `held` transactions that are offered or wait for a parent, and
   counts them in `known` too; the store counts every id of its mirror's
   lists, also one that a block held. The indexer says 0, and hw reads
   neither field. It depends on the order in which the store hears the
   node: 10 answers of a run of the final build had it, other runs none.

   The causes of Haskoin Store 2 are gone: the store now gives the node's
   second for a transaction of the mempool, keeps no deleted transaction,
   and leaves its refusals to the node. The image has no field
   `restoring` in its check of the mempool, which the store's master has
   since commit 081c180d, nor the streamed answers of its database 32.

   `bench/check/hw_trial.py` then ran `hw` against both servers, on each
   chain. A throwaway wallet synced on the indexer alone, received a
   payment, unconfirmed then confirmed, sent one through the indexer and
   saw its change, and followed a reorganisation that took the payment out
   of its block and then put it in a block of the new branch. On Bitcoin
   Cash, it received an output with fungible tokens: it named the coin as
   one that holds tokens, locked it, refused to spend it, and left it out
   of a payment of all its coins. The same wallet then synced on
   haskoin-store, and gave the same balance, transactions and coins.
   On 2026-12-12, `hw` of haskoin-wallet master (89db82f0) passed the
   whole trial against Haskoin Store 3 and the indexer, with wallet mode
   too: 50 checks on Bitcoin, 55 on Bitcoin Cash.

   **The trial `store-compare`, since 2026-12-13.** The comparison is now
   a trial in Haskell (`bench/trials`), with the requests, the rules of
   comparison and the known causes of `store_compare.py`, which made the
   runs above. By default it runs the store of the flake of haskoin-store
   at commit 154efffb: haskoin-store 3.0.0 on haskoin-core a5176e1, the
   source of the commit that the indexer pins, where the images of the runs above held
   the rehearsal of 3.0.0 of 2026-12-11. One change of the requests: the
   grid of limits, offsets and starts takes four addresses spread evenly
   over the sorted addresses, where the script drew four at random with a
   fixed seed.

   What the comparison does not ask differs by design:
   - A request names at most 200,000 addresses or heights, and 5,000 ids
     of transactions or heights of full blocks; more is refused with 400.
     Haskoin Store 3 refuses more than 5,000 of any, in the same words
     (`addresses exceeded: 5001 > 5000`, the indexer with its own
     bound). A form is read up to 80 bytes for each item that it may
     name, 16 MB; more is refused with 413. Haskoin Store reads a form of
     a million addresses whole.
   - The errors of Haskoin Store 3, its bytes, since 2026-12-12: the
     store's own record of its refusals, on the routes that the indexer
     serves, is asked of the indexer by `Haskoin.Indexer.Web.StoreWireSpec`
     (426 requests, of Bitcoin Core and of Bitcoin Cash Node). They differ
     in one way: a method that a path does not have gets 405 with the
     methods of the path in `Allow`, and the store names `OPTIONS` among
     them, which it answers on any path with 204 for the pages of other
     sites. The indexer names only the methods that it answers, and
     answers `OPTIONS` as any other method that a path does not have.
   - Haskoin Store 3 admits a request (429 when it is full) before it
     parses the parameters; the indexer refuses a wrong request with 400
     before it takes a turn, so that it does not wait for one.
   - No headers for the pages of other sites. Compression only for a
     client of another machine, with the rules and the bytes of
     haskoin-store; a client on the loopback gets every answer plain.
     haskoin-store compresses for every client that asks ("Compression
     as Haskoin Store 3, since 2026-12-12").
5. **A reorganisation deeper than 100 blocks rebuilds the index.** The
   alternative is code that takes blocks out of the settled files. I would
   not write it for a case that costs 30 minutes and has never happened on
   mainnet. The follower refuses such a chain with `DeepReorganisation`.
   The program then stops with a message that says to build the index
   again, and does not delete the index by itself. On Bitcoin Cash, from
   the switch to one-minute blocks of May 2027, 100 blocks are 100
   minutes of work, not 17 hours, and the upgrade makes a block final
   at 100 blocks and 120 minutes of age (CHIP-2025-03, "Block
   Finalization"). **Decided on 2026-12-12: the depth stays 100
   blocks.**
6. **The command and its options. Made on 2026-11-30: a few conventional
   ones, which can change later.** One program, `haskoin-indexer`, with
   `--net`, `--node`, `--dir`, `--temp`, `--host`, `--port`,
   `--build-memory`, `--build-cores`, `--cores`, `--node-rpc`,
   `--block-timeout` and `--tx-timeout`; `docs/options.md` lists them with their
   defaults. The node needs `zmqpubsequence` in its `bitcoin.conf`, and the
   indexer reads its cookie file: no option names the channel, which the
   node gives by RPC. The first start builds the index and says how far
   it is; each start then opens it, and follows the node. SIGINT and
   SIGTERM stop it. **Changed on 2026-12-04**: `--node` has no default
   any more, and names a node that the user runs; without it the
   indexer runs its own node (decision 9), with `--node-data` for its
   folder and `--bitcoind` for its program. `--node-rpc` goes with
   `--node` only.
7. **The channels to the node. Made on 2026-11-30: a copy.** haskoin-store
   has a ZeroMQ subscriber and an RPC client (`NodeZmq.hs`,
   `NodeRpc.hs`). The indexer copies what it needs, in `Node.Zmq` and
   `Node.Rpc`: about 250 and 370 lines. A small library shared by both
   would tie the releases of the two packages, for code that changes only
   with the protocols of ZeroMQ and of Bitcoin Core.
8. **The cores of the runtime and the questions at once.** A question
   runs its reads 32 at a time, and nothing bounds the reads of all
   questions together ("The cost of each question"). So the server must
   bound the questions that it answers at once, and choose the cores of
   the runtime: a block of 5,000 transactions took 30 to 50 ms with 4
   cores and up to 180 ms with 24. haskoin-store also bounds each list
   (`WebLimits`), and the answers give all for a limit of 0, as the
   library of haskoin-store does, so the routes must apply the same
   bounds. **Made on 2026-11-30: reasonable limits, which can change
   later.** `defaultLimits` of `Haskoin.Indexer.Web.Limits` holds them:
   - 4 cores by default; `--cores` gives more, never more than the
     machine has.
   - 100 questions at once. A question keeps its turn until its answer
     is encoded; one that finds no turn within a second gets 429, as
     from a full haskoin-store.
   - The defaults of haskoin-store 2.0.0, as its `--help` gives them:
     200,000 items, 5,000 full transactions, an offset of 50,000 at most,
     and 100 items when no limit is given.

   In a scope of 4 cores and 8 GB, 100 requests at once for the
   transactions of a block of 6,083 took 3.5 s each, and 200 at once
   gave 129 answers in 5.7 s and 71 refusals after 1.4 s. The server
   then held 4.6 GB, and still held it after minutes without a request;
   the next questions brought it down to 1.4 GB ("Through HTTP"). A
   smaller count of questions at once would bound that memory, at the
   price of more refusals.
9. **The node. Made on 2026-12-04: the indexer runs it by default.**
   Without `--node`, the indexer runs a `bitcoind` of its own, in the
   folder `node` of its index, with no connection from outside, and
   stops it when it stops. It takes the `bitcoind` of the machine, or
   asks, downloads Bitcoin Core 32.1, or Bitcoin Cash Node 29.2.0 on
   Bitcoin Cash (since 2026-12-07), and checks the SHA-256 that its
   source holds; `docs/node-downloads.md` gives the steps to check that hash against
   the signatures of the release. When a node of the network has its files
   in `~/.bitcoin`, or the `PATH` has a `bitcoind`, and no option chose,
   it asks before it starts a second one. `--node DIR` keeps the way of
   before: a node that the user runs. "The node that the indexer runs"
   gives the design, what was rejected, and what was tried.
10. **The confinement of the node. Made on 2026-12-08: Landlock and a
    filter of Unix sockets, applied by the indexer.** No container. The
    indexer confines every node that it starts, in both modes, the
    starts of the watch too; on a kernel without Landlock, the node
    starts as before, with a line ("The confinement"). Proposed, not
    decided yet:
    - A system that has Landlock and refuses a later step stops the
      start, with the step and `--node`. The alternative: start
      unconfined with the warning of a system without Landlock, which
      never stops a user, but lets a defect of the rule pass unseen.
    - The lines: one on the standard output for a confined node, with
      the ABI, and a warning on the standard error for one that is not.
      The alternative: a line only when the node is not confined.
    - No option to turn the confinement off. The alternative: an option
      for a user whose `bitcoin.conf` needs a file or a Unix socket
      outside the folder, who can also run the node and give `--node`.
11. **A new first sync beside the index. Made on 2026-12-10: not
    built.** A new first sync of wallet mode runs in the folder of the
    index, with its one node, and the index does not answer until it
    ends. The indexer never runs a second node. A sync in the background
    would keep the answers of every account during a rare sync, at the
    lasting cost of a second node to pilot, two indexes on the drive,
    and a switch with a recovery at each point ("A new first sync in
    place", "Rejected"). A user who needs answers during the sync runs a
    second indexer by hand (`docs/wallet-mode.md`, "Answers during a new first sync").
