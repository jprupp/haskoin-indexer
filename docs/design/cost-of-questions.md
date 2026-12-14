# The cost of each question

Disk reads for one item, when nothing is in the cache of the system, on an
index with no recent files. Each recent file adds one read to the
questions that read its base file. A block of the tip layer needs no read
for what memory holds: its record, the places of its transactions, its
ids and its spenders.

| Question | Reads | How |
|---|---|---|
| Balance of an address | 1 | Its record in the address file |
| Balance of an address never used | 1 | The same read, which finds no record |
| Listing of an address | 1, then 1 for each run of transactions near each other | The record, and 1 or 2 reads more when the history is long; then the ids in `ids.dat`, one read for the records from one number to another when the gaps between them are 128 records at most. The table of blocks, in memory, gives the place of each transaction |
| Unspent outputs of an address | 1, then 2 for each run of transactions near each other; from a height, 1 more for each step of a search | The record, then for the transactions of the page their ids in `ids.dat` and their records in `txs.dat`, which say where the outputs of each start among those of its block: one read of each file for a run of numbers near each other, as for a listing. The record gives the amount and the place of each output; the script is the one of the address asked. No transaction is read from the node's files, since 2026-12-05. An offset is passed over with no read: the record gives the transaction of each output, and the offset leaves out whole transactions by their counts. A start at a height or a transaction is found by a search of the unspent outputs, which the record keeps by falling transaction number: none when it falls in the 4,096 bytes that the first read took, else each step reads 256 outputs, 4,096 bytes, and halves the outputs left, 14 steps at most for 2.2 million outputs |
| Raw transaction by id | 3 | `txids`, `txs.dat`, the `blk` file. The scanner kernel checks the bytes of the transaction and hashes them, with nothing decoded, and the id is compared with the id asked |
| Full transaction by id | 6, then 1 for each run of spenders near each other | The 3 reads above, the records of its group of undo entries in `undo-groups.dat` and the group in the `rev` file (none for a coinbase), its part of `spenders.dat`, which names the input of each spender; then the ids of the spenders in `ids.dat`. Nothing of a spender is read, since 2026-12-05 |
| Transactions of a block | 3, then 1 for each run of spenders outside the block near each other | The block, its undo record, its part of `spenders.dat`, then the ids of the spenders outside the block in `ids.dat` |
| Best block, block at a height, latest blocks | 2 for each block, 3 with the ids | The table of blocks is in memory, but haskoin-store gives the id of the coinbase: `txs.dat` and the start of the block. The ids of all its transactions are one read of `ids.dat`, and the id of the coinbase, hashed, is compared with its record |

## Measured

Step 3 measured each question on mainnet with `bench/Answers.hs`, on the
index at height 978,084 (95 GB): 24 cores, 60 GB of memory, a drive of
flash. The smallest machine is a scope of 8 GB and 4 cores of the same
machine (`systemd-run --scope -p MemoryMax=8G`, `taskset -c 0-3`, `+RTS
-N4`), and the table gives its times. Cold: the pages of every file of
the index and of the node are dropped from the cache of the system before
each measure. Warm: the same run again.

| Question | Cold | Warm |
|---|---|---|
| Open the index | 0.6 to 0.75 s | 0.6 to 0.72 s |
| Best block | 0.3 ms | 0.2 ms |
| 100 latest blocks | 2.0 ms | 2.1 ms |
| 100 blocks at random heights | 1.2 ms | 1.3 ms |
| Transactions of a block of about 5,000 transactions (978,079 to 978,084) | 34 to 47 ms | 28 to 55 ms |
| One raw transaction: median, and the slowest of 100 | 0.74 ms, 1.7 ms | 0.03 ms, 0.17 ms |
| 100 raw transactions at once | 2.6 ms | 0.6 ms |
| One full transaction: median, and the slowest of 100 | 2.0 ms, 3.4 ms | 0.36 ms, 1.4 ms |
| 100 full transactions at once | 25 ms | 20 ms |
| A wallet of 5,000 addresses, 500 of them paid 20 times at most: the balances, by 100 | 38 ms | 18 ms |
| The newest 100 transactions of each paid address, 100 addresses at once: 1,879 transactions | 49 ms | 43 ms |
| 1,000 of these transactions in full, by 100 | 600 ms | 588 ms |
| The unspent outputs of the 5,000 addresses, by 100 | 44 ms | 20 ms |
| The busiest address, a script of pay to anchor with 8,298,196 transactions and no unspent output: its balance | 0.9 ms | 0.2 ms |
| Its newest 100 transactions | 1.2 ms | 1.3 ms |
| 100 of its transactions after the first 50,000 | 1.6 ms | 1.4 ms |
| Its newest 200,000 transactions, the largest page of haskoin-store | 0.94 s | 1.04 s |
| The largest record, 3,700,928 transactions and 1,533,184 unspent outputs: its balance | 0.7 ms | 0.1 ms |
| Its newest 100 transactions | 4.1 ms | 2.4 ms |
| Its newest 100 unspent outputs, since 2026-12-05 (before: 3.7 to 3.9 ms, and 1.6 ms) | 1.1 to 1.2 ms | 0.24 to 0.25 ms |
| Its newest 10,000 unspent outputs, since 2026-12-05 (before: 77 to 81 ms, and 39 ms) | 44 to 45 ms | 13 to 24 ms |
| 100 of its unspent outputs from height 800,000 or 950,000, since 2026-12-04 (before: 35 to 37 ms, and 16 to 17 ms) | 1.5 to 1.8 ms | 0.42 to 0.43 ms |
| Its newest 200,000 transactions | 1.36 s | 1.21 s |
| Its newest 200,000 unspent outputs, since 2026-12-05 (before: 1.37 to 1.46 s, and 0.76 to 0.82 s) | 0.31 to 0.34 s | 0.23 to 0.24 s |
| All its 1,533,184 unspent outputs, since 2026-12-05 (before: 9.8 to 10.0 s, and 6.1 to 9.9 s) | 1.6 s | 1.2 to 1.5 s |

