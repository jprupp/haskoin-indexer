# The interface of a program that embeds the indexer

What to know before work on `Haskoin.Indexer.Embedded`, the entries
`setUpWalletIndex` and `runWalletIndex` of `Haskoin.Indexer.Run`, the
deletion of a wallet index (`Run.Delete`), the early bind of the port
(`withPort` of `Run.Serve`), or their specs.
The user documentation is `docs/library.md`; the design is in
`docs/design/wallet/program.md`, "The program in wallet mode".

## The code

- `Settings n` and `Run.Settings n` are typed by their network
  (haskoin-core 5); `IndexState`, `Refusal`, `Failure` and `RunFailed` are
  not, and name a network as a `SomeNetwork`: an exception and the name
  read from a folder have no type to carry. `Options` holds a
  `SomeNetwork` too, which `app/Main.hs` opens once (`withNetwork`).
- Embedded fills `Run.Settings` (`runSettings`) and gives `canAsk = False,
  yes = True`: each question goes where the program goes with `--yes`.
  A sentence that names an option takes `Tell.audience` ("Audience"); deep
  in the node, from `NodeSettings.audience` or the `RunBy` of the RPC
  (`withRunBy`, `rpcRunBy`), which also picks the remedy of the user's node.
  `namesOption` of `EmbeddedSpec` checks the logs.
- `givingBack` of `Run` puts back the capabilities, the umask and the
  locks (`Locks` of `Run.Node`, `keepLock`); `untilStopped True` puts the
  signal handlers back (`catchSignals` returns the restore). The program
  calls `untilStopped False` and never releases: its process ends.
- A lock that a run takes for its whole life goes through `keepLock`; one
  that the code releases itself (the `--temp` folder of `Run.Whole.build`)
  through `holdLock`: a lock in both would be closed twice.
- `untilStopped` runs masked, the mode in `restore`; its end `quiet`s the
  slot and `disarm`s the `Interrupt`. A signal's `throwTo` waits while a
  failed run stops its node masked, and landed in the caller in place of
  the failure. No spec drives it: fake-node never answers, so no failure
  comes after the node starts.
- `keepLock` takes and keeps a lock under `uninterruptibleMask_`, and
  warns after; `withFollower` (Run.Wallet) closes the wallet on a failed
  share or a signal before Warp.
- Two calls at once in one process are documented, not refused: a flag
  would turn the spec "refuses at once a second run" into another failure.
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

## Signals put back

- GHC installs SIGINT as `STG_SIG_RST` with a `Dynamic` of `IO ()`:
  `installHandler` returns `Catch io` for it, and lost the reset.
  `catchSignals` asks `sigaction` (`cbits/haskoin_indexer_signal.c`) and
  puts it back as `CatchOnce`.
- A handler installed by `installHandler` itself comes back as given
  (`CatchOnce` stays `CatchOnce`): a spec of GHC's case must install as
  GHC does (`withRuntimeInterrupt`: `setHandler` + `stg_sig_install` -5).
  The spec process's SIGINT is no longer GHC's by the time it runs.

## The deletion (`Run.Delete`)

- `deleteWalletIndex` and `indexInUse` of Embedded wrap `Run.Delete`, which
  throws `RunFailed` as a run does; `caught` turns it into `Left`. Its
  steps and the window left are in the module head; the marker `deleting`
  is refused by `startIn` of `Run` and read by `indexState`.
- A spec of the order of the removals: `deleteWith` of `EmbeddedSpec`
  gives the internal call an injected `Removal`. With a home that locks,
  the lock of the home refuses every start, whatever the order: the case
  that proves "lock file last" makes `programs/locks` a file first.
- In the injected step, try only the lock of a folder that is there:
  `lockFolder` makes a folder that the deletion has removed, and the
  `rmdir` of its parent then fails.
- A node left running whose wait never ends: `sh -c "trap '' TERM; ..."
  -datadir=FOLDER`, started by `withLeft`; `$0` is in `/proc/PID/cmdline`,
  so `runsOn` takes it for a node. `timeout` then interrupts the wait.

## Tests (`EmbeddedSpec`)

- `withHwCase`: the node folder inside the folder of the index, as hw;
  `withCase` puts them side by side. Import `Managed.Node` qualified:
  its `WalletIndex` and `WholeIndex` (of `Owner`) clash with `IndexState`.
- A run in the spec process: `fake-node.sh` never answers its RPC, so the
  run waits until a signal. `withOwnHandler` installs a SIGTERM handler of
  the spec first: a `raiseSignal sigTERM` before the run catches it would
  kill the whole spec binary. `whileRunning` waits for `indexer-node`.
- Two runs in one case: a stopped run leaves `indexer-node`, so
  `whileRunningWith` waits for its text to change. Waiting for the file
  alone sent SIGTERM to `withOwnHandler` before the second run caught it,
  and the spec hung on a run that never stopped (`startAndStop`).
- A failure inside `switchGeneration` before the write of the mode file:
  a folder `wallet.new` in the index folder (the temporary name of
  `writeDurably`) fails that write after the next generation is written.
  The room check of `newGeneration` has no seam.
- Standard input: `withLineOnInput` puts a pipe that holds `y\n` and has
  ended on fd 0 (`dupTo`), and reads what is left after the call.
- `findNode` with no `bitcoind` on the `PATH`: `withPathOfTools`, a folder
  of links to `dirname`, `mkdir` and `cat`, which `fake-version.sh` runs;
  an empty `PATH` breaks the script, not the code.
- The test data `test/data/wallet/hw-descriptors.txt` is copied from
  haskoin-wallet, with its source in `test/data/wallet/README.md`.
