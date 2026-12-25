# The thorough benchmark

Two commits of the indexer, or the indexer and haskoin-store, compared
request by request in 2 hours a server: `bench/thorough.py`, its modules in
`bench/thorough_parts/`. The head of `thorough.py` has the commands;
`docs/design/tests.md`, "The thorough benchmark", says what is measured and
why. It reuses `bench/standard_parts`, and the builds, requests and chain of
the standard's data folder: `standard-benchmark.md` holds for those.

## Use

- Its data folder, `~/.cache/haskoin-indexer-dev/thorough`, has `night.sh`: several
  runs one after the other with nobody there, as a unit of systemd. Its head
  has the command. It runs a copy of `bench/`, so an edit does not reach it.
- Two servers to compare: `run A B`, 4 hours, which takes their rounds in turn.
  Two runs of two days: read the line on the pinned program first.
- `run SUBJECT --quick` tries the whole setup in a few minutes.
- Past its limit, haskoin-store refuses the long requests of a sync and answers
  the cheap ones: its rate then looks high (11,300 a second with 256 clients,
  8,400 with 64). Never read the speed of a test with refusals.
- What a report or a page needs of two runs is in `verdict.py`, as pure functions.

## Traps

- `/health` of both servers is 503 on the frozen chain unless `--block-timeout`
  is huge, as its best block gets older each day. Just after a start it is 503
  too, until the server hears the ZeroMQ of its node (`Running.wait_healthy`).
- haskoin-store asks more of its node than the indexer (`thorough.NODE_SETTINGS`):
  the topic `hashblock`, and `coinstatsindex=1` before it builds a database.
- The compile of haskoin-store without `doCheck = false` failed at ab094063, by
  two flaws of its own tests, and then leaves no program.
- `/proc/PID/cgroup` of a container of Podman names a cgroup of the container
  alone: its processor time and its processes hold haskoin-store and Valkey.
- One node serves a whole run, also the first sync of wallet mode: a second
  one cannot start on the frozen copy, whose lock the first holds.

## Change

- `prepare` compiles a load tool of its own, which gives its times to the
  nanosecond. That of the standard's data folder rounds them to 0.1 µs, up to
  0.9 % of a request, and stays as it is: another one starts its page again.
- What is measured is `method.py`. A change there, but of the limits, needs a
  higher `THOROUGH`, and the older runs do not compare any more.
- `run.json` is read by the makers of the online pages, `site/thorough-*` of the
  maintainer's benchmark reports: a renamed test or measure breaks them.