The load average was 0.2 to 0.6 before each run, but 3.8 before the
last one, just after the run before it.

The open index holds 498 MB of live data: the table of blocks, its
hashes and their index, and the two tables of first keys. It is 556 MB
resident. The warm runs of the questions of a sync stayed under 0.75 GB,
and the pages of 200,000 items under 0.95 GB. The cold runs reached
1.05 GB, with the drops of the cache that the benchmark makes between
the questions. All the unspent outputs of the largest record took 2.1
to 2.7 GB, with 1.0 to 1.2 GB of live data; since 2026-12-05, 1.9 to 2.0
GB, with 0.82 GB, as they are taken a run of transactions at a time
(`unspentsOf`). Its newest 200,000 unspent outputs reached 1.06 to 1.14
GB before and 1.09 to 1.10 GB since, with 0.50 to 0.57 GB of live data
before and 0.55 to 0.56 GB since: the answer itself is most of what the
page adds to the open index. The estimate of 10,000 reads in well under a second for the
balances of a wallet holds: 5,000 balances took 38 ms with nothing
cached. The slowest full transactions were payouts of 4,000 outputs: each
had about 2,500 spenders to read, 60 to 130 ms. Since 2026-12-05 no
spender is read ("The walk of a spender to its input", below).

**The undo data of a full transaction.** A full transaction reads the
undo record of its block, 248 kB on average in the last weeks of
mainnet, checks its checksum, and steps over the entries of the
transactions before it to reach its own. Since 2026-12-01 a loop on the
bytes steps over them (`Node.UndoFiles.storedOutputsOf`), where the
decoder of the whole record (`decodeStored`) made values of the heap for
each number. Each way was timed in turn, A B B A, on the same index, in
the same scope of 4 cores and 8 GB, with the nodes stopped and nothing
else running, at a load average of 1.5 to 1.9:

| Measure | Decoder | Loop on the bytes |
|---|---|---|
| Step to the middle entry, 300 blocks of the last weeks, in memory | 405 and 426 µs | 106 and 104 µs |
| One full transaction, warm: median of 100 | 0.33 and 0.30 ms | 0.16 and 0.15 ms |
| 100 full transactions at once, warm | 19.8 and 19.7 ms | 13.8 and 13.9 ms |
| 1,000 transactions of the wallet in full, by 100, warm | 233 and 235 ms | 212 and 219 ms |
| One full transaction, cold: median of 100 | 2.11 and 2.00 ms | 1.64 and 1.88 ms |
| 100 full transactions at once, cold | 25.7 and 26.1 ms | 20.1 and 19.4 ms |
| 1,000 transactions of the wallet in full, by 100, cold | 350 and 351 ms | 325 and 327 ms |

Both ways give the same entries: all 1,669,654 entries of 300 blocks of
the last weeks and of 300 blocks spread over the chain. The loop takes
as long as the same loop in C. Most of its time is the first pass over
the bytes: the same record stepped over again and again takes 23 µs. The
transactions of a block, which decode the whole record, take the same
time as before (26 to 36 ms).

**The groups of undo entries.** Since 2026-12-02 a settled full
transaction reads its group of undo entries, not the whole undo data of
its block ("The settled files"). The size K of a group was chosen on
mainnet at height 978,084: a file of groups was written for each K by a
throwaway program from the node's files, beside the files of the index,
and each was timed in the scope of 4 cores and 8 GB, with the nodes
stopped, at a load average of 0.7 to 1.9. The part that K changes, from
the place of the undo data of the block to the entry decoded, was timed
alone on 5,000 random settled transactions that are not a coinbase,
first with the pages of the node's files and of the index dropped, then
again; three sets of transactions, each K twice:

| K | Groups | File | Warm: median | Warm: 99th percentile | Cold: median |
|---|---|---|---|---|---|
| 1 | 1,487,929,504 | 11.90 GB | 8.1 to 8.4 µs | 13.3 to 13.6 µs | 132 to 133 µs |
| 8 | 186,386,280 | 1.49 GB | 8.3 to 8.9 µs | 14.6 to 16.1 µs | 125 to 128 µs |
| 16 | 93,419,019 | 747 MB | 8.4 to 9.0 µs | 16.0 to 18.6 µs | 126 to 130 µs |
| 32 | 46,942,982 | 376 MB | 9.1 to 9.3 µs | 19.8 to 22.9 µs | 128 to 130 µs |
| 64 | 23,709,097 | 190 MB | 10.0 µs | 26 µs | 132 µs |
| 128 | 12,096,999 | 97 MB | 11.3 to 11.6 µs | 33 to 35 µs | 140 µs |
| 256 | 6,299,788 | 50 MB | 14.2 to 14.4 µs | 67 to 70 µs | 156 to 157 µs |
| the whole undo data | | | 100 µs | 285 to 294 µs | 505 to 530 µs |

