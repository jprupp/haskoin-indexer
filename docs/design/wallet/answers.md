# The answers of wallet mode

**The problem.** `hw` asks wallet mode the questions that it asks
haskoin-store, and takes an empty answer for an address as an address
that was never used: it gives that address out again, and counts no
coin on it. A wallet index holds the past of its watched addresses only.
An index that answered "nothing" for an address that it does not know
would hide a user's coins, silently. So each answer is the whole index's,
byte for byte, or a refusal that says why. The one exception is the id
of a transaction that the index does not hold, which is left out
("A transaction id that the index does not hold").

**The design.** The answers are the `Answers` of the whole index, read
from a wallet index (`Haskoin.Indexer.Wallet.Web.Answers`), and the
routes, the gate, the limits and the JSON are the whole index's. The
mempool goes over the chain with the functions of the whole index, so
the unconfirmed balance, the order of a list and the spenders from the
mempool are the same. The lists of a wallet are whole, so a page is cut
from the whole list, where the whole index reads only the page.

| Route | Wallet mode answers | Refuses |
|---|---|---|
| `/block/best`, `/block/heights`, `/block/latest` with `notx` | every height, from the lines of `blocks.dat`; `tx` is empty and `outputs` is 0: the store keeps no coinbase, and `hw` reads neither | the same without `notx`, which asks for every id |
| `/transactions/block/HASH` | a block of the tip layer, read again through the node: each transaction whole, the spenders of the outputs of the wallet transactions | a block below the tip layer, and one that the node no longer holds |
| `/transactions`, `/transactions/raw` | the mempool, then the records; an id that neither holds is left out, as haskoin-store and the whole index leave out what they do not hold | |
| `/address/balances`, `/address/ADDRESS/transactions`, `/address/unspent` | a watched address, and an address that was never used | an unknown address, and an address that is not watched and may have been used |
| a start at a hash | a transaction of the mempool or of the records, a block of the tip layer; no start for a left id, nor for an id of the node's mempool while the node is behind the index | any other hash |
| `POST /transactions` | a transaction of the records is in a block, as the whole index answers; any other goes to the node, and the answer goes at once | |
| `/health` | the checks of the whole index on the newest block of the wallet, and a check of its own, `wallet`, with the refused addresses and a first sync; until a sync has ended, a check `preparation`, which fails, in the place of those of the node, the blocks and the mempool ("During a sync") | |

Every refusal of the last column but those of the blocks, and
`POST /transactions`, also holds for every question until the first
sync of the index, or a new first sync, has ended ("During a sync"
below). The blocks and `/health` are answered then too.

**During a sync.** Until a sync has read the node's whole chain, an
address whose blocks the index has not read would be answered as never
used, and a transaction that it has not read as unknown. haskoin-store,
whose index is never partial by design, does not do this: the whole
index serves only once its first build is over. `hw` asks `/health`
before any other question, but another client would be misled. So from
the first start (the file `first-sync` of the generation) or from the
start of a new first sync (its file `carried-ids`) until the sync has
ended, every question about addresses and transactions, the transactions
of a block, a start at a hash and `POST /transactions` are refused, with
one sentence (`Wallet.Web.Refusals.syncRefusal`): which sync runs, how
far the index has read of the node's best header, in the words of the
program's progress lines, and that the index answers once it has the
node's chain. Both marks are files of the index: a stop does not end a
sync, and a later start refuses until it has ended. An index of a
version that wrote no mark is past its first sync.

A sync ends by the rule of the end of a new first sync
(`Course.newSyncEnd`): the index is at the node's best block, the node
has every block of its headers and is past its first download, and the
indexer has read the node's whole mempool. A node of regtest counts as
past its first download, since a node of a new chain stays in it until a
block is mined; the first sync still waits while the node has headers
more than 3 blocks above the index, as when a peer feeds it
(`nodeDownloads`). A peer that the node finds only
after the index's first look comes too late: the sync has ended at the
node's chain as it was, as on a new chain. A later start of an index
whose sync has ended reads the blocks that came meanwhile and answers as
an index behind its node, which `/health` says.

The blocks are answered during a sync: a height is answered only once
the index has read it, as haskoin-store answers a height that it has.
`/health` is how a client learns the state: until the sync has ended it
is not healthy, at any height. Its report is the one of a Haskoin Store
that builds its database: the check `service`, and a check
`preparation`, which always fails, in the place of the checks of the
node, the blocks and the mempool (`Wallet.Web.Published.preparationCheck`).
Its text and its field `step` are the sentence of the refusal but for
its last part (`syncSentence`); its `phase` is `bootstrap`,
`waiting-for-download` while the index stands at the node's best block
and the node downloads the chain, or `waiting-for-node` while the node
has given no answer. One fact, the mark of the sync as the follower last
gave it (`Published.syncing`), decides the refusal and the check, so
`/health` is never healthy while a question is refused for a sync. A
`/health` that was healthy a few blocks below the node's headers, while
the routes still refused, made `hw` fail with the refusal. `hw` now says
that the server is building its database, or that its node is still
downloading the chain. The status of a refusal is that of the others,
400 with `user-error`: haskoin-store's `behind-fleet` (503) says "not
now", but its message is fixed, and the sentence of how far the sync is
would be lost.

