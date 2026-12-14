# The first build

The first build has five steps. Steps 3 and 5 need only the files of step
2, so their order is free: the build runs step 3 first, so that the spend
records, 71.6 GB on mainnet, are deleted before step 5 writes its file.
Each step plans with the whole memory of the build, so the steps run one
after the other. "The build as one run" below says how they are joined.

**Step 1: map the chain (seconds).** Read the key of `blocks/xor.dat`, or
take a key of zeros, which masks nothing, when the node has none, as
Bitcoin Cash Node. Walk each `rev` file from record to record and read
only the count of entries of each undo record, 17 bytes. Then walk each `blk` file the same way and read
only the 80-byte header and the count of transactions of each block, 97
bytes. The undo files come first because the node can write during the
walk: every undo record that was seen then belongs to a block that is seen
after it. Link the headers by their previous hash, and give each block its
undo record (edge case 4). The node's best block, asked by RPC, names the
main chain. Without that answer, the main chain is the chain with the most
work among the chains whose every block but the first has an undo record:
on a node that is syncing, it ends at the last block that the node
connected. Check that the chain is the one of the network, at the heights
where the chains split (edge case 24): before any step reads a block. Number
the blocks, then number the transactions with the counts.

On a mainnet node at height 978,160, with 5,894 block files, the map takes
1.9 seconds and 0.63 GB of memory with 24 cores, and 1.3 seconds and 0.53
GB with 4 cores. The node had completed its sync and the files were in the
page cache of the system: when they are not, the drive decides the time.
Each read then waits for the drive, so the time depends on the files
walked at once, and not on the cores. With none of the files in the cache
(height 978,278), the map took 28 seconds with 4 files at once, 14 to 15
with 8, 6 with 24, 3.8 to 3.9 with 64 and 3.2 to 4.2 with 128, on 24
cores and inside 4 cores alike. So the map walks 64 files at once on
every machine (`BlocksFolder.walksAtOnce`), and so does the start of the
follower. It walked as many files as the build had cores, which made the
map 28 seconds inside 4 cores.
The map holds no value for a block. A block is a row of a few arrays, 260
bytes for each block, which the garbage collector does not copy. The first
version kept a value for each block in maps by hash, and took 25 seconds
and 3.5 GB on the same node.

**Step 2: scan (the long step).** One task for each file number N reads
`blk N` and `rev N` whole, on all cores. For each block of the main chain in
the file, the scanner finds the limits of each transaction without building
a value for it, and computes its id. It writes:

- the two fields of each transaction, at their final place in `txs.dat`;
- the whole id of each transaction, at its final place in `ids.dat`;
- the first 8 bytes of each transaction id, in a temporary flat file by
  transaction number, `txids.dat`. Steps 3 and 5 read these 12 GB, and
  not the 48 GB of the table of ids: step 5 reads them two to six
  times;
- for each input, a spend record of 22 bytes: the height of the block that
  made the output it spends, the first 8 bytes of the id of the transaction
  that made it, the output index, the number of the spending transaction
  and the index of the input in it. Spend records go to bucket files by
  range of height;
- for each output with an address, a funding record of 28 bytes: address
  key, transaction number, position of the output among the outputs of its
  block, amount. On Bitcoin Cash, the amount of an output that holds
  tokens has bit 62 set (edge case 11). For each input that spends an
  output with an address, a history record of 16 bytes: address key and
  transaction number. Both go to bucket files by the first bits of the
  address key;
- the totals of each block, for `blocks.dat`, in a temporary flat file by
  height;
- for each group of 16 undo entries of a block, where it starts and the
  CRC-32C of its bytes, at its final place in `undo-groups.dat`. The
  scanner computes the CRC as it steps over the entries, once the
  checksum of the undo record is proven, so it covers bytes that the
  node's checksum proved.

The script and the amount of a spent output come from the undo record, in
the order of the inputs. No lookup is needed, so each file is independent of
the others.

A funding record holds the position of its output in the block and not its
index in the transaction. With the first output number of the block, which
the table of blocks holds, the position gives the output number. So step 4
finds the bit of an output with no read of `txs.dat`, which is 12 GB and
does not fit in the memory of a small machine. The numbers of a record of a
bucket file have their most significant byte first, so that the first bytes
of a record are a sort key as they are.

The scanner fills arrays, and a fourth small kernel in C, the router,
copies each record of an array to the buffer of its bucket. A full buffer is
appended to the file of its bucket with one write. Each bucket has one
file, which every task appends to. Readers load block files ahead of the
scans, so that no core waits for the drive.

The step writes a marker last, after its files are on the drive: the tip of
the chain, the counts, the ranges of height, and the count of records of
each bucket file. A run that finds the marker of the same tip does nothing.
Any other run deletes the files of step 2 and starts the step again.

**Step 3: spenders.** An input names the transaction it spends by id, and
`spenders.dat` needs its number. A lookup for each of 3.58 billion inputs is
the usual bottleneck of an indexer. The undo data removes this lookup, as it
removed the lookup of the spent outputs in step 2: the undo record of an
input gives the height of the block that made the spent output. So the spend
records are grouped by range of height, and the step has one task for each
range. The outputs of a range are one part of `spenders.dat`. In a build
of mainnet on 24 cores in 192 ranges, the largest task held 386 MB, 318
MB when `spenders.dat` had 4 bytes for each output, before 2026-12-05.

