# Reading through REST

Wallet mode reads the blocks, and the outputs that they spend, through
the REST interface of its node only, also from a node that keeps its
blocks: one way to build a wallet index, whatever the node. It reads no
file of the node, whose formats are not public and which a pruned node
deletes. The whole index keeps reading the files ("The first build").
Once the bytes are in memory, both modes read them with the same code:
the scanner of the first build gives the ids and the places, and its
address key function in C (`outputKey` of `Kernel.ScanRecords` binds it)
gives the address key of each script.

The code is in four modules, which the follower of wallet mode and its
routes call: `Node.Rest.Client` (HTTP), `Node.Rest` (the calls and the
formats of their answers), `Wallet.Rest.Block` (a block and its spent
outputs, checked) and `Wallet.Rest.Range` (the blocks from a height on,
in order).

**The calls.** The node serves REST on the port of its RPC, with no
password, when it runs with `-rest=1`; with `-rest=0`, its default, every
path answers 404 with no words, which `restIsOff` tells apart. Wallet
mode asks, in binary form:

| Path | Answer |
|---|---|
| `/rest/chaininfo.json` | the height and the best block of the node's chain, and its prune height |
| `/rest/blockhashbyheight/H.bin` | the hash of the block at a height (Bitcoin Cash Node since 29.2.0) |
| `/rest/block/HASH.bin` | the bytes of the block |
| `/rest/spenttxouts/HASH.bin` | the output that each input of the block spends (Bitcoin Cash Node since 29.1.0) |
| `/rest/headers/1/HASH.bin` | the header, or nothing for a block out of the node's chain |
| `/rest/tx/TXID.bin` | a transaction of the mempool (of the chain too with `-txindex`) |
| `/rest/getutxos/TXID-N/….bin` | up to 15 outputs that the chain has not spent, without the mempool |

The spent outputs are not in the form of the undo files: for each
transaction, coinbase included, the count of its spent outputs, then each
as in a transaction, an amount of 8 bytes and the script field with its
length (`test/data/rest/README.md`). No height, nothing compressed, and
the token prefix of Bitcoin Cash inside the script field, as in a
transaction. So the scanner of the undo files does not read them, and
`spentOutputs` of `Wallet.Rest.Block` does. Both nodes answer 404 with a
line of words for what they do not have, and 503 while they start; the
words are kept in the failure.

**The checks.** Nothing proves that the bytes of an answer are those of
the block asked. A confused node, or a bug of the indexer, would give
wrong answers forever, so `checkBlock` refuses, each with its own failure:

- a header whose double SHA-256 is not the hash asked;
- a block that the scanner refuses, as it is;
- ids whose merkle root is not the one of the header: every byte that an
  id covers is then the one that the header commits to;
- spent outputs of another count of transactions than the block has, a
  transaction with another count of spent outputs than it has inputs (0
  for the coinbase), or bytes after them.

`readRange` checks that each block names the block before it. The spent
outputs are trusted as the whole index trusts the undo files: no hash
covers them, but the counts refuse a list that is shifted or cut.

**The walk.** Once the scanner has the places of the transactions,
`checkSpent` walks the block and its spent outputs: the place, the amount
and the address key of each output, and the place of the outpoint of each
input with the output that it spends. The walk is in C
(`cbits/haskoin_indexer_walk.c`), three calls a block: the form of the
spent outputs, which gives their counts; the block, into arrays of the
size that the scan and those counts give; the spent outputs, into the
same array of inputs. It allocates nothing for each output, and tests each
bound before it reads, also on bytes that do not match their scan. The
walk in Haskell that it replaced, `Wallet.Rest.Reference`, stays as its
definition: the specs compare both, byte for byte, on the blocks of both
fixtures, on blocks made at random, on both damaged at each byte, and on
the bytes of each fixture block with the scan of another; the same
records, or the same refusal with the same words. Records closer than an
output are refused before any write: a defect of the caller, which the
binding raises as an error, since no answer of the node causes it. A record keeps a
place in 32 bits, so spent outputs of 4 GiB or more are refused: wallet
mode would stop at such a block, not keep a wrong place. It refuses them
before it reads them: the bound of the answer, which follows from the
inputs of the block, never passes 4 GiB less one byte. The 780,000
inputs of a block of 32 MB reach that only if they spend 5,500 bytes
each on average; the spent outputs of both chains are a sixth of the
bytes of their blocks (below).

