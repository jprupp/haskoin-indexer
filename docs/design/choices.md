# Why these choices

- **Why no database.** A database gives a write-ahead log, transactions and
  a sync to disk after each write. An index needs none of them, because it
  can be computed again from the chain. LMDB and RocksDB are also at their
  slowest on the work of a first build: billions of keys inserted in random
  order.
- **Why not one file for each address.** There would be over a billion
  files. The file system would spend more on its own tables than any
  database does.
- **Why the address key has 12 bytes and the transaction id only 8.** The
  record of an address holds its amounts, and nothing checks them at read
  time. So the key itself must make a collision practically impossible:
  with 8 bytes, there is about a 6% chance that two addresses of the chain
  share a key. A transaction is read and checked against its full id
  anyway, so 8 bytes are enough there.
- **Why an unspent output is not checked against its transaction.**
  Since 2026-12-05 an unspent output comes from the record of its
  address, the table of ids and `txs.dat`, and its script is the one
  that haskoin-core makes of the address asked. On the Bitcoin networks
  that is, byte for byte, the script of every output whose key is the
  key of the address: haskoin-core gives an address to one form of each
  kind of script, with the shortest pushes, and no address, so no key,
  to the same form with longer pushes. The check of each output against
  its transaction, which read the transaction from the node's files,
  compared the same 12 bytes of the key, so it could not see two scripts
  of one key either. Such a pair takes about 2^48 attempts to someone
  who chooses both scripts. The balance of the key is then the sum of
  both, before and since. The unspent outputs of the second script came
  with their own script and address, and now come with those of the
  address asked. `hw` keeps only the coins of its own addresses, and
  refuses an answer in which a coin has another script than its
  transaction pays: before, it dropped those coins; now, it refuses the
  answer. Its addresses are of one key of its own, so a pair with one of
  them takes 2^96 attempts. A guard would carry more bytes of the
  SHA-256 for each output in the address file.
- **Why the spenders need a step of their own.** The undo data gives the
  script and the amount of a spent output, but not the number of the
  transaction that made it. Only the join of step 3 gives that number.
- **Why the tip has no file.** It is a value in memory that is computed
  again from the node's files. So there is no undo log to keep correct.
- **Why a group of undo entries has a CRC, and a file of its own.** The
  checksum of an undo record covers the whole undo data of its block: a
  full transaction that reads only its entry cannot check it. The first
  build proves the checksum of each record, and the scanner computes the
  CRC-32C of each group of bytes that it proved, as it steps over them:
  a question finds with the CRC a byte of the node's files that changed
  since, as after a reindex or on a damaged drive. A CRC of 32 bits finds
  every change of 32 bits in a row or fewer, and misses a random change
  once in four billion; it is no defence against someone who writes the
  node's files, and neither is the index, which the same user writes. The
  CRC-32C has an instruction on x86-64 processors since 2008 (SSE 4.2),
  which the program chooses when it runs, with no option of the compiler
  for the processor that builds it, and a table in plain C elsewhere.
  The groups have a file of their own, not 8 more bytes in each record
  of `txs.dat`: a record for each group of K entries is K times smaller
  than one for each transaction, `txs.dat` keeps its format and its
  bytes, and the tip layer keeps the groups of its blocks for the fold.
- **Why the whole id of each transaction, against principle 4.** The
  index found an id from a number by reading the transaction from the
  node's block file and hashing it. The comparison with haskoin-store
  ("Against haskoin-store") showed three answers slower for that
  reason: a page of 200,000 transactions of an address (1.2 s against
  0.23 s on 4 cores), the ids of a block of 12,475 transactions (5.8 ms
  against 1.7 ms), and the spenders of a transaction with many spent
  outputs (52 ms against 13 ms). The table of ids gives an id with one
  read of 32 bytes, and the ids of a block or of a page of history with
  one read of records next to each other. On mainnet, on 4 cores, the
  page now takes 76 ms against 1.16 s before, the ids of the largest
  block 1.3 ms against 3.3 ms, and a payout with 1,298 spenders 12.5 ms
  against 51 ms ("The cost of each question"). Its price is 48 GB of drive on
  mainnet, half of the index before it. The scanner computes every id
  anyway, so step 2 writes the table with no more work of the
  processor. The build keeps `txids.dat`, the first 8 bytes of each id,
  for steps 3 and 5: they read 12 GB of it, where the starts in the
  table would be 48 GB, and step 5 reads its file two to six times; it
  costs 12 GB of writes in step 2 and of room until step 5.
