# The interface of a program that embeds the indexer

What to know before work on `Haskoin.Indexer.Embedded`, the entries
`setUpWalletIndex` and `runWalletIndex` of `Haskoin.Indexer.Run`, the
early bind of the port (`withPort` of `Run.Serve`), or their specs.
The user documentation is `docs/library.md`; the design is in
`architecture.md`, "The program in wallet mode".

## The code

- Embedded fills `Run.Settings` (`runSettings`) and gives `canAsk = False,
  yes = True`: each question then goes where the program goes with
  `--yes` and no terminal. Its log therefore names the program's options
  (`--yes`, `--descriptors`, `--bitcoind`): a known wording, not a bug.
- `givingBack` of `Run` puts back the capabilities, the umask and the
  locks (`Locks` of `Run.Node`, `keepLock`); `untilStopped True` puts the
  signal handlers back (`catchSignals` returns the restore). The program
  calls `untilStopped False` and never releases: its process ends.
- A lock that a run takes for its whole life goes through `keepLock`; one
  that the code releases itself (the `--temp` folder of `Run.Whole.build`)
  through `holdLock`: a lock in both would be closed twice.
- Accounts: `setUpWalletIndex` passes `Just accounts`, so `[]` is refused
  (`NoAccount`); `runWalletIndex` passes `Nothing` for `[]` (none to add).
  A first version passed `Nothing` to both and set up an index of no account.

## The port

- `SO_REUSEADDR` on Linux (checked in Python): a second socket binds a
  port where another is only bound, and fails (`EADDRINUSE`) where another
  listens, and at its own `listen` then. So the fake-node specs of the
  program, which never listen, share port 3000 without a conflict.
- The bind comes after `prepareNode` (locks, questions, room, download)
  and before `settle` and the node: earlier, the specs of `FolderLockSpec`
  would meet "Cannot serve" before the refusal that they expect.

## Tests (`EmbeddedSpec`)

- A run in the spec process: `fake-node.sh` never answers its RPC, so the
  run waits until a signal. `withOwnHandler` installs a SIGTERM handler of
  the spec first: a `raiseSignal sigTERM` before the run catches it would
  kill the whole spec binary. `whileRunning` waits for `indexer-node`.
- Standard input: `withLineOnInput` puts a pipe that holds `y\n` and has
  ended on fd 0 (`dupTo`), and reads what is left after the call.
- `findNode` with no `bitcoind` on the `PATH`: `withPathOfTools`, a folder
  of links to `dirname`, `mkdir` and `cat`, which `fake-version.sh` runs;
  an empty `PATH` breaks the script, not the code.
- The test data `test/data/wallet/hw-descriptors.txt` is copied from
  haskoin-wallet, with its source in `test/data/wallet/README.md`.
