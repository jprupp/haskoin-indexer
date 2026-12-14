# The one-minute blocks of Bitcoin Cash

The switch of May 2027 (CHIP-2025-03 "Faster Blocks"): the height at which
a chain switches, `Haskoin.Indexer.FasterBlocks`, the subsidy of a block
answer, and their specs. The design and its cost: `docs/design/mempool-and-node.md`, "The
one-minute blocks of Bitcoin Cash".

## The code

- The height of the switch is the field `switched` of `Layers`, of
  `Confirmed`, of the `Follower` of wallet mode and of `Published`. Change
  the tip layer of `Layers` with `setTip` only: its constructor is hidden,
  but a record update of `tip` compiles, and keeps the switch of the chain
  before.
- `blockSubsidy` of haskoin-core does not look at the network: a `Just`
  height on Bitcoin would pay a tenth. Only `chainSwitch` and `switchAfter`
  make that height, and they give `Nothing` on Bitcoin.
- A step of the wallet follower asks `walletSwitch` before it changes the
  wallet: the chain is the lines up to a height, plus the time of the block
  that joins. A read that fails then changes no file.
- The subsidy of a block follows from the blocks below it alone: two
  branches never give one block two subsidies.

## The specs

- No reorganisation of `test/data/bch-regtest` moves the switch: its stale
  branches are 2 blocks long, and the median time of block h is the time
  of block h - 5. `cashRegtestFasterAt` sets the switch at block 25 or 125;
  `Wallet.Follow.FasterBlocksSpec` moves it with made blocks.
- The node of `test/data/bch-regtest` wrote blocks 123 to 126 in its block
  file in the order 126, 124, 125, 123. A folder at the best block 124 or
  126: `grownToFrom` with block 123 as the last block and the best block
  as the last undo record (`FasterBlocksSpec.followed`).
- The median time of block h is the time of block h - 5 only from height
  10 up, on a chain of rising times: below, `medianTimePast` of
  haskoin-core takes the middle of fewer blocks, the later of two.
- No released node makes one-minute blocks (Bitcoin Cash Node 29.2.0
  expires at the upgrade): the trial `store-compare` makes its own blocks
  dated after it (`Trial.Cash.FasterBlocks`).