A task loads the starts of the ids of the transactions of its range, and
puts them in an index in memory. Then it reads its spend records in pieces.
For each record, it finds the transaction with that start of id in the
block of that height, computes the place of the output, and writes the
number of the spender and the index of its input there. It builds its
part of `spenders.dat` in memory and writes it in one piece. The index
and this join are a kernel in C. The index holds every transaction of
the range, whatever its place in its block, so the order of a block
needs no rule: a block of Bitcoin Cash, whose transactions are in the
order of their ids since November 2018, can spend an output of a
transaction that comes after the spender (edge case 8).

The step also sets one bit for each unspent output. The bits are in memory
during the step (0.5 GB for mainnet), and the step saves them to a temporary
file for step 4. Tasks of two ranges can share a byte of the bits at their
border: a task writes the bytes that are all its own with no lock, and the
few bits at its borders under a lock.

Every spend record is checked, because a wrong undo record that the scanner
could not detect shows here. The step stops the build, with a message that
names the spend, on a record whose block holds no transaction with that
start of id, whose transaction has no such output, or whose output has a
spender already.

The step writes `blocks.dat` too, from the map of the chain and the totals
of step 2. The first transaction number and the first output number of a
block are the sums of the counts of the blocks before it, and they are
known only when step 2 is complete.

Steps 3 to 5 continue the build of the tip that the marker of step 2 names.
The node gets a new block about every ten minutes, and a build takes
minutes: a later step that took the best chain of the moment would not fit
the files of step 2. The blocks above that tip are not read. The indexer
follows them when the build is complete.

**Step 4: addresses.** The step has one task for each bucket of address
keys of step 2. A task loads the funding records and the history records
of its bucket, marks the funding records whose output is unspent, sorts
both kinds with the sort kernel, and writes one record for each address.
The buckets are in key order, so the file is the records of the buckets
one after the other.

The mark comes before the sort. A funding record names its output by
transaction number and position in its block, and the bit of step 3 is by
output number. Before the sort, the records are in the order of the scan,
so the block of a record is the block of the record before it or one near
it, and the bits are near each other. A small kernel in C sets the top bit
of the amount of each record whose output is unspent, in 8 ns a record.

The records are encoded in Haskell, in a buffer, with no value for each
record: 16 ns for a record of step 2. The size of the records of a bucket
is known only when they are encoded. So the tasks pass a turn in bucket
order: in its turn a task learns its place in the file and adds its
entries to the table of first keys, then it passes the turn and writes its
records itself. No thread writes for the others. The file and its table
are the same bytes on every machine.

A task takes the memory of its two files, and half as much for its
records, from the memory of the step. Over the whole chain the buckets are
fairly even, and the largest needs 1.0 GB. A bucket that needs more than
the memory of the step is refused before any file is written: with a
budget of 5 GB, that is a bucket of 2.9 GB of records, 4 times the largest
of mainnet. On 300 block files of 2026 alone, one address had 6.0 of the
192.5 million funding records, so a part of the chain can be less even
than the whole. The largest address of mainnet has 7.9 million funding
records, and the largest record has 28 MB.

Step 4 runs after steps 3 and 5: it needs the bits of step 3, and from
step 5 the transactions that share the first 8 bytes of their id (edge
case 6).

**Step 5: transaction ids.** The step reads `txids.dat` of step 2, which
holds the first 8 bytes of the id of each transaction, and writes the
`txids` file and its table of first keys. The records go to buckets by the
first bits of the id, and a bucket holds about 64 MB: 267 buckets for
mainnet. The ids are hashes, so the buckets are equal within 0.3%.

The step writes no temporary file. A first pass over `txids.dat` counts the
records of each bucket, so the place of every bucket in the file is known
before it is sorted. Then, for each group of buckets that fits in the
memory of the step, a pass reads `txids.dat` again and writes each record
of the group at its place in one array. The threads sort the buckets of
the group and write each at its place in the file. A machine with much
memory has one group and reads `txids.dat` twice (24 GB). A machine with 8
GB has three groups and reads it four times (48 GB). Bucket files would
cost 18 GB of writes and as many reads, and writes are the slower of the
two. Two small loops in C count the records and make them.

The file is the same bytes on every machine, whatever its processors and
its memory. Each bucket starts a block of the file, so the table of first
keys depends on the count of buckets, and that count depends on the count
of transactions only. A group holds two buckets at least, 128 MB, even
when the memory of the step is smaller: the step is then above its budget
by the difference. The alternative, smaller buckets for a smaller budget,
gave a file that differs from one machine to another, and millions of
buckets for a budget near zero.

**What the build takes from the machine.** The sizes above (about 500 ranges
of height, buckets of about 170 MB) are examples for a machine with much
memory. The build computes them: it runs as many tasks at once as the system
has processors, unless an option says otherwise, and it chooses the count of
ranges and of buckets so that the tasks that run at once fit in the memory
it may use. More buckets make each of them smaller, at no other cost than
more open files. A task of step 2 needs one block file and its undo file
(about 150 MB together) and its buffers, which hold the records that it
writes. The parts that do not shrink are
small: the table of blocks (0.2 GB) and one bit for each output (0.5 GB).
The smallest machine the indexer supports has 4 cores and 8 GB of memory:
the build must complete there, only slower.

`--build-cores N` gives the build N processors: the runtime gets N cores,
and each step plans N tasks. Step 5 sorts on twice as many threads as its
tasks, so that a thread that writes leaves its core to another sort, but
only as many sorts as its tasks run at once: the sort kernel runs outside
the cores of the runtime. Step 2 reads up to as many files ahead of its
scans as it scans at once, and these reads are not bounded: they wait for
the drive, which they read past the cache of the system (below). A build of the first 300
block files of mainnet (blocks 0 to 365,123, 43 GB) with 4, its cores
sampled each half second, used 3.7, 4.0 and 3.5 cores at most in steps
3, 4 and 5, and 1.8 at the median and 6.5 at most in step 2.

