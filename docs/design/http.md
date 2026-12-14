# Through HTTP

The same questions, asked of the program `haskoin-indexer` (a release
build) with curl by `bench/http_load.py`, on the same index, at a load
average of 2.1 to 2.8: a node of the user ran on the machine. The server
ran in the scope of 4 cores and 8 GB, with its default of 4 cores; curl
ran outside it. A time is the one that curl gives for each request, from
its start to the end of its answer: their sum for requests one after the
other on one connection, and the longest for requests at once. Cold:
the pages are dropped before each measure, not before each request. The
columns of the library repeat the table above as it was then: the
unspent outputs take less time since 2026-12-05.

| Question | Library, cold | HTTP, cold | Library, warm | HTTP, warm |
|---|---|---|---|---|
| A path that no route has: 404 | | 0.7 ms | | 0.6 ms |
| Best block | 0.3 ms | 1.4 ms | 0.2 ms | 0.5 ms |
| 100 latest blocks | 2.0 ms | 2.6 ms | 2.1 ms | 2.1 ms |
| 100 blocks at random heights | 1.2 ms | 3.3 ms | 1.3 ms | 1.3 ms |
| Transactions of a block of 4,448 to 7,732 transactions (978,079 to 978,084): 6.9 to 8.3 MB of JSON | 34 to 47 ms | 80 to 103 ms | 28 to 55 ms | 80 to 109 ms |
| 100 raw transactions at once | 2.6 ms | 4.6 ms | 0.6 ms | 3.3 ms |
| 100 full transactions at once | 25 ms | 32 ms | 20 ms | 17 ms |
| One raw transaction, 100 times one after the other | | 43 ms | | 16 to 41 ms |
| One full transaction, 100 times one after the other | | 116 ms | | 57 to 63 ms |
| The wallet of 5,000 addresses: the balances, by 100 | 38 ms | 78 ms | 18 ms | 53 to 56 ms |
| The newest 100 transactions of each of the 500 paid addresses, 100 requests at once: 1,879 transactions | 49 ms | 17 ms | 43 ms | 12 to 15 ms |
| 1,000 of these transactions in full, by 100: 27 MB of JSON | 600 ms | 782 ms | 588 ms | 661 to 755 ms |
| The unspent outputs of the 5,000 addresses, by 100 | 44 ms | 70 ms | 20 ms | 47 ms |
| The busiest address, `bc1pfeessrawgf`: its balance | 0.9 ms | 0.8 ms | 0.2 ms | 0.5 ms |
| Its newest 100 transactions | 1.2 ms | 1.8 ms | 1.3 ms | 1.1 to 1.3 ms |
| 100 of its transactions after the first 50,000 | 1.6 ms | 1.8 ms | 1.4 ms | 0.9 ms |
| Its newest 200,000 transactions: 23.6 MB of JSON | 0.94 s | 1.05 s | 1.04 s | 1.09 to 1.12 s |
| The largest record, `1HckjUpRGcrrRAtFaaCAUaGjsPx9oYmLaZ`: its balance | 0.7 ms | 1.4 ms | 0.1 ms | 1.0 to 1.2 ms |
| Its newest 100 transactions | 4.1 ms | 4.2 ms | 2.4 ms | 4.0 ms |
| Its newest 100 unspent outputs | 3.2 ms | 5.2 ms | 1.9 ms | 2.6 ms |
| Its newest 10,000 unspent outputs: 2.5 MB of JSON | 78 ms | 107 ms | 38 ms | 66 to 87 ms |
| Its newest 200,000 transactions: 23.4 MB of JSON | 1.36 s | 1.46 s | 1.21 s | 1.10 to 1.11 s |
| Its newest 200,000 unspent outputs: 50 MB of JSON | 1.51 s | 2.12 s | 1.08 s | 1.62 to 2.02 s |

So HTTP and JSON add half a millisecond to a request, and about 7 µs
for each address of a request: 35 ms for the balances of the wallet.
They add about 40 ms to the transactions of a block of 6,000, and 0.5 to
0.9 s to 200,000 unspent outputs, but at most 0.1 s to 200,000
transactions. The questions of a sync, the four rows of the wallet, take
under a second. The lists of the paid addresses took less time through
HTTP than in the library; the two do not ask them the same way (500
requests, 100 at once, against groups of 100 in one program), and I have
not looked further.

The server held 1.16 GB at most through these runs. One batch of the
unspent outputs of the wallet took 0.8 s once, instead of 0.05 s, just
after a burst of large answers (decision 8), while the resident memory
of the server fell from 4.6 to 1.4 GB.

On all 24 cores (`--cores 24`), warm, at a load average of 2.7 to 5.4,
the transactions of a block took 110 to 220 ms and the balances of the
wallet 79 to 90 ms: slower than on 4 cores. The 1,000 full transactions
(575 to 654 ms) and the pages of 200,000 transactions (0.87 to 0.93 s)
were faster. So 4 cores stay the default, and `--cores` serves a machine
that answers large lists most.

The program now answers from the settled files joined with the tip
layer. A short run asked the same questions again, in the same scope, of
the program on an index settled at 978,084 with blocks 978,085 to
978,218 in its tip layer, at a load average of 4 to 7 (a node of the
user built an index of its own). So the 6 latest blocks were blocks of
the tip layer. The program started in 8.3 s, and answered within the
spread of the table above: the four rows of the wallet in 0.73 s warm
and 1.0 s cold, the transactions of a block of the tip layer (1,659 to
3,799 transactions) in 61 to 111 ms, warm or cold, a full transaction
100 times one after the other in 94 ms warm and 150 ms cold, and the
pages of 200,000 items of `1HckjUpRGcrrRAtFaaCAUaGjsPx9oYmLaZ` in 1.2 to
2.1 s. Its largest resident memory was 1.8 GB, most of it from the walk
of the node's files at the start ("Following the chain").

## The JSON of the indexer

The table above is of the encoders of haskoin-store-data. In them, the
text of the addresses took 70 to 80% of the encoding of the large
answers: 1.6 µs for each address in haskoin-core, which hashes the
checksum of Base58 with `crypton` and divides an `Integer` for its
digits. Since 2026-12-02 the indexer writes the JSON of the large
answers itself (`Haskoin.Indexer.Web.Json`), and the text of the
addresses in Base58 and Bech32 with the SHA-256 of the processor
(`Haskoin.Indexer.Web.AddressText`): 0.36 µs for an address in Base58
and 0.23 µs in Bech32, on the 20,476 addresses of the 6 latest blocks.
The bytes are those of haskoin-core's encoders (haskoin-store-data
until haskoin-core 4.0.0): the tests compare them on
generated values of every network, the trial `store-compare`
(`bench/trials`) against a real haskoin-store, and 739 questions on mainnet gave the
same 349 MB from both encoders: those of the table, the transactions of
71 blocks from the whole chain, 2,000 of them in full, and errors.

The encoders alone, on the same values of mainnet, warm, in one
program that runs both in turn:

| Answer | haskoin-store-data | The indexer |
|---|---|---|
| Transactions of the 6 latest blocks: 37,586 transactions, 46 MB | 315 ms | 49 ms |
| 1,000 full transactions of the wallet: 27 MB | 190 ms | 47 ms |
| Balances of the 5,000 addresses of the wallet | 9.8 ms | 1.1 ms |
| 200,000 unspent outputs of `1HckjUpRGcrrRAtFaaCAUaGjsPx9oYmLaZ`: 50 MB | 464 ms | 84 ms |
| 200,000 transactions of the same address: 23 MB | 39 ms | 11 ms |
| 100 blocks with the ids of their transactions: 8 MB | 4.7 ms | 4.7 ms |

Since 2026-12-05 the unspent outputs of one address in a row share the
string of their address, made once, where each wrote it again. In a
program of the same kind, warm, on 2026-12-05, the 200,000 unspent
outputs of `1HckjUpRGcrrRAtFaaCAUaGjsPx9oYmLaZ` took 23 ms instead of
70 to 74, and allocated 261 MB instead of 502; on testnet4, 200,000
outputs of one address took 29 ms instead of 73 to 74. A page whose
address changes from one output to the next pays the comparison of each
address with the next: 200,000 outputs of 2,000 transactions in turn
took 1.5 to 5.5% longer, 5 to 15 ns an output, in runs where two copies
of one writer differed by up to 7%. Two other ways were slower
on such a page: a grouping of the list into rows, by 11 to 17%, and a
cache of the previous address alone, by 2 to 7%. Through HTTP on
testnet4 inside 4 cores, against the server before the change (A B B A,
2026-12-05), a page of 200,000 unspent outputs of one address took
152 ms instead of 202 at the median with one client, and 16 to 20% less
processor time; a page of 100 of them from a height 10 to 13% less; the
unspent outputs of 100 addresses 1.5 to 2.2% less.

Through HTTP, a server of the routes on the settled files alone (a
program of the measure, with no follower, so that no fold changes the
index between runs) asked the questions of `bench/http_load.py` with
the old encoders and with the new ones, in turn: old, new, new, old,
twice, warm, at a load average of 1.2 to 1.8 on 4 cores, and 0.6 to
4.9 on 24 cores, where the runs raise it themselves. A cell is the
median of the four runs of a side; MB/s is the size of the answer over
its median.

| Question | 4 cores, old | 4 cores, new | 24 cores, old | 24 cores, new |
|---|---|---|---|---|
| The balances of the wallet, by 100 | 55 ms | 45 ms | 95 ms | 76 ms |
| 1,000 of its transactions in full, by 100: 27 MB | 554 ms (49 MB/s) | 414 ms (66 MB/s) | 617 ms (44 MB/s) | 339 ms (81 MB/s) |
| The transactions of a block (978,079 to 978,084): 6.9 to 8.3 MB | 82 to 94 ms | 39 to 53 ms | 160 to 221 ms | 90 to 150 ms |
| 100 blocks at random heights with the ids of their transactions: 10.8 MB | 50 ms | 50 ms | 62 ms | 51 ms |
| `1HckjUpRGcrrRAtFaaCAUaGjsPx9oYmLaZ`: newest 10,000 unspent outputs, 2.5 MB | 63 ms (40 MB/s) | 45 ms (55 MB/s) | 91 ms (28 MB/s) | 63 ms (39 MB/s) |
| Its newest 200,000 unspent outputs: 50 MB | 1.77 s (28 MB/s) | 1.49 s (34 MB/s) | 1.99 s (25 MB/s) | 1.19 s (42 MB/s) |
| Its newest 200,000 transactions: 23 MB | 1.21 s | 1.15 s | 0.87 s | 0.79 s |
| `bc1pfeessrawgf`: newest 200,000 transactions: 24 MB | 1.08 s | 1.06 s | 0.84 s | 0.76 s |

One request asked again and again on one connection, 40 times (20 for
the largest), on the same servers, in turn as above, once each: a cell
gives the median and the 95th percentile of the time of a request, each
the mean of the two runs of a side, and the MB/s of the median.

| Request | 4 cores, old | 4 cores, new | 24 cores, old | 24 cores, new |
|---|---|---|---|---|
| Balances of 100 addresses | 0.9 and 1.3 ms | 0.8 and 1.0 ms | 1.5 and 3.4 ms | 1.1 and 2.9 ms |
| 100 full transactions of the wallet: 1.3 MB | 40 and 46 ms | 34 and 37 ms | 41 and 48 ms | 26 and 37 ms |
| Transactions of block 978,082: 8.3 MB | 88 and 107 ms (95 MB/s) | 53 and 61 ms (158 MB/s) | 215 and 260 ms (39 MB/s) | 153 and 228 ms (54 MB/s) |
| 10,000 unspent outputs of `1HckjUpRGcrrRAtFaaCAUaGjsPx9oYmLaZ`: 2.5 MB | 66 and 84 ms (38 MB/s) | 45 and 66 ms (56 MB/s) | 88 and 97 ms (28 MB/s) | 42 and 49 ms (59 MB/s) |
| 200,000 unspent outputs of the same address: 50 MB | 1.83 and 1.92 s (27 MB/s) | 1.39 and 1.52 s (36 MB/s) | 1.98 and 2.14 s (25 MB/s) | 1.01 and 1.25 s (49 MB/s) |