- **Why the table of ids has no checksum.** The records of the index
  are trusted as the indexer wrote them, as are the history numbers of
  the address file: a record of the table that the drive damaged gives
  a wrong id, as a damaged history gives a wrong transaction. A check of
  an id against its transaction costs the read and the hash that the
  table saves, and a checksum of the records would guard the table
  against a damage that no other file of the index is guarded against.
  The checks are on the node's files instead: the
  merkle root, the checksum of the undo records and the CRC of the
  groups, because another program writes them, and writes them again at
  a reindex.
- **Why the file of spenders holds the index of the input.** A full
  transaction gives, for each spent output, the id of the spender and
  the index of its input that spends the output. Until 2026-12-05
  `spenders.dat` held the number of the spender alone, and an answer
  read the record of each spender in `txs.dat` and its bytes in the
  node's block file, and walked its inputs to the one that spends the
  output: on mainnet, with the files in memory, 14 µs of the 42 µs of a
  whole answer of a recent transaction, and 26 of 59 at random heights;
  79 to 135 µs of 404 to 536 µs with the pages dropped. The index costs
  2 bytes a record, 6 in place of 4: 8.1 GB on mainnet. 2 bytes hold any
  index: the largest count of inputs of one transaction of mainnet is
  20,000, to height 978,084, and Bitcoin Core refuses a block whose
  bytes without the witnesses pass 1,000,000 (`bad-blk-length`), where
  an input has 41 such bytes at least: 24,390 inputs at most. 1 byte,
  with the walk for an index past it, would leave the walk to 244
  million spends, 6.8% of those of mainnet, and to 14.9% of those of
  testnet4; 4 bytes would cost 16.2 GB, and a file of its own a second
  read. An answer no longer checks that an input of the spender spends
  the output, as it reads nothing of the spender. The index comes from
  the scanner, which reads it in the bytes of a block that its merkle
  root proves, in the first build and in a fold alike, and step 3 of the
  first build checks that each spend names an output of the chain that
  nothing else spends. A record that the drive damaged gives a wrong
  spender, as a damaged history gives a wrong transaction (the decision
  above).
- **Why the runtime keeps its default options, all but the slice.** On
  2026-12-01 the options of the collector that the GHC user guide
  suggests were measured against the defaults on mainnet, on 24 cores
  and inside 4 cores and 8 GB, with the benches of the join, the fold,
  the start and the answers (two runs each, four for the defaults of the
  answers):

| Measure | Default | `-AL256m` | `-A64m -n4m` | `-qn4` | `-qg` |
|---|---|---|---|---|---|
| A join of 1.54 GB of recent files, 24 cores | 111 and 130 s | 117 and 118 s | 105 and 109 s | 95 and 102 s | 97 and 99 s |
| A fold of 144 blocks, 24 cores | 35 and 37 s | 37 and 37 s | | 23 and 25 s | 22 and 23 s |
| A fold of 144 blocks, 4 cores | 21 and 22 s | 21 and 23 s | | the default | |
| The start of `bench/Follow.hs`, 24 cores | 12.0 and 12.2 s | 11.5 and 11.5 s | | 10.7 and 10.8 s | 10.7 and 10.8 s |
| 1,000 transactions whole, by 100, 24 cores | 147 to 182 ms | 160 and 163 ms | 179 and 181 ms | 266 and 283 ms | 307 and 308 ms |
| 1,000 transactions whole, by 100, 4 cores | 234 and 335 ms | 232 and 236 ms | 301 and 303 ms | the default | 308 and 309 ms |

