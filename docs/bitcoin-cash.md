# Bitcoin Cash

`--net bch`, `--net bchtest4` and `--net bchreg` are the networks of
Bitcoin Cash: its mainnet, its testnet4 and regtest, by the names of
haskoin-store. The indexer reads the files of a node of Bitcoin Cash Node
29.2.0, and answers the same routes as on Bitcoin, with the JSON of
haskoin-store for Bitcoin Cash: the addresses are in CashAddr, and an
output that holds tokens comes with them. A request may name an address
in CashAddr, with or without its prefix, or in the legacy Base58 form,
as haskoin-store reads them. The Base58 form includes that of a script
hash of 32 bytes (P2SH32), which Bitcoin Cash Node 29.2.0 reads and
writes, such as `7aMEY4xaMX3nUduCut7HbhQRgfuCxmupjxRgnbwV5hkRUzRdNjg` on
regtest. The answer is that of the CashAddr, here
`bchreg:pvhz0xpp6qawrufzawcrwtkhlgqytmlwk3rvhsfvf9e0rehax4afksyj4uqal`,
and names the address in CashAddr. On Bitcoin, such a text is no address.

Without `--node`, the indexer runs that node itself, as it runs Bitcoin
Core on Bitcoin: [The node that the indexer runs](managed-node.md). It takes the
`bitcoind` of Bitcoin Cash Node of `--bitcoind`, of the `PATH`, or that
it downloaded before, and otherwise asks whether to download it: [The
Bitcoin Cash Node that the indexer downloads](node-downloads.md#the-bitcoin-cash-node-that-the-indexer-downloads). A first start on
testnet4, on a machine where the indexer downloaded it already:

```console
$ haskoin-indexer --net bchtest4
The node of the indexer is Bitcoin Cash Node 29.2.0, the bitcoind that the indexer downloaded: /home/u/.haskoin-indexer/bitcoin-cash-node-29.2.0/bitcoind.
Starting the node of the indexer, with its files in /home/u/.haskoin-indexer/bchtest4/node.
The node is confined: it may write only in its folder, read only there and in the folders of the system, and open no Unix socket (Landlock ABI 8).
The node downloads and checks the chain before the indexer builds its index: hours on mainnet, and days on a slow machine or line. A stop keeps what the node has.
The node has checked 0% of the chain: blocks 0 to 0, and the headers to 0.
The node has checked 1% of the chain: blocks 0 to 4436, and the headers to 335523.
…
The node has checked 99% of the chain: blocks 0 to 332195, and the headers to 335523.
The node has the chain: blocks 0 to 335523.
Building the index in /home/u/.haskoin-indexer/bchtest4 from the block files in /home/u/.haskoin-indexer/bchtest4/node/testnet4/blocks.
```

The node of testnet4 had the chain in 5 minutes, and the index was
built 12 seconds later (December 2026). The rest of this section is
about a node of Bitcoin Cash Node that you run, with `--node`, except
[The date of expiry of Bitcoin Cash Node](#the-date-of-expiry-of-bitcoin-cash-node), which is about both.

## The node of Bitcoin Cash Node

Bitcoin Cash Node keeps the data folder, the cookie and the ports of the
RPC of Bitcoin Core: `~/.bitcoin`, and the RPC at 8332 on mainnet and
18443 on regtest. On testnet4, its files are in `DIR/testnet4`, as with
Bitcoin Core, and its RPC is at 28332. So [The data folder and
`-blocksdir`](own-node.md#the-data-folder-and--blocksdir) and [The RPC and the user](own-node.md#the-rpc-and-the-user) hold for it too. A machine
that runs a node of each chain gives one of them another data folder
(`-datadir`) and another port of the RPC (`rpcport`), and the indexer of
that one gets `--node DIR` and `--node-rpc`. Beside a node of Bitcoin
Core whose notifications are on port 28332, as in [One network](own-node.md#one-network), a node
of testnet4 of Bitcoin Cash Node cannot take that port for its RPC:
give it another too.

For a node of mainnet, the `bitcoin.conf` of its data folder needs these
two lines:

```
zmqpubhashtx=tcp://127.0.0.1:28342
zmqpubhashblock=tcp://127.0.0.1:28342
```

Bitcoin Cash Node has no notification `sequence`. It sends `hashtx` for
each transaction that enters its mempool, and for each transaction of a
block that joins or leaves the chain, and `hashblock` for each new best
block. The two must be on one address: the node then names the
transactions of a block before the block, and the indexer reads them in
that order. No default of Bitcoin Core or of Bitcoin Cash Node takes
port 28342. As with Bitcoin Core, the RPC must be on, which is the
default of `bitcoind`, the node must not be pruned, and the indexer runs
as the user that runs the node.

The node publishes what the indexer needs when `getzmqnotifications`
names `pubhashblock` and `pubhashtx` with one address. Here a node of
regtest, whose data folder is `node`, with the two lines on port 28343:

```console
$ bitcoin-cli -regtest -datadir=node getzmqnotifications
[
  {
    "type": "pubhashblock",
    "address": "tcp://127.0.0.1:28343"
  },
  {
    "type": "pubhashtx",
    "address": "tcp://127.0.0.1:28343"
  }
]
```

A node that publishes one of the two, or each on its own address, or
none, is followed without them: the indexer says which lines to set,
with `The node does not publish the ZeroMQ notifications hashtx and
hashblock on one address, …`, follows the node's files every 5 seconds,
and compares its mempool with the node's every 30 seconds. `/health`
fails meanwhile.

## The mempool of Bitcoin Cash

No message of the node says that a transaction left its mempool without
a block: in conflict with a block, expired, or evicted from a full
mempool. So the indexer takes each message as a hint, which it checks
through the RPC, and compares its whole mempool with the list of the
node's (`getrawmempool`) every 30 seconds, after each new best block,
and when a message was lost. A transaction that left the node's mempool
in silence leaves the answers within 30 seconds.

A lost message is normal. The node keeps 1,000 messages at most for the
indexer, and has no option for more: each block of more than 1,000
transactions loses some. The indexer keeps 20,000 messages at most
while it reads blocks, and drops the next ones the same way, which a
block of more than 20,000 transactions causes, and a node that
downloads the chain. The indexer then compares its whole mempool,
and `/health` does not fail. The log says it once for each connection to
the node: `Messages of the node were lost, and the indexer compares its
whole mempool with the node's. …`

While the indexer compares its whole mempool for the first time after
it connects to the node, `/health` stays healthy and says that the
mempool is not synced: haskoin-wallet waits. `/health` fails while the
indexer cannot hear the notifications or reach the RPC, and while the
node is past its date of expiry.

## Tokens

An output that holds CashTokens has the address of its locking script.
The answers about that address and its transactions give it, with two
fields more, as haskoin-store does: `pkscript` is the whole field of the
output, the prefix of the tokens (`ef…`) and then the locking script,
and `token` gives the category of the tokens, their amount, and the NFT
with its capability and its commitment, when the output holds one. A
token-aware CashAddr (type 2 or 3) gets the answers of an address that
nothing paid, as from haskoin-store. The routes of haskoin-store for
tokens (`/address/ADDRESS/tokens`, `/token/CATEGORY/holders`,
`/token/CATEGORY/unspent`, `/token/CATEGORY/transactions`) answer 404:
haskoin-wallet does not ask them.

## The date of expiry of Bitcoin Cash Node

A release of Bitcoin Cash Node expires at the next upgrade of the
network: on mainnet, 29.2.0 expires on 2027-05-15 at 12:00 UTC. From 30
days before, the indexer writes on its standard error, once a day: `The
node's release of Bitcoin Cash Node expires in N days, on DATE: update
the node before then. …`. After that date, the node refuses every call
of its RPC until it is updated, or started with `expire=0`. The indexer
then writes `The node refuses every call of the indexer: its release of
Bitcoin Cash Node is past its date of expiry. …`, and `/health` fails. It
answers from the blocks and the mempool that it saw last, follows
nothing new, and asks the node every 5 seconds. When the node answers
again, the indexer compares its whole mempool with the node's, and goes
on.

The node that the indexer runs expires the same way, and the lines say
what to do in its case: `… expires in N days, on DATE: before then, give
the indexer the bitcoind of a newer release with --bitcoind PATH, or
update the indexer, whose newer releases download a newer Bitcoin Cash
Node. …`. The indexer never starts its node with `expire=0`: a node
past its date may follow rules that the network has left. A first start
whose node is past its date cannot wait for the chain: the indexer
stops the node, and ends with the exit code 1 and `The node refuses
every call of the indexer: its release of Bitcoin Cash Node is past its
date of expiry, and the indexer cannot build its index without it. …`.

The indexer is checked against Bitcoin Cash Node 29.2, and warns of any
other release, as with Bitcoin Core ([The version](own-node.md#the-version)).

## One-minute blocks, from May 2027

The upgrade of May 2027 makes the blocks of Bitcoin Cash one minute
apart (CHIP-2025-03 "Faster Blocks"), on its mainnet, testnet4 and
regtest. A chain switches at its first block whose median time is at or
after 2027-05-15 at 12:00 UTC: the median of the times of that block and
of the 10 blocks below it. That block is the last ten-minute block. Each
block above it is a one-minute block, with a tenth of the subsidy, and
the subsidy halves after 2,100,000 one-minute blocks, which take the
time of 210,000 ten-minute blocks.

The indexer answers the `subsidy` of a block by these rules, in
`/block/best`, `/block/heights` and `/block/latest`, in both modes, with
the code that Haskoin Store 3 answers it with. On mainnet, the block
that switches the chain pays 312,500,000 satoshis, and the block above
it 31,250,000. The block that switches the chain is the one of the
chain that the node follows: after a reorganisation that replaces it,
the indexer answers each block with the subsidy of the new chain. The
blocks before the switch, and every block of Bitcoin, are answered as
before.

`/health` then lets the best block be 90 minutes old, not 8 hours
(`--block-timeout`, [Options](options.md)).

The whole index keeps the same count of blocks in memory as before,
100, which a chain of one-minute blocks makes in about 100 minutes, not
in 17 hours. A reorganisation deeper than these blocks still needs a new
build ([Messages](messages.md)).

No release of Bitcoin Cash Node makes these blocks yet: 29.2.0 expires
at the upgrade ([The date of expiry of Bitcoin Cash Node](#the-date-of-expiry-of-bitcoin-cash-node)). The
indexer's rules are checked against the test vectors of the
specification, not yet against a node.

## A first start on Bitcoin Cash

A first start on the regtest node above, whose best block is 102, with
an output of 1,000 tokens in that block:

```console
$ haskoin-indexer --net bchreg --node node --dir index
Building the index in index from the block files in node/regtest/blocks.
This takes a while. If the program stops, the next start goes on from the last step done.
Read the list of the node's blocks in 0.0 s: the index takes blocks 0 to 2.
The build may use 24 cores and 3.9 GiB of memory.
Step 1 of 4: reading the blocks.
Step 1 of 4 done in 0.1 s.
Step 2 of 4: finding the input that spends each output.
Step 2 of 4 done in 0.0 s.
Step 3 of 4: sorting the ids of the transactions.
Step 3 of 4 done in 0.0 s.
Step 4 of 4: sorting the addresses.
Step 4 of 4 done in 0.0 s.
The index is complete: blocks 0 to 2, in 0.2 s.
Opening the index and reading the node's newer blocks.
Serving blocks 0 to 102 on 127.0.0.1:3000 with 4 cores.
It follows the node through its RPC at http://127.0.0.1:18443 and its ZeroMQ notifications.
The indexer hears the node at tcp://127.0.0.1:28343, and compares its whole mempool with the node's.
The indexer has the node's mempool: 0 transactions.
```

Then, from another terminal, the unspent output with the tokens, and the
balance of its address:

```console
$ curl 'http://127.0.0.1:3000/address/unspent?addresses=bchreg:qravj54fm0ea5ufsdd0lak2y5t6swr3w65xx0wjgma'
[{"address":"bchreg:qravj54fm0ea5ufsdd0lak2y5t6swr3w65xx0wjgma","block":{"height":102,"position":1},"txid":"80e6d84216b7fee03aee2c55b478366526d3036153196e0c80b79ca70fbff582","index":0,"pkscript":"efc5bf1e909b4a061adb21b0d7a0d06e57d3dc3f744efe633604690dafc3e8a21310fde80376a914fac952a9dbf3da71306b5ffed944a2f5070e2ed588ac","value":10000,"token":{"category":"13a2e8c3af0d69043663fe4e743fdcd3576ed0a0d7b021db1a064a9b901ebfc5","amount":"1000"}}]
$ curl 'http://127.0.0.1:3000/address/balances?addresses=bchreg:qravj54fm0ea5ufsdd0lak2y5t6swr3w65xx0wjgma'
[{"address":"bchreg:qravj54fm0ea5ufsdd0lak2y5t6swr3w65xx0wjgma","confirmed":10000,"unconfirmed":0,"utxo":1,"txs":1,"received":10000}]
```
