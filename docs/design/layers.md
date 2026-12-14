# The three layers of an answer

An answer joins three layers, oldest first:

1. **Settled files**: all blocks up to the last fold.
2. **Tip layer**: the blocks after that, in memory. Between 100 and about
   250 blocks.
3. **Mempool layer**: the unconfirmed transactions of the node, in memory.

The tip layer and the mempool layer are immutable values. For each block, a
pure function computes a block summary from the bytes of the block and of its
undo data (`Scan.Summary`): the id of each transaction, what each address
gains and loses, and which outputs are spent. It scans the block with the
kernel of step 2 of the first build, so a fold writes the bytes that the
first build would write. A request takes the current value of the three
layers once and answers from it, so an answer never mixes two states of the
chain.

The tip layer (`Layers.Tip`) keeps, for each block, its record as
`blocks.dat` would hold it, its hash, the place of each transaction in the
block, and, for the fold, its groups of undo entries and the whole id of
each transaction. The other facts of all its blocks are in four arrays of
sorted records: the transaction ids, as in the `txids` file; the spender of
each output that a block of the layer spends; the outputs that pay an
address, as the funding records of step 2; and the spent outputs of an
address. One binary search finds the facts of a key in all the blocks of
the layer. Each fact carries the number of a transaction, so the facts
above a height are those from a number on: a reorganisation and a fold cut
the arrays there. The arrays are sorted again by the sort kernel when
blocks join the layer. On mainnet, a layer of 100 blocks takes 62 to 68 MB
of live data, and a layer of 243 blocks 160 MB, with what the follower
keeps of the node's files ("Following the chain", "Measured").

A transaction of the tip layer is read as a settled one is: its block in
the node's files, its place in the block, the undo data, and the spenders
of its outputs. Only a few small facts come from memory instead of the
settled files: the record of a block, the place of a transaction, the
spender of an output, and the transactions whose id starts with 8 given
bytes. The readers of the settled files take these facts from one
interface (`Settled.Confirmed`), which the settled files give alone or
with the tip layer joined (`Layers`). One reader then serves both layers,
and an answer that names a settled output spent at the tip needs no code
of its own. A reader for each layer would write each answer twice, and
their join once more. For an address, `Answers` joins the outputs that
the tip layer pays to it and spends from it to its record of the address
files: its balance, its counts, its history and its unspent outputs.

The rules that join the mempool to a balance are those of haskoin-store: the
confirmed balance loses the confirmed outputs that the mempool spends, the
unconfirmed balance is the mempool outputs that the mempool does not spend,
and the counts of transactions and of unspent outputs include the mempool.