A larger limit of large objects (`-AL`) changed nothing but the start, by
0.6 s. A larger allocation area cut the collections of a join from 71,000
to 2,000, but the join held 5.2 GB in place of 2.8, and the questions
slowed inside 4 cores. These joins decoded the records of both files
whole: the join of today makes 19,000 collections with the defaults, and
its collector takes 10 s of the run in place of 32 ("A join of base and
recent" above), and these folds wrote the recent files record by
record: a fold of today allocates 118 GB in place of 182 ("Measured"
of "Following the chain"). Fewer threads of collection (`-qn4`), or one
(`-qg`), made the folds, the joins and the start faster on 24 cores,
where each collection stops 24 threads: a run of the bench that folds
spent 13.7 s in the collector on 24 cores, and 5.6 to 5.8 s on 4. But
they slowed the question that reads 100 transactions at once, which runs
on many cores, by 65 to 90%. The server answers, folds and joins on 4
cores by default (`--cores`), where `-qn4` is what the runtime does
anyway, and `-qg` is slower: so the defaults stay. A server that is given
many cores, and whose folds matter more than its reads of many
transactions, can take `+RTS -qn4`.

On 2026-12-05 the size of the stack chunks (`-kc`, 32 KiB by
default), a larger allocation area (`-A`, 4 MiB a core by default),
two threads of collection (`-qn2`) and the non-moving collector
(`-xn`) were measured too: on a server of testnet4 inside 4 cores and
8 GB, 8 connections for 10 s on each question, two runs of the
defaults; and on mainnet with the throwaway program of "Against
haskoin-store" (the index, a tip layer of 100 blocks, a mempool of
32,256 transactions), 8 threads that asked 100 whole transactions for
30 s with the collection every 10 seconds, through the library of the
day, which reads each transaction in a thread of its own, then one by
one in each thread, with no fork:

| Answers a second | Default | `-kc4k` | `-A16m` | `-qn2` | `-xn` |
|---|---|---|---|---|---|
| testnet4, the sync of a wallet | 1,949 and 1,937 | 1,967 | 1,809 | 1,755 | 1,783 |
| testnet4, 100 transactions whole | 422 and 422 | 461 | 464 | 381 | 398 |
| testnet4, one transaction whole | 30,957 and 30,602 | 31,798 | 31,328 | 30,895 | 29,556 |
| testnet4, `/health` | 258,575 and 260,774 | 259,206 | 214,532 | 234,054 | 251,113 |
| testnet4, the transactions of an address | 25,320 and 25,100 | 25,140 | 21,383 | 24,750 | 24,724 |
| testnet4, the balances of 100 addresses | 2,291 and 2,295 | 2,301 | 1,940 | 2,241 | 2,185 |
| testnet4, resident memory | 183 to 226 MiB | 168 to 209 MiB | 245 to 287 MiB | 183 to 191 MiB | 210 to 252 MiB |
| mainnet, 100 transactions, a thread for each | 541 to 549 | 651 and 654 | 653 and 657 | 445 | 527 |
| mainnet, 100 transactions, one by one | 1,068 and 1,069 | 1,022 | 1,017 | 1,024 | |

