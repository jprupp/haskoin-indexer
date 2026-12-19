# Routes

The routes are those of haskoin-store that haskoin-wallet asks, with the
same parameters, the same JSON and the same errors. A route that takes a
list also takes it under `POST`, in a form
(`Content-Type: application/x-www-form-urlencoded`), as haskoin-store does.

| Route | Parameters |
|---|---|
| `GET /block/best` | `notx` |
| `GET /block/heights` | `heights`, `notx` |
| `GET /block/latest` | `notx` |
| `GET /transactions/block/HASH` | |
| `GET /transactions` | `txids` |
| `GET /transactions/raw` | `txids` |
| `GET /address/balances` | `addresses` |
| `GET /address/ADDRESS/transactions` | `limit`, `offset`, `height` |
| `GET /address/unspent` | `addresses`, `limit`, `offset`, `height` |
| `GET /health` | |
| `POST /transactions` | the transaction in hex, in the body |

Every answer joins the node's mempool to the chain, as haskoin-store
does: an unconfirmed transaction comes first in a list, the balance of an
address counts what the mempool pays it as unconfirmed, and an output that
the mempool spends is no longer unspent. A transaction that leaves the
mempool without a block, replaced or in conflict with a block, is gone
from the answers. An id that the indexer does not hold is left out of the
answer of `/transactions` and of `/transactions/raw`, which gives the
others: it is no error, as with haskoin-store.

Two routes depend on the node:

- `POST /transactions` gives the transaction to the node
  (`sendrawtransaction`). It answers 202 with
  `{"txid":"…","message":"A full node took the transaction."}` when the
  node takes it or has it in its mempool already, 400 with `A node
  refused the transaction: REASON` and the node's reason when it refuses
  it, and 500 when the node cannot be reached, is still loading at its
  start, or is a release of Bitcoin Cash Node past its date of expiry. A
  transaction that a block holds already gets 200 and its id alone,
  `{"txid":"…"}`, as from haskoin-store: without a question to the node
  when the block is one of the index, and also when the node says that a
  block of its chain holds it (its error −27), such as a block that the
  index has not read yet. Any other error of the node is a refusal, also
  one whose words say "already". The route takes no parameter: the
  indexer does not have the protection against key exposure of
  haskoin-store 3.0.0 (`protect=true`, with `exempt`), and refuses such
  a request with 400 `Unknown parameter: protect`, so that a transaction
  is never published without the check that its sender asked for.