**A transaction id that the index does not hold.** It is left out of
the answer of `/transactions` and of `/transactions/raw`, as
haskoin-store and the whole index leave it out. A wallet index cannot
tell an id of the chain that it does not keep from one that the chain
does not have, and the first design refused both, for the reason of the
addresses. That was rejected (2026-12-19), because `hw` holds ids that
this index never held, and asks for them:

- At each sync, `hw` asks for every unconfirmed transaction that its
  database names, and for the parents of its pending transactions. After
  a change of server, which the manual of `hw` advises while the first
  sync of the index runs, one of them may be in no block and in no
  mempool: replaced, or never relayed to the node of the indexer. The
  same holds after the index was deleted and built again.
- Before it deletes a transaction, `hw` asks whether the server knows
  it. A sending that the node never took is one that the index never
  held.

One refused id refuses the whole question, so `hw sync` failed at every
run, with no way out but a full sync, and the deletion was refused.
Three lists of ids to leave out came first, each for one case: the left
ids, the ids of the node's mempool while the node is behind the index,
and the ids that the node took from `POST /transactions` in the last
60 s. The cases above have no such list: the index never saw the id.

An id left out hides no coin, as an address answered empty would. The
answers about the addresses count the transactions that the index gives
by id, and no other. And `hw` marks dead an unconfirmed transaction that
its server no longer lists, as it does with haskoin-store. The cost: for
a confirmed transaction of another wallet, the whole index gives the
transaction where wallet mode gives nothing, with no sentence.

**A transaction that the routes publish.** The node announces it to the
follower a moment after it takes it. `hw` asks for it at once, and then
once a second for 10 s, until the server lists it: haskoin-store and the
whole index answer the publication without a wait too, and leave out the
id until they hold it. So does wallet mode, which leaves out every id
that it does not hold. An answer to the publication that waited until
the follower held the transaction was rejected: it held the readers of
the wallet index meanwhile, which the follower waits for after an undo.

A refusal is the error of haskoin-store for an error of the user: status
400, `{"error":"user-error","message":...}`, and a sentence that names the
address, the id or the hash. The command of `hw` fails with that sentence
in its message, so the user learns why. The log of the server gets no line
for a refusal: it would name an address of the user. A question about
several addresses is refused whole, by the first refused one: a part of an
answer would look like the whole.

**The rule for an address.** An address is watched when its script is
the wallet's, as an output pays the wallet ("The whole script"): its key
alone would give a stranger's script with the key of a watched address
the past of that address. A watched address that is not unknown is
answered. An unknown address is refused, with the way out: a new first
sync. An address whose key two watched addresses with different scripts
have is refused, whatever its script: no record holds the past of each.
An address that is not watched is answered as never used when its key
is in none of the seen set, the key sets of the tip layer and the
addresses of the mempool: the seen set may hold a key that no block
paid, never miss one that a block did. Otherwise it is refused. These
hold the key of every output, the wallet's included, so a stranger's
script with a watched key is refused or never used, never answered with
the wallet's past. An address with no key, which no script can pay, is
never used, as in the whole index. The mempool layer is the whole
index's, which keys what it holds by the key alone: of what it holds for
the key of an address, an answer takes the outputs whose script is the
wallet's, their spends, and the transactions that hold one of them.

**What differs from haskoin-store.** A spender record has no spender
on its outputs. In the transactions of a block, the outputs of a
transaction that is not a wallet transaction have no spender, from the
blocks or from the mempool. A transaction that the wallet does not keep
and that is already in a block goes to the node, which answers that it
has it: wallet mode answers 202, where the whole index answers 200 with
its id. The spec of the answers checks every other answer against the
whole index, byte for byte, on the regtest chains of both programs, at
the last block and at a block before a fold, with and without
transactions in the mempool; and each refusal with its status and JSON.

**`/health`.** The checks are those of the whole index on the newest
block of the wallet, with what the indexer knows of its node, which it
asks every 10 s from its start, while it reads blocks too
(`Follow.Node.watchPeers`), and at once when blocks leave the chain,
before the first undo reaches the answers. What wallet mode has of its
own is said with the fields that Haskoin Store has for the same state
(`Web.Health.Course`, `Wallet.Web.Published.walletReport`):

