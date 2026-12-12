# The comparison with haskoin-store on regtest

What to know before work on `bench/check/store_compare.py`, on
`bench/check/hw_trial.py`, or before a run of either, on Bitcoin or on
Bitcoin Cash. The result and its known causes: decision 4 of
`architecture.md`. What `hw` itself does: `hw.md`.

## Running it

- `python3 -I bench/check/store_compare.py WORK --indexer BIN --bitcoind
  DIR --keep` keeps the chain and the servers (the indexer's log:
  `WORK/indexer.err`); `--reuse` asks again without making the chain,
  `--mempool-only` only the stages; `--stop` stops what `--keep` left.
- `hw_trial.py WORK --hw BIN` runs `hw` on what `--keep` left. It mines
  on the node: the miner of a run of Bitcoin Cash is then behind, and
  the WORK no longer takes `--reuse`.
- The default ports, 39201 on, lie in Linux's range of outgoing ports
  (32768 to 60999): a bind failed twice; `--ports 29201` avoids it. On
  the port of ZeroMQ, Bitcoin Core starts all the same and publishes
  nothing (`getzmqnotifications` is `[]`); Bitcoin Cash Node stops.
- A difference with a cause that `architecture.md` lists is counted by
  `known`, the others go to `WORK/differences.txt`. A change of `known`
  or of the requests: run a stage alone on a kept WORK by `exec` of the
  script without its last line `main()`, then call the stage.

## Haskoin Store 3

- The store is `/bin/haskoin-store` of `ghcr.io/jprupp/haskoin-pod-btcreg`
  or `-bchreg` (3.0.0, the rehearsal of 2026-12-11, database version 31),
  Valkey of `haskoin-test-valkey`: `STORE_IMAGES` and `VALKEY_IMAGE`, by
  the digests of haskoin-wallet's `regtest/images`. No peer: it follows
  the script's node by `--node-rpc`, `--node-blocks` and ZeroMQ.
- It needs `--user 0:0` (the node's files are mode 600), the blocks folder
  mounted at the same path, `hashblock` (and `sequence` or `hashtx`)
  published, and `-maxtipage` on the node, or it waits out a first download.
- It compresses for the loopback, the indexer does not: a client from
  another address (`other_address`) compares the codings.
- Bitcoin Cash Node takes back 10 blocks at most from a peer
  (`bad-header-finalization` past that), any depth by `invalidateblock`.
- Python 3.14 (`compression.zstd`). The run of 2026-12-12: about 25
  minutes on Bitcoin, 35 on Bitcoin Cash, both at once on other ports.
- Some differences come and go with the order in which the store hears
  the node: its `held` of `/health` after the reorganisation at the end
  of the Bitcoin chain (`uncounted_held`), the second of a transaction
  given back on Bitcoin Cash (`returned_late`). A cause seen once is
  not gone because the next run lacks it.
- `differences.txt` names the check and field of a `/health` difference
  (`where_different`), and writes its bodies whole.

## Bitcoin Core

- Bitcoin Core 32 wallets skip the blocks older than their birth: with
  mocked times, `setmocktime` before `createwallet`. Amounts go to the
  RPC as strings of 8 decimals: a float is refused.

## Bitcoin Cash Node

- `--chain bch` makes the chain of `test/data/bch-regtest/generate.py`,
  by import, with a second node as its miner. The keys are the same in
  every run, so the ids of a run are those of the last one.
- A full mempool raises the node's least fee, which decays only after a
  block that finds a transaction or a prioritisation in the mempool
  (`removeForBlock`): `lower_min_fee` prioritises an id of nothing.
- haskoin-store 3 keeps a transaction that the node evicted or expired
  until its next block, when it reads the node's mempool again. Such a
  stage needs addresses and blocks of its own (`SILENT`): a coin of it in
  the best block made new differences.
- No `generateblock`: `prioritisetransaction ID 0 -100000000` keeps a
  transaction out of `generatetoaddress`.
- The stage of one-minute blocks dates blocks in 2027, and takes them out
  at its end: a mocked clock makes wallet mode take the node for
  restarted at each look (its uptime follows the clock), and the node
  refuses its own blocks below a median time ahead of the clock.
- `answers_check.py` and `totals_check.c --cash` find the switch in the
  files of a chain that holds it (checked on 2026-12-12 with an index of
  a first build of such a WORK, built with no RPC). The coinbases of
  `generate.py` claim the whole subsidy, which the node takes: both name
  each block after the switch as a failure.