The other questions of `bench/http_load.py`, small or made of ids, took
the same time with both: haskoin-core already wrote an id at once. The
pages of 200,000 transactions gain little: their time is in the reads,
and their JSON was already the cheapest. The gain of the large answers
is larger on 24 cores than on 4.

The largest resident memory of the server was 1.12 to 1.13 GB with the
old encoders and 1.15 to 1.16 GB with the new ones on 4 cores, and 1.20
to 1.28 GB against 1.17 to 1.19 GB on 24 cores, through the questions
of `bench/http_load.py`; 1.19 to 1.26 GB against 1.25 to 1.26 GB on 4
cores, and 1.31 GB against 1.29 GB on 24 cores, through the repeated
requests. In one run of the questions with the statistics of the
runtime, the new encoders allocated 18% less (38.6 GB against 47.3 GB)
and held 526 MB at most against 537.

## Against haskoin-store

What does a user of `hw` gain or lose when the indexer answers in the
place of haskoin-store? `bench/check/store_timing.py` asks the same
requests of the indexer and of a real haskoin-store, and times them,
route by route, with small and large inputs. It ran on testnet4 on
2026-12-02, at heights 164,429 to 164,435: haskoin-store 2.0.0 with its
Valkey in one container, synced from the local node (Bitcoin Core 32.1),
and the indexer as a release build. Both had the same limits of items,
which are the defaults of both: 200,000 items, 5,000 full transactions,
an offset of 50,000, and 100 items when a request gives no limit. In the
setting of 4 cores, each server ran on the same 4 performance cores with
8 GB, and curl on 4 other cores. In the setting of 24 cores, each server
had all the cores and 40 GB, and the indexer `--cores 24`. The load
average was 0.9 to 3.9 on 4 cores and 2.5 to 7.1 on 24, where the
servers raise it themselves.

