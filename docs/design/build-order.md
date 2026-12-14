# Build order

1. **Read the node's files and scan.** Chain map, block and undo readers,
   scanner, SHA-256. Check the formats against Bitcoin Core 32.1 on
   regtest. Then scan mainnet and compute ids only. This measures the real
   speed and replaces my estimates of counts and sizes. This step is
   complete.
2. **The first build**: all five steps, joined into one run that can stop
   and start again, and the totals checked against the node. The run is
   written and measured on mainnet, and the unspent outputs of its index
   at height 978,084 have the count and the amount that the node gives
   ("Tests", "Totals against the node"). This step is complete.
3. **Answers from the settled files** and the HTTP routes, compared with
   haskoin-store. The answers from the settled files are written,
   checked on regtest against the node and on mainnet against the bytes
   of the blocks, and measured ("The cost of each question"). The routes and the
   program `haskoin-indexer` are written, compared with a real
   haskoin-store on regtest, and measured through HTTP on mainnet ("Through
   HTTP"). This step is complete.
4. **The tip layer**: new blocks, reorganisations, folds, starts and
   crashes, as a library: `Follow` and `Layers`. It is written, checked
   on regtest against indexes built at once, and measured on mainnet
   ("Following the chain"). This step is complete.
5. **The mempool, publishing and health**: the channels to the node, the
   mempool layer joined into every answer, the calls of the follower on
   the node's messages with the folds beside them, `POST /transactions`
   and `/health`. It is written and compared with a real haskoin-store on
   regtest, where `hw` syncs and publishes with the indexer with no
   proxy, and run on mainnet, where `hw` syncs with it ("The mempool and
   the node"). This step is complete.
6. **Join of base and recent**, then Bitcoin Cash. The join is written,
   tested against the first build on regtest, and gives the bytes of the
   first build on mainnet ("Following the chain", "A join of base and
   recent"): it is complete. Of Bitcoin Cash, the facts of its networks
   (`Haskoin.Indexer.Networks`), the readers of the files of Bitcoin Cash
   Node and the refusal of a node of the other chain are written, and
   tested on the files of a regtest node of Bitcoin Cash Node 29.2.0 and
   of a mainnet node (decision 3, edge case 24). The first build, the tip
   layer, its folds and the join take blocks in the order of the ids, as
   the tests on the blocks of that regtest node show (edge case 8). The
   scanner and the answers give an output with tokens the address of its
   locking script and its whole script field (edge case 11). The mempool
   of Bitcoin Cash ("Following a node of Bitcoin Cash") and the networks
   `bch`, `bchtest4` and `bchreg` of the program are written. The indexer
   takes a node of Bitcoin Cash Node that the user runs, or runs one of
   its own (step 7). It was tried on regtest, with tokens in the mempool, at the
   tip, in a reorganisation and after a fold, and on testnet4, where an
   index built up to the node's best block holds the unspent outputs and
   the total amount of `gettxoutsetinfo`.
7. **The node that the indexer runs**: by default the indexer finds or
   downloads `bitcoind`, of Bitcoin Core or of Bitcoin Cash Node, starts
   it, waits for the chain, watches it and stops it. It is written, and
   tried on regtest and on testnet4 of both chains ("The node that the
   indexer runs"). This step is complete. A node of mainnet that the
   indexer runs was not tried.
8. **The table of ids**: the whole id of each settled transaction, by its
   number, then the answers that read it. The table is written: step 2
   writes it, a fold appends to it, the repair of a stopped fold cuts it
   and the index checks its size, tested on regtest and checked on
   mainnet, where it costs 8% of the time of the first build and 48 GB
   ("The table of ids in the build"). The answers that read it are
   written: the history of an address, the ids of a block and the
   spenders of a transaction. They give the same bytes as before on
   regtest, against haskoin-store too, and are measured on mainnet and
   on testnet4 ("The cost of each question", "Against haskoin-store").
   This step is complete.
9. **Wallet mode** ("Wallet mode"). Written: the locks of the folders,
   which serve both modes ("One indexer on a folder"), the mode file, the
   decisions of a start, and the questions. The driving of its node,
   tried on regtest of both programs ("Driving the node"): its arguments,
   its start in C with the death signal, its node file and the id of the
   index, the rules of pruning and of the ceiling, and the kind of a node
   of the user's. The follower of the node takes what it keeps as a
   record of functions ("The mempool and the node"), so that wallet mode
   follows the node with the same code. The wallet index ("The wallet
   index"): the watched window, the tip layer, the wallet store, its
   folds and its journal, checked against the whole index on regtest of
   both programs. Its answers ("The answers of wallet mode"): the routes
   of the whole index, given by a wallet index and its mempool, with the
   refusals and `/health`. Its follower and its mempool ("The follower of
   wallet mode"), checked on regtest nodes of both programs. The program
   runs wallet mode ("The program in wallet mode"), with the node that it
   runs or a node of the user's, and was tried on regtest of both
   programs with `hw`, and on testnet4. A new first sync ("A new
   first sync"), tried on regtest. Adding an account ("Adding an
   account"), tried on regtest of both programs with `hw`, and on
   testnet4. Tried on Bitcoin mainnet with `--node` ("Checked on
   mainnet"); not tried on mainnet: the node that the indexer runs. Not
   to be written: removing an account, and a new first sync in the
   background, beside the index that answers, with a second node ("A new
   first sync", "Rejected").
