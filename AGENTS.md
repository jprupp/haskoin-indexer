# haskoin-indexer

`haskoin-indexer` answers the questions that haskoin-wallet (`hw`) asks its
server, in the place of haskoin-store, and has no database. It reads the
block and undo files of a Bitcoin Core or Bitcoin Cash Node on the same
machine; whole-index mode needs an unpruned one (wallet mode prunes its own). It keeps flat arrays and sorted files of its own for the
blocks that are 100 or more below the best block, and the last blocks and
the mempool in memory. It is Haskell, with kernels in C for the first
build.

`docs/design/` is the design, one file a part: the files, the first build,
how the indexer follows the chain, the tests, the decisions. Its
`README.md` lists the files; read only the one the task needs. Wallet mode
is in `docs/design/wallet/`. `build-order.md` says which steps are written
and which are not.

What is known about the code is in [claude-notes](claude-notes/README.md): read its index first.

Use [Haskoin's rules](../../AGENTS.md) and [skills](../../.agents/skills) in the umbrella checkout.
Standalone: [rules](https://github.com/jprupp/haskoin/blob/master/AGENTS.md) and
[skills](https://github.com/jprupp/haskoin/tree/master/.agents/skills).