The scan of ids, which is the part of step 2 that exists, was measured on
the whole chain of a mainnet node at height 978,160: 5,894 block files and
787 GB. The node had completed its sync and the machine did nothing else.
No block failed in any run.

| | 24 cores | 4 cores, 8 GB allowed | 4 cores, 8 GB allowed |
|---|---|---|---|
| Files scanned at once | 24 | 4 | 8 |
| Time | 198 seconds | 342 seconds | 241 seconds |
| Speed | 4.0 GB a second | 2.3 GB a second | 3.3 GB a second |
| Transactions a second | 7.5 million | 4.4 million | 6.2 million |
| Most memory, the map included | 4.4 GB | 1.4 GB | 2.0 GB |

A task of this scan reads no undo file. It holds its block file and 52 bytes
for each transaction: 218 MB at most. With 24 cores the drive limits the
scan: the tasks spent four fifths of their time in the reads. With 4 cores,
a task reads, then scans, so a core waits while its task reads: 8 tasks on 4
cores were 42% faster than 4. The first build must therefore read ahead of
its scans, or run more tasks than cores.

Step 2 as a whole was measured on the whole chain of the same node, at
height 978,170, with its files written to the drive that holds the node,
and the machine idle. It read 787 GB of blocks and 110 GB of undo data, and
wrote 233.5 GB of bucket files and 23.9 GB of flat files. No block failed.

| | 24 cores | 4 cores, 8 GB allowed |
|---|---|---|
| Scans at once, and readers ahead | 24 and 24 | 4 and 4 |
| Time | 289 seconds | 476 seconds |
| Speed, blocks and undo data read | 3.1 GB a second | 1.9 GB a second |
| Most memory | 15.9 GB | 4.3 GB |
| Memory that the plan counted | 18.1 GB | 2.8 GB, and 0.5 GB for the map |
| Buckets of address keys, ranges of height | 435, 284 | 335, 219 |
| Most open files | 1,332 | 927 |

With 24 cores the drive limits the step: the threads spent 78% of their
time in the reads, 13% in the scanner, 1% in the router and 5% in the
writes. With 4 cores the reads took 57% and the scanner 31%. On the small
machine the step held 1 GB more than its plan counted, which was memory of
the garbage collector: 1.46 GB at most. In the whole build of today, with
the same machine and budget, the collector held 0.65 GB at most during
step 2, the map included, and the step held 86 MB more than its plan and
the map. The plan now counts 256 MiB for the collector.

**Reads past the cache of the system.** Since 2026-12-02, step 2 reads
each file of the node with `O_DIRECT`, in calls of 8 MiB into memory
aligned to 4 kB (`Build.Drive.readFileStart`,
`cbits/haskoin_indexer_read.h`). It reads each file once, so the cache
gains nothing, and the system no longer copies each byte into it and out
of it. A file system that refuses these reads is read through the cache,
with the same bytes. The scan of the blocks and undo data of block files
5,000 to 5,499 (77 GB) with their records (`scan-chain --records`, which
writes nothing), with the pages of these files dropped before each run,
was timed with and without the change, in turn, A B B A, with the nodes
stopped:

| | Through the cache | Past the cache |
|---|---|---|
| 4 cores, 8 GB allowed: time | 36.7 and 36.3 seconds | 24.7 and 26.2 seconds |
| 4 cores: speed | 2.1 GB a second | 2.9 to 3.1 GB a second |
| 4 cores: system time of the processors | 41 and 34 seconds | 22 and 17 seconds |
| 24 cores: time | 18.0 and 17.7 seconds | 13.5 and 13.5 seconds |
| 24 cores: speed | 4.3 GB a second | 5.7 GB a second |
| 24 cores: system time of the processors | 51 and 106 seconds | 22 and 19 seconds |

The load average was 0.6 to 4 before the runs inside 4 cores, and 4 to
12 before those on 24, from the runs before them. A whole build on 24
cores with the change, at height 978,084, wrote the same bytes as the
index of 2026-11-30: step 2 took 265 seconds at 3.4 GB a second, and the
whole build 402 seconds, against 279 and 426 seconds for the fastest
build before, after TRIM ("The drive decides step 2" below). It started
at a load average of 23, right after the scans; the two builds are one
run each.

The chain gave 3.58 billion spend records, 3.74 billion funding records
(92.5% of the outputs have an address) and 3.58 billion history records.
Over the whole chain the buckets of address keys are fairly even: the
largest file of funding records has 448 MB and the smallest 216 MB.

The plan of the step is computed from the processors, the memory budget
and the open files that the system allows. A later task gets an equal share
of the memory that is left after the bits of the outputs and the table of
blocks. A bucket is planned at half of that share, so that the true counts
can be twice the estimate without harm. The estimate comes from the bytes
of the block files: 4,600 inputs and 5,200 outputs for each million bytes,
where mainnet has 4,550 and 5,130. A scan with records holds 170 MB: its
block file, its undo file and 16 MB of arrays.

Steps 3, 4 and 5 were measured alone on the files that step 2 left for the
whole chain, with the machine idle and those files not in the memory of the
system, before they read these files past the cache (below). Both machines
wrote the same bytes.

