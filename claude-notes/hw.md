# haskoin-wallet against the indexer

What to know before a trial of `hw` against the indexer: how to run it
apart from the user's wallet, and what it asks of a server.

- `hw` keeps everything in `~/.hw`, with no option for another folder,
  and a worktree refuses a command that sets `HOME`. Run it in a container
  with a scratch folder as `/root`: `Trial.Hw.Home` (one container of
  testbed for each home, `sleep infinity`, commands by `podman exec -i`).
  HW is a copy of `~/.local/bin/hw`, which the work on `hw` replaces: the
  stage logs its sha256 and `--version` (not `version`).
- `localhost/hw-regtest-services` is gone (haskoin-wallet 5659ebee moved
  to the pod images of Store 3). `hw` is a build of this machine (glibc
  2.43, libsecp256k1.so.6, GMP, zlib): `Trial.Hw.Home` builds an image of
  testbed's BusyBox with the files of `ldd HW` in `/lib`. testbed writes a
  recipe's files mode 644: without `COPY --chmod=755` the new loader is
  not executable, and BusyBox's `sleep` fails with "Permission denied".
- Its setup reads 5 lines for one network: the networks, the default
  network, the type, the journal, the server.
- `store-compare --hw HW` runs a whole trial, on both chains: see
  `compare.md`.
- `hw sync` refuses a server whose `/health` fails, or whose check
  `mempool` is not `synced` ("still loading"): the indexer's while it
  reads its whole mempool, and wallet mode's while the node is behind the
  index. A trial waits for `synced` (`waitUntilServed` of `Trial.Hw.Run`).
- `~/.local/bin/hw` of 2026-12-12 is hw master (89db82f0), which reads the
  format of Haskoin Store 3: it synced with a healthy indexer on regtest,
  and refused one with an old block in its own words. It passed the whole
  trial of `hw` (then `hw_trial.py`) against Store 3 on both chains, in wallet mode too.
- A node with a mocked clock that stands still looks restarted to wallet
  mode at each look, which then misses a payment for more than the 10 s
  that `hw send` waits: never `setmocktime` under a trial. Its setup without
  questions: the `config.toml` of `settingsOf` in `Trial.Hw.Home`.
- `hw --json addresses [--change]` lists them in `groups[].addresses[]`,
  one group for each portfolio and network.
- `hw` 0.10.0 cannot read the database of `testnet4-wallet` (`The stored
  summary of transaction … does not decode`), nor export it. Its
  accounts, in a copy of `portfolios.sqlite`: `d_b_account` (`x_pub_key`,
  `purpose`, `network`) and `d_b_wallet.fingerprint`.
- A mnemonic goes on standard input (`podman run -i`): the 12 words,
  then an empty line for no passphrase; `newportfolio --existing` asks
  the words twice. Write the output to a file, and show it only after a
  check that it holds none of the words.
- A second `newportfolio` does not make the new portfolio active, and
  `receive`, `txs` and `coins` work on the active one: `hw switch 1`
  first. `sync` syncs every portfolio, one `syncres` each.
- A portfolio with an address that the server refuses: `sync` keeps the
  portfolios before it, puts its network in `notsynced` with the refusal,
  and ends with status 1 (seen with 0.10.0, `addAccount` of `Trial.Hw.WalletMode`).
- `hw txs` and `hw coins` show what the last sync stored: sync first.
- On Bitcoin Cash, `hw` locks a coin whose `pkscript` starts with `ef`,
  refuses `send --coin` of it, and leaves it out of `sendall`; a sync
  gives the values of the new ones in `tokencoins`.
- `hw` spends its own unconfirmed change, but never an unconfirmed
  payment from another wallet: wait for a block before you spend it.
- `hw preparesendall --coin` refuses `--leave-dust`.