**The client.** HTTP/1.1 GET on a connection that stays open from one
request to the next: three requests a block, a million blocks, would
otherwise be three million connections. The nodes close a connection
idle for 30 s (`-rpcservertimeout`): a request whose connection ended
before any byte of its answer is sent again once, on a new connection.
The body goes into one buffer of the size of its `Content-Length`,
straight from the socket, so a block is never copied; a body above what
the request takes is refused before any memory is taken for it. A block
may have 256 MiB, eight times the 32 MB of Bitcoin Cash today. Its spent
outputs are asked once the block is checked, and may have 10,300 bytes
for each of its inputs (`largestSpent`): a spent script has 10,000 bytes
at most, and one bound for all blocks would be too low for a block of
Bitcoin Cash of 32 MB, whose inputs can spend 7.8 GB. Every wait has a
bound (60 s). The
failures are kinds that a caller can act on: not found, busy, another
status, unreachable, closed, cut short, too large, timed out, unreadable.
No library: `http-client`, which the RPC uses, gives a body in pieces to
join, and keeps its connections open until the collector finds them,
while Bitcoin Cash Node waits for every open connection before it stops:
the indexer must close them first (`closeConnection`).

**A range.** `readRange` reads the blocks from a height with one thread
for each connection, each taking the next height, and gives them to an
action in the order of the heights. The action runs in a thread of its
own while the caller waits, and the reading ends and joins it, with the
readers, on every way out. A thread takes a height only within
a window as wide as the count of connections above the block that the
action takes next: with K connections, at most K blocks wait in memory
besides the one that the action has, whatever the speed of the action.
The threads also check the blocks, on as many cores, and apply a
function of the caller to each block, whose result they evaluate whole
before the action gets it beside the block. The follower of wallet mode
makes there what depends on the block alone: the sorted ids of its
transactions and its sorted key sets ("The tip layer"), with the sort
kernel of the first build. Its thread of the steps, the limit of a
first sync (below), then only inserts the ids and writes the key sets.
The function is not part of the checks of a block, which also serve
the reads of one block of the tip layer again: those sort nothing that
they would drop. The reading stops
at the first height that it cannot give, with the position to go on
from and why:

- `AtTip`: the node has no block there yet, and its chain still holds
  the block given last;
- `Pruned` or `Missing`: a 404 below or above the prune height of
  `chaininfo`, with the node's words; that is as far as the node tells
  a deleted block from one that it never had;
- `Reorganised`: the block there does not name the block given before it,
  also when read again, and the node's chain no longer holds that block,
  or the chain now ends below without it;
- `PreviousDiffers`: the same, while the node's chain still holds the
  block given before: the node contradicts itself;
- `Stopped`: a request failed, or a block was refused.

What to do then, wait, go back, stop, is the caller's.

**The mempool.** `spentCoins` finds the outputs that a transaction of
the mempool spends: those that the chain has not spent with
`/rest/getutxos`, then the others in their transactions with `/rest/tx`,
which looks in the mempool first. Both are needed: after a
reorganisation, a child in the mempool spends an output of a transaction
that came back to the mempool, which the chain no longer has.

**The tests.** The REST answers of both regtest fixtures were recorded
from scratch nodes of Bitcoin Core 32.1 and Bitcoin Cash Node 29.2.0
started on copies of their block files (`test/data/rest`, 94 KB). A node
in the test process (Warp) serves them, and a test may change what it
holds between two requests, cut an answer, close a connection or keep
silent. Read through it, every block of both chains gives the ids, the
key and amount of every output with an address, the count and sum of all
outputs, and the key and amount of every spent output, that the scan of
the whole index gives from the block and undo files.

**The speed.** Measured on 2026-12-07, the release build on 24 cores,
the node on the same machine, each run alone on a quiet machine (a
load of one minute of 0.4 to 2.9). Each connection works on one block
at a time: the hash of the height, the block and its checks, then its
spent outputs and theirs. The reader held 112 to 377 MB of resident
memory in every run. On mainnet, 500 blocks from each
height, read a second time (the first read, partly from the drive, took
up to 42 % longer):

| 500 blocks from | MB, with spent outputs | 8 connections | 4 | 1 |
|---|---|---|---|---|
| Bitcoin 500,000 | 609 | 1,237 MB/s | 739 | 208 |
| Bitcoin 781,893, the heaviest 500 | 1,266 | 2,062 MB/s | 1,304 | 412 |
| Bitcoin 977,500 | 948 | 1,312 MB/s | 754 | 198 |
| Bitcoin Cash 500,000 | 46 | 402 MB/s | 291 | 82 |
| Bitcoin Cash 512,572, the heaviest 500 | 1,665 | 1,109 MB/s | 668 | 235 |
| Bitcoin Cash 977,500 | 69 | 486 MB/s | 345 | 102 |

The whole testnet4 chains, from the page cache: Bitcoin Core, 165,193
blocks and 13.8 GB, in 25.5 s with 8 connections (6,480 blocks a
second), 42.2 s with 4, 77.1 s with 2, 160.2 s with 1; Bitcoin Cash
Node, 335,516 blocks of 0.9 kB on average, in 10.5 s with 8 connections
(31,887 blocks a second) and 245.4 s with 1. On both mainnets, the 500
blocks from 500,000 and from 977,500 gave the counts of outputs and
inputs that the whole index has for them.

