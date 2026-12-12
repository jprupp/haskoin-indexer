# Measuring

A timing or a measure of speed or allocation of the indexer: how to build
the program apart, keep runs comparable, and read what code allocates. The
release build is the one to time (`## Build and test` of `CLAUDE.md`).

- For a timing, compile a throwaway program apart: `stack exec -- ghc -O2
  -optc-O2 -threaded -XGHC2024 -isrc -Icbits -outputdir DIR prog.hs cbits/*.c`;
  `app/Main.hs` needs a stub `Paths_haskoin_indexer` (`version`). A release tree:
  `-package haskoin-indexer`, and for `vector` `-package-id` (`ghc-pkg field vector id`).
- A timer of a pure function: GHC shares a call with the same arguments
  across the loop (0.011 µs a block, or 0). Give the timed action the
  number of its iteration, and `-fno-full-laziness -fno-cse`. Caches
  emptied: write 256 MB between two calls.
- Timings that read or write the drive drift slower run after run, also
  from a cool drive (whole builds: 475 to 777 s in 2 hours): run A B B A.
- On a processor of performance and efficiency cores, a run's threads land
  on either (a call: 28 or 33 ms): `taskset -c` to `/sys/devices/cpu_core/cpus`.
- The program and the benchmarks run with a time slice of 1 ms (`-C0.001`);
  measures before 2026-12-06 ran with 20 ms: compare under `+RTS -C0.02`.
  A running program's tick: `it_interval` of its timerfd, `/proc/PID/fdinfo`.
- What code allocates: `GHC.Conc.getAllocationCounter` of the thread, exact
  (`getRTSStats` counts at collections only); the heap by type: `+RTS -hT`.
- Wallet mode, first sync: a stretch of late blocks (857,000 to 899,000)
  says less than it seems. It holds no flush of the base of the seen set
  (10 to 85 s each in the thread of the steps, 13 % of a whole sync), and
  the node serves its blocks partly from the cache of the system (0.75 ms
  a block against 3.2 ms from the drive). 8 connections gained 9 % there
  and 1 % on a whole sync. Judge a change of the readers or of the window
  on a whole sync with the timers, by region of the chain.
- Wallet mode, memory of a whole first sync: the largest resident memory
  moved from 852 to 950 MB between two runs of the same code, and to 976 MB
  inside 4 processors (2026-12-12). One run cannot show a change of memory
  under 100 MB: run each build twice, or compare the samples of the run.