K = 16 is the smallest file whose time stays within the noise of K = 1:
its warm median is within the spread of two runs of the same K (0.4 µs),
and it is faster cold. K = 32 is 0.9 µs slower warm with every set of
transactions. On the questions of the bench (`answers`), each K from 1 to
256 gave the same times, within the spread of its runs: a full
transaction is 60 to 70 µs warm, and 1.2 to 1.8 ms cold. These runs
came before a trim of the drive, the next ones after it.

The program before, on the index that it built, against this one, on
the index that it built at the same height, in turn, A B B A, with the
nodes stopped, after a trim of the drive. The questions are those of the
table above, each run on three sets of 100 transactions; the load
average was 0.8 to 1.4 before each run:

| Measure | Before | With the groups |
|---|---|---|
| 4 cores and 8 GB: one full transaction, warm, median | 0.15 to 0.17 ms | 0.06 to 0.07 ms |
| 4 cores and 8 GB: 100 full transactions at once, warm | 8.8 to 14.0 ms | 5.3 to 9.7 ms |
| 4 cores and 8 GB: 1,000 transactions of the wallet in full, by 100, warm | 313 and 317 ms | 291 and 296 ms |
| 4 cores and 8 GB: one full transaction, cold, median | 1.67 to 1.86 ms | 1.46 to 1.71 ms |
| 4 cores and 8 GB: 100 full transactions at once, cold | 15.3 to 19.8 ms | 10.3 to 15.2 ms |
| 4 cores and 8 GB: 1,000 transactions of the wallet in full, by 100, cold | 317 and 319 ms | 294 and 297 ms |
| 24 cores: one full transaction, warm, median | 0.20 to 0.30 ms | 0.09 to 0.15 ms, and 0.52 ms once |
| 24 cores: 100 full transactions at once, warm | 15.5 to 20.4 ms | 5.3 to 10.7 ms |
| 24 cores: 1,000 transactions of the wallet in full, by 100, warm | 171 and 175 ms | 164 and 167 ms |
| 24 cores: one full transaction, cold, median | 1.01 to 1.23 ms | 0.82 to 1.14 ms |
| 24 cores: 100 full transactions at once, cold | 8.9 to 22.7 ms | 5.7 to 9.5 ms |
| 24 cores: 1,000 transactions of the wallet in full, by 100, cold | 184 and 196 ms | 170 and 180 ms |

The open index holds 4 MB more, 502.2 MB of live data: the number of
the first group of each block. Both programs gave the same answers, byte
for byte, for the 176,693 transactions of 226 blocks with their 196,787
spenders, and for 60,000 transactions at random with theirs. The blocks
are blocks of two transactions chosen at random, the largest blocks of
the chain, blocks whose entries fill their last group of 8, 16, 32 or 64
entries or leave one entry in it, blocks of 2009 and 2010, and the last
10.

**With the tip layer joined.** The same questions on index A, opened by
a follower with a tip layer of 100 blocks (`answers --follow`), on 4 cores
and 8 GB, at a load average of 2.6 to 2.9, against the index alone just
before:

| Question | Tip layer joined | Index alone |
|---|---|---|
| Transactions of each of the 6 newest blocks | 21 to 34 ms, and 0.1 ms for one | 28 to 43 ms |
| One raw transaction: median, and the slowest of 100 | 0.02 ms, 0.18 ms | 0.17 ms, 0.51 ms |
| 100 full transactions at once | 28 ms | 19 ms |
| A wallet of 5,000 addresses: the balances, by 100 | 36 ms | 34 ms |
| The newest 100 transactions of each paid address, 100 at once | 42 ms | 43 ms |
| 1,000 of these transactions in full, by 100 | 299 ms | 307 ms |
| Their unspent outputs, by 100 addresses | 28 ms | 26 ms |

With the tip layer, the 6 newest blocks are blocks of the tip layer, and
the random transactions are drawn from both layers. A first measure gave
150 ms for some blocks of the tip layer: the spenders of their outputs
were found one by one in a list, which one walk of both lists replaced.
The start of the follower leaves the program at 1.8 GB resident, and the
index alone at 0.56 GB.

**Reads at a place against a file mapped in memory.** 20,000 reads of
4 kB at random places of the address file, 49 GB, with nothing cached,
on 24 cores at a load average of 0.4:

| Threads | `pread` | `mmap` |
|---|---|---|
| 1 | 15,400 reads a second, median 0.061 ms | 5,100 reads a second, median 0.185 ms |
| 4 | 53,000 reads a second | 18,600 reads a second |
| 32 | 349,000 reads a second | 32,500 reads a second |

The mapped file read 64 kB for each page that it touched: 1.24 GB
resident for 20,000 reads, and 26 MB with `pread`. From the cache, both
take less than 10 µs a read. So the index reads with `pread`.

**A gate for all questions.** 100 questions at once of 135 reads each,
13,500 reads of `txs.dat`, on 24 cores at a load average of 1.4 to 2.8:
42 ms with nothing cached and 21 to 28 ms from the cache, with no gate.
A gate of 32 reads at once for the whole index made them slower: 82 to
170 ms with a counter and a queue of waiters, 0.7 to 1.1 s with a `QSem`
of the base library, and 4.3 s with nothing cached with a semaphore of
STM, whose release wakes every waiter. So a question bounds its own reads, and nothing bounds the reads
of all questions together: what serves the questions bounds their count.