- Until a first sync, or a new one, has ended, the check `preparation`
  stands for the checks of the node, the blocks and the mempool, and
  fails at any height ("During a sync" above).
- During the read of the blocks that came while the program was
  stopped, the check of the node fails with `checking`, the blocks read
  of the node's, as a Haskoin Store that checks its chain at each start;
  `zmq` is false, since the indexer does not listen yet. `hw` says that
  the server is checking its chain against its node, as after each
  start. The check of the blocks fails too more than 3 blocks below the
  node's best header.
- Once the follower ended, the check of the node fails with `stop`, the
  reason, and `zmq` false.
- While the node is behind the index, the answers leave the node's
  mempool out, so `synced` of the check of the mempool is false and
  `restoring` true: `hw` waits, where a sync would take its own
  unconfirmed transactions, which the answers leave out, for
  transactions that the network forgot (`deadTransactions`).
- While the node disagrees with itself, the index stays at its best
  block and the node's mempool may not fit it: `restoring` is true.
- The pending entries of the mempool of wallet mode, which wait out of
  the answers for an output, are `held` of the check of the mempool,
  counted at each change, and make it `restoring`.
- Until the indexer has the node's whole mempool, the report is healthy,
  `synced` is false and `restoring` true: `hw` says that the server is still loading its
  unconfirmed transactions, and syncs nothing. Measured on 2026-12-09
  on regtest and on testnet4 with a mempool of about 50 transactions:
  `hw` said "still loading" for 0.2 s at the end of a first sync, and
  for 0.3 s after the port first answered at a start of an index that
  has its chain. The whole index reads a mainnet mempool of 32,000
  transactions in 2 s ("Measured on mainnet" under "The mempool and the
  node"), and wallet mode reads it the same way.

A check of the indexer's own type, `wallet`, the last of the list, holds
the rest. Its data is `{"first-sync": null, "height": H,
"refused-addresses": N}`, where N counts every watched address of a
refused key, with `{"height": H, "node-height": N}` for `first-sync` while
the follower reads the node's chain by height. `height` is the height of
the index's newest block, in every state, and `null` before its first
block, since 0 is the height after block 0. It is the one height of the
index that the report gives in each stage of a first sync: `first-sync`
covers the read by height only, and the check `blocks` is not in the
report until the first sync ends. Without it, a client that draws how far
a first sync is would lose the height while the index keeps up with a
node that downloads the chain, the common case with a new node. The
check never fails, so the refused addresses change neither `ok` nor the
status. It is degraded, with a sentence for each reason in
its text, while the index refuses addresses (one sentence for those that a
deleted block paid and one for those whose key another address of the
wallet has) and while the follower waits for the node (a node behind the
index, blocks that the node no longer has, a node that contradicts
itself). A reader passes over a check of a type that it does not know, as
the format asks: `hw` goes on syncing, and stops at the refusal of an
address that it asks. The log says the sentence of the addresses that a
deleted block paid too, once the index has the node's chain at each start
and each time that their count grows, for a user who reads the log of a
service and not `/health`.

**One state a question.** A question reads one value from its first
read to the last byte of its answer: the value that the follower gave
the readers of the wallet index last ("Readers" in "The wallet index"),
held for the question, from which it takes the wallet, with the seen
set of its store's commit, and the mempool. The follower keeps its own
value; the routes take a function that picks in it what they read, and
the program gives them the network and the node once. The routes encode
an answer whole before the question ends, and none streams. A slow
question holds alive the files of its wallet's store and of its seen
set, which a later fold or merge deletes from the folder but the system
keeps open; and it holds back the first fold after an undo, which waits
for the questions on a wallet from before the undo. `/health` reads no
file of the store, and holds nothing.

**Measured** on 2026-12-08, release build, `-N4`, through the routes, on
2,000 made blocks of 1 to 3 transactions that pay 50 watched addresses
(1,871 blocks folded, 128 in the tip layer), the median of 200 answers:
the best block 3 µs; 100 blocks by height 141 µs; the transactions of a
block of the tip layer 22 µs; one transaction 7 µs, 100 transactions
0.8 ms, 100 raw 81 µs; the balances of the 50 addresses 1.1 ms; the 100
newest transactions of one address 0.23 ms, all of them (22 kB of JSON)
0.64 ms; its unspent outputs 0.21 ms; an address never used, which reads
the seen set, 71 µs. The unspent outputs of the 50 addresses at once,
765 kB of JSON, took 11.7 ms and allocated 92 MB: the view reads and
decodes the record of an output's transaction once for each output.
These numbers are from before the comparison of the whole script. On a
chain of an extended public key, each watched address asked, and each
entry of the mempool at its key, now costs one derivation of a script
more, 25 µs ("The whole script"): about 1.3 ms more for the balances of
50 addresses (computed, not measured through the routes).
