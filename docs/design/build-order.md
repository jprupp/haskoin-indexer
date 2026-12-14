# Build order

1. **Read the node's files and scan.** Chain map, block and undo readers,
   scanner, SHA-256. The formats are checked against Bitcoin Core 32.1 on
   regtest, and mainnet is scanned. Complete.
2. **The first build**: all five steps, joined into one run that can stop
   and start again, with the totals checked against the node ("Tests",
   "Totals against the node"). Complete; measured on mainnet.
3. **Answers from the settled files** and the HTTP routes, compared with
   haskoin-store on regtest, checked on mainnet against the bytes of the
   blocks, and measured ("The cost of each question", "Through HTTP").
   The program `haskoin-indexer` is written. Complete.
4. **The tip layer**: new blocks, reorganisations, folds, starts and
   crashes, as a library: `Follow` and `Layers`. Checked on regtest against
   indexes built at once, and measured on mainnet ("Following the chain").
   Complete.
5. **The mempool, publishing and health**: the channels to the node, the
   mempool layer joined into every answer, the calls of the follower on
   the node's messages with the folds beside them, `POST /transactions`
   and `/health` ("The mempool and the node"). Compared with a real
   haskoin-store on regtest, where `hw` syncs and publishes with the
   indexer with no proxy; `hw` syncs with it on mainnet. Complete.
6. **Join of base and recent**, then Bitcoin Cash. The join ("Following
   the chain", "A join of base and recent") is complete: it gives the bytes
   of the first build on mainnet. Bitcoin Cash is written: the facts of its
   networks (`Haskoin.Indexer.Networks`), the readers of the files of
   Bitcoin Cash Node, the refusal of a node of the other chain (decision 3,
   edge case 24), the order of the ids in the first build, the tip layer,
   its folds and the join (edge case 8), tokens in the scanner and the
   answers (edge case 11), its mempool ("Following a node of Bitcoin
   Cash") and the networks `bch`, `bchtest4` and `bchreg`. It is tested on
   regtest and on a mainnet node, and on testnet4 an index built to the
   node's best block holds the unspent outputs and the total amount of
   `gettxoutsetinfo`. The indexer takes a node of Bitcoin Cash Node that
   the user runs, or runs one of its own (step 7). Complete.
7. **The node that the indexer runs**: by default the indexer finds or
   downloads `bitcoind`, of Bitcoin Core or of Bitcoin Cash Node, starts
   it, waits for the chain, watches it and stops it ("The node that the
   indexer runs"). Written, and tried on regtest and on testnet4 of both
   chains. Complete. A node of mainnet that the indexer runs was not tried.
8. **The table of ids**: the whole id of each settled transaction, by its
   number, and the answers that read it ("The table of ids in the
   build"): the history of an address, the ids of a block and the spenders
   of a transaction. Written, tested on regtest (against haskoin-store
   too) and measured on mainnet, where the table costs 8% of the time of
   the first build and 48 GB ("The cost of each question", "Against
   haskoin-store"). Complete.
9. **Wallet mode** ("Wallet mode"). Written:
   - the locks of the folders, which serve both modes ("One indexer on a
     folder"), the mode file, the decisions of a start, and the questions;
   - the driving of its node ("Driving the node"), tried on regtest of both
     programs;
   - the follower of the node as a record of functions ("The mempool and
     the node"), so that wallet mode follows the node with the same code;
   - the wallet index ("The wallet index"): the watched window, the tip
     layer, the wallet store, its folds and its journal, checked against
     the whole index on regtest of both programs;
   - its answers ("The answers of wallet mode") and its follower and
     mempool ("The follower of wallet mode"), checked on regtest nodes of
     both programs;
   - the program in wallet mode ("The program in wallet mode"), tried on
     regtest of both programs with `hw`, and on testnet4;
   - a new first sync ("A new first sync"), tried on regtest;
   - adding an account ("Adding an account"), tried on regtest of both
     programs with `hw`, and on testnet4.

   Tried on Bitcoin mainnet with `--node` ("Checked on mainnet"). Not
   tried on mainnet: the node that the indexer runs. Not to be written:
   removing an account, and a new first sync in the background beside the
   index that answers, with a second node ("A new first sync",
   "Rejected").