| | 24 cores | 4 cores, 8 GB allowed |
|---|---|---|
| Step 3, time | 41 seconds | 61 seconds |
| Step 3, most memory | 5.8 GB | 1.9 GB |
| Step 3, read and written | 95.5 GB and 16.8 GB | the same |
| Step 5, time | 12 seconds | 40 seconds |
| Step 5, most memory | 17.4 GB | 4.6 GB |
| Step 5, read and written | 35.7 GB and 17.9 GB | 71.5 GB and 17.9 GB |
| Step 4, time | 60 seconds | 185 seconds |
| Step 4, most memory | 11.3 GB | 3.3 GB |
| Step 4, read and written | 161.9 GB and 49.0 GB | the same |

Step 3 left 457,169,008 outputs with no spender: the 4,039,245,749 outputs
less the 3,582,076,741 spend records. So every spend found its output, and
no output has two spenders. The threads of step 3 spent 38% of their time
in the reads and 60% in the kernel. The small machine was given a budget of
5 GB for each step, as for step 2: step 5 then makes 5 groups of buckets
and reads `txids.dat` 6 times.

The address file of the whole chain has 48.8 GB, for 1,566,380,781 address
keys, and its table of first keys has 213 MB. The addresses hold
159,803,548 unspent outputs and 18,401,897.14383717 BTC together. In step
4 the threads spent 40 to 49% of their time in the sort, 21 to 25% in the
reads and 13 to 18% in the encoding. A program in C that shares no code
with the indexer (`bench/check/addresses_check.c`) compared every record
of the file with the records of step 2 and the bits of step 3: the counts,
the sums, the unspent outputs and the whole history of each address.

**Steps 3, 4 and 5 past the cache.** Since 2026-12-02, steps 3, 4 and 5
read the large files that step 2 wrote past the cache of the system too,
by parts (`Build.Drive.withPartReader` and `readPart`): step 3 the spend
records of a range, in pieces of 2.6 MB, and the starts of its ids; step
5 the chunks of 32 MiB of `txids.dat`, in each pass; step 4 the two files
of a bucket, whole, and the bits of the unspent outputs. A read starts at the place asked rounded down to 4
kB and ends at a multiple of 4 kB, so a reader holds 4 kB more than its
largest part, and the plans count it. The reads of `txs.dat` and
`blocks.dat`, files of the index, go through the cache. The steps were
timed alone, with and without the change, in turn, A B B A, on the
files that a build of the chain to height 978,084 kept, with the pages
of every file of the build dropped before each step and the nodes
stopped. The load average was 3 to 31 before the runs, from the runs
before them.

| | Through the cache | Past the cache |
|---|---|---|
| 24 cores: step 3 | 44.3 and 47.2 seconds | 39.0 and 40.7 seconds |
| 24 cores: step 5 | 12.6 and 15.4 seconds | 11.6 and 17.5 seconds |
| 24 cores: step 4 | 59.6 and 72.1 seconds | 64.6 and 65.6 seconds |
| 4 cores, 8 GB allowed: step 3 | 65.1 and 62.4 seconds | 50.6 and 50.7 seconds |
| 4 cores: step 5 | 39.9 and 38.2 seconds | 29.1 and 27.4 seconds |
| 4 cores: step 4 | 174.9 and 179.3 seconds | 160.2 and 161.3 seconds |

Inside 4 cores the threads spent less than half as long in the reads:
93 to 104 seconds summed in step 3 before, 42 after; 66 before and 21
after in step 5; 152 to 161 before and 75 to 78 after in step 4. The
system time of the processors fell by 22% to 39%. On 24 cores the drive
limits steps 4 and 5, and their time stayed within the spread of the
runs: step 4 took half the system time, 92 and 96 seconds against 188
and 196, and step 5, whose one group reads `txids.dat` twice, found it
in the cache for the second pass before the change, so its threads read
for 90 seconds in place of 55. The most memory of each step stayed
within 0.5 GB of what it was. With the starts of the ids read through
the cache and the spend records past it, step 3 took 40.1 and 42.9
seconds on 24 cores, and 57.6 and 56.9 inside 4 cores, where reading
both past the cache took 38.9 and 41.0, and 54.5 and 56.6, in a series
that ran after the one above, where it had taken 50.6 and 50.7 inside 4
cores.

A whole build on 24 cores with the change, to height 978,084, wrote the
same bytes as the index of 2026-11-30, in 425.9 seconds: map 3.8, step
2 299.2, step 3 39.2, step 5 16.8, step 4 63.3. The build of the same
chain without the change, an hour before with a load average of 0.4,
took 428.4 seconds: map 1.5, step 2 291.4, step 3 44.8, step 5 16.5,
step 4 71.5. Steps 3, 5 and 4 took 119.3 seconds in place of 132.8;
step 2, which the change does not touch, read the same files 8 seconds
slower, and both builds were slower than the 402 seconds above in step
2 alone (265 seconds then). A whole build inside 4 cores and 8 GB, with
a budget of 5 GB and the node's files dropped from the cache first,
wrote the same bytes in 654.0 seconds: map 3.9, step 2 405.4, step 3
54.8, step 5 32.6, step 4 155.8, with 4.64 GB at most, in step 5. The
builds of 2026-11-30 and 2026-12-01 below, which read every file through
the cache, took 782 and 864 seconds on a drive that received no TRIM.