A smaller chunk of stack gains only where a thread is forked for each
transaction: such a thread outgrows its first stack of 1 KiB and takes a
chunk of 32 KiB. With `-kc4k`, one transaction whole allocated 227 KB in
place of 312, and 100 transactions 20 MB in place of 27; but `/health`,
whose answer forks nothing, allocated the same 64.8 KB, so that Warp's
own threads gain nothing, and the transactions read one by one were 4 %
slower. A larger allocation area gains on the same threads, but slowed
`/health`, the transactions of an address and the balances by 15 to 18 %
on testnet4, the sync of a wallet by 7 %, and the transactions read one
by one by 5 % on mainnet (`-A8m`: 1,052); it also costs its size on each
core that the runtime starts with: a server started on 24 cores (`+RTS
-N24`, as the program does on such a machine) held 313 MiB with `-A16m`
in place of 184. Two threads of collection and the non-moving collector
were slower or the same everywhere, and the second holds more memory
("Against haskoin-store"). A smaller growth of the old generation
(`-F1.5`) held 1,018 MiB on mainnet in place of 1,286, for 1.5 % fewer
answers, but made twice as many major collections, whose cost grows with
the mempool. So the defaults stay: what the forks of the transactions
cost is for the code to remove. Neither `-n` (chunks of a large
allocation area) nor `-I` (the collection after 0.3 s without work,
which frees Warp's blocks after a burst) was measured.

Since 2026-12-06 the program runs with a time slice of 1 ms, in place
of GHC's 20 ms: `package.yaml` links it with `-N -C0.001`. The
maintainer chose it after the measures below. A thread runs for a slice
before the next thread of its core. Only `-C` counts: the runtime ticks
as often as the slice needs it, and `-V0.001` alone, ticks of 1 ms with a
slice of 20, changed nothing. Beside pages of 200,000 items, a light
request waits for the slice of a thread of a page to end ("A huge
question on a thread of its own" has the table), and the slice of 1 ms
cut the 99th percentile of such requests to about a third. Over HTTP it
cost nothing measurable elsewhere, and the first build of mainnet took
no longer with it than the drift of the drive from one build to the
next; an idle server wakes more often. `+RTS -C0.02 -RTS` gives a
user GHC's slice back. The benchmarks are linked with the slice of the
program, so that they measure what the program does: a measure made
before 2026-12-06 ran with 20 ms, and a run with `+RTS -C0.02` compares
with it.

The slice was first measured on d7b3b10, on 2026-12-05. With a slice of
1 ms (`+RTS -C0.001`), beside 4 clients that ask pages of
transactions, the light requests had a median of 1.74 ms and a 99th
percentile of 11.9 ms, against 5.39 and 34.5 (3.85 and 27.9 with a huge
question on its own thread); in the mix, 1.1 to 1.3 and 12 to 13 ms
against 3.2 to 4.4 and 32 to 43.

On d7b3b10, in turn A B B A against the same code with GHC's slice, the
slice of 1 ms cost the questions that run on several threads at once
with several clients: each core goes through the scheduler of the
runtime 1,000 times a second, and the threads of its requests take turns
more often. The balances of 100 addresses gave 2,732 to 2,746 answers a
second instead of 2,840 to 2,848 with 4 clients (3.7 % fewer), 1.9 %
fewer with 16 and 1.7 % with 64, for 2 to 3 % more processor time an
answer; one transaction with 64 clients 1.4 % fewer (99th percentile 3.3
ms against 2.9); `/health` 0.5 to 1 % fewer with 16 and 64. Ticks of 1
ms without the slice cost nothing. With 1 client, one transaction gave
14,709 to 14,829 answers a second against 14,589 to 14,614, both with a
median of 58 µs, and the sync 3 % more. The sync with 4 to 64 clients,
100 transactions, and a page of 200,000 alone did not change beyond the
noise. A slice of 5 ms halves both the gain and the cost: the balances
of 100 addresses 1.0 to 1.8 % fewer, one transaction with 64 clients 0.8
% fewer. Idle, the server woke 70 times a second instead of 15 (4,197
switches of its threads in 60 s, against 918), for 50 ms of processor in
60 s against 40: the runtime stops its ticks once the program is idle,
and starts them again at each request or block. The first build of
testnet4 inside 4 cores took 10.7 to 12.7 s against 9.4 to 11.2 s, in
turn A B B A twice: its first step, which reads the blocks on every
core, 5.8 to 6.4 s against 5.0 to 6.8, so up to a tenth more, near the
noise of the machine.

On 2026-12-06 the final benchmark against haskoin-store measured the
slice again on 2bdc53d, over HTTP on testnet4 inside 4 cores and 8 GB:
the same server, started a second time with `+RTS -C0.001`, ran in turn
with the one with GHC's slice. On five light questions with 16 and 64
clients (`/health`, the best block with 10 heights, one full
transaction, the balances of one address, the history of an address),
the slice moved the answers a second by −1.0 to +2.5 %, the 99th
percentile by −0.33 to +0.11 ms, and the processor time of an answer by
2 % at most: within the spread of two runs. The balances of 100
addresses gave 1 to 4 % more answers a second with it, from 1 to 128
clients (3,382 against 3,302 with 4), with a 99th percentile lower by
0.02 to 1.0 ms, where d7b3b10 had lost 1.7 to 3.7 %; the server with
the slice had just started, the other had served for 3.4 hours. Among
light requests at 12,606 a second on 64 connections, beside 2 or 8
clients that asked pages of 200,000 transactions, the 99th percentile
of the light requests was 7.1 and 8.1 ms against 25.2 and 26.1, their
median 0.94 and 1.09 ms against 0.89 and 0.78, for 23.9 and 24.7 pages
a second against 24.1 and 25.2 (2 % fewer with 8 clients). In the
benchmark `answers` on mainnet, whose clients are threads of the
benchmark (the mode `gate`, 64 clients that ask one transaction each,
warm, inside 4 cores and 8 GB), the slice cut the 99th percentile to 15
to 18 ms in 3 runs of 4, 48 in the other, against 48 to 77 ms in 5 runs
of 6, 0.57 in the other, and the answers a second by 14 % (a median of
13,886 against 16,144). Such a client never stops on a read from
memory, so it holds its core until its slice ends. Over HTTP the thread
of a connection stops after each answer: one transaction with 64
clients had a 99th percentile of 1.12 ms, and 1.23 with the slice.

On 2026-12-06 the first build of mainnet was timed with both slices:
the benchmark `first-build` of 40249c2, one binary, on 24 cores with a
budget of 30 GB, to height 978,084, with the node's files dropped from
the cache before each build; A with GHC's slice, B with `+RTS -C0.001`.
Each build wrote an index of 151.7 GB, the same size each time, took
337.3 to 337.8 GB of the drive at its peak, and held 20.1 to 22.8 GB of
memory at most, in step 5. The drive got slower from one build to the
next, whatever the slice, so the builds ran in turn, A B B A, in two
series (seconds):

| Build | Slice | Whole | Map | Step 2 | Step 3 | Step 5 | Step 4 | User and system time of the processors |
|---|---|---|---|---|---|---|---|---|
| 1 | 20 ms | 475.2 | 3.8 | 325.9 | 54.0 | 19.2 | 69.0 | 2,295 and 609 |
| 2 | 1 ms | 586.8 | 3.9 | 430.1 | 50.4 | 17.3 | 82.0 | 2,231 and 541 |
| 3 | 1 ms | 679.7 | 3.8 | 494.7 | 54.8 | 20.8 | 102.1 | 2,230 and 572 |
| 4 | 20 ms | 745.2 | 3.9 | 579.9 | 48.7 | 17.0 | 92.3 | 2,195 and 499 |
| 5 | 20 ms | 660.5 | 3.9 | 493.7 | 54.3 | 20.5 | 85.0 | 2,226 and 464 |
| 6 | 1 ms | 658.1 | 3.8 | 437.6 | 56.4 | 29.9 | 126.9 | 2,241 and 496 |
| 7 | 1 ms | 683.7 | 3.8 | 512.5 | 55.2 | 17.9 | 90.9 | 2,237 and 502 |
| 8 | 20 ms | 777.1 | 3.8 | 566.4 | 57.6 | 22.9 | 123.0 | 2,206 and 495 |

The first series ran back to back. The second started each build once
the drive was back at 40 °C, 3 to 4 minutes after the build before: each
time the drive was at 80 °C within 2.5 minutes, near its warning limit
of 82 °C, and the builds still got slower one after the other. What grew
was the time that the threads waited for the drive: in step 2, 5,063 to
8,157 seconds summed over the threads for the reads, and 3,314 to 8,437
for the writes. What the threads computed took the same time whatever
the slice: in step 2 the scan 982 to 1,077 seconds summed over the
threads, in step 3 the join 395 to 468, in step 4 the sort 454 to 475.
In turn A B B A, the builds with the slice of 1 ms took 3.8 % longer in
the first series and 6.7 % less in the second, and in each pair of an A
and a B side by side, the B took from 12 % less to 23.5 % more. So the
slice cost the first build nothing that these builds can tell apart from
the drift of the drive, which took the same build from 475 to 777
seconds in less than two hours.
