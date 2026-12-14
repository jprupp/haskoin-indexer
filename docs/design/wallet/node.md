# Driving the node

Wallet mode reads each block once, through REST, and needs no block below
what it has folded. So it lets its node delete the blocks, and the
indexer decides which. The code is in `Haskoin.Indexer.Wallet.Node`:
`Kind`, `Prune` and `Ceiling` decide, pure, and `Calls` makes the calls
of the RPC that they decide. The arguments and the start of the node are
those of the node that the indexer runs, in `Haskoin.Indexer.Managed`.
The follower of wallet mode makes the calls ("The follower of wallet
mode"), and the program runs it ("The program in wallet mode").

**The arguments.** The node of wallet mode takes the arguments of the
node of the whole index with three changes (`walletArguments`):

- `-prune=1` for `-prune=0`: the node deletes no block by itself, only
  those that the indexer names with `pruneblockchain`. A prune target
  (`prune=550` or more) deletes the oldest blocks whatever the indexer has
  read.
- `-rest=1`: REST serves the blocks of a pruned folder, which the
  readers of the node's files would have to learn.
- `-dbcache=450`: the cache of Bitcoin Cash Node, and of Bitcoin Core on
  a machine of less than 4 GiB. Wallet mode puts memory and the drive
  before speed.

The budget and the ceiling below are facts of each network
(`walletNode` of `Haskoin.Indexer.Networks`): 2 GB and 8 GB on every
network.

**The node ends with the indexer.** A node with `prune=1` deletes nothing
by itself. Left running by an indexer that was killed, it would download
blocks that no one reads, and fill the drive. So its start sets the
death signal of Linux (`PR_SET_PDEATHSIG`) to SIGTERM in the child, on
which the node stops cleanly, as on its command `stop`. The signal comes
when the thread that forked ends, not the process. So the start runs in
a bound thread (`forkOS`) that then waits for the child, and ends only
after it. The child compares its parent with the indexer after it sets
the signal, and ends if the indexer died before. A prune target as the
bound was rejected: it deletes the blocks that the indexer has not read.
Tried on regtest, with the indexer killed by `kill -9`: the node of
Bitcoin Core 32.1 ended 0.16 s later and that of Bitcoin Cash Node
29.2.0 0.15 s later, each after its line "Shutdown done", and each
started again at the same height, with no repair.

**A node left from before.** A wallet index notes its node in
`indexer-node` with two more lines, `mode wallet` and the id of the
index (`renderOwnedNodeFile`). Its start never takes a node over: a node
that still runs from an earlier start of the same index is stopped with
SIGTERM, then started again with the death signal. In a folder whose
node file is another index's, of the whole index or of another wallet
index, or that holds block files and no node file, the start touches no
node, and returns that fact (`checkNodeFolder`) for its caller to ask
or refuse. The whole index reads only its own form of the file, as
before.

**The id of the index.** The first start takes 16 random bytes of the
system, and the index keeps them as 32 hex digits in its file
`index-id`, written with the mode file (`Managed.IndexId`). The id
survives what the device and the inode of the folder, its first name in
the node file, did not: a copy of the folder (`cp -a`, `rsync`, a backup
restored, a move to another drive) has another inode, and the system
numbers some devices at each start, in the order in which it finds them
(the partitions of NVMe drives, the volumes of LVM and of encrypted
drives, btrfs, tmpfs, FUSE). Tried on regtest, a copy of the folder of
an index and its node, started with no terminal and no option of wallet
mode, stopped at the question of a node of another index before, and
follows its node now. The id tells another index apart as the inode
did, and the place of the folder does not count: a node folder given
with `--node-data` outside the index is the index's when its node file
names the id. Two copies of one index are one index: the lock of the
node folder refuses the second while the first runs, and a copy that
starts after the other has deleted blocks that it has not read stops,
as a backup restored too late does ("The follower of wallet mode"). An
index made before the file takes, at its next start, the name of its
folder that its node file gives, and keeps it in `index-id`. The whole
index names no index in its node file, and needs none: it never deletes
a block, and takes again only a node that runs on the folder. Tried on
regtest, a copy of its folder, started with no terminal, starts its
node there and serves.

**Pruning.** Once the node's `size_on_disk` passes the budget, the
indexer asks `pruneblockchain` to the lowest of three heights
(`pruneTarget` of `Prune`): the last block that its folds have made
durable, the node's height, which both programs refuse to pass, and the
height that a new first sync holds. A call that deletes a file makes the
node write its cache of coins, so the indexer does not prune at each
fold. The node keeps the blocks of the tip layer, above the folded
height: 100 to 243 blocks, and up to 531 while the index is more than
4,032 blocks behind the node's best block ("The tip layer"). The ceiling
below does not count them, since the index has read them, nor does the
room of the node before a first sync (`walletNode` of
`Haskoin.Indexer.Networks`), which counts the node's own floor, its 288
newest blocks and its 1,024 of download: the larger layer comes only on
a node more than 4,032 blocks ahead, which that room does not count
either. While the node is behind the index (after `-reindex`, or with an
older copy of its folder), the index folds nothing, and the target is
`J - 1`, below the node's lowest block at the last prune, `J`: the
journal may need block `J` to undo the fold of it, and without a prune
during the wait the node keeps every block that it downloads again. The
node deletes whole files only, and keeps its 288 newest blocks: on
regtest of Bitcoin Core, a call to height 1300, the node's height, kept
the blocks from 1005.

The indexer reads the node's lowest height back after each call, since
Bitcoin Core answers with it and Bitcoin Cash Node with the height
asked, and refuses a node that holds less than it was asked to keep
(`checkPruned`). The answers "Blockchain is too short for pruning." and
"Blockchain is shorter than the attempted prune height." mean "not yet",
not an error (`notYet`): both programs gave them on regtest.

**The ceiling.** Past 8 GB of blocks that the node holds and the indexer
has not read, the indexer turns the node's network off
(`setnetworkactive`), and on again once it has read every block that
the node has connected (`linkStep` of `Ceiling`). Counted on the unread
bytes, not on the node's size: full blocks of Bitcoin Cash put the
node's own 288 blocks above 8 GB. The indexer writes `offline first` in
the mode file before it turns the network off, and clears it after it
turns it on again, so that a start after a crash turns the network of a
node of the user's on again (`turnOnIfOff` of `Calls`). A start turns on
only a network that the indexer turned off, on a node of its network
that prunes by hand, which it asks at that moment (`onAgain` of
`Ceiling`). On a node that keeps its blocks, or prunes them by itself,
it clears the flag and calls nothing: the indexer turns off only a node
with `prune=1`, a node reads that setting only when it starts, and a
node starts with its network on, so such a node has restarted since,
and its network is on unless its owner turned it off. The bytes read
are the sizes of the blocks that the follower has read, through a
function that `linkFacts` takes (`Wallet.Follow.Chain`).

**The node's network.** The whole index refuses the files of another
network by their magic bytes and their first block. Wallet mode reads
its node through RPC and REST only, and `--node-rpc` reaches any node: a
wrong port, or a user and a password that two nodes share. A node of
another network answers every call; its blocks link from a block 0 whose
previous hash is zeros; and a payment to a key of the wallet reads as a
payment to an address of `--net`. The index would answer for another
chain, and on a node with `prune=1` the indexer would delete that node's
blocks and turn its network off. So each start of wallet mode, with
either node, asks `getblockhash 0` and `getblockchaininfo` right after
the check of the program and its version, and refuses a node whose block
0 is not the first block of `--net` (from haskoin-core) or whose `chain`
is not the name of `--net` (`chainName` of `Haskoin.Indexer.Networks`:
`main`, `testnet4`, `test4`, `regtest`), with the code 1 (`chainRefusal`
of `Wallet.Node.Network`). With a node of the user's, that is before any
other question to the node, the question to the user, and the files that
the first start writes (`settle`: the accounts, the id of the index and
the mode file). The node that the indexer runs starts after them, since
its folder notes the id of the index, and with the `-chain` of `--net`:
the check runs once it answers. This check asks a node that answers; it
is not the refusal of a data folder that holds only the blocks of
another network (`otherNetworkBlocks`, above), which reads the files of
a folder before a node runs in it. The block 0 does not tell every
network apart: the chipnet of Bitcoin Cash Node starts from the block 0
of its testnet4, and names itself `chip`. Bitcoin and Bitcoin Cash share
the block 0 of mainnet and the name of regtest: the check of the program
tells them apart.

The follower checks again, since a node may be replaced under a
running program: at its start and after each restart of the node that
it notices (below); before each call that changes the node, in the
request that decides it (`pruneDue`, the ceiling, `turnOnIfOff`); and
on the block that it reads at height 0, which must be the first block
of `--net`. Each refusal ends the follower with its sentence.

**A node of the user's.** The indexer never starts, stops or configures
it: its own setting decides (`kindOf` of `Kind`), from
`getblockchaininfo` and whether its REST answers. A node that keeps its
blocks is never pruned, and has no budget, no ceiling and no flag. A
node with `prune=1` is pruned as the node of the indexer. The first
start asks first, with a warning; a node set to `prune=1` between two
starts is pruned from the next start with no question, since that
setting exists only so that a program prunes the node: setting it is
the consent. Each start that finds a node of the user's with
`prune=1` says so in one line of the log; the node that the indexer
runs is pruned with no word. A node that prunes by itself is refused,
as are a node with no REST and a node that has deleted a block that the
index has not folded. On regtest of both programs, a node with
`-prune=550` was refused with its line, and a node that keeps its
blocks was not pruned: the rule gave no height, and a call made anyway
was refused by the node. A node loaded from a snapshot is refused until it has
validated the chain below the snapshot: edge case 28.

**One wallet index on a node of the user's that prunes on request.**
Each index prunes the node behind its own folds. A second index on the
node finds deleted blocks that it has not read, and needs a new first
sync, which the node serves only once it has downloaded the chain again.
The locks of the indexer do not cover this: they hold the folder of an
index, and the node that the indexer runs, whose node file names its
index. So the follower claims such a node (`Wallet.Node.Claim`): the
file `indexer-wallet` of the node's data folder names the id of the
index, in the line `index ID` of the node file of a wallet index. The
claim is made at each start and after each restart of the node, before
any call that changes the node, and again before each
`pruneblockchain`: `pruneTo` takes the right to prune, which only the
claim gives for a node of the user's.

- Two starts at the same moment: each writes the file whole under a name
  of its own, then links it to `indexer-wallet`, which fails when the
  file is there. One link wins, and both read back the same file.
- The first start refuses a claimed node before its question, by a read
  that writes nothing; so does a later start before the question of an
  added account or of a new first sync, whose yes writes the accounts
  or the next generation before the follower claims the node. On a
  node that the other index has pruned, the claim is said, not the
  blocks that the node lacks (`othersClaim`): a `-reindex` would not let
  this index use the node. So the follower reads the file before it
  waits for a node of the user's that lacks the first blocks of a new
  first sync, and refuses such a node instead.
- Only the user releases a claim, by deleting the file: an index cannot
  tell that another is gone for good. A file deleted under a running
  index is claimed again at its next prune.
- A copy of the folder of an index has its id, and the file cannot tell
  the two apart: two copies started on one node would each prune it
  behind their own folds. So the running index holds a lock (`flock`,
  as for a folder: "One indexer on a folder") on the node's data folder
  itself, from just before its first claim to its end. A copy that
  starts meanwhile is refused when it claims the node, before it writes
  the file and before any call that changes the node; of two copies that
  start at the same moment, one takes the lock. The folder and not the
  file, since the user may delete the file under the running index: a
  copy would then write it again, lock the new file, and run beside the
  index. Another index is refused there too, and writes no claim that
  would stop the running index at its next prune. The system releases
  the lock however the process ends, so a crash leaves none behind. The
  check before the question does not look at the lock: the yes of a
  copy writes only in the copy's own folder.
- A node that keeps its blocks serves any number of indexes: nothing is
  written in its folder. The node that the indexer runs is not claimed:
  its node file names its index already.
- A node that the indexer cannot claim is never pruned, and the start is
  refused: an RPC that is not on the loopback, a folder in which the
  indexer cannot write, or a folder that is not the node's. The node's
  log path tells the last (`logpath` of `getrpcinfo`, in the folder of
  the network's files on Bitcoin Core 32.1 and Bitcoin Cash Node 29.2.0),
  so a node with `-debuglogfile` elsewhere is refused too.

Rejected: a lock (`flock`) in place of the claim, which holds only
while an index runs, when the deleted blocks are lost for good, also to
an index that is stopped: the lock above only adds the case of a copy,
and of an index started while the file is deleted; a lock on the file of
the claim, which the user may delete under the running index, when a
copy writes it again and locks the new file; and the node file
`indexer-node`, whose pid and ports the indexer reads as those of its
own node.