**Cores.** The transactions of a block of 5,000 transactions take 30 to
50 ms with 4 cores of the runtime (`-N4`), and 45 to 180 ms with all 24
cores of the same machine (load average 0.5), with any option of the
garbage collector: the
reads are many short calls of the system, and the runtime spends more on
handing them between many cores. Decision 8.

**Reads from memory first, since 2026-12-05.** A question ran its reads
on threads of its own at each level: its items (`inParallel`), the two
halves of a full transaction (`together`), the spenders of each output
and the runs of their ids. On a drive, the reads that wait at once take
little more time than one. From memory, nothing waits, and the threads
only cost: on testnet4, warm, a full transaction took 84 µs of processor
time with them and 43.5 µs without, and 100 of them 7.8 ms against
4.65 ms on 4 threads of 25, for the same JSON. Each read was also a
`safe` call of the system, which hands the core of the runtime over to
another system thread. Now each read asks the system first for its
bytes from the page cache only (`preadv2` with `RWF_NOWAIT`, Linux
4.14), in an `unsafe` call, which never waits (`Haskoin.Indexer.CacheFirst`).
Each part of a question first runs in an attempt, in the thread of its
caller: a read whose bytes are not in memory ends the attempt instead
of waiting. The part that ended, and those after it, which skip their
attempt since the next reads are mostly cold too, then run on threads
of their own, with reads that wait for the drive as before. Warm, a
question starts no thread, but for its items when it has more than 8,
which share the cores, each core with one attempt for all its items: an
attempt costs a few hundred nanoseconds, as much as a small item, and a
page of 200,000 transactions has tens of thousands of them. Cold, the
first part stops at its first read, and the parts then run as they did.
A lone item, such as the one transaction of a question, runs once, with
no attempt: it has no other part to wait with. Two halves about more
than 1,000 transactions, which take milliseconds each, still run at
once on two threads (`togetherFor`): a block, its undo data and its
spenders. A page of an address reads its ids and works out its places
run by run ("A page run by run"). The system
cannot say on tmpfs, which holds its files in memory, and on file
systems that refuse such reads: tmpfs is read as memory, and the others
as a drive.