The processor time of the reader follows the outputs and the inputs
more than the bytes: about 350 ns for each output or input (the address
keys, the arrays), 0.56 ns for each byte (the scanner and its SHA-256),
and 80 µs for each block. That was the walk in Haskell. The walk in C,
measured on 2026-12-12 alone on one core of the development machine with
the release options, on 16 blocks of Bitcoin mainnet from heights
478,000 to 895,003: 0.65 ms a block and 48 ns for each output or input,
where the walk in Haskell took 1.47 ms and 108 ns, with 9 to 17 MB
allocated for each block against 0.4 to 0.8 MB, the arrays of the
answer. The address keys take 36 ns of the 48: one SHA-256 of each
script, so a faster walk needs a faster hash. In the program, with 6
readers on 4 cores and timers around each step, the check of the spent
outputs of a block took 3.9 ms of a reader's time on blocks 857,000 to
899,000 with the walk in Haskell and 1.2 ms with the walk in C, the
pauses of the collector included. The node takes 30 to 70 % of that. With one
connection, large blocks keep the reader's thread busy all the time,
and small ones leave it waiting for the node: 730 µs a block on the
testnet4 of Bitcoin Cash Node, for three requests and 200 µs of
checks. With 8 connections the reader takes 2 to 5 cores and the node 1
to 1.7: no side fills the processors, each connection waits for the
node, then checks, in turn. More connections would read faster, up to
the 16 requests that both nodes serve at once by default
(`-rpcthreads`).

A whole first sync, the reading alone: Bitcoin has 787 GB of blocks,
about 118 GB of spent outputs (33 bytes an input), 4.04 billion outputs
and 3.58 billion inputs, so about 3,200 s of the reader's processor: 12
to 16 minutes with 8 connections, 1.2 to 1.4 hours with one. Bitcoin
Cash has 218 GB of blocks, about 35 GB of spent outputs, 1.16 billion
outputs and 1.03 billion inputs, about 1,000 s of the processor: 5 to 7
minutes with 8 connections, 25 to 30 with one. What wallet mode does
with each block comes on top: the sorts of its ids and key sets in the
readers, the rest in the thread of the action.