With the index of the input in the spend records and in `spenders.dat`
(2026-12-05), a whole build on 24 cores with a budget of 30 GB, to
height 978,084, took 573.1 seconds: map 3.8, step 2 396.8, step 3 54.9,
step 5 23.4, step 4 91.1. A build of the code before, just before it
with the node's files dropped from the cache in both, to height 977,984
(100 blocks fewer, 0.03% of the transactions), took 573.2 seconds: map
3.8, step 2 416.8, step 3 43.4, step 5 19.2, step 4 86.4. One run each,
slower than the builds above in step 2 and step 4 alike. Step 3 read
102.6 GB and wrote 24.9 GB in place of 95.4 and 16.8, and its threads
spent 515 seconds summed in the reads in place of 308, and 30.5 in the
writes in place of 9.0, while the kernel took 436 seconds in place of
418. On testnet4 inside 4 cores and 8 GB, eight builds in turn, A B B
A B A A B, at 164,538: step 3 took 1.19 to 1.23 seconds in place of 1.11
to 1.14, and the whole build 9.9 to 11.3 seconds in place of 9.8 to
12.2, with the files other than `spenders.dat` the same bytes.

This is a bucket sort on disk. The usual way to build such an index is to
write sorted runs and merge them. Here the keys are hashes, so buckets of
equal width hold equal amounts, and no merge is needed.

## The build as one run

`Build.FirstBuild.firstBuild` runs the first build from start to end: the
map, steps 2, 3, 5 and 4, the manifest, and the removal of the temporary
files. It reads the machine once, at the start, and every step plans with
the same two numbers: the processors of the runtime, and a budget of half
the memory that the system has available. Under a memory limit of the
control group of the process (cgroup v2), the room under the limit counts
when it is smaller. A setting replaces either number. A setting of
memory is for the whole build, its map included: the steps get it less
what the process grew by during the map, and a setting that the map
takes whole stops the build before any step. What the process held
before the build is not counted. The program builds at its start, but a
test process holds what the specs before it left: when the setting was
for the whole process, the specs that built an index after specs that
left 2 GB in their process had a budget of nothing, and step 4 refused
a bucket of 17 kB. The build reports
through a function that it is given, with typed events: a step started, a
part of a step is done, a step is complete with its cost, a part of the
files of step 2 is deleted, the manifest is written. It writes no text:
the program that calls it decides what its user reads.

**What a start does.** A build can stop at any point: a crash, a loss of
power, a stop by the user. Each start looks at the folders and continues:

| The folders hold | A start |
|---|---|
| The manifest | does nothing, but deletes the temporary files that a build kept, when it is told to |
| Nothing | maps the chain, takes the best chain of the node's files less its last 100 blocks, writes the hash of its tip to `BUILD/tip`, and runs every step |
| `BUILD/tip` and no marker: a stop inside step 2 | takes the chain that ends with that block, and runs every step |
| The markers of the steps that were complete | takes the chain of the marker of step 2, and runs the steps without a marker. A step that stopped inside starts again from nothing |
| The four markers, and no manifest | checks the size of each file of the index against the markers, writes the manifest, and deletes the temporary files |
| A marker of step 2 whose chain the node's files do not hold any more | takes the chain of now, and runs every step again |
| A marker of step 2 whose blocks are at other places in the node's files | the node was reindexed: scans the same chain again, and runs every step again |
| A step to run that needs a part of the files of step 2 that the build deleted | scans the same chain again, once: this happens when a new version of the indexer changed the marker of step 3 or 5 |

So a build that starts again continues on the chain of its first start,
and never on the best chain of the moment: the node gets new blocks while
the build runs, and the indexer follows them when the build is complete.

Four rules make every state of the folders one of these:

1. A step checks its inputs before it deletes anything: their markers, the
   parts of the files of step 2 that are still there, and the size of each
   file. A step that cannot run leaves the folders as they are.
2. A step that runs deletes first the manifest and the markers of the
   steps after it, then its own marker and its files
   (`Build.Step.startOver`). A marker is written last, under another name,
   then renamed, and the folder is synced: it is there whole or not at all.
3. The build deletes a part of the files of step 2 when no step that is
   left needs it: the spend records after step 3, `txids.dat` after step 5.
   It writes the deletion into the marker of step 2 first, then deletes the
   files, so the marker never promises a file that is gone.
4. The manifest is written after the four markers, and the funding
   records, the history records, the bits of step 3 and the folders of the
   steps are deleted after it. The manifest is the point after which the
   index is complete.

A marker starts with a line that names its step and the version of its
layout (`Build.Marker`). A marker of another version counts as no
marker, so the step runs again, and rule 2 deletes the markers of the
steps after it. Until the first release, a change of layout keeps the
version (edge case 21). The alternative, code that reads older markers,
would keep every older layout alive for files that a build deletes when
it is complete.

**The reindex check.** A reindex writes the blocks again, in an order that
the node chooses, so a block can be at another place with the same hash.
The marker of step 2 holds the SHA-256 of the places of every block and
undo record of its chain: the number of the file, the offset and the size,
4 bytes each. A start compares it with the places that the map gives the
same chain, and step 3 compares it again before it reads any block. The
digest of mainnet is a hash of 23.5 MB, which took 91 milliseconds. The
place of the tip alone would be cheaper, but a reindex can leave the last
block where it was and move the others.

**Room on the drive.** The build deletes each temporary file as soon as no
step needs it. A setting keeps them all, for measures. Measured on mainnet
to height 978,084, with the files of the build and of the index on one
drive, the room that the build took above what the drive held before:

| After | Room | What changed |
|---|---|---|
| Step 2 | 257.4 GB | the bucket files, `txids.dat`, `totals.dat` and `txs.dat` |
| Step 3 | 273.7 GB, the peak | `blocks.dat`, `spenders.dat` and the bits |
| Step 5 | 220.4 GB | the spend records deleted, 71.6 GB; the file of ids written |
| Deletion of `txids.dat` | 208.6 GB | |
| Step 4 | 257.6 GB | the address file and its table |
| The manifest | 95.2 GB | the build folder deleted: the index alone |