The whole comparison, this timing and the measures under load below,
is one command: `bench/check/store_suite.py` runs every step of it in
order, for one setting of cores and memory, on servers that the user
starts (any servers of `hw`'s routes, by any names): the routes one at a
time, each kind of request under load, a fixed rate, the overload, a
soak, the limits of the load client, and the tables and charts of
`load_report.py`. It starts a server that the overload killed again,
and resumes where it stopped. Its head is the place to start: what must
run before it, each step and why. `--dry-run` prints every command, and
`--quick` tries a setup in minutes. The reports stay outside the
repository.

Each request goes to the two servers in turn, in four series A B B A, one
request at a time on one connection: 40 times, 20 for an answer over
1 MB and 10 over 10 MB. Three requests before each case warm the caches. A cell gives the
median and the 95th percentile, in milliseconds. Both servers were at
the same best block before and after each case, and gave the same bytes
but for `/health`, whose facts are those of each server. The busiest
address, `tb1p0nh8s5aplpeqx83emajqlrmztm6e90ce8kfhdly2galw39ygsx9snwrqzd`,
has 2,227,769 transactions, all unspent.

| Request | Answer | haskoin-store, 4 cores | Indexer, 4 cores | haskoin-store, 24 cores | Indexer, 24 cores |
|---|---|---|---|---|---|
| A path that no route has: 404 | 83 B | 0.04 and 0.41 | 0.03 and 0.34 | 0.13 and 0.40 | 0.18 and 0.52 |
| `/health` | 1,395 B, 978 B | 0.07 and 0.37 | 0.25 and 0.48 | 0.24 and 0.55 | 0.16 and 0.49 |
| `/block/best`, without the ids | 520 B | 0.20 and 0.46 | 0.21 and 0.55 | 0.31 and 0.53 | 0.14 and 0.50 |
| `/block/latest`, 100 blocks, without the ids | 51 kB | 0.74 and 1.0 | 0.62 and 0.78 | 1.4 and 1.8 | 1.0 and 2.5 |
| The same, with the ids | 114 kB | 0.81 and 1.3 | 0.81 and 1.0 | 1.6 and 2.0 | 1.9 and 3.6 |
| `/block/heights`: 1 height, without the ids | 509 B | 0.21 and 0.47 | 0.46 and 0.75 | 0.18 and 0.51 | 0.17 and 0.74 |
| 10 heights | 5,138 B | 0.23 and 0.52 | 0.12 and 0.31 | 0.38 and 0.85 | 0.59 and 1.4 |
| 100 heights | 51 kB | 1.0 and 1.3 | 0.71 and 0.84 | 1.2 and 1.6 | 0.68 and 3.0 |
| 100 heights, with the ids | 257 kB | 1.3 and 1.7 | 1.3 and 1.8 | 1.4 and 1.9 | 1.6 and 3.8 |
| A block of 12,475 transactions, with the ids | 836 kB | 1.7 and 2.3 | 5.8 and 6.4 | 2.5 and 3.5 | 6.4 and 7.8 |
| `/transactions/block`: a block of 1 transaction | 657 B | 0.31 and 0.76 | 0.05 and 0.20 | 0.65 and 1.0 | 0.36 and 0.79 |
| A block of 112 transactions | 492 kB | 3.1 and 3.7 | 1.4 and 1.7 | 3.1 and 5.1 | 2.1 and 3.2 |
| A block of 12,475 transactions | 9.5 MB | 64 and 70 | 60 and 63 | 45 and 48 | 118 and 121 |
| `/transactions`: 1 transaction | 2,575 B | 0.57 and 0.83 | 0.12 and 0.61 | 0.53 and 1.0 | 0.44 and 1.0 |
| 10 transactions | 21 kB | 0.87 and 1.4 | 0.45 and 0.54 | 0.88 and 1.4 | 0.92 and 2.4 |
| 100 transactions | 178 kB | 3.2 and 4.3 | 3.2 and 4.0 | 3.3 and 3.7 | 3.0 and 6.8 |
| 1 transaction of 7,608 inputs and outputs | 1.3 MB | 13 and 16 | 52 and 54 | 26 and 27 | 52 and 58 |
| `/transactions/raw`: 1 transaction | 928 B | 0.55 and 0.83 | 0.43 and 0.70 | 0.53 and 0.86 | 0.41 and 0.70 |
| 10 transactions | 8,743 B | 0.20 and 0.61 | 0.17 and 0.33 | 0.54 and 0.99 | 0.49 and 1.6 |
| 100 transactions | 74 kB | 1.5 and 2.0 | 1.0 and 1.1 | 1.2 and 1.7 | 1.1 and 2.7 |
| 1 transaction of 7,608 inputs and outputs | 198 kB | 1.2 and 1.6 | 2.8 and 3.2 | 0.97 and 1.6 | 4.5 and 5.3 |
| `/address/balances`: 1 used address | 142 B | 0.09 and 0.66 | 0.05 and 0.46 | 0.52 and 0.86 | 0.36 and 0.64 |
| 10 used addresses | 1,379 B | 0.46 and 0.96 | 0.14 and 0.45 | 0.63 and 1.2 | 0.38 and 1.0 |
| 100 used addresses | 14 kB | 1.8 and 3.0 | 0.93 and 1.1 | 1.8 and 2.3 | 1.2 and 2.8 |
| 100 addresses never used | 12 kB | 1.5 and 1.9 | 0.84 and 0.97 | 1.3 and 1.9 | 1.2 and 3.1 |
| `/address/ADDRESS/transactions`: an address of 1 transaction | 117 B | 0.20 and 0.54 | 0.44 and 0.61 | 0.59 and 0.93 | 0.39 and 0.69 |
| An address of 1,000 transactions: the newest 100 | 12 kB | 0.36 and 0.65 | 0.54 and 0.71 | 0.47 and 0.83 | 0.66 and 1.8 |
| The same: all 1,000 | 117 kB | 1.6 and 2.1 | 3.0 and 4.9 | 1.3 and 2.1 | 1.4 and 3.8 |
| `/address/unspent`, all: 1 used address | 297 B | 0.61 and 0.78 | 0.98 and 1.4 | 0.50 and 0.78 | 0.84 and 1.3 |
| 10 used addresses | 4,260 B | 0.85 and 1.1 | 0.77 and 1.1 | 0.76 and 1.2 | 1.4 and 2.7 |
| 100 used addresses | 557 kB | 11 and 13 | 11 and 12 | 10 and 12 | 9.1 and 13 |
| 100 addresses never used | 2 B | 2.1 and 2.4 | 0.93 and 1.1 | 2.3 and 2.8 | 1.2 and 4.3 |
| The busiest address: its newest 100 transactions | 12 kB | 0.41 and 1.0 | 0.49 and 0.68 | 0.54 and 1.0 | 0.64 and 2.3 |
| 100 transactions after the first 50,000 | 12 kB | 22 and 30 | 0.49 and 0.64 | 22 and 27 | 1.0 and 2.2 |
| 100 transactions from height 82,164 | 12 kB | 0.43 and 0.59 | 0.61 and 0.73 | 0.36 and 0.64 | 0.51 and 1.5 |
| 200,000 transactions | 23.2 MB | 231 and 241 | 1,159 and 1,176 | 219 and 222 | 557 and 913 |
| Its newest 100 unspent outputs | 30 kB | 1.1 and 1.4 | 0.68 and 1.1 | 0.96 and 1.3 | 0.58 and 2.4 |
| 100 unspent outputs after the first 50,000 | 30 kB | 28 and 32 | 323 and 358 | 30 and 36 | 182 and 264 |
| 200,000 unspent outputs | 59.4 MB | 835 and 861 | 1,529 and 1,592 | 853 and 880 | 1,252 and 1,386 |
| `POST /transactions`: a transaction that a block holds | 75 B | 0.59 and 0.87 | 0.25 and 0.51 | 0.56 and 0.91 | 0.29 and 0.51 |

A request with a form (`POST`) took the time of its `GET`. A second busy
address, of 783,001 transactions, gave the same picture, but for its
200,000 unspent outputs: 0.86 to 0.93 s on both servers. Below half a
millisecond, a median changes from run to run by more than the gap
between the servers. Above it:

- The indexer is faster on the balances (1.2 to 3 times), on the
  transactions of small and medium blocks (1.5 to 6 times), on the unspent
  outputs of addresses never used, and on 100 transactions of an address
  after an offset of 50,000: 0.5 ms against 22 ms, which haskoin-store
  spends to pass the offset.
- haskoin-store is faster where it keeps what the indexer works out:
  - The pages of 200,000 transactions: 0.23 s against 1.2 s on 4 cores.
    The indexer finds the id of each transaction from its number, in
    `txs.dat` and the block file, and hashes it ("The cost of each
    question"). haskoin-store keeps the ids. Since 2026-12-04 the
    indexer reads the table of ids: see below.
  - The ids of the transactions of a block of 12,475: 1.7 ms against
    5.8 ms. The indexer reads the whole block and hashes each
    transaction. Since 2026-12-04 it reads the table of ids: see below.
  - A transaction of 7,607 outputs that 176 transactions spend: 13 ms
    against 52 ms, and 13 ms of processor time against 150 (24 against
    530 on 24 cores). For the spender of each output, the indexer reads
    and decodes the 176 spenders, 15 MB (`spendersFrom` of
    `Haskoin.Indexer.Settled.Txs`). haskoin-store keeps the spender of
    each output. Since 2026-12-04 the indexer takes the id of each
    spender from the table of ids and walks its inputs: see below.
    Since 2026-12-05 it reads nothing of a spender: `spenders.dat` holds
    the index of the input that spends each output.
  - The same transaction raw, 198 kB: 1.2 ms against 2.8 ms. The
    indexer decoded the transaction and encoded it again; haskoin-store
    writes the bytes it keeps in hex. Fixed on 2026-12-03: see below.
  - 100 unspent outputs after an offset of 50,000: 28 ms against 323 ms.
    The indexer read the first offset + limit outputs of the address with
    their transactions, sorted them and dropped the offset. Fixed on
    2026-12-03: see below.
- On 24 cores, the transactions of the largest block took the indexer
  118 ms, against 60 ms on 4 cores, as "Through HTTP" found on mainnet,
  and haskoin-store 45 ms.

The first three items of this list are why the index keeps the table
of ids, since 2026-12-04 ("The settled files", "Why these choices"), and
why the answers read it: see "The answers that read the table of ids,
since 2026-12-04" below.

**The raw transactions and the unspent outputs after an offset, since
2026-12-03.** A raw transaction is now the bytes of its block file, which
the scanner kernel checks and hashes, with nothing decoded (`findRaw` of
`Haskoin.Indexer.Settled.Txs`). The unspent outputs pass over an offset by
whole transactions, with the counts of the records of the address file,
and only the transactions of the page are read (`unspents` of
`Haskoin.Indexer.Answers`): haskoin-store orders the outputs by block and
place in the block, which is the order of the transaction numbers, and
only the outputs of one transaction by their ids and indexes. The same
script asked the same inputs of both servers again, in the setting of 4
cores, at height 164,620, at a load average of 1.2 to 3.0. Then the
indexer before (the binary of the table) and the indexer after asked the
changed requests at the same time, on the same 4 cores, in turn A B B A,
at a load average of 2.5 to 3.3. A cell gives the median and the 95th
percentile in milliseconds: haskoin-store from the first run, the
indexer before and after from the second. All gave the same bytes.

| Request | haskoin-store | Indexer before | Indexer after |
|---|---|---|---|
| `/transactions/raw`: 1 transaction of 7,608 inputs and outputs, 198 kB | 1.2 and 1.7 | 2.8 and 3.5 | 0.46 and 0.72 |
| 100 transactions | 1.4 and 1.6 | 1.1 and 1.5 | 0.83 and 1.1 |
| `/address/unspent`: 100 outputs of the busiest address after the first 50,000 | 27 and 33 | 309 and 353 | 13 and 15 |
| The same of the second busy address, of 614,804 unspent outputs | 36 and 45 | 160 and 233 | 13 and 14 |

The other requests took the time of the table above, within the spread
of the runs, but the pages of 200,000 unspent outputs: 1.63 s against
1.53 s for the busiest address, and 0.96 s against 0.86 s for the second,
when haskoin-store took 0.82 and 0.86 s, as before. Eight clients at once
got 1,060 to 1,080 answers a second from the indexer and 2,440 to 2,490
from haskoin-store, at 3.1 and 1.3 ms of processor time a request: the
same as before.

The slower pages of 200,000 unspent outputs came from the new code. It
tagged each output with its address, sorted all of them again, grouped
them by transaction, and grouped the page again by address. A throwaway
program timed three versions of `unspents` in one process, on the settled
files of the testnet4 index (height 164,472), inside 4 cores and 8 GB, 16
rounds in turn, each call between two major collections: before the
offset was passed over, with that first code, and with the code of now,
which keeps the list of each address in the order of its records and
cuts it at the transaction numbers of the page (`pageOutputs`). Medians:

| Page | Before | First code | Now |
|---|---|---|---|
| 200,000 outputs of the busiest address | 1,435 ms | 1,577 ms | 1,463 ms |
| Its time in the collector | 210 ms | 289 ms | 217 ms |
| Allocated more than before | | 217 MB | 15 MB |
| Copied by the collector more than before | | 165 MB | 7 MB |
| 200,000 outputs of the second address: time in the collector | 180 ms | 212 ms | 175 ms |
| Allocated more than before | | 192 MB | 10 MB |
| 100 outputs of the busiest address after 50,000 | 289 ms | 10.7 ms | 5.2 ms |

The whole time of a page of the second address swung between 0.69 and
0.96 s in every version, with the reads of its transactions: the time in
the collector and the bytes did not swing. All versions gave the same
outputs.

Cold, with the pages of the files of both servers dropped before each
request, each time on an input not asked before, on 4 cores: the
balances of 100 addresses took 9.6 ms on haskoin-store and 2.2 ms on the
indexer, the transactions of a block of 112 transactions 25 ms and
4.3 ms, one full transaction 1.2 ms and 1.9 ms. The newest 100
transactions of an address took 1.4 ms on both, and the unspent outputs
of 100 addresses 27 to 34 ms, with a 95th percentile of 0.4 to 0.55 s on
both. 24 cores gave the same picture. haskoin-store keeps 1 GB of its
database in its own memory, which the drop does not empty.

Eight clients at once, on 1,040 requests of a wallet's sync (balances
and unspent outputs of 100 addresses, 100 full transactions, the newest
100 transactions of an address), show what one request at a time hides.
haskoin-store answered 2,500 to 2,600 requests a second on 4 cores and
3,500 to 3,700 on 24; the indexer 1,090 to 1,100 and 1,590 to 1,630. A
request cost 1.3 ms of processor time on haskoin-store and 3.0 ms on the
indexer on 4 cores, 1.5 ms and 7.6 ms on 24. Alone, 100 full
transactions take 3.2 ms on both servers, but the indexer spreads them
over its cores: 9.5 ms of processor time, against 2.6 ms. The
collections of the runtime are not the cause: they took 9 to 15% of the
time of the indexer, which allocated 30 GB for 2,200 requests. On 24
cores, 31% of its processor time was in the kernel, against 20% on 4; I
have not looked for why.

`hw` asks for gzip, as http-client does by default, and haskoin-store
then compresses its answers; the indexer did not then (since 2026-12-05,
it does for a client of another machine: "Compression as Haskoin Store 3,
since 2026-12-12" below). With gzip, the answers of haskoin-store were 2.5 to
10 times smaller, in the same time for small answers and 90 to 110 ms
more for the pages of 200,000 transactions. The table is without gzip.

Through the runs, the resident memory of the indexer grew from 89 to
356 MiB on 4 cores, and from 116 to 449 MiB on 24. haskoin-store held
1.1 GB on 4 cores (1.3 GB at most), and grew from 0.45 to 2.3 GB on 24:
it keeps 1 GB of its database in memory, and its runtime has 64 MB to
allocate in for each core (`-A64m`). Valkey held 8 to 10 MiB. On the
drive, haskoin-store took 17 GB after a sync of 15 minutes from the
local node. The index took 955 MB after a first build of 10 s, and the
indexer needs the 13 GB of block files of the node on the same machine.

On regtest, on the chain of `bench/check/store_compare.py`, every median
was under 3.2 ms on both servers. Eight clients got 6,100 to 6,400
answers a second from haskoin-store and 3,100 to 3,200 from the indexer,
on 4 cores. Publishing a new transaction took 88 to 118 ms on
haskoin-store and 88 to 145 ms on the indexer: the time of the node,
whose `sendrawtransaction` took 88 to 96 ms when asked directly.

**The answers that read the table of ids, since 2026-12-04.** The
history of an address, the ids of a block and the spenders of a
transaction take their ids from the table of ids ("The cost of each
question"). The same script asked the same inputs of haskoin-store and
of the indexer after this change, all of them, in the setting of 4
cores, at height 164,738, at a load average of 0.4 to 1.9. Then the
indexer before (57837b5, on a copy of the index) and after asked the
requests that the change can touch, at the same time, on the same 4
cores, in turn A B B A, at a load average of 1.3 to 4.7. A cell gives
the median and the 95th percentile in milliseconds: haskoin-store from
the first run, the indexer before and after from the second. All gave
the same bytes, but for `/health`.

| Request | haskoin-store | Indexer before | Indexer after |
|---|---|---|---|
| `/block/heights`: a block of 12,475 transactions, with the ids | 1.8 and 2.1 | 5.8 and 6.8 | 2.5 and 2.8 |
| `/transactions`: 1 transaction of 7,608 inputs and outputs | 13 and 15 | 52 and 58 | 17 and 17 |
| 100 transactions | 3.3 and 3.8 | 3.4 and 4.6 | 2.6 and 3.0 |
| `/address/ADDRESS/transactions`: all 1,000 of an address | 1.8 and 2.1 | 2.9 and 4.0 | 0.27 and 0.57 |
| 200,000 transactions of the busiest address | 235 and 254 | 1,168 and 1,189 | 60 and 68 |
| 200,000 transactions of the second busy address | 233 and 235 | 1,326 and 1,355 | 54 and 61 |
| `/address/unspent`: 200,000 unspent outputs of the busiest address | 859 and 886 | 1,614 and 1,660 | 910 and 924 |
| The same of the second busy address | 911 and 927 | 863 and 1,041 | 729 and 747 |

The other requests took the time of the first table, within the spread
of the runs. Of the three requests that the table of ids is for:

- The page of 200,000 transactions is now 4 times faster on the indexer
  than on haskoin-store, and costs 88 to 97 ms of processor time a
  request, against 3.1 to 3.6 s before and 241 to 248 ms on
  haskoin-store.
- The ids of the block of 12,475 transactions take 2.5 ms against
  1.8 ms on haskoin-store: 0.7 ms of the gap of 4 ms is left.
- The transaction of 7,608 outputs that 176 transactions spend takes
  17 ms against 13 ms on haskoin-store, and 35 ms of processor time
  against 13 (150 before): 4 ms of the gap of 39 ms is left. The
  indexer still read the 176 spenders, 15 MB, and walked their inputs,
  where haskoin-store keeps the spender of each output; on mainnet these
  reads were most of what was left ("The cost of each question"). Since
  2026-12-05 `spenders.dat` holds the index of the input, and none of
  the spenders is read: with the files in memory, one thread takes 7.7
  to 8.6 ms for the whole answer instead of 12.3 to 12.8, and 7.9 to 9.1
  ms of processor time instead of 23.5 to 24.3.

The pages of 200,000 unspent outputs read each transaction as before,
and are faster from the change of the workers that run the reads of a
question: 0.91 s against 1.61 s for the busiest address, where
haskoin-store takes 0.86 s, and 0.73 s for the second, where it takes
0.91 s.

**Under load, since 2026-12-04.** `bench/check/store_load.c` loads a
server with many clients at once, in closed and open loops. These
measures are on testnet4 at heights 164,778 to 164,794, with the same
node; their report is kept outside the repository. On 4 cores
and 8 GiB each, the indexer answers the sync of a wallet faster with 1
or 2 clients (1,461 answers a second against 724 with 1 client), serves
the most with 4 clients, 1,935 a second, and 1,630 to 1,650 with more;
haskoin-store serves 2,765 with 16 clients. With 8 cores and 16 GiB,
haskoin-store served 4,606 and the indexer 2,806. The indexer is at its
best with 4 clients on nearly every kind of request. It spends 1.70 ms
of processor time on an answer of the sync against 1.30 ms, 20 to 38 %
of it in the kernel: each question makes hundreds to thousands of small
reads, each a hand-off between threads (1,294 `futex` calls an answer
of the sync). A
throwaway build with `unsafe` reads, one read at a time for a question,
no timer for the gate and no count of users gave 16 % more answers on
the sync with 16 clients. Near its capacity, the indexer's 99th
percentile of a second rose to about 1 s once every 10 s: a burst that
the load itself repeated, and that the indexer of that time took badly
("The beat of 10 s was in the load"). With 128 to 512 clients
haskoin-store refused 95 to 96 % of the requests with status 429, and
the indexer answered them all, later. Both were killed by their limit
of 8 GiB under 16 to 64 pages of 200,000 unspent outputs at once: their
limits count requests, not memory. The indexer of 6da1727 held at most
505 MiB with 64 such clients ("Large pages under load").

**The knee at 4 clients was Warp's timeouts.** Warp keeps a timeout for
each connection in time-manager. Version 0.3.2, that of the snapshot,
changes it four times a request, and each change edits the one timer
queue of GHC's runtime, which every core shares. An edit leaves a value
to compute in the queue, and the next edit waits until it is computed.
Past as many clients as cores, the threads of the requests waited for
each other there: with 16 clients on 4 cores, each answer of `/health`
waited 9 times for a value that another core computed, and made 42
`futex` calls, against 0.2 calls with 4 clients. A bare
Warp server fell the same way, from 254,000 answers a second with 4
clients to 72,000 with 16. time-manager 0.4.2, which haskoin-store
also pins, renews a timeout at most once a second and pauses it without
the queue. With it, on 4 cores and 8 GiB with 16 clients, the indexer
gives 282,000 answers of `/health` a second instead of 43,000 (haskoin-store
158,000), 35,800 full transactions instead of 18,000 (39,400), 90,200
balances of one address instead of 35,900 (58,300), and 1,799 answers
of the sync instead of 1,651 (2,765), measured on 2026-12-04 with the
same node. The moves of threads between the cores that `+RTS -qm`
removed were not the cause: in a bare Warp server, the threads moved
less with 16 clients than with 4 (0.6 moves an answer against 1.0).
With `-qm` every thread ran on one core, where no edit waits for
another core.

**The versions of time-manager and Warp, checked on 2026-12-05.**
time-manager 0.5.1 fixed a timeout that, renewed just before it ran,
ran at once: 0.4.0 compared nanoseconds with microseconds there. 0.4.1
has the same fix, and the code of the timeouts is the same in 0.4.2 and
0.5.2 on Linux. With each of the three versions, a timeout of 30 s
renewed 0.5 s before it ran: 0.4.0 killed its thread, 0.4.2 and 0.5.2
scheduled it again. Since 0.4.0, a timeout is renewed at most once a
second, so it may run up to a second early: a kept-alive connection was
closed 29.1 to 30.0 s after its last answer with 0.4.2 and with 0.5.2,
idle or under 16 clients, and 30.0 s after it with 0.3.2. No connection
was closed earlier. Warp 3.4.18 and later need time-manager 0.5, which
needs http2 5.4.10 or later. The three, at time-manager 0.5.2, http2
5.4.14 and Warp 3.4.22, cost 1 to 3 µs more a request: on 4 cores, 3 to
6 % fewer answers of `/health` with 4 to 64 clients, up to 2 % fewer of
one transaction or one balance, and the same on the sync and on 100
transactions. time-manager 0.5.2 and http2 5.4.14 with Warp 3.4.17
gave about 1 % fewer answers, inside the noise at most points. So the
indexer keeps time-manager 0.4.2, as haskoin-store does, and Warp
3.4.17. Warp 3.4.19 to 3.4.22 fix defects of HTTP/2 and of the header
`Host`. Warp speaks HTTP/2 on the same port to a client that opens with
its preface, and `hw` asks in HTTP/1.1.

**Each connection held on a core, since 2026-12-05.** When the reads
from memory first came ("The cost of each question"), one client that
asked one full transaction at a time, on testnet4 inside 4 cores, got
4,100 answers a second, where it got 11,600 before, while 4 and 16
clients got 42,000 and 51,600 instead of 25,000 and 35,800. The cause
is a move of threads by GHC's runtime: when a thread waits for its
core, the runtime moves it to a core that has nothing to run, and wakes
that core. The thread of the one connection so ran each request on a
core that had slept, with its caches emptied in a deep sleep of the
processor, and took 148 to 158 µs of processor time where it took 74
µs among 4 clients; the dozen threads that each request started before
had kept the 4 cores awake. Neither the parallel collector (`-qg`), a
larger nursery (`-A64m`) nor a cold read explained it: each request
made the same 11.1 calls of the system to read. With `+RTS -qm`, which
stops the moves, the request took 77 µs; but with `-qm` every thread
that a question starts stays on the core of its question too. So Warp
starts the thread of each connection on the next core in turn, held
there (`connectionsInTurn` of `Haskoin.Indexer.Run.Serve`), and the threads of the
parts of a question still move: a thread that a held thread starts is
not held (`threadCapability`), and a page of 200,000 transactions,
which runs on every core, took 64.7 and 63.4 ms with held connections
against 65.0 and 61.3 ms without. On testnet4 inside 4 cores, a full
transaction, against 6da1727, in turn A B B A: with 1 client 14,633
to 14,650 answers a second instead of 12,385 to 12,425; with 4, 51,343
to 51,767 instead of 26,153 to 26,215; with 16, 57,145 to 57,229
instead of 37,827 to 37,911. The median is lower at each point, but
the 99th percentile is higher with 1 client (0.24 ms against 0.16) and
with 16 (1.65 to 1.67 ms against 1.29 to 1.31): a request waits for
the others of its core, where it could take any core that had nothing
to run.

**A huge question on a thread of its own, since 2026-12-05.** Held
connections ("Each connection held on a core") made the light requests
wait behind the pages of 200,000 items. GHC's runtime lets a thread run
for a slice of 20 ms by default (1 ms in the program since 2026-12-06)
before the next thread of its core runs, and it hands a thread that
waits for its core to a core that has nothing to run, but it never moves
a held thread. A page ran on the held thread of its connection, so a
light request that came on that core waited until the slice of the page
ended. Now a huge question, about more than 5,000 items, runs its turn,
its reads and the encoding of its answer, on a thread of its own that no
core holds (`apart` of `Haskoin.Indexer.Web.Gate`), and the thread of
its connection waits for it. A light or heavy question keeps the thread
of its connection: it ends within milliseconds, and a thread of its own
for the heavy ones too cost the balances of 100 addresses 1.3 to 2.3 %
of their answers a second with 1 and 4 clients.

Light requests at 1,000 a second on 64 connections (the balance of one
address, a transaction by its id), beside pages of 200,000 items asked
back to back by 4 clients or by 1, on testnet4 inside 4 cores: the
median and the 99th percentile in ms, and the pages answered a second.
"Own thread" is this change. With no connection held, one client that
asks one transaction at a time lost two thirds of its answers. The
slices are an option of the runtime. The other columns ran with GHC's
slice of 20 ms; the program has run with the slice of 1 ms since
2026-12-06 ("Why the runtime keeps its default options, all but the
slice"):

| Pages beside | 6da1727 | d7b3b10 | Own thread | No connection held | Slice of 5 ms | Slice of 1 ms |
|---|---|---|---|---|---|---|
| Transactions, 4 clients | 5.28, 51.3; 23.6 | 5.39, 34.5; 21.9 | 3.85, 27.9; 21.6 | 3.36, 30.2; 22.2 | 3.25, 18.6; 22.5 | 1.74, 11.9; 22.5 |
| Transactions, 1 client | 0.50, 19.0; 17.1 | 0.53, 19.7; 15.3 | 0.42, 17.6; 15.3 | 0.48, 17.8; 16.0 | 0.69, 12.5; 15.3 | 0.61, 9.6; 15.1 |
| Unspent outputs, 4 clients | 0.25, 16.6; 6.0 | 4.29, 33.6; 10.8 | 1.43, 29.4; 9.9 | 1.36, 30.4; 10.2 | 2.65, 17.6; 10.7 | 1.52, 14.6; 10.6 |
| Unspent outputs, 1 client | 0.21, 12.3; 5.2 | 0.34, 16.8; 7.0 | 0.50, 17.2; 6.3 | 0.41, 17.1; 6.7 | 0.34, 12.7; 7.0 | 0.30, 11.2; 7.1 |

Among light requests at 12,666 a second on 64 connections, beside 2 or 8
clients that ask pages of 200,000 transactions (the mix of "The turns of
the questions"), the median of the light requests was 7.2 to 7.6 ms with
6da1727, 3.2 to 4.4 with d7b3b10, 3.2 to 4.3 on its own thread, 3.7 to
4.7 with no connection held, 1.8 to 3.0 with a slice of 5 ms, and 1.1 to
1.3 with a slice of 1 ms; the 99th percentile 64 to 94, 32 to 43, 32 to
40, 33 to 37, 18 to 24, and 12 to 13 ms. There no core is free for a
light request, held or not, until a slice ends. Beside 4 clients that
ask pages of unspent outputs, the median stays above that of 6da1727,
whose pages took longer: the server answers 1.8 times as many pages a
second, and the collector stops the program 38 to 44 % of the time
against 24 %.

Against d7b3b10, in turn A B B A, the thread of its own cost nothing
else: the balances of 100 addresses gave 1,524 to 1,565 answers a
second with 1 client against 1,532 to 1,563, 2,817 to 2,827 with 4
against 2,780 to 2,821, and 2,608 to 2,615 with 16 against 2,597 to
2,601; 100 full transactions 572 to 599 with 1 client against 577 to
597, and 658 to 660 with 4 against 658 to 659. The sync and one
transaction did not change. Alone, a page of 200,000 transactions took
60.0 to 60.1 ms against 58.4 to 59.1, and one of 200,000 unspent
outputs 137 to 139 ms against 141 to 142, measured with the heavy
questions on their own threads too, which run a huge one the same way.

**A page run by run, since 2026-12-05.** The thread of its own did not
free the light requests of the mix: there two or eight clients ask
pages of 200,000 transactions back to back, and a page read its ids on
every core while it worked out its places on one more thread, at once
(`togetherFor`). Now a page cuts its numbers into runs of near
numbers, as the reads of its ids did, and each run reads its ids and
works out its places on the threads of `inParallel` (`txRefs` of
`Haskoin.Indexer.Settled.Addresses`): the threads of a page share all
its work, from one counter, and end together, where the thread of the
places ran on beside the others. Why the light requests then wait less
was not measured: the threads of `inParallel` live as long as the page
too.

Against faa1f3f, in turn A B B A, on testnet4 inside 4 cores, warm
(2026-12-05): in the mix, light requests had a median of 1.2 to 1.5 ms
with 2 clients of pages against 3.2 to 3.4, and 1.5 against 3.1 to 3.5
with 8, a 99th percentile of 27 to 29 ms against 32 to 33; a page of
200,000 transactions alone took 47.6 to 48.8 ms against 60.8 to 62.7, and
gave the same bytes. A page of 200,000 unspent outputs took 140 to 142 ms
against 142 to 143; 100 full transactions and the sync, with 1, 4 and
16 clients, got as many answers a second, within 1 %. On mainnet inside
4 cores, with the benchmark `answers`, the page of the 200,000 newest
transactions of an address with 1.5 million unspent outputs took 66.0
to 66.5 ms against 85.9 to 86.8 warm, and 182 to 200 against 201 to
203 cold. On testnet4, such a page allocates as many bytes, 2,096 a
transaction against 2,116, and the collector copies 343 against 613.
With 1,000 light requests a second beside 4 clients that ask such pages
at 20 a second, light requests had a median of 0.63 to 0.67 ms against
1.33 to 1.43, and a 99th percentile of 17.6 to 17.7 ms against 23.6 to
24.4; the server used 44 to 45 s of processor time against 59. Beside 1
client at 14 pages a second, the median was 0.29 to 0.31 ms against
0.36 to 0.46, the 90th percentile 10.7 to 10.8 ms against 9.5 to 10.1,
and the processor time 32 s against 42 to 44. With pages back to back,
the clients got 18 to 24 % more pages, and the light requests beside
them had a median of 4.9 ms against 4.0 with 4 clients, and 0.54
against 0.44 with 1, in one run each.

Four other ways were measured, on the mix and alone. Each kept the
halves at once, or ran them one after the other.

| Way | Mix, 2 clients | Mix, 8 clients | Page of transactions alone | Page of unspent outputs alone |
|---|---|---|---|---|
| A huge question on 2 threads of 4, its share of the turns | 3.3 to 3.5 against 2.8 to 3.1 | 3.3 to 3.5 against 3.3 | 58.9 to 59.1 against 59.2 to 60.1 | 152 to 154 against 137 to 140 |
| Its first pass from memory on 1 thread, the halves at once | 2.1 to 2.4 against 3.5 to 3.7 | 2.9 to 3.3 against 3.3 to 3.5 | 62.0 to 62.4 against 59.9 to 60.4 | 164 to 167 against 143 to 144 |
| The ids, then the places on every core | 1.2 to 1.7 against 3.3 to 3.6 | 1.5 to 1.8 against 3.3 to 3.5 | 66.3 to 67.4 against 60.1 to 61.6 | the same |
| The same on 2 threads | 1.0 against 3.3 to 3.8 | 1.4 against 3.0 to 4.5 | 72.2 to 72.3 against 59.9 to 60.1 | not measured |

The mix in medians of ms, a page alone in ms, each way against the
program of faa1f3f, but the second, against d7b3b10 with a huge question
on a thread of its own. A bound on the threads of a huge question, as
many as its turns give it cores, freed no core for the light requests
and slowed the pages of unspent outputs, which need every core. The halves one after the other freed cores, but each
page then took longer alone. Without the halves at once, on the binary
of d7b3b10, the mix was 1.2 to 2.0 ms against 3.4 to 3.7, and a page
alone 68 to 70 ms against 60.

**The unspent outputs from a height, since 2026-12-04.** A page of
unspent outputs from a height or a transaction read every unspent output
of the address to find where the page starts: 35 MB for the 2,227,769
outputs of the busiest address of testnet4, whose 100 outputs from a
height took 27 ms, where haskoin-store took 1.1 ms. The record keeps
the unspent outputs by falling transaction number, so a search finds
the start (`unspentRank` of `Haskoin.Indexer.Files.Address.Lookup`):
no read when the start falls in the 4,096 bytes that the lookup of the
record read, else one read of 256 outputs, 4,096 bytes, for each step,
which halves the outputs left. The indexer before (b70b74c) and after
ran on testnet4 near height 164,850, inside 4 cores and 8 GiB, in turn
A B B A. With 1, 4 and 16 clients that asked 100 outputs of the two
busy addresses from 100 heights each, the indexer answered 1,942, 2,728
and 2,826 requests a second instead of 48, 62 and 61, at 1.2 to 1.3 ms
of processor time an answer instead of 21.5, and stayed under 285 MiB
resident instead of 703 to 1,131 MiB. One request at a time, 100
outputs from height 82,356 took 0.73 ms instead of 27.5 for the busiest
address, and 0.53 ms instead of 7.1 for the second, of 614,804 unspent
outputs. All answers had the same bytes. A page of 200,000 outputs
from a height reads 3.2 MB of the list instead of 35 MB, and took 1 to
4 % less time; the other requests took the time of before, within the
spread of the runs. On mainnet, 100 outputs of the largest record from
a height take 0.43 ms instead of 17, and 1.5 to 1.8 ms instead of 35 to
37 cold ("Measured").

**The unspent outputs from the index alone, since 2026-12-05.** Each
unspent output of a page was read with its transaction from the node's
block file, and the transaction decoded, for the index of the output,
its script, and a check that the output pays the key and the amount of
the record. The record gives the transaction, the place in the block
and the amount of each output. The table of ids gives the id, and
`txs.dat` where the outputs of the transaction start, with one read of
each for a run of numbers near each other, a run at a time
(`unspentsOf` of `Haskoin.Indexer.Settled.Addresses`); the script is
the one of the address asked ("Why these choices"). The indexer before
(09072ab) and after ran on testnet4 near height 164,900, inside 4 cores
and 8 GiB, in turn A B B A. One request at a time, all the unspent
outputs of 100 used addresses took 3.7 ms instead of 11.1
(haskoin-store, in the first table of this part: 11), and 12.1 ms
instead of 26.7 cold; 200,000 unspent outputs of the busiest address
200 ms instead of 915 (haskoin-store: 835), and 178 ms instead of 728
for the second. Under load with 1, 4 and 16 clients, the requests of
100 addresses got 238, 363 and 329 answers a second instead of 88, 103
and 98, at 8.9 to 9.9 ms of processor time an answer instead of 33 to
35, and those of 100 outputs from a height 5,921 to 21,267 instead of
1,940 to 2,830; the pages of 200,000 outputs, with 1 and 2 clients, 5.2
and 5.9 a second instead of 1.2 and 1.4, at 0.25 to 0.26 s of processor
time instead of 2.2 s, and the server stayed under 760 MiB resident
instead of 1,021. The sync of a wallet answered 2.3 to 2.9 % more
requests a second with 2.3 to 3.2 % less processor time: its unspent
outputs took 1.2 ms instead of 1.8 at the median, and are about 5 % of
its time. The other requests took the time of before, within the noise.
All the answers had the same bytes: those of 1,000 requests for the
unspent outputs of 63,694 addresses of every kind (P2TR, P2WPKH, P2WSH,
P2SH, P2PKH), and those of the comparison with haskoin-store on
regtest. On mainnet, the newest 200,000 unspent outputs of the largest
record take 0.23 to 0.24 s instead of 0.76 to 0.82, and all its 1.5
million 1.2 to 1.5 s instead of 6.1 to 9.9 ("Measured").

**The turns of the questions, since 2026-12-04.** The gate of the
server admitted 100 questions, and all of them ran at once. A timer for
each question queued them in the timer queue of the runtime, and so ran
fewer at once, by accident. Without that timer, light questions gained,
but the sync of a wallet fell past 16 clients: 1,660 answers a second
with 64 clients and 1,570 with 128, against 1,860 and 1,850, with a 99th
percentile of 281 and 519 ms against 97 and 149 ms. Each answer also
took more processor time, 1.91 ms against 1.71 ms with 64 clients: many
heavy questions at once cost more each, in the collector and in the
hand-offs of their threads between the cores. So the gate
(`Haskoin.Indexer.Web.Gate`) now has two bounds:

- It admits 100 questions, as decision 8 says. A question that finds no
  room within a second is refused with 429, as before. Only a question
  that waits for room starts a timer.
- Of the admitted questions, a light one, about one item, runs at once.
  The others run in turns, one a core (4 on 4 cores, `turnsOn`): a heavy
  question, about many items, takes one turn, and a huge one, about more
  than 5,000 items, as a page of a limit of 0, takes two. Those that find
  too few turns free wait for them, with no timer and no refusal.

Both queues serve the questions in the order in which they came, and
each question that waits watches a value of its own, which the question
before it changes. With a plain count that every waiting question
watched, each change woke them all: with a bound of 4 for every
question, the sync with 64 clients gave 1,589 answers a second against
1,902 in order (99th percentile 226 ms against 76 ms), and the balances
of one address 3,600 a second against 46,600. A bound for every question
made the light ones wait behind the heavy ones: 44,700 balances of one
address a second with 16 clients, against 150,000 when they take no turn.

The huge questions take two turns for the light ones. Beside light
requests asked at 12,666 a second, 8 clients asked pages of 200,000
transactions of a busy address, 23 MB each. With 4 such pages at once,
6,200 to 11,100 light requests a second were answered, with a median of
0.7 to 4.2 s; with 3, 9,500 to 11,200; with 2, all of them, with a
median of 8 ms. 37b9d66 answered 10,700 to 11,200, and b70b74c about
290. Pages of 5,000 transactions and questions of 100 full
transactions, 4 at once beside the same light requests, let them all
through. A bound of 2 for every heavy question cost the closed loops of
few clients instead: the balances of 100 addresses with 4 clients gave
2,614 answers a second against 2,852 with 37b9d66.

Measured on 2026-12-05 on testnet4 with the harness of the campaign,
each server on 4 cores and 8 GiB, in the order A B B A, in two runs:
against 37b9d66 (time-manager 0.3.2), and against b70b74c (time-manager
0.4.2, no bound on what runs). The machine was slower in the second run,
on both sides. Answers a second, with the 99th percentile or the
processor time of an answer:

| Requests, clients | 37b9d66 | Turns | b70b74c | Turns |
|---|---|---|---|---|
| Sync of a wallet, 16 | 1,685 | 1,926 | 1,858 | 1,923 |
| Sync of a wallet, 64 | 1,654, 285 ms | 1,914, 190 ms | 1,806, 96 ms | 1,856, 195 ms |
| Sync of a wallet, 128 | 1,637, 559 ms | 1,887, 304 ms | 1,800, 157 ms | 1,839, 309 ms |
| 100 full transactions, 4 | 430 | 431 | 409 | 409 |
| 100 full transactions, 16 | 410, 7.97 ms | 430, 7.75 ms | 357, 9.26 ms | 407, 8.20 ms |
| 100 full transactions, 64 | 410, 7.98 ms | 426, 7.79 ms | 302, 10.7 ms | 406, 8.24 ms |
| Balances of one address, 64 | 34,800 | 148,900 | 76,500 | 132,200 |
| Balances of 100 addresses, 4 | 2,820 | 2,840 | 2,320 | 2,265 |
| Balances of 100 addresses, 16 | 2,186, 9.2 ms | 2,824, 8.0 ms | 2,436, 14.2 ms | 2,310, 9.7 ms |
| Unspent outputs of 100 addresses, 16 | 97.6, 318 ms | 104, 193 ms | 97.8, 370 ms | 102, 202 ms |
| History of an address, 16 | 16,067, 1.9 ms | 25,608, 3.5 ms | 26,726, 2.8 ms | 25,003, 3.6 ms |
| Light requests beside 8 clients of huge pages | 10,700, 2.9 s | 12,670, 64 ms | 290 | 12,670, 65 ms |

The last row asks 12,666 light requests a second, beside 8 clients
that ask pages of 200,000 transactions: those clients got 9.2 pages a
second from 37b9d66, 24 from b70b74c, and 17.3 with the turns. No point
of the panel of the campaign, 34 in all, gave fewer answers a second
than 37b9d66. The server held at most 194 MiB through the sync with 64
clients, against 223 MiB with 37b9d66; 232 MiB against 404 MiB with
b70b74c.

Against b70b74c, two points lose answers. The balances of 100
addresses with 16 clients: 16 at once gave more than 4 at once. The
history of an address with 16 clients: 16 % of its pages hold 101 to
994 transactions, and wait for a turn. The 99th percentile of the sync,
and of the history of an address, is that of their heavy requests.
Light requests no longer wait (median 1.1 ms against 26.9 ms with
37b9d66 and 31.7 ms with b70b74c, with 64 clients), so the wait falls
on the heavy ones. Each client waits for its answer before it asks
again, so the mean time of a request is the clients over the answers a
second: with 64 clients, 33.4 ms against 38.7 ms with 37b9d66, and
34.5 ms against 35.4 ms with b70b74c. A wallet syncs in less time.

Both losses were measured again on a quiet machine, 2026-12-05, and
are real: 2,338 balances of 100 addresses a second with 16 clients
against 2,424 with b70b74c, with 3.23 cores busy against 3.40, and
25,500 histories against 27,224. Two other thresholds were tried, and
neither was kept. With balances of at most 100 addresses light, 16
clients got 2,445 answers a second, but with 64 the 99th percentile
went from 31 to 60 and 67 ms, and that of the sync from 194 to 288 ms.
With pages of at most 1,000 items light, 16 clients got 27,395
histories a second, but beside 8 clients that ask pages of 1,000
transactions, the small requests waited more (median 0.58 ms against
0.36, 99th percentile 2.3 against 1.5): such pages no longer waited
for a turn. The reads from memory first (in "The cost of each
question") remove both losses: with 16 clients, 2,603 balances a
second against 2,443 with b70b74c, and 35,700 histories against
27,000.

On the mainnet index, inside 4 cores and 8 GB, 64 clients asked 800
questions of 100 full transactions each through the gate (the mode
`gate` of the benchmark `answers`), twice for each bound. Cold, 4 at
once gave 92 and 98 answers a second, and no bound 87 and 94; the 99th
percentile was 0.79 to 0.89 s against 2.3 s. The reads of each question
already keep the drive busy: more questions at once read no faster.

The report of `/health` reads no file, and no longer counts itself among
the users of the open index (`readLayers`): 6 % more answers a second
with 16 and 64 clients. A count of the users with atomic instructions of
the processor, in place of STM, gave nothing to the other questions (the
balances of one address with 64 clients: 149,829 answers a second
against 149,513), and was not kept.

**The beat of 10 s was in the load, since 2026-12-05.** In the first
benchmark under load, the indexer's 99th percentile of a second rose to
about 1 s once every 10 s, near its capacity, in an open loop of the
sync. No task of the server caused it. `store_load.c` asked the requests
of a pool in one order drawn from its seed, and started that order again
after the last request: every N / R seconds for N requests asked at R a
second. Some stretch of the order asked costlier requests than the rest,
so the same burst came once a cycle. The beat followed that period,
which the load set, and not the 10 s of the task that asks the node for
its facts (`watchFacts`). With the 13,877 requests of one pool, the beat
came every 11.32 s at 1,228 requests a second (11.30 s by N / R), and
every 10.26 s at 1,354 (10.25 s). With the 14,018 requests of the first
benchmark, it came every 10.34 s at 1,354 (10.35 s). With the 13,877
requests twice over, at 1,354, it came every 20 or 21 s (20.50 s):
folded on 20.50 s, the 99th percentile of a second rose and fell by
725 ms; folded on 10 s, by 90 ms, no more than on periods that nothing
sets (71 ms, the median of ten periods from 6.3 to 15.7 s). The major
collections did not cause it either: under that load, one came every 68
to 84 ms (median), and none took more than 9 ms. At 1,354 requests a
second of the sync, with the same order, on 4 cores and 8 GiB, each
version of the indexer answered so (milliseconds; the beat is how much
the 99th percentile of a second rose and fell over a cycle, by the mean
of each tenth of the cycle):

| Indexer | Median | 99th percentile | 99.9th percentile | Slowest | Beat |
|---|---|---|---|---|---|
| 37b9d66 | 10.9 | 251 | 520 | 807 | 315 |
| b70b74c, time-manager 0.4.2 | 1.78 | 88 | 155 | 301 | 77 |
| 43c04da, the turns of the gate | 1.18 | 50 | 73 | 109 | 27 |
| 6da1727 | 0.98 | 44 | 66 | 116 | 21 |

Every version got the same burst; what changed is how it took it. The
old indexer served fewer requests a second when more ran at once (1,935
with 4 clients, 1,630 to 1,650 with more: the knee at 4 clients), so a
burst that raised the count of requests at once also slowed them, and
the queue grew. time-manager 0.4.2, which removed the knee, removed most
of the beat, and the turns of the gate most of the rest. With the pool
twice over, whose burst was the strongest, the 99th percentile of a
second of 6da1727 rose and fell by 21 ms over a cycle, against 725 ms,
and its slowest answer took 103 ms, against 1,532 ms with 37b9d66. One
run of 300 s for each version and each pool, on 2026-12-05.

Since then, `store_load.c` draws a new order for each pass over the
pool, from the seed and the number of the pass, and keeps the order of
before for the first pass. Costly requests still come together where a
draw puts them, but at no fixed period. At 1,354 requests a second of
the sync, folded on N / R (10.25 s), the 99th percentile of a second of
37b9d66 rose and fell by 98 ms, no more than on the ten periods that
nothing sets (87 ms, their median), where the order of before gave
245 ms (35 ms on the ten); that of 6da1727 by 5 ms (7 ms), where it gave
19 ms (3 ms). The tails of the open loops before 2026-12-05 hold the
beat of their order.

**Large pages under load, since 2026-12-05.** The indexer of 6da1727 ran
on testnet4 inside 4 cores and 8 GiB. For 30 s, 4, 16 and then 64
clients asked pages of 200,000 items of the busiest address without a
pause, beside 1,000 light requests a second (balances and transactions)
on 64 connections. The memory did not grow with the clients. Such a page
is a huge question of the gate, which takes two of the four turns: two
pages at most are built at once, and a question that waits for its turns
holds no answer yet. What grew was that wait, by the count of clients:

| Pages of 200,000 | Clients | Resident memory at most | Pages a second | Median time of a page | Light requests: 99th percentile |
|---|---|---|---|---|---|
| Unspent outputs, 57 MiB of JSON each | 4 | 494 MiB | 6.3 | 0.60 s | 17.6 ms |
| | 16 | 477 MiB | 6.4 | 2.47 s | 18.1 ms |
| | 64 | 505 MiB | 6.3 | 9.58 s | 20.4 ms |
| Transactions, 22 MiB of JSON each | 4 | 318 MiB | 23.7 | 0.17 s | 49.0 ms |
| | 16 | 320 MiB | 24.0 | 0.66 s | 48.4 ms |
| | 64 | 321 MiB | 23.9 | 2.64 s | 48.5 ms |

Every request had its answer. The resident memory reached its peak in
the first 4 s, and was still there 15 s after the load: the runtime
keeps the memory that it took. The indexer of the first benchmark under
load was killed by its limit of 8 GiB with 16 to 64 pages of unspent
outputs at once; which change ended that was not measured, since no run
may reach the limit.

**Memory under a load of small requests, since 2026-12-05.** With 16
clients that asked `/health` without a pause, the resident memory of the
indexer grew by 20 MiB a second, from 150 to 1,852 MiB in 90 s on
testnet4 (4 cores, 8 GiB), and fell back to 142 MiB when the load
stopped; the answers a second fell from 283,000 to 224,000 in the same
90 s. Its cause is not time-manager: with 0.3.2, the memory grew by the
same 81 bytes a request, at its lower rate. Warp reads each connection
into blocks of 16 KiB that the package recv takes with `malloc`, outside
GHC's heap, and that a finalizer frees once the collector finds a block
dead. A connection fills a block with about 200 requests of 71 bytes, in
some 13 ms, and a minor collection came every millisecond: each block
outlived the minor collections, and only a major one could free it. A
major collection comes when the old generation has doubled since the
last one, and each of these requests added about 2 bytes to it: in 90 s,
112,252 blocks (1.7 GiB) waited, and no major collection came. A bare
Warp server with 50 MiB of live data grew the same way, by 33 MiB a
second, until a major collection at 50 s; with less than 1 MiB of live
data, it made a major collection every second and stayed under 70 MiB.
The pile also slowed the answers: each minor collection copied 49 KiB at
the start and 290 KiB at the end, and the minor collections took 40.2 s
of processor time in all, against 6.0 s for the same load with a major
collection every second. On mainnet, whose live data is about 650 MB
instead of 42 MB, the old generation takes some 15 times as long to
double: the blocks would pass 8 GiB first (an estimate, not measured).

Since then, while it serves, the program makes a major collection every
10 seconds (`freeReceiveBuffers` in `Haskoin.Indexer.Run.Serve`). Under the same load,
the server stayed at 330 MiB, and gave 283,000 answers a second to the
end. Through 5 minutes of `/health` with 16 clients, it held 333 to 373
MiB, and 553 MiB for the 18 s that a new block took, where it reached
3,253 MiB before; it gave 289,000 answers a second in every 30 s, where
it fell to 219,000 before. Each collection took 1 to 2 ms of processor
time on testnet4, whose index the collector does not copy: its arrays
are not made of pointers. On mainnet, it also copies the mempool layer:
6 to 7 ms a collection with the 32,256 transactions that mainnet's
mempool held, and 30 ms with 150,000 (measured below). Under the sync of
wallets on testnet4, at 1,472 requests a second (75 % of the capacity
with 16 clients), the collection changed neither the tail nor the
memory, in turn A B B A of 300 s each: with it, a 99.9th percentile of
75.6 and 76.0 ms, a slowest answer of 114 and 113 ms, and 211 and 215
MiB at most; without it, 75.0 and 76.4 ms, 123 and 112 ms, and 210 and
222 MiB. That load makes major collections of its own: one every 68 to
84 ms (median) at 1,354 requests a second. GHC's own major collection
after 0.3 s without work frees the blocks after a burst: the collection
every 10 seconds is for a load without a pause. Warp has no setting for
these blocks, and a shorter timeout does not help: a dead block waits
for a major collection all the same. `+RTS -A64m` left fewer blocks to
the old generation (29 MiB after 90 s), but took 470 MiB from the start
and gave 16 % fewer answers. The fix belongs to recv, and the build of
this repository has it since then ("The receive buffers in GHC's heap",
below).

The blocks of the recv of Hackage that waited for a major collection, on
testnet4, with `/health` asked on 16 connections at a fixed rate, or by
16 clients without a pause:

| Requests a second | Without the collection every 10 seconds | With it: 10 seconds of blocks at most |
|---|---|---|
| 1,000 | 10 MiB after 2 minutes, growing, no major collection | 0.8 MiB |
| 10,000 | 92 MiB after 2 minutes, growing, no major collection | 8 MiB |
| 100,000 | 477 MiB at most, with major collections at 53 and 115 s | 77 MiB |
| 16 clients: 224,000 to 286,000 | 1.7 GiB after 90 s, growing, no major collection | 210 MiB, measured |

The blocks grew by 79 to 87 bytes a request at each rate. A wallet that
syncs now and then leaves pauses, after which GHC's own collection frees
them. Without a pause of 0.3 s, at 1,000 requests a second, they would
reach 0.3 GiB in an hour, and 2.7 GiB at 10,000, unless a major
collection came first.

**The receive buffers in GHC's heap, since 2026-12-05.** The build of
`stack.yaml` links a copy of recv, the version of the snapshot, in
`vendor/` (0.1.3 until 2026-12-13, then 0.1.2, with the resolver of
haskoin-core; the measures below are of 0.1.3, with network 3.2.12.0).
It differs from the release in one function: it takes each block with
`mallocPlainForeignPtrBytes`, pinned in GHC's heap, where the collector
counts its 16 KiB. A block that dies before a
minor collection goes with it, with no finalizer to run. The blocks that
reach the old generation fill it, and the major collection comes when
they have doubled it: 247 and 252 times in a run of 5 minutes of
`/health` with 16 clients, where the recv of Hackage with the collection
every 10 seconds made 69 and 71. Through those 5 minutes, on testnet4
inside 4 cores and 8 GiB, in turn A B B A for the two builds that keep
the collection, then once each without it:

| recv | Collection every 10 seconds | Resident memory: idle, median, most | Answers a second |
|---|---|---|---|
| Of Hackage | yes | 149, 382, 605 MiB; 146, 378, 381 MiB | 297,736; 295,175 |
| The copy | yes | 150, 152, 152 MiB; 151, 152, 152 MiB | 301,547; 300,169 |
| Of Hackage | no | 150, 2,369, 2,899 MiB | 256,181; 223,000 to 287,000 in each 30 s |
| The copy | no | 156, 158, 158 MiB | 309,721 |

With the copy, the memory did not move from the idle server's, with or
without the collection, and the server gave 1.3 to 1.7 % more answers a
second than with the recv of Hackage. In points of 10 s, A B B A, of the
sync, `/health` and one transaction at 1, 4, 16 and 64 clients, the copy
gave as many answers a second, 0.6 % fewer to 1.7 % more, inside the
noise, and the same tail; the memory under `/health` fell from 249 to
350 MiB to 148 to 151 MiB, and stayed at 175 MiB under the sync. The 62
answers timed one at a time had the same bytes, and the two that looked
slower took no longer when timed 200 times. A pinned block of 16 KiB is a
large object, which GHC allocates under the lock of its storage manager:
once a block, so once for some 200 small requests.

The collection every 10 seconds stays: a build without this `stack.yaml`,
such as one of the package from Hackage with Cabal, links the recv of
Hackage. With the copy, the one run without the collection gave 3 % more
answers a second than the two with it: one run is too few to tell. The
copy goes when a release of recv has the fix, and the collection with it
(`vendor/README.md` says how). A fork of recv in a repository of its own,
named by commit in `stack.yaml`, was rejected: one more repository to
keep, for one function.

On mainnet, the collector copies the mempool layer, and almost nothing
else. A throwaway program measured one major collection on 2026-12-05,
inside 4 cores and 8 GB (`+RTS -N4`), over the index at height 978,084,
the tip layer that the follower made of the next 100 blocks from the
node's files, and mempool layers made of the transactions of the blocks
below, each with the outputs that it spends (`addTx`, as the follower of
the node does):

| Live data | Pause | Processor time | Copied |
|---|---|---|---|
| The index alone, 502 MB | 0.3 to 0.9 ms | 0.4 to 1.0 ms | 0.1 MB |
| With a tip layer of 100 blocks, 576 MB | 0.6 to 3.4 ms | 0.8 to 4.2 ms | 1.4 MB |
| With a mempool of 32,256 transactions, 615 MB | 5.8 to 7.4 ms | 18 to 22 ms | 39 MB |
| With a mempool of 150,000 transactions, 784 MB | 30 to 35 ms | 112 to 119 ms | 199 MB |

The tip layer is made of arrays without pointers, which GHC keeps as
large objects and does not copy: a tip of 243 blocks copied the same 1.4
MB. The mempool layer is made of maps of small objects, some 1.3 KB a
transaction; 32,256 transactions are what mainnet's mempool held when
the follower of the node was measured ("Measured on mainnet" of "The
mempool and the node"). A load makes more major collections than the one
every 10 seconds: what the answers in progress hold at a minor
collection fills the old generation. Under 8 threads that asked 100
whole transactions for 30 s, the library of 2026-12-05, which reads each
transaction in a thread of its own, made 131 major collections with
32,256 transactions in the mempool and 94 with 150,000, and the
collector took 20 and 26 % of the processor time. The same transactions
read one by one in each thread made 26, and the collector took 6 % (the
table of "Why the runtime keeps its default options, all but the
slice").

Two ways cut the pause, measured the same way. The non-moving collector
(`+RTS -xn`) paused 0.2 to 0.7 ms at both sizes, and the load gave 1 to
4 % fewer answers, but its heap held 1,579 MiB in place of 1,286 with
32,256 transactions, and 3,228 MiB in place of 1,982 with 150,000. The
mempool layer in a compact region (`GHC.Compact`), which the collector
does not copy, paused 1 to 5 ms with 32,256 transactions and 4 to 6 ms
with 150,000, and the load at 150,000 gave 551 answers a second in place
of 495; the region took 14 and 102 ms of one core to make (48 and 267
MB). A region is made once and not changed: the layer would have to be
made again into one now and then, the new transactions staying in the
heap until then. A region also refuses pinned bytes, which the mempool's
`Network` holds (its user agent and the scripts of its genesis
transaction): the region would hold the maps, not the network. Neither
is done: the pause of the mempool that mainnet holds is a few
milliseconds.

**Compression as Haskoin Store 3, since 2026-12-12.** Haskoin Store 3
compresses with the middleware `Warpy.Compression` of the package
warpy-server: zstd for a client whose `Accept-Encoding` weighs zstd as
much as gzip or more, else gzip, each at level 1, for every answer of
JSON of 860 bytes or more, as a stream, and `Vary: Accept-Encoding` on
every answer of JSON. The indexer runs the same middleware
(`Haskoin.Indexer.Web.Compress`): the rules and the bytes are the
store's by construction, with no copy of the rules to keep in step. Its
source is the commit that the store pins, with five changes of its
buffers and compressors that touch no rule and no byte ("The buffers and
the compressors of the middleware", below). What stays the indexer's
own:

- A client on the loopback gets every answer plain, headers and all,
  and never reaches the middleware: its path is the one of before.
- A request without `Accept-Encoding` gets the answer plain with `Vary`,
  without the middleware: what the middleware gives every answer of the
  routes. Through the middleware, such a client got 2 % fewer answers of
  `/health` a second, for 420 more bytes allocated an answer.
- A `HEAD` is shown to the middleware as a `GET`, so that it gets the
  headers of the `GET`, its coding included, as from the store, whose
  `autohead` of wai-extra runs outside its middleware. The middleware
  alone leaves a `HEAD` as it is.

The store's rules replaced three rules of the indexer's gzip: answers are
compressed from 860 bytes, where they were from 1 KiB; `Vary` goes on
the answers of JSON, which all the answers of the routes are; and zstd
is chosen when the client reads it. haskoin-wallet asks for gzip alone
and gets gzip, of the same bytes as before. The package brought
warpy-server, zstd (which compiles its own copy of the C library),
websockets, wai-websockets and wai-app-static to the build; Warp and
time-manager stay 3.4.17 and 0.4.2.

The processor time of the middleware for one answer, measured on
2026-12-12 with a release build, on the testnet4 index at block 165,880:
a throwaway program ran it on one core over the bytes of each answer,
and took the pieces as Warp sends them, in a process of its own for each
case, A B B A, the median of 5,001 answers (21 for the page). Other
builds ran on the machine.

| Answer | Plain | gzip before | gzip now | zstd |
|---|---|---|---|---|
| `/block/best?notx=true` | 507 B | plain, 0.29 µs | plain, 0.45 µs | plain, 0.56 µs |
| `/health` | 1,194 B | 549 B, 35 µs | 549 B, 7.6 µs | 576 B, 5.2 µs |
| 100 transactions of an address | 11,616 B | 4,631 B, 60 µs | 4,631 B, 32 µs | 3,673 B, 14 µs |
| 200,000 transactions of an address | 23,230,586 B | 8,982,889 B, 114 to 116 ms | 8,982,889 B, 114 ms | 7,104,339 B, 28 ms |

gzip has the bytes of before, zlib's level 1, and costs the same on the
page; on the smaller answers it costs a quarter to a half of before: the
middleware feeds zlib through streaming-commons, where the indexer
compressed with the lazy functions of the package zlib. An answer under
860 bytes to a client that asks for a coding costs 0.16 to 0.26 µs more:
the middleware reads every entry of `Accept-Encoding` with its weight,
and runs the answer into a buffer of 860 bytes to measure it. A client
on the loopback, and one of another machine that asks no coding, cost 0.08 to
0.14 µs on both sides.

Through HTTP, the same program served the routes of the index under
Warp on 4 cores, and the load tool asked from the address of another
interface of this machine (A B B A, 10 s a point; the first pass of the
new build was disturbed by other work and is left out):

| Workload | Plain | gzip before | gzip now | zstd |
|---|---|---|---|---|
| `/health`, 4 clients | 113,000 to 116,000 a second | 49,900 to 53,800 | 60,100 | 75,800 |
| 100 transactions of an address, 4 clients | 55,300 to 56,500 a second | 21,400 to 24,500 | 33,100 | 42,700 |
| 200,000 transactions of an address, 1 client | 47 to 48 ms | 159 to 160 ms | 159 ms | 72 ms |

A client on the loopback got 113,500 to 117,600 answers of `/health` a
second on both sides, and a client of another machine that asks no
coding 106,700 to 116,600 on both sides. The page of 200,000
transactions went through the middleware to a client that took each
piece at once, with a major collection every 8 pieces: the largest live
data stood 22.2 MiB above the idle program, the plain answer alone, in
gzip and in zstd as plain. The plain answer is in memory once.

**The buffers and the compressors of the middleware, since 2026-12-13.**
The build of `stack.yaml` links commit 4eb6fc9 of warpy-server, which
has five changes of `Warpy.Compression` that the indexer made first, in
a copy in `vendor/`. The store pinned b8ecab1 before them. A check of the indexer against the build
before the middleware (4b4f7f5) found two costs under a load from
another machine that asks a coding, on testnet4 inside 4 cores.

The first cost was memory. With 4 clients that asked `/health`, the
server held 176 to 194 MB with gzip and 207 to 216 MB with zstd, against
117 MB for the same load without a coding and 119 MB before the
middleware. It was a plateau, the same from 5 s to 60 s and with 16
clients, and the live data was the same 44 MB: the memory was free
blocks of GHC's heap that could not be used again, which the runtime
reports as lost to fragmentation (43 to 45 MiB with gzip, 120 to 135
with zstd, none without a coding). The middleware took large pinned
buffers for each compressed answer, however short: 132 kB for the output
of zstd, the size that zstd asks for a stream of any length; 32 kB for
the output of zlib, in streaming-commons; and 32 kB for the end of the
body, which is run into a buffer of 860 bytes, to know whether it is
short, and then into buffers of 32 kB. The small objects that survive a
minor collection land between such buffers, and the freed buffers do not
join again until a major collection. More major collections (`+RTS
-F1.2`) brought the memory back to 124 and 112 MB, which proves it; a
larger nursery (`-A16m`) made it worse, and the arenas of malloc had no
part (`MALLOC_ARENA_MAX=1`). With gzip, 30 MB more were dead compressors
of zlib, 270 kB each, which streaming-commons frees by a finalizer:
under the collector that does not move, which runs finalizers late, the
server reached 2.2 GB.

The second cost was time. The report of `/health` is 1,093 bytes in the
format of Haskoin Store 3, above the 860 bytes of the store's rule, so a
client of another machine that asks a coding gets it compressed, where
it got the 978 bytes of before plain. The coder alone takes 7.3 µs with
gzip and 4.2 µs with zstd for that body, on one core. An answer took 16
to 31 µs more than a plain one: the large buffers force a minor
collection for every 4 MiB of them (0.040 collections an answer with
zstd, against 0.003), zstd prepares 1.4 MB of tables for each new
compressor, and the 270 kB of a compressor of zlib, once freed, pass the
128 kB at which glibc gives the top of its heap back to the system, so
that the next answer faults the pages in again: 6.6 page faults and
15 µs of system time an answer, against 0.005 and 3.6 µs with that
threshold raised (`MALLOC_TRIM_THRESHOLD_`, as a probe).

The five changes, which warpy-server took as commits 1d2b12f, 4c009e4,
d559819, 7cf789c and 7c66a9d:

- **a.** The room for the output of zstd is the most that the body can
  compress to, when its length is known: 1,160 bytes for `/health`.
- **b.** One compressor of zstd is kept for each capability of the
  runtime, and started again for the next answer (`ZSTD_initCStream`).
- **c.** The compressor of gzip is called through the low level of
  streaming-commons, with a room sized for the body, and no finalizer.
- **d.** The buffers of a body double from 860 bytes to 32 kB.
- **e.** One compressor of gzip is kept for each capability, started
  again with `deflateReset`.

One life of the server for each, 4 clients of another address that ask
`/health` for 20 s: answers a second, resident anonymous memory, and the
MiB lost to fragmentation.

| warpy-server | gzip | zstd |
|---|---|---|
| None: the build before the middleware, which sent this body plain | 166,699; 119 MB; 1 | 176,385; 117 MB; 1 |
| Commit b8ecab1 | 92,919; 176 MB; 43 | 76,730; 210 MB; 130 |
| With a | 92,502; 176 MB; 44 | 86,597; 163 MB; 46 |
| With a, c and d | 79,357; 118 MB; 1 | 120,135; 119 MB; 0 |
| With a, b, c and d | 79,649; 118 MB; 1 | 153,670; 118 MB; 0 |
| With the five, as linked (4eb6fc9) | 139,040; 118 MB; 1 | 153,473; 118 MB; 0 |

Changes a, c and d bring the memory back to that of the build before the
middleware. Change c alone made gzip slower, since each answer then
frees its compressor at once, where the finalizers freed them in
batches; change e removes that cost, and b and e give 28 % and 75 % more
answers a second. With the transactions of an address, answers of 1 to
12 kB, the server held 167 MB with gzip and 184 MB with zstd, and holds
140 and 142 MB, against 139 MB before the middleware.

In turn A B B A, 10 s a point, from another address, the build before
the middleware against the build with the five changes (answers a
second):

| Workload | Clients | gzip: before, now | zstd: before (plain, it knew no zstd), now |
|---|---|---|---|
| `/health` | 4 | 167,838 (plain); 138,334 | 175,526; 153,356 |
| `/health` | 16 | 258,776 (plain); 193,269 | 287,366; 221,876 |
| 100 transactions | 4 | 792; 1,069 | 1,332; 1,468 |
| 100 balances | 4 | 2,527; 3,171 | 2,794; 3,282 |
| 100 balances | 16 | 2,404; 3,028 | 2,593; 3,091 |
| Transactions of an address | 4 | 20,899; 24,715 | 33,806; 29,717 |
| Transactions of an address | 16 | 22,472; 24,250 | 33,082; 29,366 |
| A page of 200,000 transactions | 1 | 6.20; 6.30 | 21.5; 13.6 |
| Largest resident memory, the page apart | | 157 to 161 MiB; 156 to 161 MiB | 137 to 160 MiB; 139 to 165 MiB |

With gzip, which haskoin-wallet asks, the memory is that of the build
before, and every workload is faster but `/health`, whose body that
build sent plain. Against commit b8ecab1, the five
changes give `/health` 34 and 37 % more answers a second with gzip
(102,871 to 137,814 with 4 clients, 142,045 to 194,329 with 16) and 58
and 84 % more with zstd (96,796 to 152,984, 120,371 to 220,975), and
leave the other workloads inside the noise (-1.2 to +2.5 %), with 155
to 162 MiB in place of 212 to 218 with gzip, and 140 to 165 in place of
231 to 247 with zstd. The page of 200,000 transactions held 355 to 390
MiB with gzip in each build, run by run.

What is left is the coder itself. A compressed `/health` is 659 bytes
on the wire with gzip and 669 with zstd, headers included, in place of
1,278, one packet either way, and costs 18 to 25 % of the answers a
second of the plain one (13 to 23 % with zstd). The rule of the store is
kept, so that the two servers answer alike: a `/health` left plain would
give 221,000 and 431,000 answers a second with 4 and 16 clients, and
would differ from the store on the wire. With zstd, the transactions of
an address and the page cost 11 to 37 % more than plain on this machine,
where the bytes travel for nothing: zstd is what the client asked, for a
link where the bytes cost.

No change touches a rule of the middleware or a byte of an answer: 84
answers from 126 bytes to 9.5 MB, asked with gzip and with zstd from
another address, were the same bytes on the wire before and after, but
the two of `/health`, which hold the time. The tests of warpy-server
pass at each change, with specs for the kept compressors: an answer
after one that failed in the middle of its stream decodes to its own
body, and 64 answers compressed in turns on 4 capabilities each decode
to their own. The kept compressors hold 1.4 MB (zstd) and 270 kB (gzip)
for each capability that has compressed an answer.

Three other ways were set aside. `-F1.2` in the runtime options of the
program brings the memory back too, but it makes two to three times more
major collections for every load, and each copies the tip layer and the
mempool. A coder of the indexer's own for a short body would write the
rules of the store a second time. And a higher trim threshold of malloc
(`mallopt`) would change how the whole program gives memory back, the
first build included. On 2026-12-13 warpy-server took the five changes
with the same code, and the build links its commit in place of the copy.

**Compression with gzip, from 2026-12-05 to 2026-12-12.** `hw` asks every question
with `Accept-Encoding: gzip`. The indexer then compressed an answer of
1 KiB or more for a client of another machine that asks for it, at level
1 of zlib, and gave a client on the loopback every answer plain
(`Haskoin.Indexer.Web.Compress`). haskoin-store 2 compressed every answer,
83 bytes included, for every client that asks, at level 1 too: its
answers in gzip have the bytes of zlib's level 1 (the page of 200,000
transactions of the busiest address: 8,982,889 bytes on both).

A throwaway program asked the indexer on testnet4 each request of the
sync of 250 wallets and of the other workloads of the load benchmark,
one at a time, and compressed each answer with the package zlib at the
levels 1, 3 and 6, five times each (twice above 1 MB), on a core of its
own, and took the median time. The sync, 13,877 answers of 68,978 bytes
on average:

| Level | Bytes an answer | Smaller by | Processor time an answer |
|---|---|---|---|
| none | 68,978 | | |
| 1 | 24,966 | 2.76 times | 385 µs |
| 3 | 24,682 | 2.79 times | 425 µs |
| 6 | 23,215 | 2.97 times | 844 µs |

By size, at level 1 (every workload; the time to deliver adds the
compression, the sending at the rate of the link, and the decompression
by the client, in series, with no latency):

| Size of the answer | Answers | Smaller by | Compression | Faster to deliver on a link below | Plain against gzip at 10 Mbit/s | At 100 Mbit/s |
|---|---|---|---|---|---|---|
| 0 to 256 B | 7,152 | 1.27 times | 14 µs | 22 Mbit/s | 0.16 and 0.15 ms | 0.016 and 0.029 ms |
| 256 to 512 B | 941 | 1.63 times | 24 µs | 53 Mbit/s | 0.37 and 0.26 ms | 0.037 and 0.050 ms |
| 512 B to 1 KiB | 649 | 1.96 to 2.00 times | 14 to 26 µs | 125 to 146 Mbit/s | 0.51 to 0.75 and 0.28 to 0.40 ms | 0.051 to 0.075 and 0.044 to 0.068 ms |
| 1 to 2 KiB | 384 | 2.22 to 2.31 times | 18 to 19 µs | 236 to 321 Mbit/s | 0.97 to 1.39 and 0.46 to 0.63 ms | 0.097 to 0.139 and 0.066 to 0.085 ms |
| 2 to 16 KiB | 3,060 | 2.57 to 2.71 times | 25 to 77 µs | 439 to 582 Mbit/s | 2.2 to 9.8 and 0.83 to 3.9 ms | 0.22 to 0.98 and 0.11 to 0.48 ms |
| 16 KiB to 1 MiB | 1,648 | 3.04 to 3.44 times | 0.17 to 3.0 ms | 797 to 996 Mbit/s | 34 to 483 and 10 to 163 ms | 3.4 to 48 and 1.2 to 20 ms |
| 1 MiB and more | 324 | 2.77 to 4.91 times | 10 to 112 ms | 690 to 1,556 Mbit/s | 1.5 to 31 and 0.56 to 6.4 s | 0.15 to 3.1 and 0.07 to 0.78 s |

On answers of 4 KiB or more, level 1 compressed 160 to 340 MB a second,
and level 6 80 to 140. Level 6 arrives sooner than level 1 only on a
link slower than some 30 Mbit/s, for 2.2 times the processor time, which
the server takes from every other answer; level 3 gave 1 % fewer bytes
for 10 % more time. Below 1 KiB an answer shrinks 2 times at most, and
compression costs it 14 to 26 µs, one to two times the processor time of
a whole answer of `/health` (282,000 a second on 4 cores: 14 µs each):
it arrives sooner only on a link slower than 22 to 146 Mbit/s, by at
most 0.35 ms at 10 Mbit/s. Those answers are 63 % of the answers of the
sync and 0.25 % of its bytes. Each compression sets up zlib anew, with
256 KiB of state by its documentation: the time of a small answer hardly
grows with its size, from 14 µs for 205 bytes to 25 µs for 2.7 KiB.

The proofs, on 2026-12-05, inside 4 cores and 8 GiB, between the
indexer without compression and the same with it, each point run twice
on each side (A B B A). A client of another machine was the load tool
on the address of another interface of this machine, connecting to
`127.0.0.1`: the server sees a client that is not on the loopback.

- A client on the loopback, without gzip (the sync of a wallet at 1 to
  64 clients, `/health`, 1 and 100 full transactions, 100 balances, the
  history of an address, 100 unspent outputs) and with gzip (the sync):
  every answer of the same size on both sides, and the answers a second
  and the processor time an answer the same within the noise (the sync:
  -0.5 to +1.0 %).
- A client of another machine without gzip: every answer of the sync of
  the same size, the answers a second and the processor time the same
  within the noise (-0.2 to -0.6 %, +0.4 to +0.7 %).
- A client of another machine with gzip: every answer of every workload,
  opened, has the bytes of the plain answer; of the 13,877 answers of
  the sync, the 5,186 of 1 KiB or more are compressed, the others plain,
  and the sync sends 347 MB instead of 957. With no limit on the rate of
  the link, the server pays for it:

| Workload | Processor time an answer | Answers a second, 4 clients or more | Bytes |
|---|---|---|---|
| The sync of a wallet | 2.00 ms instead of 1.62 (+23 %) | 1,566 to 1,595 instead of 1,967 to 1,986 (-19 to -21 %) | 2.76 times fewer |
| 100 full transactions | +17 to 18 % | -16 % | 2.81 times fewer |
| 100 balances | +6 to 9 % | -5.5 to -8 % | 2.68 times fewer |
| 100 unspent outputs | +23 to 24 % | -20 to -21 % | 4.98 times fewer |

haskoin-store loses 24 % of its answers of the sync a second to
compression, on this machine. Through a link of limited rate (a proxy in
user space that delays the bytes to the rate, with no latency of its
own), one client at a time:

| Rate | Answer | Plain | In gzip |
|---|---|---|---|
| 10 Mbit/s | The sync of 5 wallets, 281 answers | 16.6 s | 6.3 s |
| 10 Mbit/s | 100 full transactions | 156 ms | 60 ms |
| 10 Mbit/s | 200,000 transactions of an address | 18.7 s | 7.2 s |
| 100 Mbit/s | The sync of 5 wallets | 1.81 s | 0.79 s |
| 100 Mbit/s | 100 full transactions | 19 ms | 9 ms |
| 100 Mbit/s | 200,000 transactions of an address | 1.92 s | 0.77 s |
| 100 Mbit/s | 200,000 unspent outputs of an address | 4.97 s | 0.95 s |
| 1,000 Mbit/s | The sync of 5 wallets | 0.36 s | 0.33 s |
| 1,000 Mbit/s | 100 full transactions | 5 ms | 5 ms |
| 1,000 Mbit/s | 200,000 transactions of an address | 0.25 s | 0.17 s |
| 1,000 Mbit/s | 200,000 unspent outputs of an address | 0.68 s | 0.35 s |

At 1,000 Mbit/s the page of 200,000 transactions arrives sooner than the
time to compress it and send it one after the other (0.11 s and 0.07
s): compression runs while the first pieces are on the link.

The page of 200,000 unspent outputs, 59.4 MB, went once to one client
through a link of 10 Mbit/s, and the server printed the live data of
its heap after each collection (`+RTS -S`). Plain, the live data stood
52 MiB above the idle server 0.6 s after the question, and fell at the
rate of the link as the bytes left: 20 MiB at 27 s, 8 MiB at 38 s. In
gzip, it stood 16 MiB above the idle server at 0.9 s, 6 MiB at 2.3 s,
and nothing at 3.6 s, while the client still received until 7.9 s:
compression reads the plain answer a piece at a time as the socket
takes the compressed pieces, and frees it as it goes, and the rest of
the 9.5 MB waited in the buffers of the sockets. No collection saw both
copies whole. The most resident memory was 214 MiB in both cases.