- `GET /health` answers in the format of Haskoin Store 3, so that a
  client reads the indexer and Haskoin Store with the same code: [The
  report of `/health`](#the-report-of-health).

The other routes of haskoin-store answer 404. The answers differ from those
of haskoin-store in a few cases, which the design lists in
[its decisions](design/decisions.md), decision 4.

A request that is wrong gets the error of Haskoin Store 3, with the same
status and JSON, so that haskoin-wallet reads both servers alike: 400
with `Unknown parameter: foo` for a parameter that the route does not
take, `Invalid value for parameter limit: zz` for a value that does not
parse, `Missing parameter addresses`, or one of the bounds of [Limits](#limits);
404 for an address or a hash of the path that does not parse. A method
that a path does not have gets 405, with the methods of the path in the
header `Allow` and in the body:

```json
{"error":"method-not-allowed","message":"Method not allowed: the path has GET, HEAD, POST","allow":["GET","HEAD","POST"]}
```

An `OPTIONS` request gets that 405 too, or 404 on another path, as from
Haskoin Store: neither server answers the request that a browser sends
before a page of another site asks it something.

A client of another machine, which reaches the server when it listens with
`--host`, gets the answers compressed as Haskoin Store 3 compresses them,
with the same rules and the same bytes, when it asks for it in
`Accept-Encoding`: with zstd when it weighs zstd as much as gzip or more,
with gzip when it asks for gzip alone (`Accept-Encoding: gzip`), as
haskoin-wallet does. An answer under 860 bytes stays plain, and every
answer says `Vary: Accept-Encoding`. With gzip, the answers of the sync of
a wallet are 2.8 times smaller on average, and arrive 2.3 to 2.6 times
sooner through a link of 10 to 100 Mbit/s. zstd makes them smaller still,
for less processor time: the page of the 200,000 transactions of an
address, 23.2 MB of JSON, is 9.0 MB in gzip after 0.11 s of the server,
and 7.1 MB in zstd after 0.03 s. A client on this machine, through
`127.0.0.1` or `::1`, gets every answer plain, even when it asks for a
coding: there the bytes cost nothing to send, and compression would only
cost the server processor time, which it takes from the other answers. A
proxy on this machine in front of the indexer, or a tunnel to it, gets
them plain too, and can compress them itself. haskoin-store compresses
for every client that asks, on its own machine too.

## The report of `/health`

`GET /health` says whether a client can rely on the indexer now. The
answer is the one of Haskoin Store 3 (`Health` of `Haskoin.Store.Data`,
in haskoin-core 4.0.0): a list of checks, each with its type, whether it
is `ok`, whether it is `degraded`, a `text` for people and `data` for
programs. The status is 200 when no check fails, and 503, with
`Retry-After: 5`, when one does. A degraded check does not fail: it
tells the operator to look. Every answer has `Cache-Control: no-store`.
The report of an indexer of regtest that follows its node, with the
lines broken here:

```json
{"ok":true,"degraded":false,
 "text":"Healthy. The index has every block up to the best header of the node, at height 240. Its best block is 600 seconds old, with no limit.",
 "checks":[
  {"type":"service","ok":true,"degraded":false,
   "text":"haskoin-indexer 0.1.0 on btcreg.",
   "data":{"version":"0.1.0","net":"btcreg","time":"2025-06-17T08:46:40Z"}},
  {"type":"node","ok":true,"degraded":false,
   "text":"The indexer follows the node's mempool and blocks.",
   "data":{"rpc":true,"zmq":true,"synced":true,"following":true,"stop":null,"checking":null,"reorganising":false}},
  {"type":"blocks","ok":true,"degraded":false,
   "text":"The index has every block up to the best header of the node, at height 240. Its best block is 600 seconds old, with no limit.",
   "data":{"headers":240,"blocks":240,"lag":0,"max-lag":3,"age":600,"max-age":-1}},
  {"type":"mempool","ok":true,"degraded":false,
   "text":"The indexer has the node's mempool.",
   "data":{"synced":true,"primed":true,"restoring":false,"dirty":false,"known":0,"held":0,"pending":0,"max-pending":10000,"age":600,"max-age":1800}}]}
```

| Check | It fails when | Its data |
|---|---|---|
| `service` | never | The version of the indexer, its network and the time. haskoin-wallet reads the network there |
| `node` | the node did not answer its RPC the last time that the indexer asked (`rpc`); the indexer does not hear the node's notifications (`zmq`); the node is in its first download (`synced`); in wallet mode, the indexer reads the blocks of a start (`checking`), or its follower ended (`stop`) | The text is the line of the log for the trouble ([Messages](messages.md)) |
| `blocks` | the index is more than 3 blocks below the node's best header; the best block is older than `--block-timeout` (by default, the limit of the network, and none on regtest); the node did not say its best header yet (`headers` is `null`) | The two heights, their difference and the age of the best block, with their limits; `max-age` is `-1` for no limit |
| `mempool` | never. It is degraded when no transaction or block came for `--tx-timeout`, or more than 10,000 transactions are still to read | `synced` says whether the indexer has the node's whole mempool, `primed` whether it had it once since its start, `restoring` whether the answers may lack transactions of the node's mempool ([below](#what-haskoin-wallet-does-with-the-report)), `pending` the transactions still to read, `held` those that spend outputs that the indexer does not have |
| `preparation` | always: wallet mode answers it, in the place of `node`, `blocks` and `mempool`, until its first sync, or a new first sync, has ended | `phase` is `bootstrap` while the index reads the chain, `waiting-for-download` while it waits for the node's download, `waiting-for-node` while the node has not answered; `step` says how far the sync is, in the words of the refusals ([What wallet mode answers](wallet-mode.md#what-wallet-mode-answers)) |
| `wallet` | never: wallet mode adds it. It is degraded while the index refuses addresses, or its follower waits for the node | `refused-addresses`; `height`, the height of the index's newest block in every state, `null` before its first block; and `first-sync`: the heights of the index and of the node while the index reads the node's chain by height |

The indexer has no database, no fleet and no price service, so it has no
check of the types `database`, `fleet` and `prices` of Haskoin Store. A
regtest node counts as past its first download, as in Haskoin Store: its
flag says only that its best block is more than a day old. Unlike Haskoin Store, the indexer does not count the age of a block that
is dated ahead of the clock from when it first heard of it: its age is 0
until the clock passes its date.

### What haskoin-wallet does with the report

haskoin-wallet asks `/health` before each sync, and refuses a server
that is not healthy, with the reason in its own words, from the data of
the checks that fail. A wallet must not sync while the answers lack one
of its unconfirmed transactions: it would take it for a transaction that
the network forgot. haskoin-wallet 0.10.0 refuses a server whose
report is healthy while `synced` of the check `mempool` is false. A
later haskoin-wallet refuses it while `restoring` is true instead, and
syncs from a server whose mempool is only not `synced`.

So in every state where the indexer answers and its answers may lack a
transaction of the node's mempool, a check fails or `restoring` is true.
No state of the indexer is only not `synced`. `restoring` is true:

- while the indexer reads the node's whole mempool: at a start, where
  the answers have no mempool yet, and after a lost message or a new
  connection to the node, where they keep the mempool before the read.
  A node that started a moment ago may still load the mempool that it
  kept on its drive (`"loaded": false` of its `getmempoolinfo`): the
  indexer waits for it before it reads, and `pending` is 0 meanwhile;
- while transactions of the node's mempool wait out of the answers,
  because an output that they spend was found nowhere (`held`): a block
  confirmed their parent just before the indexer asked the node for
  them. They join at the next block: on Bitcoin, the whole index reads
  the node's whole mempool again once it has followed it;
- in wallet mode, while the node is behind the index, when the answers
  leave the node's mempool out, and while the node disagrees with
  itself, when the index stays on a chain that the node may have left.

Haskoin Store 3 says `restoring` only after a reorganisation, until it
has read the node's whole mempool again. The indexer does not read it
again: Bitcoin Core names the transactions that come back in its
notifications, and Bitcoin Cash Node is compared with the indexer after
each new best block. In the moment between the step that takes a block
off the chain and the next change of the mempool, the answers lack the
transactions of that block, and `/health` does not say so.

| State of the indexer | Status | `synced`, `restoring` | What `hw sync` 0.10.0 says | A haskoin-wallet that reads `restoring` |
|---|---|---|---|---|
| It follows its node | 200 | true, false | Nothing: it syncs | Syncs |
| It reads the node's whole mempool, at its start and after it lost the node, or waits for a node that still loads its own | 200 | false, true | `The store at URL is still loading its unconfirmed transactions. Try again in a few minutes` | Refuses |
| Transactions of the node's mempool wait for an output that they spend (`held` above 0) | 200 | true, true | Nothing: it syncs | Refuses |
| The node's RPC does not answer, or the node is past its date of expiry | 503 | false, false | `The store at URL says it is not healthy: its node does not answer, and it gets no news of new blocks and transactions from its node, and it does not know the best block of its node yet` | Refuses |
| It cannot hear the node's notifications | 503 | false, false | `…: it gets no news of new blocks and transactions from its node` | Refuses |
| The node is in its first download | 503 | true, false | `…: its node is still downloading the chain` | Refuses |
| The index is more than 3 blocks below the node | 503 | true, false | `…: its index is N blocks behind the chain it knows` | Refuses |
| The best block is older than the limit | 503 | true, false | `…: its last block is 5 hours old, and it allows 4 hours` | Refuses |
| Wallet mode, in its first sync or a new one | 503 | no check `mempool` | `…: it is building its database` | Refuses |
| Wallet mode, in its first sync, at the node's best block while the node downloads the chain | 503 | no check `mempool` | `…: its node is still downloading the chain` | Refuses |
| Wallet mode, in its first sync, while the node has not answered | 503 | no check `mempool` | `…: it is starting, and its node does not answer yet` | Refuses |
| Wallet mode, while it reads the blocks of a start | 503 | false, false | `…: it is checking its chain against its node, as after each start, and it gets no news of new blocks and transactions from its node` | Refuses |
| Wallet mode, once its follower ended | 503 | false, false | `…: it gets no news of new blocks and transactions from its node, and it stopped following its node (REASON)` | Refuses |
| Wallet mode, while the node is behind the index | 200 | false, true | `The store at URL is still loading its unconfirmed transactions. Try again in a few minutes`: the answers leave the node's mempool out meanwhile | Refuses |
| Wallet mode, while the node disagrees with itself | 200 | true, true | Nothing: it syncs | Refuses |

A report with several checks that fail gets each reason, joined with
`, and`: an index behind a node that downloads the chain is said to be
`N blocks behind` too.

## Limits

| Limit | Value | Error |
|---|---|---|
| Items of a list when no `limit` is given | 100 | |
| Items of a list, also for `limit=0` | 200,000 | |
| `offset` | 50,000 at most | 400, `offset exceeded: 50001 > 50000` |
| Addresses of a request, and heights of `/block/heights?notx=true` | 200,000 | 400, `addresses exceeded: 200001 > 200000` |
| Ids of `/transactions` and of `/transactions/raw`, and heights of `/block/heights` with the ids of the transactions | 5,000 | 400, `txids exceeded: 5001 > 5000`, or `heights exceeded` |
| Bytes of a form | 16 MB: 80 for each of 200,000 items | 413, `request-too-large` |
| Bytes of a transaction to publish | 8,004,096: twice the longest transaction in hex, and 4,096 | 413 |
| Requests answered at once | 100 | A request that waits more than a second for its turn: 429, `{"error":"server-busy"}`, `Retry-After: 1` |

The first four are the defaults of haskoin-store. Haskoin Store 3 refuses
more than 5,000 items named in one request, with the same words; the
indexer keeps the bounds of its answers, since a wallet of many
addresses asks them all at once. For the same reason its bound of a form
is larger than the store's, 1,284,096 bytes.

Of the 100 requests answered at once, a request about one item (one
transaction, one address, a page of at most 100 items) runs as soon as
it is in. The others run in turns, as many as the server has cores
(`--cores`, 4 by default): a request about many items takes one turn,
and a huge one, about more than 5,000 items, as a page of a limit of 0,
takes two. A request that finds too few turns free waits for them in
the order in which the requests came: that wait gives no 429. Many large
requests at once cost more each on few cores, and they would take the
cores of the small ones: this keeps the time of an answer short under
load.