The program before (6da1727) and after, on testnet4 inside 4 cores, in
turn A B B A, on 2026-12-05: the sync of a wallet got 1,817 answers a
second instead of 1,507 with 1 client, 2,536 instead of 1,978 with 4,
2,428 instead of 1,964 with 16 and 2,422 instead of 1,952 with 64; one
full transaction 14,552 instead of 12,385 with 1 client, 51,409 instead
of 26,057 with 4 and 56,616 instead of 37,751 with 16; 100 full
transactions 574, 654 and 631 instead of 358, 431 and 430; the balances
of 100 addresses 1,532, 2,760 and 2,576 instead of 1,259, 2,249 and
2,300; the newest transactions of an address 13,705, 37,471 and 36,492
instead of 10,509, 22,992 and 25,068; and the unspent outputs of 100
addresses 290, 536 and 518 instead of 235, 362 and 364. The processor
time of an answer that reads the index fell by 11 to 42 %. Beside 2 and 8 clients that ask
pages of 200,000 transactions, light requests at 12,666 a second had a
median of 1.2 to 1.7 ms instead of 7.1 to 8.2, and a 99th percentile
of 29 to 47 ms instead of 63 to 74. The 99th percentile rose where a
request now waits for the others of its core ("Each connection held on
a core"): one transaction with 1 client, 0.24 ms against 0.16, and with
16, 1.67 against 1.30; light requests alone, 0.45 to 0.47 ms against
0.31 to 0.33. Two changes of the same day came after these measures:
the halves about more than 1,000 transactions at once (`togetherFor`),
and a first pass that writes the result of each item at its rank, with
no pass to join the results. At the points measured again, the final
program got as many answers a second or more: 100 full transactions
592, 657 and 634 with 1, 4 and 16 clients; the balances of 100
addresses 1,527 and 2,562 with 1 and 16; their unspent outputs 293 and
527; the sync 1,828 and 2,412 with 1 and 64; the newest transactions of
an address 13,851 and 36,962 with 1 and 16. Beside the pages of 200,000
transactions, the light requests of the final program had a median of
3.2 to 4.4 ms, not 1.2 to 1.7: the halves at once of `togetherFor` kept
every core busy, until a page worked run by run ("A page run by run").
One question at a time, a
page of the 200,000 newest transactions of an address then took
longer than before: 61.4 ms against 56.6 for the busiest address of
testnet4, and 56.5 against 54.3 for another, where a page of 200,000
unspent outputs took 187 ms against 202, and 175 against 181. Run by
run, such a page of transactions takes 48 to 49 ms. On
mainnet inside 4 cores and 8 GB, with the benchmark `answers`, 64
clients got 10,305 to 10,824 single transactions a second instead of
4,752 to 4,946 warm (the final program 10,028 to 10,118 against 5,047
to 8,710), and 4,661 to 5,412 against 4,878 to 5,014 cold, with the
pages of the files dropped first; 165 to 167 questions of 100 transactions instead of 139 to 158
warm, and 95 to 98 against 96 to 107 cold: the same, within the noise
of cold runs. One question at a time costs a little more cold, as each
part first tries memory: one transaction 0.59 to 0.60 ms against 0.51
to 0.54, and the payout of 1,298 spenders 28.3 to 28.7 ms against 26.4
to 26.9, where warm it takes 9.5 ms against 12.9 to 13.2. The page of
the 200,000 newest transactions of the largest record took 82 to 84 ms
against 75 to 76 warm, and 202 to 209 ms against 193 to 198 cold; that
of another address, 45 ms against 42 warm.

**The node's files kept open, since 2026-12-05.** A full transaction
reads 4.3 places of the node's block and undo files on testnet4 and 5.0
on mainnet, and a question of 100 transactions 479 and 551 (counted with
`strace` on the benchmark `answers`). Each read opened its file by its
name, asked its size and closed it. Warm, a read of 300 bytes took 2.6
µs: the name, written with `printf`, 0.7 µs; the opening and the
closing 1.7 µs; the size 0.18 µs; the read 0.45 µs; and a copy to
unmask the bytes 0.12 µs. Now a file is kept open between reads
(`Haskoin.Indexer.Node.OpenFiles`), and its bytes are unmasked where
they were read: 0.45 µs a read, and 0.18 µs for the size. A process may
open only so many files, and a mainnet node has 11,800. A first bound of
1,024 files kept saved only 3 opens of 10 on mainnet, whose questions
read its files at random. So the process raises its limit of open files
to the most that the system allows, as the first build does, and keeps
a quarter of it, up to 65,536: the whole node under the hard limit of
524,288 that most systems give, 256 files where the limit stays at
1,024. When the bound is reached, of 8 kept files drawn at random, the
one read the longest ago that no read uses is let go, and a file in use
is never closed, since the system could give its number to another file
at once. An exact choice looked at every kept file, under the lock, at
nearly every opening: with a bound of 1,024 on mainnet, one client got
91 to 189 questions of 100 transactions a second, and 568 to 580 with 8
files drawn. A read of a kept file takes no lock: it reads the map of the kept files, an evaluated
value, and counts itself among the users of its file in one word,
changed by a compare-and-swap; only a read that opens its file takes a
lock, to change the map. The word of a file let go only falls: a read
that finds it let go, in a map out of date, changes nothing and opens
the file by its name, and the change that takes the last user away
closes the file, once. A first
version changed a map of each stripe of files with
`atomicModifyIORef'` at each read: on testnet4, whose reads go mostly to
its last few files, the sync of a wallet lost 4 to 13 % of its answers
with 4 to 64 clients, with cores idle, though no read waited for the
drive (no read from the cache failed, counted with `strace`). The new
map is a value that the thread which changed the `IORef` evaluates after
the change: pre-empted in between, it left a black hole, on which every
other read of the stripe blocked. A shorter slice of time (`+RTS -V0.001
-C0.001`), a `yield` after each read, and heavy questions on threads of
their own did not remove the loss. The node
only appends to its files, also in a reorganisation, whose blocks go at
the end of the last files: a file kept open reads the bytes that a file
opened again would read, and the size asked at each read covers a file
that grew. A name that names another file, or none, is the one change
that an open file would not see: a node that prunes deletes files, which
the indexer refuses at its start but cannot stop later. So each read
asks the count of names of its file with its size; a file that has none
is let go, and its name is opened again, which fails as before when the
file is gone. A sweep looks at the next 32 files kept, 16 times a second
at most, at a read, and lets go those that have no name, so that no
file that the node deleted stays held on the drive: the 11,800 files of
mainnet within 23 seconds of reads. A first sweep of a sixteenth of the
files once a second cost the read that made it 0.6 to 1.8 ms on mainnet;
32 files cost nothing that shows.

The system holds the descriptors of a process in a table that it makes
twice as large when a descriptor gets a number past its end, at 64, 128,
256 and so on, and in a process of several threads it then waits until
no processor may still read the old table: 5 to 7 ms at each step on
mainnet, for every thread that opens a file meanwhile (`strace -T`), and
8 steps to keep the whole node. Against 1bb026e, this made the first
round of the payout of 1,298 spenders 50 to 61 ms where the next rounds
took 21 to 22 cold, and one of the 100 questions of 100 transactions of
one client 6.7 to 7.6 ms where the next slowest took 2.5 to 3.4. So the
table is made large enough for the bound when the files are first kept
(`newOpenFiles`): one wait, of about 8 ms, before the first read.

On testnet4 inside 4 cores, warm, in turn A B B A against a3b2c9a
(2026-12-05), whose full transactions read their spenders in the index
and no longer in the node's files: one full transaction gets 22,855
answers a second instead of 18,531 with 1 client, 89,237 instead of
65,852 with 4 and 110,843 instead of 80,324 with 16; 100 of them 966
instead of 795, 1,507 instead of 1,021 and 1,308 instead of 923; the
sync of a wallet 3,046 instead of 2,909, 6,275 instead of 5,318 and
5,379 instead of 4,749: 5 to 48 % more, for 12 to 32 % less processor
time an answer, with the same bytes. One measure is worse: a single
client that asks one transaction at a time waits 0.233 ms at its 99th
centile instead of 0.216, though its median is 24 % shorter. Against
1bb026e, where it waited 0.285 ms instead of 0.232, a request switched
threads 1.4 times instead of 4.6, and the idle cores entered their
deepest sleep more often, from which a core wakes more slowly: a likely
cause, not a proven one. The server keeps the 190 files of the node open
beside its own, 223 descriptors instead of 35 against 1bb026e, and has 1
to 11 MiB more resident memory than a3b2c9a, of 138 to 193.

A first measure without a lock, whose word of users changed by an
atomic addition, gave the sync 23 to 41 % more with 1 to 64 clients
against d7b3b10: the compare-and-swap that replaced the addition costs
nothing that shows. The first version, with its stripes, kept the same
files: on testnet4 a full transaction opened 0.01 files instead of 4.3,
and 100 of them 0.01 instead of 479. On mainnet, where a server that has
read every file once opens none, the second thousand of 2,000 random
transactions still opened 1.9 files each, the first reads of their
files, and 100 transactions 11 of their 553 reads.

On mainnet inside 4 cores and 8 GB, in turn A B B A against a3b2c9a,
each run a new process that opens each file at its first read: 64
clients get 100 transactions 9 % more answers cold (271 and 273 a second
instead of 249 and 249) and 31 % more warm (1,314 and 1,300 instead of
993 and 999), and single transactions 6 % more cold (26,600 and 26,556
instead of 25,035 and 24,989) and 11 % more warm (105,036 and 126,637
instead of 110,080 and 98,365); one client gets 100 transactions 4 %
more cold and 11 % more warm (1,104 and 1,097 instead of 991 and 998),
and single transactions 9 % more warm and as many cold, within the
noise. No 99th centile is longer than the spread of a3b2c9a's own runs.
The payout, which reads two places of the node's files now, takes as
long as before, 1.5 and 2.1 ms warm and 5.1 to 5.8 cold at the median
for both. Against 1bb026e, whose full transactions
read their spenders in the node's files, the gains were larger: 11 to
44 % with 64 clients, and the payout took 5.9 to 6.2 ms instead of 7.3
to 7.6 warm. A process held up to 11,814 descriptors, the whole node,
for a peak resident memory no higher than before: 1,489 and 1,495 MiB
instead of 1,598 and 1,601 with 64 clients and 100 transactions cold.

A read that opens its file takes the lock of the map only when no other
read holds it, else it reads through its own descriptor and closes it.
A version that waited for the lock made 64 clients that ask single
transactions wait 10 to 14 ms at their 99th centile in 10 runs of 13,
instead of 0.2 to 11, in runs of 0.4 s in which the process opens the
11,650 files of the node; 0.1 to 1.3 ms in the 4 runs since. A thread
woken from an `MVar` runs only when the thread that runs on its core
stops, and these threads stopped seldom: a read of a kept file makes no
call that hands the core over, where each read of a3b2c9a unmasked its
bytes in a `safe` call. In the eventlog, the threads blocked on an
`MVar` 8,414 times instead of 4,462, for 18 ms at the 99th centile; 4,610
times since.

**The answers that read the table of ids, since 2026-12-04.** The history
of an address takes the id of each transaction from the table of ids,
with one read for each run of numbers near each other (`idsOf` of
`Haskoin.Indexer.Settled.Txs`), and its place from the table of blocks in
memory: no transaction is read. A block with every id reads the table
once, beside its coinbase, and no longer reads the block whole. Of each
spender of an output, the id comes from the table, and the inputs are
walked in its bytes with nothing decoded and no hash. Three more changes
came with these, each timed apart and kept because it was faster: the
workers that run the reads of a question take their items from a
counter that one instruction of the processor adds to, and write each
result at its place in an array (`pooled`), where a list in a mutable
reference and a map took 373 ms for 200,000 items that do nothing, and
the array 26 ms; the search of the table of blocks for the block of a
transaction reads the numbers from the bytes, with no decoder, which
took the page of 200,000 transactions below from 115 to 116 ms to 99
ms; and a page of a history works out the places of its transactions on
one thread while the ids are read on others, 73 to 76 ms against 93 to
99 ms.

The program before (57837b5) and after, on the index at height 978,084,
in turn A B B A, with the nodes stopped: medians in milliseconds, of 11
rounds warm and of 5 rounds cold, the pages of the index and of the
node's files dropped before each cold round. A cell gives the two runs
of each program. The load average was 1.4 to 3.5 before the warm runs on
4 cores, and 3.3 to 13.7 before the others: the cold runs raise it
themselves, with the threads that decrypt the drive.

| 4 cores and 8 GB | Warm, before | Warm, after | Cold, before | Cold, after |
|---|---|---|---|---|
| The largest record, 3,700,928 transactions: its newest 100 transactions | 1.89 and 2.03 | 0.06 and 0.06 | 3.49 and 3.35 | 0.62 and 0.53 |
| Its newest 200,000 transactions | 1,164 and 1,156 | 77.6 and 76.0 | 1,366 and 1,355 | 194 and 194 |
| Its newest 200,000 unspent outputs | 1,352 and 1,353 | 742 and 737 | 1,573 and 1,558 | 1,360 and 1,355 |
| The busiest address, 8,298,196 transactions: its newest 100 | 0.40 and 0.42 | 0.05 and 0.05 | 1.17 and 0.97 | 0.28 and 0.85 |
| Its newest 200,000 transactions | 1,041 and 1,039 | 40.9 and 40.7 | 1,096 and 1,027 | 45.6 and 48.0 |
| The block with the most transactions, 12,239 at height 367,853, with every id | 3.27 and 3.24 | 1.40 and 1.23 | 4.38 and 4.01 | 1.94 and 1.98 |
| A payout of 2,128 outputs, 2,013 of them spent by 1,298 transactions of 56 MB, in full | 51.1 and 51.9 | 12.6 and 12.5 | 72.9 and 73.3 | 25.8 and 25.3 |

| 24 cores | Warm, before | Warm, after | Cold, before | Cold, after |
|---|---|---|---|---|
| The largest record: its newest 100 transactions | 3.57 and 3.75 | 0.18 and 0.06 | 3.33 and 4.91 | 0.36 and 0.84 |
| Its newest 200,000 transactions | 782 and 785 | 129 and 122 | 1,131 and 1,134 | 206 and 207 |
| Its newest 200,000 unspent outputs | 1,057 and 891 | 671 and 676 | 1,512 and 1,503 | 1,290 and 1,291 |
| The busiest address: its newest 100 | 1.02 and 1.16 | 0.32 and 0.19 | 1.68 and 1.17 | 0.32 and 0.33 |
| Its newest 200,000 transactions | 770 and 750 | 68.3 and 70.3 | 643 and 648 | 64.8 and 69.4 |
| The block of 12,239 transactions, with every id | 3.68 and 3.44 | 2.12 and 2.28 | 4.41 and 4.01 | 2.11 and 2.24 |
| The payout, in full | 48.2 and 39.5 | 10.2 and 11.5 | 36.3 and 37.8 | 21.0 and 20.7 |

What is left of a page of 200,000 transactions of the largest record, on
4 cores and warm, timed apart: the places of its transactions, which lie
in 41,253 blocks, 39 to 51 ms on one thread, and the reads of the table,
46,155 reads of 837,855 records, 36 ms. With 24 cores, the page is
slower than with 4, as decision 8 found for the reads of a block. Of the
payout, the ids of its spenders take 0.4 ms, the reads of their 56 MB
5.3 ms and the walk of their inputs 1.8 ms; read, decoded and hashed,
they took 46 ms and 163 ms of processor time. The unspent outputs still
read each transaction, whose hash is 3% of their time, and are faster
from the change of the workers alone.

Tried and dropped: a read of the first 4 kB of each spender, then of
the rest when its inputs go on, which took 11.9 ms against 9.8 to 10.4
warm, and 23.1 to 23.8 ms against 20.4 to 20.7 cold: 873 of the 960
spenders of the payout over 4 kB have inputs past 4 kB. A decoder for
all the records of a run, where only the records asked are now decoded:
256 ms against 133 ms for the page, before the change of the workers. A
read for each id: 72 ms, against 47 ms for runs of numbers that follow
each other, and 34 to 37 ms with gaps of 8 to 512 records.

The most live data, sampled at each 5% of growth of the heap (`+RTS
-F1.05`), was 539 to 540 MB with the page of 200,000 transactions before
and after, of which 502 MB is the open index. The page allocates 1.8 GB
instead of 9.6 GB, and the program stays at 631 to 633 MB resident
instead of 655 MB. The answers have the same bytes: the 2,355 answers of
the regtest chain (`RegtestAnswers.everyAnswer`), on the settled index
and through a tip layer of 40 blocks, before and after; and against
haskoin-store on the chain of `bench/check/store_compare.py`, 56,035
requests with 4,847 differences of known causes, none new, as with the
program before.

**The walk of a spender to its input, 2026-12-05.** Until `spenders.dat`
held the index of the input (below), a full transaction read the bytes
of each spender of an output and walked its inputs for the one that
spends the output (`inputsSpending` of `Haskoin.Indexer.Settled.Txs`,
now gone). The walk made a list of the outpoints of all the inputs,
then looked each up in a map of the bytes of the outputs asked. A
second walk read the outpoint of each input in place, looked
it up in a map of the outpoints not found yet only when one of them had
its index, and stopped at the input that spends the last one: of the
spenders of 2,000 transactions at random heights of mainnet, half end
the walk by byte 184, where half have 665 bytes. One transaction at a
time on one thread, with the files in memory, the walk of its spenders
takes 1.6 µs and 1.9 kB instead of 7.1 µs and 66 kB on that sample,
0.65 µs instead of 2.9 on 2,000 recent transactions of mainnet, and
0.47 µs instead of 1.5 on 5,000 of testnet4. The whole answer of one
transaction, its JSON included, takes 58.2 to 59.0 µs instead of 63.7
to 66.6 on the first sample, 42.2 to 42.3 instead of 44.4 to 45.8 on
the second, and 41.8 instead of 42.9 to 43.0 on testnet4, and allocates
214 kB instead of 278, 154 instead of 183, and 158 instead of 175. The
payout of 1,298 spenders takes 7.1 to 7.2 ms instead of 9.0 to 9.5
warm (`answers ... time`, 4 cores and 8 GB), and, measured with the
first version below, 25.2 to 25.6 ms instead of 28.9 to 29.6 cold. A
transaction of testnet4 with 7,607 outputs, spent by 176 transactions
of 15 MB, takes 22.9 ms instead of 30.5 to 30.8 for its whole answer.
A first version scanned the list of the outpoints left at each input:
34.2 to 34.4 ms for that transaction (16.2 ms instead of 15.2 through
HTTP), and 26 ms for a spender asked for each of its 1,466 to 5,569
inputs, where the map takes 0.76 ms and the old walk 1.2.

Under load on testnet4, inside 4 cores and 8 GiB, the walk that scanned
the list, which the probe times about as the map on the samples above, made
the sync of a wallet get 1,870 answers a second instead of 1,824 to
1,833 with 1 client, 2,785 to 2,788 instead of 2,539 to 2,551 with 4,
and 2,620 to 2,624 instead of 2,424 to 2,431 with 16, at 4 to 8% less
processor time an answer; one transaction 1 to 3% more, and 100
transactions 0 to 4% more. Cold, a transaction costs its reads, and the
gates of `answers` on mainnet showed no difference beyond the drift of
the drive. The answers have the same bytes on testnet4, before and
after: 5,000 requests of one transaction, 1,000 of 100, 13,130 of the
sync and 1,000 of the transactions of a block, 8.0 GB; and both walks
find the same inputs in the 14,276 spenders of the three samples.

What was left of a spender, with the files in memory, was mostly its
read: 7.1 µs for the 1.6 spenders of a recent transaction, of which a
read of their first kilobyte alone took 4.4 µs, the cost of a read and
not of its bytes. Since 2026-12-05 `spenders.dat` holds the index of the
input that spends each output ("Why the file of spenders holds the index
of the input"), and an answer reads nothing of a spender: neither its
record in `txs.dat`, nor its bytes, nor its inputs. One transaction at a
time on one thread, with the files in memory, in turn A B B A:

| | Before | After |
|---|---|---|
| Testnet4, 5,000 transactions: the spenders | 12.1 to 12.5 µs | 1.4 to 1.8 µs |
| A full transaction | 18.4 to 19.1 µs | 7.4 to 7.7 µs |
| The whole answer with its JSON | 42.3 to 43.2 µs, 158 kB allocated | 31.0 to 32.0 µs, 112 kB |
| Mainnet, 2,000 recent transactions: the spenders | 12.2 to 13.1 µs | 1.4 to 1.7 µs |
| A full transaction | 18.3 to 19.5 µs | 7.4 to 7.6 µs |
| The whole answer with its JSON | 41.5 to 43.5 µs, 154 kB | 30.2 to 31.9 µs, 97 kB |
| Mainnet, 2,000 at random heights: the spenders | 22.1 to 22.4 µs | 1.9 to 2.5 µs |
| A full transaction | 30.8 to 31.4 µs | 9.0 to 10.9 µs |
| The whole answer with its JSON | 56.5 to 57.9 µs, 214 kB | 37.2 to 38.3 µs, 105 kB |

With the pages of the files dropped before each transaction, each asked
once, half of them for a full transaction and half for the whole answer,
100 or 200 of each: a full transaction takes 144 to 146 µs instead of
254 to 271 at the median on testnet4, 147 to 155 instead of 256 to 273
on the recent transactions of mainnet, and 232 to 298 instead of 267 to
377 on those at random heights; the whole answer 357 to 366 µs instead
of 396 to 407 on testnet4 and 373 to 387 instead of 396 to 441 on the
recent transactions of mainnet. At random heights the drive drifted
more than the change: 472 to 641 µs instead of 396 to 661, where the
two runs of the code before differ by 265 µs. The transaction of
testnet4 with 7,607 outputs, spent by 176 transactions of 15 MB, takes
7.7 to 8.6 ms instead of 12.3 to 12.8 for its whole answer, and 2.0 to
2.2 ms instead of 8.1 to 8.3 for the full transaction; 9.4 to 10.2 ms
instead of 24.0 to 27.8 for its whole answer with its pages dropped.

On mainnet, with the benchmark `answers` inside 4 cores and 8 GB, on two
indexes at height 978,084, one of each layout, in turn A B B A: the
payout of 1,298 spenders takes 1.74 to 1.77 ms instead of 7.21 to 7.26
warm, and 5.37 to 5.39 ms instead of 24.7 to 24.9 with the pages
dropped. In the warm runs, which follow the first run of each program on
the same questions: one client gets 23,153 single transactions a second
instead of 16,038, and 949 questions of 100 transactions instead of 493;
64 clients 11,764 single transactions instead of 10,710, and 320
questions of 100 instead of 78. With the pages dropped before each run,
one client gets 245 questions of 100 a second instead of 120 to 122, and
64 clients 139 to 142 instead of 61 to 68; single transactions stay
within the noise of the drive, 1,704 to 1,926 a second instead of 1,662
to 1,730 for one client. The answers of 20,000 transactions at random
are the same bytes on both indexes.

Through HTTP on testnet4, the program inside 4 cores and 8 GiB, in turn
A B B A, answers a second before and after, and the processor time of
one answer:

| Requests | 1 client | 4 clients | 16 clients | Processor time |
|---|---|---|---|---|
| One transaction | 14,820 to 14,930, now 18,441 to 18,449 | 52,075 to 52,515, now 64,049 to 64,172 | 58,996 to 59,253, now 76,818 to 77,061 | 0.062 to 0.069 ms, now 0.048 to 0.055 |
| 100 transactions | 586 to 617, now 762 to 773 | 691 to 693, now 960 to 961 | 647 to 648, now 874 to 877 | 4.3 to 4.9 ms, now 3.2 to 3.6 |
| The sync of a wallet | 1,898 to 1,900, now 2,826 to 2,827 | 2,783 to 2,787, now 5,099 to 5,103 | 2,618 to 2,633, now 4,538 to 4,567 | 1.18 to 1.22 ms, now 0.63 to 0.65 |
| The transactions of a block | 25.0 to 25.1, now 28.3 | 56.7 to 57.0, now 75.8 to 76.1 | 51.2 to 51.7, now 65.4 to 66.6 | 50.7 to 54.9 ms, now 38.5 to 41.2 |

The answers have the same bytes before and after: 5,000 requests of one
transaction, 1,000 of 100, 13,130 of the sync and 1,000 of the
transactions of a block, 8.0 GB; and against haskoin-store on the chain
of `bench/check/store_compare.py`, 56,035 requests, none with a new
difference.