Since 2026-12-02, step 2 also writes `undo-groups.dat`, 0.75 GB, which
stays to the end: each row from step 2 on is 0.75 GB more, and the index
alone is 95.9 GB, measured.

Since 2026-12-04, step 2 also writes the table of ids, `ids.dat`, which
stays to the end too: 47.6 GB at this height (1,488,907,589 transactions
× 32 bytes). Each row from step 2 on is 47.6 GB more again. A build of
that day, with the room of the drive read each second, peaked at 322.6
GB above its start, at the end of step 3, where 273.7 + 0.75 + 47.6 =
322.1 GB was expected, and the index alone is 143.6 GB (143,590,235,019
bytes). On testnet4 at 164,607, the build peaked at 3.53 GB, and the
index is 1.48 GB, of which 0.48 GB are the table of ids.

Since 2026-12-05 a spend record of step 2 has 22 bytes, with the index
of its input, and `spenders.dat` 6 bytes for each output, in place of 20
and 4: 7.2 GB more in step 2 (3.58 billion records × 2 bytes) and 8.1 GB
more in the index (4.04 billion outputs × 2 bytes). A build of that day
peaked at 337.3 GB above its start, at the end of step 3, where 322.6 +
7.2 + 8.1 = 337.9 GB was expected, and the index alone is 151.7 GB
(151,667,219,247 bytes): every file but the manifest has the size of
the index of 2026-12-04 but `spenders.dat`, 24,230,952,678 bytes in
place of 16,153,968,452. A build of the code before, the same day at
977,984, peaked at 322.5 GB. On testnet4 at 164,538, the build peaked at 3.71 GB
in place of 3.52, and the index is 1.59 GB in place of 1.48.

A build that keeps its temporary files needs about 405 GB at its end: the
peak above, the file of ids and the address file. With the 897 GB of the
node's blocks folder, the build needs 1.23 TB at its peak.

**Measures of the whole build.** Measured on mainnet to height 978,084:
978,085 blocks, 1,488,907,589 transactions and 4,038,492,113 outputs. Each
run started from an empty folder. The small machine is simulated with
`systemd-run --user --scope -p MemoryMax=8G -p MemorySwapMax=0 taskset -c
0-3`, a budget of 5 GB, and the node's files dropped from the page cache
first. The runs of 2026-11-30 were made with the node stopped and the
machine idle. Those of 2026-12-01 walked 64 files of the node at once in
the map, ran with the two nodes of the machine, and came after a night of
builds on the same drive: their step 2 read 2.10 and 1.65 GB a second,
and the times of 2026-11-30 could not be made again until the drive
received TRIM ("The drive decides step 2" below).

| | 24 cores, 2026-11-30 | 24 cores, 2026-12-01 | 4 cores, 8 GB allowed, 2026-11-30 | 4 cores, 8 GB allowed, 2026-12-01 |
|---|---|---|---|---|
| Map | 4.1 seconds | 3.8 seconds | 28.1 seconds | 3.9 seconds |
| Step 2 | 306 seconds | 428 seconds | 454 seconds | 542 seconds |
| Step 3 | 47 seconds | 45 seconds | 66 seconds | 70 seconds |
| Step 5 | 12 seconds | 14 seconds | 45 seconds | 39 seconds |
| Step 4 | 76 seconds | 97 seconds | 188 seconds | 207 seconds |
| Whole build | 449 seconds | 591 seconds | 782 seconds | 864 seconds |
| Most memory | 21.8 GB, in step 5 | 19.1 GB, in step 5 | 4.65 GB, in step 4 | 4.67 GB, in step 5 |
| Most memory of the collector | 0.92 GB | 0.90 GB | 0.88 GB | 0.88 GB |

Every run wrote the same bytes, and so did a build that was stopped with
SIGINT inside step 2 and started again. The steps of the whole build hold
what the steps before them left in the process: 0.83 GB after step 2 on
the small machine, which is not memory of the collector. So each step gets
the budget less what the process holds beyond what it held when the build
read the machine. Without this, step 5 held 5.5 GB on the small machine.
The run of 2026-11-30 with 24 cores was made before this change, which
matters little with a budget of 28 GB.

**The drive decides step 2.** On 2026-12-01, the same build on 24 cores
took 574 to 732 seconds, and the times above could not be made again.
The build of commit 338af0d, from before the changes of 2026-11-30 and
2026-12-01, ran between the builds of the commit of the day, with the
two nodes of the machine running and no other work, each run right
after the one before:

| Build | Load average before | Step 2 | Read in step 2 | Whole build |
|---|---|---|---|---|
| 7e6f90f | 1.0 | 377 seconds | 2.38 GB a second | 574 seconds |
| 7e6f90f, an arena for each thread | 15.9 | 424 seconds | 2.12 GB a second | 618 seconds |
| 7e6f90f | 25 | 425 seconds | 2.11 GB a second | 592 seconds |
| 338af0d | 15 | 389 seconds | 2.31 GB a second | 580 seconds |
| 7e6f90f | 28 | 484 seconds | 1.85 GB a second | 680 seconds |
| 7e6f90f | 29 | 535 seconds | 1.68 GB a second | 732 seconds |
| 338af0d | 28 | 494 seconds | 1.82 GB a second | 686 seconds |