That thread was the limit of a first sync. On Bitcoin mainnet, a whole
first sync of 7608faf, which read with 4 connections and did all the
work of a block in that thread, took 4,513 s: 199 MB of the node's files
a second. The program took 1.26 cores on average and the node almost
none; the readers alone would read the chain in 12 to 16 minutes. Three
changes then took work out of that thread: the readers sort the ids and
the key sets of each block, a fold takes 432 blocks while the index is
far behind the node, and a worker writes the merges of the seen set
beside it. With them and 6 connections, the same sync took 2,511 s:
358 MB of the node's files a second, with 2.02 cores on average
("Checked on mainnet"). What that thread still did for each block was
mostly the match of the block's keys against the window: about 1.5 ms
of the 3.4 ms of a block on blocks 856,000 to 897,000. A kernel in C now
asks the keys of the whole block first ("The tip layer", "The match of a
block"): 42 to 79 µs a late block in place of 358 to 716 µs in a program
apart, and 144 to 251 µs in place of 747 to 1,489 µs with the block out
of the cache of the processor. With that kernel and the walk of a block
in C ("Reading through REST"), the same sync took 2,111 s on 2026-12-12:
426 MB of the node's files a second, with 1.70 cores on average.

Each of the two kernels was timed on blocks 857,000 to 899,000, with 4
cores, 6 connections and timers around each step, twice each in the
order before, walk, both, both, walk, before:

| | Before (de968d2) | The walk in C | The walk and the match in C |
|---|---|---|---|
| A block | 3.27 and 3.39 ms | 2.86 and 3.02 ms | 2.61 and 2.77 ms |
| Processor time of the program | 418 and 402 s | 326 and 306 s | 274 and 258 s |
| The check of the spent outputs, in the readers | 162 and 156 s | 49 and 47 s | 46 and 43 s |
| The passes of the blocks, in the thread of the action | 64 and 62 s | 58 and 55 s | 14.5 and 13.5 s |
| That thread waits for a block | 20 and 20 s | 8 and 7 s | 37 and 35 s |
| The folds | 34 and 37 s | 39 and 42 s | 39 and 42 s |

The processor time fell by a third and a block by a fifth: the thread
of the action no longer limits the sync alone. With both kernels it
waits for a block a third of the 105 s of the stretch, and the folds
take 40 s more, about 0.4 s each: about half of that is the fold of the
store, and most of the rest the wait for a merge step of the seen set. Of the time that the readers work,
almost two thirds is the wait for the node's two answers of each block.
The memory of the program did not change in that stretch (445 to 483 MB
written at most in each of the six runs).

A fold then stopped waiting for the merge step of the seen set that the
worker writes: a step takes the name of its file and the number of its
run when it is planned, and a fold commits beside it ("The seen set").
The same stretch, with 4 cores, 6 connections and the timers, twice each
in the order before, after, after, before:

| | Before (6d0e3f6) | A fold beside a merge step (478cf23) |
|---|---|---|
| A block | 2.55 and 2.77 ms | 2.24 and 2.32 ms |
| The folds | 38 and 41 s | 24 and 25 s |
| Of which the wait for the step in flight | 15.9 and 16.0 s | 1.3 and 1.5 s |
| The thread of the action waits for a block | 37 and 35 s | 36 and 36 s |
| Largest resident memory | 652 and 644 MB | 681 and 673 MB |

The whole sync then took 1,712 s on 2026-12-12 (d01dec3): 526 MB of the
node's files a second, with 2.10 cores on average ("Checked on
mainnet"). That is a fifth less than 2,111 s, where the late blocks gave
a tenth: the gain is larger on the earlier chain, and the sync was at
block 601,011 after 600 s, against 536,090 before. The processor time
of the sync did not change (3,600 s against 3,588 s): the same work is
done in less time, since the thread of the action no longer waits.

Three more changes of 2026-12-12 took a fifth of that away, each timed
by whole syncs of the release build (the first of the two runs of the
last one was made before the last small changes of its review):

| Build | First sync | Processor | Resident at most |
|---|---|---|---|
| d01dec3 | 1,712 s | 3,600 s | 887 MB |
| The fingerprints merged as words of 64 bits (ddad7e9) | 1,518 s | 2,870 s | 941 MB |
| The files of a fold synced together (e2d875c) | 1,421 s | 2,980 s | 868 MB |
| The runs of a fold written at the same time (f5048f5), two runs | 1,361 and 1,351 s | 2,928 and 2,928 s | 852 and 950 MB |

Timers in a whole sync of 478cf23 (1,695 s, 2,282 folds) showed where
the time was. A merge step of the seen set took 1,135 ms, 59 % of it in
the merge of the fingerprints: the worker could not keep up, so the
thread of the action wrote steps itself for 216 s. With the fingerprints
merged as words ("The seen set"), a step takes 431 ms, the worker 766 s
where it took 1,273 s, and the thread of the action writes steps for
18 s. A fold synced each of its small files alone, 81 ms a fold and
182 s in all, and syncs all its files together now ("The fold and the
journal"). The runs of the seen set of a fold were sorted and coded one
after the other, some 210 s of the thread of the action, and are now
written in threads ("The seen set"): 60 s less, and as much with the
program held inside 4 processors, 1,381 s against 1,441 s. The largest
resident memory moves more from one run to the next than with these
changes: 852 to 950 MB in the three runs of the last two builds, 966
and 976 MB inside 4 processors. The sync now reads 666 MB of the node's
files a second, with 2.16 cores on average. Of the 1,515 s of a sync
with the timers and the words of 64 bits, the thread of the action
waited for a block 570 s and connected the blocks 446 s, and the readers
spent most of their time in the wait for the node's answers.

The program reads with 6 connections. Since the sorts of each block
moved into the readers, they are the limit between two folds: on blocks
856,000 to 897,000 the thread of the action waited for a block 28 % of the
time with 4 connections and 10 % with 6, and a block took 4.2 to 4.3 ms
with 4 and 3.9 ms with 6 (4 cores, release build). Two more blocks then
wait in memory, and the peak of the memory that the program wrote rose from
389 MB to 445 MB in that stretch. With 8 connections the processor, with
the 4 cores that `--cores` gives by default, was then the limit first.
Since the walk and the match of a block are in C, the program takes a
third less of the processor, and 8 connections read that stretch faster
than 6: 2.41 and 2.56 ms a block against 2.61 and 2.78 ms (6d0e3f6, in
the order 6, 8, 8, 6), with the same memory written, 459 to 483 MB at
most. Whole syncs do not show that gain. With 8 connections the sync of
7140dd8 took 2,022 s against 2,111 s with 6, and the sync of d01dec3,
whose folds no longer wait for a merge step, 1,691 s against 1,712 s:
21 s less, 1 %, which one run of each cannot tell from chance, for a
largest resident memory of 992 MB against 887 MB. On the late blocks
alone 8 connections stay faster (2.09 and 2.06 ms a block against 2.24
and 2.32 ms with 478cf23), but most of a first sync is not there. The
program still reads with 6.
6 is well below the 16 requests that a node serves at once, and the
follower makes its RPC calls one at a time, so they find a free thread.