The load average before a run is what the run before it left. The old
build and the new took the same time, and so did one arena and an arena
for each thread. Every run used 2,360 to 2,500 seconds of user time of
the processors, and the times of steps 3 and 4 stayed within 43 to 47 and
96 to 123 seconds: only step 2, which reads the 897 GB of the node's
files, grew, with each run. In step 2 the drive stayed at 80 to 81 °C,
its limit of temperature being 81.85 °C, and read from 1.0 to 2.9 GB a
second over 30 seconds. The drive of that machine is encrypted with LUKS
without the option `discard`, so no TRIM reaches it, and each build
writes and deletes about 350 GB on it.

The drive then received TRIM: the encrypted volume was given discards
(`cryptsetup refresh --allow-discards --persistent`, then the logical
volume above it loaded again), and `fstrim /` freed 755.6 GiB. The next
build, of commit 003b484 on 24 cores, right after a start of the machine,
with the two nodes stopped as on 2026-11-30, went faster than any build
before, and wrote the same bytes as the index built on 2026-11-30:

| Build | Load average before | Step 2 | Read in step 2 | Whole build |
|---|---|---|---|---|
| 003b484, after TRIM | 0.7 | 279 seconds | 3.22 GB a second | 426 seconds |

Its map took 3.9 seconds, step 3 47, step 5 16 and step 4 76 seconds,
with 16.6 GB of memory at most. The drive went from 46 to 80 °C in step
2, as hot as in the slow runs: the heat did not slow them. This is one
run, and the nodes were stopped, where they ran in the slow runs; a
drive that slowed with each build points to the missing TRIM. A drive
of flash under disk encryption should receive TRIM, at least once a week
(`fstrim.timer`), for the build to keep its speed.

**The file of undo groups in the build.** Since 2026-12-02 step 2 also
computes the CRC-32C of each group of undo entries, and writes
`undo-groups.dat`. The build before and this one, in turn, A B B A
(this one, before, before, this one), on 24 cores in a scope of 40 GB
and inside 4 cores and 8 GB, with the nodes stopped, right after a trim
of the drive, at a load average of 1.3 to 1.4 before each run:

| Build | Step 2 | Whole build |
|---|---|---|
| 24 cores: before | 291 and 287 seconds | 422 and 417 seconds |
| 24 cores: with the groups | 296 and 287 seconds | 427 and 421 seconds |
| 4 cores, 8 GB: before | 405 and 407 seconds | 651 and 654 seconds |
| 4 cores, 8 GB: with the groups | 396 and 435 seconds | 643 and 685 seconds |

The time of the threads in the scanner grew by 1% at most: 984 and 996
seconds before, 989 and 992 after, on 24 cores; 1,013 and 1,015, then
1,030 and 1,019, on 4. The last run on 4 cores read the node's files at 2.06 GB a
second, where the others read at 2.20 to 2.26: its 30 seconds more are
the drive. The files of the first build with the groups of each series
were compared byte for byte: the files of the build before, and the
same `undo-groups.dat` on 24 cores and on 4. The scan of step 2 alone,
which writes nothing, on the 500 block files 5,000 to 5,499, took 13.6
seconds before and after on 24 cores, and 26.1 and 26.4 seconds before,
27.1 and 27.4 after, inside 4 cores; it ran before the trim. Before the
trim too, the first build with the groups took 510 seconds on 24 cores,
and the build before, right after it, 439: the runs of both after the
trim show that the drive made the difference.

**The table of ids in the build.** Since 2026-12-04 the scanner also
gives the whole id of each transaction, which it computes anyway, in an
array of its own, and step 2 writes it at its place in `ids.dat`, as it
writes `txs.dat`: on mainnet at 978,084, 72.3 GB of flat files in place
of 24.6, and 305.8 GB of writes in all in place of 258.1. The step
allocates the file whole at its start, as `txs.dat`. A scan holds 32
bytes more for each transaction of its arrays, 2.1 MB, which the plan
counts. The build of the commit before (c9d6be4) and this one were
timed in turn, A B B A (before, this one, this one, before), with the
nodes stopped, the node's files dropped from the cache before each run,
and a load average of 1.40 to 1.47 before each run:

| Build | Step 2 | Whole build | Room on the drive at the peak |
|---|---|---|---|
| 24 cores: before | 276 and 301 seconds | 411 and 436 seconds | 274.5 and 275.0 GB |
| 24 cores: with the table | 319 and 328 seconds | 454 and 461 seconds | 322.6 and 322.1 GB |
| 4 cores, 8 GB allowed: before | 415 seconds | 659 seconds | 274.5 GB |
| 4 cores, 8 GB allowed: with the table | 464 seconds | 710 seconds | 322.1 GB |

On 24 cores, step 2 took 35 seconds more on average, 12%, and the
whole build 8%; steps 3, 5 and 4 took the same time, 41, 18 and 66 to
69 seconds. The threads of step 2 spent as long in the scanner, 993 to
1,011 seconds summed, and 1,700 to 2,500 seconds more in the writes:
2,925 and 2,956 before, 5,411 and 4,606 with the table. The step writes
48 GB more on the drive that it reads 897 GB from, and the drive limits
it. The drive reached 81 to 82 °C in every run, its limit of warning
being 81.85 °C. The most memory of each step stayed within 0.4 GB: 13.3
to 13.6 GB in step 2, 14.0 to 14.1 GB in step 5. The series slowed as
it went, as the series of 2026-12-01 did ("The drive decides step 2"):
the build before took 25 seconds more in step 2 in its second run. A
build with the table before the series, at a load of 0.56, took 304
seconds in step 2 and 438 in all. Every build with the table wrote the
same bytes, and the builds before wrote the same bytes but for the
table and the line of the manifest that names it.

Inside 4 cores and 8 GB, with a budget of 5 GB, one run of each, the
build with the table first: step 2 took 50 seconds more, 12%, and the
whole build 52 seconds more, 8%. The threads spent as long in the
scanner, 1,026 and 1,024 seconds, and 609 seconds in the writes in place
of 366. The most memory was 4.6 GB in both, in step 5, and the drive
stayed at 76 to 77 °C at most.

What the steps leave is mostly memory that the C library keeps free in
its arenas after the threads of a step freed it, and the next step reuses
it in part: given the whole budget, step 5 held 5.51 GB, 0.14 GB more
than the map and the budget, and in the next run the process had grown by
0.98 GB at its start. With glibc 2.43, a program of 16 threads that took
and freed 1 to 24 MB at a time held 860 MB after it freed everything,
and `malloc_trim` gave none of it back. So the memory that is taken out
can leave a step less than it needs on a smaller budget: inside 4 cores
and 8 GB, the process held 0.84 to 1.05 GB more at the start of steps 3,
5 and 4, and step 4 needs its largest bucket, 1.0 GB, and the bits, 0.5
GB. With a budget of 2 GB, and as much left in the process, step 4 would
refuse a bucket that fits the budget. A step is therefore given no less
than it needs at least, when the
budget holds that: step 4 gets its largest bucket, which then runs alone,
and the process can be above the budget by what it grew by, at most. A
bucket that does not fit the budget itself is refused, against the whole
budget. Rejected: buffers given back to the system as soon as they are
freed (`mallopt` with a fixed threshold for `mmap`). It left the program
of 16 threads at 6 MB, but it made 25 MB buffers that 4 threads took,
filled and freed 6 to 12 times slower, and its cost on a whole build is
not measured.

**One arena, given back at the end.** `malloc_trim` gives back the free
blocks inside every arena, but it shrinks the end of the main arena
only, and what the threads of a step free stays at the end of their own
arenas. The program serves after the build, so it kept that memory as
long as it ran: on testnet4, 1,414 MiB after a build on 24 cores and 721
MiB inside 4 cores and 8 GB, where a start on the built index holds 329
MiB, and 1,119 and 720 MiB with `malloc_trim` at the end of the build.
So every program that links the library has one arena, which every
thread shares: a constructor of `cbits/haskoin_indexer_memory.c` sets
it when the program loads, before the runtime starts its threads, since
a thread keeps the arena of its first `malloc`. Set at the start of the
build instead, it left 1,266 MiB. The build gives back what `malloc`
holds free at its end (`Build.Machine.giveBackFreeMemory`). The program
then held 375 and 241 MiB after the build, which took 11.3 and 11.9
seconds, as the others, and wrote the same bytes. In a program of 16
threads that took, filled and freed 1 to 24 MB at a time, one arena left
2 MiB after `malloc_trim`, where the default left 386 MiB, and ran 0 to
20% slower, where the fixed threshold ran 3 times slower; with 4 threads
and 25 MB buffers, one arena ran as fast as the default, and the fixed
threshold 6 times slower. Between the steps, a step still takes again
what the steps before it freed, so the budget of a step is as above. The
measures of mainnet were made with an arena for each thread, and are not
measured again with one.

## Expected cost of the first build

| | Amount |
|---|---|
| Read from the node's files | 897 GB |
| Temporary files, written then read | 257.4 GB from step 2 and 0.5 GB from step 3, measured; 7.2 GB more from step 2 since 2026-12-05 |
| Final files written | 151.7 GB, measured |
| Processor time | about 1 to 2 hours of one core, so a few minutes on 24 cores |

The disk decides the time: about 1.5 TB of sequential reads and writes. At
2 to 3 GB per second this is 10 to 15 minutes, when every step keeps the
disk busy. No build does that all the time, hence my estimate of 15 to 30
minutes for the whole build. The measure is 7 to 7.5 minutes with 24 cores
on a drive that receives TRIM, up to 12 minutes on the same drive after a
night of builds without TRIM, and 11 minutes inside 4 cores and 8 GB with
TRIM ("Steps 3, 4 and 5 past the cache"), where the builds without TRIM
that read every file through the cache took 13 to 14.5 minutes ("The build
as one run"). Since step 2 writes the table of ids, the build takes 7.3 to
7.7 minutes on 24 cores, and 12 minutes inside 4 cores and 8 GB ("The table
of ids in the build"). With the index of the spending input, which step 3
writes since 2026-12-05, the first of the builds of 2026-12-06 took 475
seconds on 24 cores, 7.9 minutes ("Why the runtime keeps its default
options, all but the slice" has the eight builds). A slower drive or fewer cores make the build longer
in proportion, and an encrypted drive can lower the rate. The rate of the
reads is measured: on the development machine, whose drive is encrypted,
the scan of ids read the 787 GB of the block files at 4.0 GB a second, with
24 tasks. The rate of the writes is not measured yet. The folder of the
temporary files is an option: on a machine with a second drive, they can go
there, which removes most of the writes from the drive that holds the
blocks.

The node's blocks folder and the build took 1.17 TB together at the peak
of the build, at the end of step 3, and 0.99 TB after it: 897 GB of the
node, and 273.7 GB, then 95.2 GB, of the build, before the file of undo
groups added 0.75 GB to both, and the table of ids 47.6 GB: 897 GB and
322.6 GB, 1.22 TB, then 1.04 TB, with the table, measured.
