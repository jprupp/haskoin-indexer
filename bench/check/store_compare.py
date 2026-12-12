# The comparison of the routes of the indexer with those of a real
# haskoin-store, on a regtest chain made for it and on unconfirmed
# transactions of every kind: the same request to both servers, and the
# same status, type and bytes from both.
#
#   python3 -I bench/check/store_compare.py WORK --indexer BIN
#       [--chain btc|bch] [--bitcoind DIR] [--image IMAGE] [--ports FIRST]
#       [--reuse] [--keep] [--mempool-only] [--store-memory SIZE]
#       [--valkey-memory SIZE] [--names PREFIX]
#   python3 -I bench/check/store_compare.py WORK --stop [--ports FIRST]
#       [--names PREFIX]
#
# WORK is a new folder for everything that the run makes: the node, the
# database of haskoin-store, the index, the logs and differences.txt.
# BIN is the program of the indexer, which must take --net btcreg, or
# --net bchreg with --chain bch. bitcoind comes from DIR, or from the
# PATH: Bitcoin Core, or Bitcoin Cash Node with --chain bch.
# haskoin-store 3 is the program /bin/haskoin-store of the image IMAGE,
# by default the regtest pod image that haskoin-store publishes for the
# chain (STORE_IMAGES, the digests that the regtests of haskoin-wallet
# pin), and Valkey comes from the test image of haskoin-store
# (VALKEY_IMAGE). podman runs both on the network of the machine. Each
# container has a limit of memory, with no swap: SIZE as podman reads it,
# 4g for haskoin-store and 1g for Valkey by default, so that a run fits a
# machine of 8 GB beside the node and the indexer; haskoin-store is
# killed at its limit. The containers are named PREFIX-valkey-FIRST and
# PREFIX-store-FIRST, with the prefix compare by default: on a machine
# that others share, a prefix of one's own tells one's containers from
# theirs.
#
# The run:
#
# 1. starts a regtest node of its own in WORK/node, on the ports FIRST
#    (RPC), FIRST + 1 (peers) and FIRST + 5 (its ZeroMQ notifications),
#    FIRST is 39201 by default, with its REST interface for wallet mode
#    (hw_trial.py --wallet-mode), and Valkey on FIRST + 2 and
#    haskoin-store on FIRST + 3. haskoin-store follows the node as the
#    indexer does: it reads the chain over the node's RPC and from its
#    block files, hears each change over ZeroMQ, and publishes over the
#    RPC; it has no peers;
# 2. makes a chain with every case that a wallet meets (`make_chain`).
#    After its first 123 blocks, it starts the indexer on FIRST + 4,
#    which builds its index of blocks 0 to 23 and keeps the 100 others
#    in its tip layer, then follows the node as the chain grows: its tip
#    layer passes 244 blocks, and the indexer folds 144 of them into its
#    files during the run. The reorganisation at the end of the chain is
#    one that both servers see;
# 3. waits until both servers have the best block of the node, and
#    checks in the log of the indexer that it folded;
# 4. asks both servers the same requests (`requests`): every route with
#    its errors, forms, wrong methods, more than 5,000 items, and answers
#    asked compressed, from
#    the loopback and, when this machine has one, from an address that
#    is not of the loopback (the indexer compresses nothing for the
#    loopback). Two answers are the same when their status, type, body
#    (decoded) and the headers of COMPARED_HEADERS are; two reports of
#    /health when the checks that both have agree (`health_views`). It
#    counts each difference whose cause architecture.md lists (`known`),
#    and writes each other one to WORK/differences.txt, by kind;
# 5. then, in three stages (`mempool_stages`), makes unconfirmed
#    transactions: a chain of three, a replacement by fee, one that a
#    block confirms, one that a block's conflict removes, one that a
#    reorganisation returns, and transactions to publish; at each stage,
#    it waits until both servers agree with the node on each of them, and
#    asks both the routes of their addresses and transactions, /health
#    and POST /transactions;
# 6. stops all it started, also on an error, unless --keep.
#
# With --chain bch, the run is the same on a regtest Bitcoin Cash Node,
# with what Bitcoin Cash has of its own:
#
# - a second node of its own in WORK/miner, on the port FIRST + 6, with no
#   peer, builds and checks each block, as the generator of the test data
#   of Bitcoin Cash does: Bitcoin Cash Node has no generateblock. The node
#   of step 1 gets each block from it by submitblock, and notifies hashtx
#   and hashblock on FIRST + 5: it has no notification sequence;
# - the chain of step 2 is the chain of that test data
#   (test/data/bch-regtest/generate.py, whose README lists its cases):
#   outputs of every kind of script, tokens of every kind on each kind of
#   script, outputs whose script starts with 0xef before the tokens came,
#   blocks whose transactions spend a later transaction of the same block,
#   stale blocks and blocks received out of order. The indexer starts at
#   block 110 and follows the rest. Block 131 confirms the transactions
#   of stale blocks that the main chain can take: else the node lets them
#   expire, which haskoin-store does not hear of (the last stage below).
#   Both servers are asked once there, where the indexer has the cases in
#   its tip layer, then again when blocks up to 280 have folded them into
#   its files;
# - each address is also asked in every form that haskoin-store reads:
#   CashAddr with and without its prefix, in capitals, Base58, the forms
#   that take tokens, and forms that it refuses or finds nothing for;
# - the stages of the mempool move tokens: a new category with tokens of
#   each kind, spent twice while unconfirmed, a block that confirms them,
#   in which the second spender comes before the first, and that holds a
#   conflict of another transaction with tokens, a reorganisation that
#   returns one to the mempool, and two stages that the node announces
#   with no message: a transaction of tokens at the lowest fee evicted
#   from a full mempool (the node keeps 1 MB), and one that expires (the
#   node keeps a transaction 1 hour; its clock moves 2 hours ahead). These
#   two stages ask of the transactions that left apart, under a cause of
#   their own, and check the indexer against the node's unspent outputs;
# - the switch to one-minute blocks of May 2027 (`faster_blocks_stage`):
#   blocks dated across it, then a reorganisation onto a longer branch
#   that switches later, with the subsidy of every block from below the
#   switch asked of both servers. Bitcoin Cash Node 29.2.0 has no rule of
#   these blocks: it takes them with the whole subsidy, and the node is
#   not compared. At the end, invalidateblock takes them out for two
#   blocks of today, and both servers are asked again: the node's clock
#   is then free, as hw_trial.py needs. The miner has moved, so a WORK of
#   --chain bch takes no --reuse.
#
# With --reuse, a WORK that a run with --keep left is used again: the
# chain is not made again, and the servers that still run are asked.
# With --mempool-only, step 4 is left out: for a run again with --reuse
# after a change to the stages of the mempool. --stop stops what a run
# with --keep left in WORK, on the ports FIRST: the containers, the
# indexer and the nodes. bench/check/hw_trial.py runs haskoin-wallet
# against the servers that a run with --keep left.
#
# Every server listens on 127.0.0.1 only.
import base64, decimal, gzip, hashlib, hmac, http.client, json, os, random, shutil, signal, socket, subprocess, sys, time, urllib.parse
from collections import Counter, defaultdict
from compression import zstd  # Python 3.14

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
# The generator of the test data of Bitcoin Cash builds its blocks and
# signs its transactions: the chain of --chain bch is its own
sys.path.insert(0, os.path.join(HERE, "..", "..", "test", "data", "bch-regtest"))
sys.dont_write_bytecode = True  # no __pycache__ beside the test data
import addresses, generate  # noqa: E402

args = sys.argv[1:]
if not args or args[0].startswith("-"):
    sys.exit(__doc__ or "usage: store_compare.py WORK --indexer BIN [...]")
WORK = os.path.abspath(args[0])


def option(name, default=None):
    return args[args.index(name) + 1] if name in args else default


INDEXER = option("--indexer")
CHAIN = option("--chain", "btc")
BITCOIN = option("--bitcoind")
# The images of haskoin-store 3.0.0 (the rehearsal of its release,
# rehearsal-20261211c) and of Valkey, by digest as haskoin-wallet's
# regtest/images pins them: the same bytes on every machine
STORE_IMAGES = {
    "btc": "ghcr.io/jprupp/haskoin-pod-btcreg@sha256:0de23cebf67c5c2d240156c727fac2ac1d395339fa8275f0fd1a10cc47227209",
    "bch": "ghcr.io/jprupp/haskoin-pod-bchreg@sha256:b2c8b827ee22956f269fa2f7bcaaa67799cd68dbcd7ae80a40c429e352bae841"}
VALKEY_IMAGE = "ghcr.io/jprupp/haskoin-test-valkey@sha256:f6f7ec1c51f81bbf0d849d797e36bf8b3e2317a20e16a5d36c397048f0329231"
IMAGE = option("--image", STORE_IMAGES.get(CHAIN))
STORE_MEMORY = option("--store-memory", "4g")
VALKEY_MEMORY = option("--valkey-memory", "1g")
FIRST = int(option("--ports", "39201"))
NAMES = option("--names", "compare")
RPC, P2P, VALKEY, STORE, INDEX, ZMQ, MINER = FIRST, FIRST + 1, FIRST + 2, FIRST + 3, FIRST + 4, FIRST + 5, FIRST + 6
# The user of the RPC that haskoin-store is given: it takes no cookie
STORE_USER, STORE_PASSWORD = "compare", "compare-store"
REUSE, KEEP, MEMPOOL_ONLY, STOP = "--reuse" in args, "--keep" in args, "--mempool-only" in args, "--stop" in args
if not INDEXER and not STOP:
    sys.exit("give --indexer BIN")
if CHAIN not in ("btc", "bch"):
    sys.exit("--chain is btc or bch")
CASH = CHAIN == "bch"
# The name of the network of both servers, and the client that the node must be
NET, CLIENT = ("bchreg", "Bitcoin Cash Node") if CASH else ("btcreg", "Satoshi")
NODE, MINER_NODE = f"{WORK}/node", f"{WORK}/miner"
CONTAINERS = [f"{NAMES}-valkey-{FIRST}", f"{NAMES}-store-{FIRST}"]
started = []


def tool(name):
    return os.path.join(BITCOIN, name) if BITCOIN else shutil.which(name) or sys.exit(f"no {name} on the PATH")


# ---------------------------------------------------------------- the node


def call(port, datadir, method, params, wallet=None, exact=False):
    """A call of the RPC of a node of the run, with the cookie of its folder.
    With exact, the amounts of the answer are decimals, not floats."""
    cookie = open(f"{datadir}/regtest/.cookie").read().strip()
    connection = http.client.HTTPConnection("127.0.0.1", port, timeout=600)
    body = json.dumps({"jsonrpc": "2.0", "id": 0, "method": method, "params": params}, default=str)
    headers = {"Authorization": "Basic " + base64.b64encode(cookie.encode()).decode(), "Content-Type": "application/json"}
    connection.request("POST", f"/wallet/{wallet}" if wallet else "/", body, headers)
    answer = json.loads(connection.getresponse().read(), parse_float=decimal.Decimal if exact else float)
    connection.close()
    if answer.get("error"):
        raise RuntimeError(f"{method}: {answer['error']}")
    return answer["result"]


def rpc(method, *params, wallet=None, named=None):
    """A call of the node that both servers follow."""
    return call(RPC, NODE, method, named if named is not None else list(params), wallet)


class Rpc:
    """The RPC of a node with each call as a method and exact amounts: the
    nodes of generate.py, for its Kit and its Chain."""

    def __init__(self, port, datadir):
        self.port, self.datadir = port, datadir

    def __getattr__(self, method):
        return lambda *params: call(self.port, self.datadir, method, list(params), exact=True)


def start_bitcoind(name, datadir, port, options):
    """Starts a node in its folder of WORK, and waits until its RPC answers.
    Its pid goes to WORK/NAME.pid."""
    os.makedirs(datadir, exist_ok=True)
    command = [tool("bitcoind"), "-regtest", f"-datadir={datadir}", f"-rpcport={port}", "-rpcbind=127.0.0.1", "-rpcallowip=127.0.0.1",
               "-listenonion=0", "-dnsseed=0", "-connect=0", "-server=1", "-daemon=0", "-printtoconsole=0", *options]
    process = subprocess.Popen(command, stdout=subprocess.DEVNULL, stderr=open(f"{WORK}/{name}.err", "w"))
    started.append((name, process))
    open(f"{WORK}/{name}.pid", "w").write(str(process.pid))
    for _ in range(300):
        try:
            client = call(port, datadir, "getnetworkinfo", [])["subversion"]
            if CLIENT not in client:
                sys.exit(f"{tool('bitcoind')} is {client}, not {CLIENT}")
            return
        except (OSError, RuntimeError, ValueError):
            time.sleep(0.1)
    sys.exit(f"the {name} did not start")


def start_node():
    """The node that both servers follow over its RPC and its ZeroMQ
    notifications, all on one address."""
    notify = f"tcp://127.0.0.1:{ZMQ}"
    # haskoin-store waits while the node says that it is in its first
    # download, which a node whose best block is older than -maxtipage
    # says: the first block of regtest is of 2011
    common = [f"-port={P2P}", "-bind=127.0.0.1", "-txindex=1", "-maxtxfee=10", f"-rpcauth={rpc_auth()}", "-rest=1",
              "-maxtipage=2000000000", f"-zmqpubhashblock={notify}"]
    if CASH:
        # Bitcoin Cash Node has no channel sequence: the indexer takes
        # hashtx and hashblock, haskoin-store those and the double-spend
        # proofs of hashds. The tokens come at block 116, as in the test
        # data. It takes the outputs of OP_TRUE that fill its mempool,
        # keeps 1 MB of transactions for 1 hour, and checks each second
        own = ["-whitelist=noban,mempool,relay@127.0.0.1", f"-zmqpubhashtx={notify}", f"-zmqpubhashds={notify}",
               *generate.Node.OPTIONS, "-acceptnonstdtxn=1", "-maxmempool=1", "-mempoolexpiry=1", "-mempoolexpirytaskperiod=0"]
    else:
        # sequence for both servers, and hashblock above for haskoin-store
        own = ["-whitelist=download,noban,mempool,relay@127.0.0.1", "-fixedseeds=0", "-fallbackfee=0.0002", f"-zmqpubsequence={notify}"]
    start_bitcoind("node", NODE, RPC, common + own)
    # A node that cannot bind its ZeroMQ port starts all the same, and
    # publishes nothing: the indexer would then have no mempool
    if not rpc("getzmqnotifications"):
        sys.exit(f"the node publishes no ZeroMQ notifications: another program holds port {ZMQ}, maybe for an outgoing "
                 "connection (Linux takes those from 32768 to 60999); run again, or with other --ports")


def rpc_auth():
    """The line -rpcauth of haskoin-store's user, as share/rpcauth of
    Bitcoin Core makes it. The node still writes its cookie, which the
    indexer reads."""
    salt = "0123456789abcdef0123456789abcdef"
    return f"{STORE_USER}:{salt}${hmac.new(salt.encode(), STORE_PASSWORD.encode(), 'sha256').hexdigest()}"


class Chain:
    """Makes blocks one at a time, each 10 minutes after the last: the node's
    clock is set, so that the times of the blocks are far apart and the
    search of a block by its time has blocks to choose from."""

    def __init__(self, blocks):
        self.time = int(time.time()) - 600 * (blocks + 20)
        self.mined = 0
        # before the wallets, which skip the blocks older than themselves
        rpc("setmocktime", self.time)

    def mine(self, count=1, address=None, descriptor=None, back=0):
        hashes = []
        for _ in range(count):
            self.time += 600
            rpc("setmocktime", self.time - back)
            if descriptor:
                hashes += rpc("generatetodescriptor", 1, descriptor)
            else:
                hashes += rpc("generatetoaddress", 1, address or self.miner)
        self.mined += count
        return hashes


def coins(satoshis):
    """An amount for the RPC of the node, which takes 8 decimals at most."""
    return f"{satoshis / 1e8:.8f}"


def descriptor(text):
    return text + "#" + rpc("getdescriptorinfo", text)["checksum"]


def make_chain():
    """A chain with every case of the routes: addresses of each type, paid
    and spent; coinbases to an address, to a public key, to a bare multisig
    and to OP_RETURN alone; a transaction of 300 outputs and one of 300
    inputs; an address of more than 1,000 transactions; a spend in the
    block of its output; OP_RETURN in a transaction; multisig addresses;
    times that go back; and a reorganisation that replaces a transaction."""
    chain = Chain(420)
    rpc("createwallet", "miner")
    rpc("createwallet", "users")
    types = ["legacy", "p2sh-segwit", "bech32", "bech32m"]
    chain.miner = rpc("getnewaddress", "", "bech32", wallet="miner")
    coinbase_to = [rpc("getnewaddress", "", t, wallet="miner") for t in types]
    for i in range(120):
        chain.mine(1, coinbase_to[i % 4])
    keys = [rpc("getaddressinfo", rpc("getnewaddress", "", "legacy", wallet="miner"), wallet="miner")["pubkey"] for _ in range(3)]
    chain.mine(1, descriptor=descriptor(f"pk({keys[0]})"))
    chain.mine(1, descriptor=descriptor(f"multi(1,{keys[1]},{keys[2]})"))
    chain.mine(1, descriptor=descriptor("raw(6a0568656c6c6f)"))
    # The indexer settles blocks 0 to 23, and follows from there: blocks
    # 121 to 123 reach its files at its fold
    start_indexer()
    chain.mine(100)
    # Addresses of each type, paid in several blocks
    users = [rpc("getnewaddress", "", t, wallet="users") for t in types for _ in range(25)]
    for round in range(4):
        rpc("sendmany", "", {a: coins((round + 1) * 10**8 + i * 10**5) for i, a in enumerate(users[round::4])}, wallet="miner")
        chain.mine(1)
    # Multisig addresses: P2SH, P2SH-P2WSH and P2WSH
    for kind in ["legacy", "p2sh-segwit", "bech32"]:
        multisig = rpc("createmultisig", 2, keys, kind)["address"]
        rpc("sendtoaddress", multisig, coins(5 * 10**7), wallet="miner")
    # Spends between the users, of several inputs each
    for i in range(40):
        rpc("sendtoaddress", users[(7 * i) % len(users)], coins(15 * 10**7 + i * 10**6), wallet="users")
        if i % 10 == 9:
            chain.mine(1)
    # A transaction of 300 outputs, and the other outputs of an address in
    # it, which then has outputs 1 and 256 of one transaction
    many = [rpc("getnewaddress", "", types[i % 4], wallet="users") for i in range(300)]
    rpc("sendmany", "", {a: coins(10**6) for a in many}, wallet="miner")
    chain.mine(1)
    # An address with a long history: 1,100 payments, 25 to a block
    busy = rpc("getnewaddress", "", "legacy", wallet="users")
    for i in range(1100):
        rpc("sendtoaddress", busy, coins(10**5 + i), wallet="miner")
        if i % 25 == 24:
            chain.mine(1)
    chain.mine(1)
    # Spends of the busy address, and a transaction of 300 inputs
    for i in range(30):
        rpc("sendtoaddress", users[i], coins(10**6), wallet="users")
    chain.mine(1)
    spendable = rpc("listunspent", 1, 9999999, [busy], wallet="users")[:300]
    rpc("sendall", wallet="users", named={"recipients": [users[0]], "options": {"inputs": [{"txid": c["txid"], "vout": c["vout"]} for c in spendable]}})
    chain.mine(1)
    # A spend in the block of its output, and OP_RETURN in a transaction
    first = rpc("sendtoaddress", users[5], coins(2 * 10**8), wallet="users")
    vout = next(o["n"] for o in rpc("getrawtransaction", first, True)["vout"] if o["scriptPubKey"].get("address") == users[5])
    raw = rpc("createrawtransaction", [{"txid": first, "vout": vout}], [{users[6]: coins(2 * 10**8 - 10**4)}], wallet="users")
    rpc("sendrawtransaction", rpc("signrawtransactionwithwallet", raw, wallet="users")["hex"])
    raw = rpc("createrawtransaction", [], [{"data": "6f6e65"}, {users[7]: coins(25 * 10**6)}], wallet="users")
    funded = rpc("fundrawtransaction", raw, wallet="users")["hex"]
    rpc("sendrawtransaction", rpc("signrawtransactionwithwallet", funded, wallet="users")["hex"])
    chain.mine(1)
    # Times that go back: a block before the one before it
    chain.mine(3, back=1700)
    # A reorganisation that replaces a transaction: both servers saw the
    # stale block, and the transaction that it held leaves the chain
    replaced = rpc("sendtoaddress", users[9], coins(3 * 10**7), wallet="users")
    stale = chain.mine(1)[0]
    wait_for_best(STORE, stale)
    wait_for_best(INDEX, stale)
    rpc("invalidateblock", stale)
    rpc("bumpfee", replaced, wallet="users")
    chain.mine(3)
    print(f"chain: {rpc('getblockcount') + 1} blocks; stale block {stale}; replaced transaction {replaced}", flush=True)


# ---------------------------------------------------------------- the chain of Bitcoin Cash

# The indexer starts when the node has this block, and settles blocks 0
# to 10: it follows the cases of the test data, from block 111 on. The
# chain then grows to FOLDED, past the 244 blocks of its tip layer at
# which it folds
INDEXER_START, FOLDED = 110, 280


class CashChain(generate.Chain):
    """The chain of generate.py, which starts the indexer once the node has
    the block INDEXER_START, and then gives the node each block only when
    both servers have the one before: they follow each case, stale blocks
    and reorganisations included."""

    def deliver(self, blocks):
        indexer = any(name == "indexer" for name, _ in started)
        super().deliver(blocks)
        if indexer:
            both_at_best()
        elif self.recorder.getblockcount() >= INDEXER_START:
            start_indexer()


def start_miner():
    """The node that builds and checks the blocks, with no peer, as the
    miner of generate.py; or the one that a run with --keep left."""
    try:
        call(MINER, MINER_NODE, "getblockcount", [])
    except (OSError, RuntimeError):
        start_bitcoind("miner", MINER_NODE, MINER, ["-listen=0", *generate.Node.OPTIONS])
    return Rpc(MINER, MINER_NODE)


def make_cash_chain():
    """The chain of the test data of Bitcoin Cash, followed by both servers
    as it grows: see the head of the script. Prints its cases, by height,
    and returns the Chain of generate.py that made it."""
    miner = start_miner()
    kit = generate.Kit(miner)
    chain = CashChain(miner, Rpc(RPC, NODE), kit)
    generate.Scenario(chain, kit).run()
    for heights, text in sorted(chain.cases):
        print(f"case at {', '.join(map(str, heights))}: {text}", flush=True)
    confirm_stale_spends(chain)
    print(f"chain: {rpc('getblockcount') + 1} blocks, the cases of the test data", flush=True)
    return chain


def confirm_stale_spends(chain):
    """A block with the transactions of the stale blocks whose outputs the
    main chain has unspent. A reorganisation of the cases gives them back
    to the node's mempool, which drops them an hour later on the node's
    clock, with no message: haskoin-store would keep them unconfirmed, as
    the stage of the expiry shows on addresses of its own."""
    txs = [tx for block in chain.blocks.values() if block.height and rpc("getblockhash", block.height) != block.hash
           for tx in generate.Block.parse(block.raw).txs[1:]
           if all(rpc("gettxout", spent.txid, spent.vout, False) is not None for spent in tx.inputs)]
    block = chain.extend(txs=txs)
    print(f"block {block.height} confirms the {len(txs)} transactions of stale blocks that the main chain can take", flush=True)


def fold_cash_chain(chain):
    """Blocks of a coinbase each, up to FOLDED: the indexer folds the cases
    into its files."""
    chain.fill_to(FOLDED)
    print(f"chain: {rpc('getblockcount') + 1} blocks", flush=True)


# ---------------------------------------------------------------- haskoin-store


def limit(size):
    """The options of podman for a limit of memory with no swap."""
    return ["--memory", size, "--memory-swap", size]


def podman(*command, **options):
    return subprocess.run(["podman", *command], check=True, capture_output=True, text=True, **options).stdout


def start_store():
    """Valkey, which keeps nothing on disk, and haskoin-store 3, which
    follows the node: it reads the node's block files in place, through
    the same path, and asks the node where it publishes over ZeroMQ. The
    store runs as root of its container, which rootless podman maps to the
    user of the run: the node's files are that user's alone. It has no
    prices, which would ask a server on the Internet, and the cache of
    blocks and the runtime of haskoin-wallet's regtests."""
    blocks = f"{NODE}/regtest/blocks"
    os.makedirs(f"{WORK}/store", exist_ok=True)
    for name in CONTAINERS:
        subprocess.run(["podman", "rm", "-f", name], capture_output=True)
    podman("run", "-d", "--rm", "--name", CONTAINERS[0], "--network=host", *limit(VALKEY_MEMORY), "--entrypoint", "valkey-server",
           VALKEY_IMAGE, "--bind", "127.0.0.1", "--port", str(VALKEY), "--save", "", "--appendonly", "no")
    podman("run", "-d", "--rm", "--name", CONTAINERS[1], "--network=host", "--user", "0:0", *limit(STORE_MEMORY),
           "-v", f"{WORK}/store:{WORK}/store", "-v", f"{blocks}:{blocks}:ro", "--entrypoint", "/bin/haskoin-store",
           IMAGE, "--net", NET, "--dir", f"{WORK}/store", "--host", "127.0.0.1", "--port", str(STORE),
           "--node-rpc", f"http://{STORE_USER}:{STORE_PASSWORD}@127.0.0.1:{RPC}/", "--node-blocks", blocks,
           "--redis-url", f"redis://127.0.0.1:{VALKEY}", "--block-timeout", "3153600000", "--tx-timeout", "3153600000",
           "--no-blockchain-info", "--block-cache-mb", "16", "+RTS", "-N2", "-A8m", "-RTS")
    started.append(("store", None))


def best_hash(port):
    try:
        status, _, body, _ = ask(port, "GET", "/block/best?notx=true")
        return json.loads(body)["hash"] if status == 200 else None
    except Exception:
        return None


def wait_for_best(port, block):
    """Waits until the server on a port has a block as its best block: the
    indexer looks at the node's files every 5 seconds."""
    for _ in range(1200):
        if best_hash(port) == block:
            return
        time.sleep(0.25)
    sys.exit(f"the server on port {port} did not reach block {block}")


# ---------------------------------------------------------------- the indexer


def start_indexer():
    """Starts the indexer, which builds its index on its first start, and
    waits until it serves."""
    log = open(f"{WORK}/indexer.out", "a")
    indexer = subprocess.Popen([INDEXER, "--net", NET, "--node", NODE, "--dir", f"{WORK}/index", "--port", str(INDEX),
                                "--node-rpc", f"http://127.0.0.1:{RPC}", "--block-timeout", "3153600000", "--tx-timeout", "3153600000"],
                               stdout=log, stderr=open(f"{WORK}/indexer.err", "a"))
    started.append(("indexer", indexer))
    open(f"{WORK}/indexer.pid", "w").write(str(indexer.pid))
    for _ in range(600):
        if best_hash(INDEX):
            return
        time.sleep(0.1)
    sys.exit("the indexer did not start")


def folds():
    """The lines of the log of the indexer that say what it followed."""
    with open(f"{WORK}/indexer.err") as log:
        return [line.rstrip("\n") for line in log if "settled" in line or "left the chain" in line]


# ---------------------------------------------------------------- the requests

connections = {}
# The headers besides the type that both servers must give alike: the
# methods of a path (405), the wait of a refusal (429, 503), what a client
# may keep, and the coding of a compressed body
COMPARED_HEADERS = ("Allow", "Retry-After", "Cache-Control", "Content-Encoding")
DECODERS = {"gzip": gzip.decompress, "zstd": zstd.decompress}


def ask(port, method, target, body=None, headers=None, source=None):
    """Status, type, body and the compared headers of a request, on one
    connection to each server, or to each server from each source address.
    A compressed body is given decoded: its coding is among the headers."""
    for attempt in range(2):
        connection = connections.get((port, source)) or http.client.HTTPConnection(
            "127.0.0.1", port, timeout=300, source_address=source and (source, 0))
        connections[(port, source)] = connection
        try:
            connection.request(method, target, body, headers or {})
            response = connection.getresponse()
            data = response.read()
            coding = response.getheader("Content-Encoding")
            return (response.status, response.getheader("Content-Type"), DECODERS[coding](data) if coding in DECODERS else data,
                    tuple((name, response.getheader(name)) for name in COMPARED_HEADERS if response.getheader(name) is not None))
        except (http.client.HTTPException, ConnectionError):
            connection.close()
            connections.pop((port, source), None)
            if attempt:
                raise


def other_address():
    """An address of this machine that is not of the loopback, as the route
    to the Internet gives it (no packet is sent), or None: both servers
    listen on 127.0.0.1, and the indexer compresses nothing for a client
    of the loopback."""
    probe = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        probe.connect(("192.0.2.1", 9))  # TEST-NET-1 of RFC 5737
        address = probe.getsockname()[0]
    except OSError:
        return None
    finally:
        probe.close()
    return None if address.startswith("127.") else address


SOURCE = other_address()


def chain_facts():
    """The blocks, the transactions and the addresses of the main chain, and
    the blocks of the other branches that the node has, as it gives them."""
    top = rpc("getblockcount")
    blocks = [rpc("getblock", rpc("getblockhash", h), 2) for h in range(top + 1)]
    paid = defaultdict(list)
    for block in blocks:
        for tx in block["tx"]:
            for output in tx["vout"]:
                for address in addresses.of_script(output["scriptPubKey"]):
                    paid[address].append(tx["txid"])
    stale = []
    for tip in rpc("getchaintips"):
        cursor = tip["hash"]
        for _ in range(tip["branchlen"]):
            try:
                block = rpc("getblock", cursor, 2)
            except RuntimeError:  # a header whose block the node never got
                break
            stale.append(block)
            cursor = block["previousblockhash"]
    return blocks, dict(paid), stale


# An address of regtest that no output pays, and an address of mainnet
UNPAID = {"btc": None, "bch": addresses.cash("bchreg", 0, hashlib.sha256(b"unpaid").digest()[:20])}
MAINNET = {"btc": "1BvBMSEYstWetqTFn5Au4m4GFg7xJaNVN2", "bch": "bitcoincash:qpm2qsznhks23z7629mms6s4cwef74vcwvy22gdx6a"}


def address_forms(address):
    """Every form of an address of Bitcoin Cash that haskoin-store reads or
    refuses, as (name, text): CashAddr with and without its prefix, in
    capitals, the token-aware forms, Base58, and the forms of another type,
    size, case or network."""
    prefix, kind, payload = addresses.uncash(address)
    plain = addresses.cash(prefix, kind, payload)
    tokens = addresses.cash(prefix, kind | 2, payload)
    letter = next(i for i in range(len(plain) - 1, 0, -1) if plain[i].isalpha())
    forms = [("cashaddr", plain), ("no prefix", plain.split(":")[1]), ("capitals", plain.upper()),
             ("token-aware", tokens), ("token-aware, no prefix", tokens.split(":")[1]),
             ("type 15", addresses.cash(prefix, 15, payload)), ("mixed case", plain[:letter] + plain[letter].upper() + plain[letter + 1:]),
             ("of mainnet", addresses.cash("bitcoincash", kind, payload))]
    if len(payload) == 20:
        forms += [("base58", generate.base58check(bytes([111 if kind == 0 else 196]) + payload)),
                  ("base58 of mainnet", generate.base58check(bytes([0 if kind == 0 else 5]) + payload)),
                  ("token-aware of 32 bytes", addresses.cash(prefix, kind | 2, hashlib.sha256(payload).digest()))]
    elif kind & 1:
        # A script hash of 32 bytes (P2SH32) has a Base58 form too, which
        # haskoin-core 4 reads with the version of a script hash alone
        forms += [("base58 of 32 bytes", generate.base58check(bytes([196]) + payload)),
                  ("base58 of 32 bytes, of mainnet", generate.base58check(bytes([5]) + payload)),
                  ("base58 of 32 bytes, version of a key", generate.base58check(bytes([111]) + payload))]
    return forms


def form_requests(names):
    """The routes of an address, of each address in each of its forms, and of
    all the forms of an address at once."""
    out = []
    for name in names:
        forms = [text for _, text in address_forms(name)]
        for text in forms:
            out.append(("address forms", "GET", f"/address/balances?addresses={text}", None, None))
            out.append(("address forms", "GET", f"/address/unspent?addresses={text}&limit=0", None, None))
            out.append(("address forms", "GET", f"/address/{text}/transactions?limit=10", None, None))
        out.append(("address forms", "GET", "/address/balances?addresses=" + ",".join(forms[:5]), None, None))
        out.append(("address forms", "GET", "/address/unspent?limit=0&addresses=" + ",".join(forms[:5]), None, None))
    return out


def compression_requests(hashes, txids, names):
    """Answers of every size asked compressed, in each coding: from an
    address of this machine that is not of the loopback (kind
    "compression", left out without one), and from the loopback, for
    which the indexer compresses nothing."""
    targets = ["/block/best?notx=true", f"/transactions?txids={txids[1]}", "/transactions?txids=" + ",".join(txids[:4]),
               "/block/heights?heights=" + ",".join(map(str, range(25))), "/address/balances?addresses=" + ",".join(names[:100]),
               "/block/heights?heights=zz", "/health"]
    codings = ["gzip", "zstd", "gzip, zstd", "zstd;q=0, gzip", "br", "identity", "*"]
    kinds = ["compression, loopback"] + (["compression"] if SOURCE else [])
    return [(kind, "GET", target, None, {"Accept-Encoding": coding}) for kind in kinds for target in targets for coding in codings]


def requests(blocks, paid, stale):
    """Every request of the comparison, as (kind, method, target, body, headers)."""
    top = len(blocks) - 1
    txids = [tx["txid"] for block in blocks for tx in block["tx"]]
    hashes = [block["hash"] for block in blocks]
    names = sorted(paid)
    unpaid = UNPAID[CHAIN] or rpc("getnewaddress", "", "bech32", wallet="users")
    unknown = "ab" * 32
    mainnet = MAINNET[CHAIN]
    form = {"Content-Type": "application/x-www-form-urlencoded"}
    out = []

    def get(kind, target):
        out.append((kind, "GET", target, None, None))

    # Blocks
    for notx in ["", "?notx=true", "?notx=false", "?notx=yes", "?notx=", "?notx=TRUE", "?foo=1", "?notx=true&notx=false", "?notx"]:
        get("best", "/block/best" + notx)
        get("latest", "/block/latest" + notx)
    for i in range(0, top + 1, 25):
        heights = ",".join(str(h) for h in range(i, min(i + 25, top + 1)))
        get("heights", f"/block/heights?heights={heights}&notx=true")
        get("heights", f"/block/heights?heights={heights}")
    for query in ["", "?heights=", "?heights=a", "?heights=1,,2", "?heights=-1", "?heights=1%2C2", f"?heights=3,1,3,{top + 5}",
                  "?heights=4294967296", "?heights=0&notx=yes", "?heights=1&foo=2", "?heights=+1", "?heights=01", "?heights=1&heights=2"]:
        get("heights errors", "/block/heights" + query)
    for h in hashes:
        get("block transactions", f"/transactions/block/{h}")
    for target in [f"/transactions/block/{unknown}", "/transactions/block/zz", "/transactions/block/", f"/transactions/block/{hashes[1]}?notx=true",
                   f"/transactions/block/{hashes[1].upper()}"] + [f"/transactions/block/{b['hash']}" for b in stale]:
        get("block transactions errors", target)
    # Transactions
    for i in range(0, len(txids), 100):
        batch = ",".join(txids[i:i + 100])
        get("transactions", f"/transactions?txids={batch}")
        get("raw transactions", f"/transactions/raw?txids={batch}")
    staleTxs = [tx["txid"] for block in stale for tx in block["tx"]]
    for query in ["", "?txids=", "?txids=zz", f"?txids={unknown}", f"?txids={txids[5]},{txids[5]},{unknown},{txids[3]}",
                  f"?txids={txids[5]}&limit=1", f"?txids={txids[5].upper()}"] + [f"?txids={t}" for t in staleTxs]:
        get("transactions errors", "/transactions" + query)
        get("raw transactions errors", "/transactions/raw" + query)
    # Balances
    for i in range(0, len(names), 100):
        get("balances", "/address/balances?addresses=" + ",".join(names[i:i + 100]))
    for query in ["", "?addresses=", "?addresses=zz", f"?addresses={mainnet}", f"?addresses={names[0]},{names[0]},{unpaid}",
                  f"?addresses={names[0]}&limit=1", f"?addresses={names[0].upper()}"]:
        get("balances errors", "/address/balances" + query)
    # Lists of each address, with a few limits
    for name in names:
        for query in ["", "?limit=0", "?limit=1&offset=1", "?limit=3&offset=2"]:
            get("address transactions", f"/address/{name}/transactions{query}")
            get("unspent", f"/address/unspent?addresses={name}{'&' + query[1:] if query else ''}")
    for i in range(0, len(names), 50):
        get("unspent of several", "/address/unspent?limit=0&addresses=" + ",".join(names[i:i + 50]))
        get("unspent of several", "/address/unspent?limit=7&offset=3&addresses=" + ",".join(reversed(names[i:i + 50])))
    # The grid of limits, offsets and starts, on the busiest addresses
    busiest = sorted(names, key=lambda a: -len(paid[a]))[:4] + random.Random(7).sample(names, 4)
    times = [blocks[h]["time"] for h in [0, 1, top // 2, top - 2, top]]
    starts = [None, "0", "1", str(top // 2), str(top), str(top + 5), "1230768000", "1230768001", "99999999999"] \
             + [str(t) for t in times] + [str(t + 1) for t in times] + [str(t - 1) for t in times] \
             + [hashes[top // 2], unknown] + ([b["hash"] for b in stale]) + staleTxs
    for name in busiest:
        own = paid[name]
        cases = starts + [own[0], own[len(own) // 2], own[-1], txids[len(txids) // 3]]
        for limit in [None, "0", "1", "2", "50", "101", "1000", "4294967296", "200001"]:
            for offset in [None, "0", "1", "7", "100", "999", "50000", "50001", "4294967296"]:
                for start in cases:
                    params = [f"{k}={v}" for k, v in [("limit", limit), ("offset", offset), ("height", start)] if v is not None]
                    query = "&".join(params)
                    get("address transactions grid", f"/address/{name}/transactions" + ("?" + query if query else ""))
                    get("unspent grid", f"/address/unspent?addresses={name}" + ("&" + query if query else ""))
    for query in ["?limit=-1", "?limit=abc", "?offset=-1", "?offset=x", "?height=abc", "?height=-5", "?limit=", "?offset=", "?height=",
                  "?limit=1&foo=1", "?limit=1.5", "?height=" + unknown[:63]]:
        get("list errors", f"/address/{names[0]}/transactions{query}")
        get("list errors", f"/address/unspent?addresses={names[0]}&{query[1:]}")
    for target in ["/address/zz/transactions", f"/address/{mainnet}/transactions", f"/address/{unpaid}/transactions",
                   f"/address/{names[0]},{names[1]}/transactions", "/address/unspent", f"/address/unspent?addresses={unpaid}",
                   "/nowhere", "/", "/block", "/block/best/", "//block//best", "/address/balances/"]:
        get("other", target)
    # The same under POST, with a form, and under HEAD and other methods
    for target, body in [("/address/balances", "addresses=" + ",".join(names[:30])), ("/block/heights", "heights=1,2,3&notx=true"),
                         ("/transactions/raw", "txids=" + ",".join(txids[:20])), ("/address/unspent", f"addresses={names[0]}&limit=2"),
                         ("/address/balances", f"addresses={names[0]}%2C{names[1]}"), ("/address/balances?addresses=" + names[2], f"addresses={names[0]}")]:
        out.append(("forms", "POST", target, body, form))
        out.append(("forms", "POST", target, body, {"Content-Type": "application/x-www-form-urlencoded; charset=utf-8"}))
    out.append(("forms", "POST", "/transactions", "txids=" + txids[0], form))
    out.append(("forms", "POST", "/block/best", "", form))
    # A method that a path does not have is 405, with the methods of the
    # path in Allow; on a path that no route has, 404
    for target in ["/block/best", "/address/balances?addresses=" + names[0], "/nowhere", "/transactions", f"/transactions/block/{hashes[1]}",
                   "/health", f"/address/{names[0]}/transactions", "/block/heights?heights=1", "/transactions/raw?txids=" + txids[0]]:
        for method in ["HEAD", "PUT", "DELETE", "PATCH", "OPTIONS"]:
            out.append(("methods", method, target, None, None))
    for target in ["/block/best", "/block/latest", "/health", f"/transactions/block/{hashes[1]}", f"/address/{names[0]}/transactions"]:
        out.append(("methods", "POST", target, "", form))
    out += compression_requests(hashes, txids, names)
    # Past the bound of the items of a request: 5,000 in haskoin-store,
    # 200,000 in the indexer (5,000 for full transactions and blocks)
    for count in [5_000, 5_001, 200_001]:
        out.append(("bounds", "POST", "/address/balances", "addresses=" + ",".join([names[0]] * count), form))
        out.append(("bounds", "POST", "/block/heights", "notx=true&heights=" + ",".join(["1"] * count), form))
    for count in [5_000, 5_001]:
        out.append(("bounds", "POST", "/address/unspent", f"limit=1&addresses=" + ",".join([names[0]] * count), form))
        out.append(("bounds", "POST", "/transactions", "txids=" + ",".join([txids[0]] * count), form))
        out.append(("bounds", "POST", "/block/heights", "heights=" + ",".join(["1"] * count), form))
    # A transaction to publish: one in a block, and bodies that are not one
    in_block = rpc("getrawtransaction", txids[-1])
    for body in [in_block, in_block + "\n", " ".join(in_block[i:i + 64] for i in range(0, len(in_block), 64)), in_block + "00", "zz", "", in_block[:-2]]:
        out.append(("publish", "POST", "/transactions", body, {"Content-Type": "text/plain"}))
    out.append(("publish", "POST", "/transactions?foo=1", in_block, {"Content-Type": "text/plain"}))
    if CASH:
        out += form_requests(names)
    return out


def known(kind, method, target, stale, store, index):
    """The cause of a difference that architecture.md lists (decision 4),
    or None for a new one."""
    params = urllib.parse.parse_qsl(urllib.parse.urlsplit(target).query)
    path = urllib.parse.urlsplit(target).path
    if method == "GET" and path == "/health" and store[0] == index[0] and store[3] == index[3]:
        views = health_views(store[2], index[2])
        if views[0] == views[1]:
            return ("the facts of /health that are of each server: its version, the moment, the ages, the texts, and the checks of "
                    "haskoin-store that the indexer does not have, of its database and its fleet")
    if method == "OPTIONS" or store[0] == 405 and without_options(store) == index:
        return "OPTIONS, which haskoin-store answers for the pages of other sites and names among the methods of a path, and the indexer does not"
    if store[0] == 400 and b" > 5000\"" in store[2] and (index[0] == 200 or b" > 200000\"" in index[2]):
        return "a request of more than 5,000 items, which the indexer answers up to 200,000"
    if store[0] == index[0] and store[3] == index[3] and returned_late(store[2], index[2]):
        return ("a transaction that a reorganisation gave back to the mempool of Bitcoin Cash Node, which haskoin-store 3.0.0 "
                "gives the second that it first entered, and the node and the indexer the second of its return")
    if kind == "compression, loopback" and coding(store) and not coding(index):
        return "an answer that the indexer does not compress for a client of the loopback"
    if any(name in ("offset", "heights") and value.isdecimal() and int(value) >= 2 ** 32 for name, value in params):
        return "a number of 2^32 or more, which haskoin-store cuts to 32 bits"
    if any(b["hash"] in target for b in stale) or path == "/block/heights" and main_chain_only(store) == main_chain_only(index):
        return "a block of another branch, which the indexer does not know"
    if method == "GET" and target == "/":
        return "the page of the reference of haskoin-store, which the indexer does not serve"
    return None


def without_options(reply):
    """A refusal 405 of haskoin-store as the indexer gives it: without
    OPTIONS among the methods of the path, in Allow and in the body."""
    allow = [m for m in dict(reply[3]).get("Allow", "").split(", ") if m not in ("OPTIONS", "")]
    headers = tuple((name, ", ".join(allow) if name == "Allow" else value) for name, value in reply[3])
    if not reply[2]:  # HEAD
        return (*reply[:3], headers)
    body = {**json.loads(reply[2]), "message": "Method not allowed: the path has " + ", ".join(allow), "allow": allow}
    return reply[0], reply[1], json.dumps(body, separators=(",", ":")).encode(), headers


def returned_late(store, index):
    """Whether two answers differ only in seconds of the mempool, each
    earlier in haskoin-store's: the time of a transaction that a
    reorganisation gave back, which Bitcoin Cash Node sets to the second of
    its return (getmempoolentry), and which the image of haskoin-store
    3.0.0 keeps from its first entry, against its own rule
    (docs/mempool-mirror.md, "The time of a transaction of the pool").
    The second is `block.mempool` of an unconfirmed item, and the `time`
    of a whole unconfirmed transaction."""
    late = []

    def unlate(a, b):
        # Each unconfirmed item of the store with the seconds of the indexer's
        if isinstance(a, list) and isinstance(b, list) and len(a) == len(b):
            return [unlate(x, y) for x, y in zip(a, b)]
        if isinstance(a, dict) and isinstance(b, dict) and "mempool" in a.get("block", {}) and "mempool" in b.get("block", {}):
            late.append((a["block"]["mempool"], b["block"]["mempool"]))
            return {**a, "block": b["block"], **({"time": b["time"]} if "time" in a and "time" in b else {})}
        return a

    try:
        a, b = json.loads(store), json.loads(index)
    except ValueError:
        return False
    return CASH and unlate(a, b) == b and any(x != y for x, y in late) and all(x <= y for x, y in late)


def coding(reply):
    """The coding of a compressed answer, or None."""
    return dict(reply[3]).get("Content-Encoding")


def main_chain_only(reply):
    """The status, type, blocks and compared headers of an answer of
    /block/heights without the blocks of other branches, as JSON values."""
    blocks = json.loads(reply[2]) if reply[0] == 200 else None
    return reply[0], reply[1], [b for b in blocks if b["mainchain"]] if isinstance(blocks, list) else reply[2], reply[3]


def first_difference(store, index):
    """Where two bodies of JSON first differ, as a path and the value of
    each server there; the bytes from where they differ, for others."""
    def walk(a, b, path):
        if type(a) is not type(b) or not isinstance(a, (dict, list)):
            return None if a == b else f"{path or '.'}: haskoin-store {json.dumps(a)[:300]}, indexer {json.dumps(b)[:300]}"
        if isinstance(a, dict) and list(a) != list(b):
            return f"{path or '.'}: haskoin-store has the keys {list(a)}, the indexer {list(b)}"
        if isinstance(a, list) and len(a) != len(b):
            return f"{path or '.'}: haskoin-store has {len(a)} items, the indexer {len(b)}"
        keys = a if isinstance(a, dict) else range(len(a))
        return next((found for key in keys if (found := walk(a[key], b[key], f"{path}/{key}"))), None)

    try:
        return walk(json.loads(store), json.loads(index), "")
    except ValueError:
        at = next((i for i, (x, y) in enumerate(zip(store, index)) if x != y), min(len(store), len(index)))
        return f"byte {at}: haskoin-store {store[at:at + 100]!r}, indexer {index[at:at + 100]!r}"


def where_different(target, store, index):
    """A line that says where two answers differ: for two reports of
    /health, each part of their views (`health_views`) that differs, with
    both values; for others, the first difference of their bodies."""
    if target.startswith("/health") and store[0] == index[0] and store[1] == index[1] == "application/json":
        views = health_views(store[2], index[2])
        (store_ok, store_degraded, store_checks), (index_ok, index_degraded, index_checks) = views
        parts = [f"the report is {state}: haskoin-store {a}, indexer {b}"
                 for state, a, b in [("ok", store_ok, index_ok), ("degraded", store_degraded, index_degraded)] if a != b]
        for name in sorted(store_checks):
            (a_ok, a_degraded, a_data), (b_ok, b_degraded, b_data) = store_checks[name], index_checks[name]
            parts += [f"check {name} is {state}: haskoin-store {a}, indexer {b}"
                      for state, a, b in [("ok", a_ok, b_ok), ("degraded", a_degraded, b_degraded)] if a != b]
            parts += [f"check {name}, {field}: haskoin-store {json.dumps(a_data[field])}, indexer {json.dumps(b_data[field])}"
                      for field in sorted(a_data) if a_data[field] != b_data[field]]
        if parts:
            return "the views of /health differ: " + "; ".join(parts)
        return "the views of /health agree: the difference is in the headers or a fact of each server"
    return f"first difference: {first_difference(store[2], index[2])}"


def compare(stage, asked, stale, first=True):
    """Asks both servers each request, counts the differences by kind and
    cause, and writes the new ones to WORK/differences.txt under the name
    of the stage. A request of kind "publish" is asked of the indexer
    first, which then hands the transaction to the node."""
    differences = defaultdict(list)
    counts = Counter()
    causes = Counter()
    for kind, method, target, body, headers in asked:
        counts[kind] += 1
        ports = [INDEX, STORE] if kind == "publish" else [STORE, INDEX]
        source = SOURCE if kind == "compression" else None
        replies = {port: ask(port, method, target, body and body.encode(), headers, source) for port in ports}
        store, index = replies[STORE], replies[INDEX]
        if store != index:
            # A request about a transaction that left with no message may
            # also differ by a cause of every stage, such as /health
            cause = known(kind, method, target, stale, store, index) or (SILENT_CAUSE if kind.startswith(SILENT) else None)
            causes[cause or "new"] += 1
            if cause is None:
                differences[kind].append((method, target, body, store, index))
    with open(f"{WORK}/differences.txt", "w" if first else "a") as out:
        for kind, found in differences.items():
            out.write(f"## {stage}, {kind}: {len(found)} of {counts[kind]}\n\n")
            for method, target, body, store, index in found:
                out.write(f"{method} {target}" + (f"\n  body: {body[:200]}" if body else "") + "\n")
                # A report of /health whole: the part of a check that
                # differs may lie past the cut of other bodies
                cut = None if target.startswith("/health") else 600
                out.write(f"  haskoin-store: {store[0]} {store[1]} {dict(store[3])} {store[2][:cut]!r}\n")
                out.write(f"  indexer:       {index[0]} {index[1]} {dict(index[3])} {index[2][:cut]!r}\n")
                out.write(f"  {where_different(target, store, index)}\n\n")
    print(f"{stage}: {sum(counts.values())} requests, {sum(causes.values())} differences, {causes['new']} of them new", flush=True)
    for kind in counts:
        print(f"  {kind}: {counts[kind]} requests, {len(differences.get(kind, []))} new differences", flush=True)
    for cause, count in causes.items():
        if cause != "new":
            print(f"  known: {count} differences from {cause}", flush=True)


# ---------------------------------------------------------------- the mempool


# The facts of /health that are of each server: its version, the moment of
# the answer, and the ages, which each takes at the moment of its answer;
# the age of the mempool is the time since haskoin-store heard a
# transaction or a block, and since the newest of their times for the
# indexer, which keeps no time of its own
OWN_FACTS = {("service", "version"), ("service", "time"), ("blocks", "age"), ("mempool", "age")}


def uncounted_held(checks):
    """Whether the check of the mempool of haskoin-store counts as held more
    transactions than it has on their way (`known`). haskoin-core defines
    `held` as transactions being offered, or waiting for one that they
    spend from, which `known` counts too; the mirror of haskoin-store 3
    counts every id of its lists, also one that a block of its view held,
    which it keeps until the tip moves (docs/mempool-mirror.md, "What it
    remembers"). After the reorganisation and replacement at the end of
    the chain of Bitcoin, one such id stays held with nothing known, until
    the next block, as the store's mirror heard the ids and the blocks: a
    count of the store's lists, which hw does not read, and not a count of
    the indexer's, whose held are transactions that it leaves out."""
    mempool = checks.get("mempool", {}).get("data", {})
    return mempool.get("held", 0) > mempool.get("known", 0)


def health_views(store, index):
    """What two answers of /health in the format of Haskoin Store 3 must
    agree on, one view of each: the state of the report, and of each check
    that both have, its state and each field of its data that both have,
    but the facts of each server (OWN_FACTS), and the held of a store that
    counts more than it has on their way (`uncounted_held`). The texts are
    each server's own words."""
    store, index = json.loads(store), json.loads(index)
    checks = [{check["type"]: check for check in health["checks"]} for health in (store, index)]
    left_out = OWN_FACTS | ({("mempool", "held")} if uncounted_held(checks[0]) else set())

    def view(health, own):
        shared = {}
        for name in own.keys() & checks[0].keys() & checks[1].keys():
            fields = checks[0][name]["data"].keys() & checks[1][name]["data"].keys()
            shared[name] = (own[name]["ok"], own[name]["degraded"],
                            {field: own[name]["data"][field] for field in fields if (name, field) not in left_out})
        return health["ok"], health["degraded"], shared

    return view(store, checks[0]), view(index, checks[1])


def fate(txid):
    """Where the node has a transaction: "mempool", the height of its block,
    or "gone"."""
    try:
        rpc("getmempoolentry", txid)
        return "mempool"
    except RuntimeError:
        pass
    try:
        info = rpc("getrawtransaction", txid, 1)
    except RuntimeError:
        return "gone"
    return rpc("getblock", info["blockhash"])["height"] if info.get("confirmations", 0) > 0 else "gone"


def server_fate(port, txid):
    """Where a server has a transaction, as fate() says it."""
    status, _, body, _ = ask(port, "GET", f"/transactions?txids={txid}")
    if status != 200:
        return "gone"
    txs = json.loads(body)
    # A transaction marked deleted (haskoin-store before 3) is gone
    if not txs or txs[0].get("deleted"):
        return "gone"
    tx = txs[0]
    return "mempool" if "mempool" in tx["block"] else tx["block"]["height"]


def wait_until_agreed(watched, silent=()):
    """Waits until both servers have the best block of the node, and each
    transaction where the node has it; for the transactions of `silent`,
    only the indexer."""
    best = rpc("getbestblockhash")
    for _ in range(600):
        fates = {txid: fate(txid) for txid in watched}
        if all(best_hash(port) == best and all(server_fate(port, t) == f for t, f in fates.items() if port == INDEX or t not in silent)
               for port in (STORE, INDEX)):
            return
        time.sleep(0.2)
    for port in (STORE, INDEX):
        print(f"server {port}: best {best_hash(port)}, " + ", ".join(f"{t[:8]} {server_fate(port, t)} (node {fate(t)})" for t in watched), flush=True)
    sys.exit("the servers do not agree with the node on the unconfirmed transactions")


class Pool:
    """Unconfirmed transactions, made one at a time some seconds apart, so
    that no two share the second at which the node took them, which both
    servers give: the order of a list then follows from the times alone;
    with the addresses that each touches."""

    def __init__(self):
        self.addresses = {}
        self.miner = rpc("getnewaddress", "", "bech32", wallet="miner")

    def address(self, kind="bech32"):
        return rpc("getnewaddress", "", kind, wallet="users")

    def touched(self, txid):
        tx = rpc("getrawtransaction", txid, 2)
        found = {o["scriptPubKey"]["address"] for o in tx["vout"] if "address" in o["scriptPubKey"]}
        found |= {i["prevout"]["scriptPubKey"]["address"] for i in tx["vin"] if "address" in i.get("prevout", {}).get("scriptPubKey", {})}
        self.addresses[txid] = found
        time.sleep(SPACING)
        return txid

    def pay(self, address, satoshis):
        return self.touched(rpc("sendtoaddress", address, coins(satoshis), wallet="miner"))

    def signed(self, inputs, outputs):
        raw = rpc("createrawtransaction", inputs, outputs)
        return rpc("signrawtransactionwithwallet", raw, wallet="users")["hex"]

    def spend(self, txid, address, to, satoshis):
        """A transaction of the users that spends the output of a
        transaction to an address, and pays so much to another."""
        vout = next(o["n"] for o in rpc("getrawtransaction", txid, 1)["vout"] if o["scriptPubKey"].get("address") == address)
        return self.signed([{"txid": txid, "vout": vout}], [{to: coins(satoshis)}])

    def send(self, hex):
        return self.touched(rpc("sendrawtransaction", hex))

    def coin(self):
        """A confirmed output of the users, of 0.01 coin or more."""
        return next(c for c in rpc("listunspent", 1, 9999999, wallet="users") if c["amount"] >= 0.01 and c["spendable"])

    def requests(self, watched):
        """The requests of a stage: the transactions, their addresses, the
        lists of each with limits, offsets and starts, /health."""
        txids = sorted(watched)
        names = sorted(set().union(*(self.addresses[t] for t in txids)))
        best = rpc("getblockcount")
        best_time = rpc("getblock", rpc("getbestblockhash"))["time"]
        out = []

        def get(kind, target):
            out.append((kind, "GET", target, None, None))

        for notx in ["", "?notx=true"]:
            get("best", "/block/best" + notx)
            get("latest", "/block/latest" + notx)
        get("block transactions", f"/transactions/block/{rpc('getbestblockhash')}")
        for t in txids:
            get("transactions", f"/transactions?txids={t}")
            get("raw transactions", f"/transactions/raw?txids={t}")
        get("transactions", "/transactions?txids=" + ",".join(txids))
        get("raw transactions", "/transactions/raw?txids=" + ",".join(txids))
        get("balances", "/address/balances?addresses=" + ",".join(names))
        get("unspent of several", "/address/unspent?addresses=" + ",".join(names))
        get("unspent of several", "/address/unspent?limit=3&offset=1&addresses=" + ",".join(reversed(names)))
        for address in names:
            own = [t for t in txids if address in self.addresses[t]]
            starts = [None, str(best), str(best - 1), str(best_time), str(best_time + 1)] + own
            for limit in [None, "1", "2", "5"]:
                for offset in [None, "1", "2"]:
                    for start in starts:
                        params = [f"{k}={v}" for k, v in [("limit", limit), ("offset", offset), ("height", start)] if v is not None]
                        query = "&".join(params)
                        get("address transactions", f"/address/{address}/transactions" + ("?" + query if query else ""))
                        get("unspent", f"/address/unspent?addresses={address}" + ("&" + query if query else ""))
        get("health", "/health")
        return out


# The seconds between two unconfirmed transactions: more than a server
# takes to hear of one, so that each is in the mempool of both before the
# next
SPACING = 8


def spent_in_block():
    """An output that a transaction of the main chain spends: the first
    input of the first block that has a transaction beside its coinbase."""
    for height in range(rpc("getblockcount") + 1):
        txs = rpc("getblock", rpc("getblockhash", height), 2)["tx"]
        if len(txs) > 1:
            spent = txs[1]["vin"][0]
            return {"txid": spent["txid"], "vout": spent["vout"]}


def publish(kind, hex):
    return (kind, "POST", "/transactions", hex, {"Content-Type": "text/plain"})


def mempool_stages(stale):
    """Unconfirmed transactions of every kind, in three stages, each
    compared on both servers once they agree with the node: see the head
    of the script."""
    rpc("setmocktime", 0)
    pool = Pool()
    # A chain of three, each spending the output of the one before
    a1, a2, a3 = pool.address("legacy"), pool.address("bech32"), pool.address("p2sh-segwit")
    parent = pool.pay(a1, 10**8)
    child = pool.send(pool.spend(parent, a1, a2, 10**8 - 10**4))
    grandchild = pool.send(pool.spend(child, a2, a3, 10**8 - 2 * 10**4))
    # A replacement by fee
    replaced = pool.pay(pool.address("bech32m"), 5 * 10**7)
    replacing = pool.touched(rpc("bumpfee", replaced, wallet="miner")["txid"])
    # One that the next block confirms
    confirmed = pool.pay(pool.address("legacy"), 3 * 10**7)
    # One that a conflict in the next block removes
    coin = pool.coin()
    satoshis = round(coin["amount"] * 10**8)
    conflicted = pool.send(pool.signed([{"txid": coin["txid"], "vout": coin["vout"]}], [{pool.address(): coins(satoshis - 10**4)}]))
    conflicting = pool.signed([{"txid": coin["txid"], "vout": coin["vout"]}], [{pool.address(): coins(satoshis - 2 * 10**4)}])
    # Transactions to publish: one that the node takes, one with no fee,
    # one that spends a spent output, one that conflicts with a smaller fee
    fresh = pool.coin()
    fresh_satoshis = round(fresh["amount"] * 10**8)
    taken = pool.signed([{"txid": fresh["txid"], "vout": fresh["vout"]}], [{pool.address(): coins(fresh_satoshis - 10**4)}])
    no_fee = pool.signed([{"txid": fresh["txid"], "vout": fresh["vout"]}], [{pool.address(): coins(fresh_satoshis)}])
    double = rpc("createrawtransaction", [spent_in_block()], [{pool.miner: coins(10**6)}])
    weak = pool.spend(child, a2, pool.address(), 10**8 - 2 * 10**4)
    watched = {parent, child, grandchild, replaced, replacing, confirmed, conflicted}
    wait_until_agreed(watched)
    asked = pool.requests(watched) + [publish("publish", taken), publish("publish", no_fee), publish("publish", double),
                                      publish("publish", weak), publish("publish", rpc("getrawtransaction", parent))]
    compare("unconfirmed", asked, stale, first=False)
    watched.add(pool.touched(rpc("decoderawtransaction", taken)["txid"]))
    # A block that confirms one and holds a conflict of another
    block = rpc("generateblock", pool.miner, [confirmed, conflicting])["hash"]
    watched.add(pool.touched(rpc("decoderawtransaction", conflicting)["txid"]))
    print(f"block {block} confirms {confirmed} and removes {conflicted}", flush=True)
    wait_until_agreed(watched)
    compare("after a block", pool.requests(watched), stale, first=False)
    # A reorganisation that returns a transaction to the mempool
    returned = pool.pay(pool.address("p2sh-segwit"), 2 * 10**7)
    watched.add(returned)
    wait_until_agreed(watched)
    left = rpc("generateblock", pool.miner, [returned])["hash"]
    wait_until_agreed(watched)
    # haskoin-store hears of a reorganisation only from a longer chain: two
    # blocks without the transaction replace the one that held it
    rpc("invalidateblock", left)
    for _ in range(2):
        rpc("generateblock", pool.miner, [])
    print(f"block {left} left the chain, and {returned} is unconfirmed again", flush=True)
    wait_until_agreed(watched)
    compare("after a reorganisation", pool.requests(watched), stale + [rpc("getblock", left, 2)], first=False)


# ---------------------------------------------------------------- the mempool of Bitcoin Cash

# What a transaction of the stages leaves to its block, in satoshis
FEE = generate.FEE
# The kinds of the requests about a transaction that left the node's
# mempool with no message, and the cause of their differences: haskoin-store
# 3 reads the node's mempool again only after its next block, and keeps
# the transaction unconfirmed until then (its docs/mempool-mirror.md); the
# indexer compares its mempool with the node's within seconds
SILENT = "left with no message: "
SILENT_CAUSE = ("a transaction that left the node's mempool with no message, evicted or expired, which haskoin-store keeps "
                "unconfirmed until its next block and the indexer removes")
# The seconds that haskoin-store is given to drop such a transaction
SILENT_WAIT = 90


class CashPool(Pool):
    """Unconfirmed transactions of Bitcoin Cash, which generate.py makes and
    signs, made one at a time some seconds apart; with the addresses that
    each touches, from the coins that it spends and makes."""

    def __init__(self):
        self.addresses = {}

    def note(self, tx, spent, made):
        """The addresses that a transaction touches, from the coins that it
        spends and makes; its id."""
        self.addresses[tx.txid()] = {coin.lock.address for coin in [*spent, *made] if coin.lock.address}
        return tx.txid()

    def send(self, tx, spent, made):
        rpc("sendrawtransaction", tx.hex())
        time.sleep(SPACING)
        return self.note(tx, spent, made)

    def requests(self, watched, kind=""):
        names = sorted(set().union(*(self.addresses[t] for t in watched)))
        return [(kind + k, *rest) for k, *rest in super().requests(watched) + form_requests(names)]


def resumed_chain(miner, kit):
    """A Chain of generate.py whose tip is the miner's best block, which
    makes its blocks at the clock of now."""
    chain = generate.Chain(miner, Rpc(RPC, NODE), kit)
    best = miner.getbestblockhash()
    header = miner.getblockheader(best)
    tip = generate.Mined(best, header["height"], header.get("previousblockhash"), bytes.fromhex(miner.getblock(best, 0)), None)
    chain.blocks[best] = chain.tip = tip
    # The node has the tip: Chain.deliver records the blocks connected since
    chain.connected = [best]
    return chain


def land(chain, txs=()):
    """A block of the miner on its tip, with these transactions, made now and
    given to the node, whose clock stays the clock of now."""
    chain.time = int(time.time()) - 600  # the Chain adds 10 minutes
    block = chain.mine(txs=txs)
    answer = rpc("submitblock", block.raw.hex())
    if answer not in (None, "inconclusive"):
        sys.exit(f"the node refused block {block.hash}: {answer}")
    return block


def mature_coinbases(chain, kit):
    """The coinbases of the main chain that the node has unspent and that a
    key of the kit spends, oldest first."""
    locks = {lock.script.hex(): lock for lock in kit.usual_kinds}
    for height in range(INDEXER_START, chain.tip.height - generate.COINBASE_MATURITY + 1):
        tx = rpc("getblock", rpc("getblockhash", height), 2)["tx"][0]
        output = tx["vout"][0]
        if output["scriptPubKey"]["hex"] in locks and rpc("gettxout", tx["txid"], 0) is not None:
            amount = generate.to_satoshis(decimal.Decimal(str(output["value"])))
            yield generate.Coin(tx["txid"], 0, amount, locks[output["scriptPubKey"]["hex"]])


def ordered(kit, coins, outputs, wanted):
    """A transaction that spends `coins`, with the first lock time that puts
    its id where `wanted` asks."""
    for locktime in range(1000):
        tx, made = kit.pay(coins, outputs, locktime=locktime)
        if wanted(tx):
            return tx, made
    sys.exit("no lock time gives the order asked")


def at_rate(kit, coins, outputs, rate):
    """A transaction that spends `coins`, whose last output takes what a fee
    of `rate` satoshis a byte leaves."""
    *paid, (_, lock, token) = outputs
    rest = generate.total(coins) - sum(amount for amount, *_ in paid)
    tx, _ = kit.pay(coins, [*paid, (rest - 1_000, lock, token)])
    # A signature may come out one byte longer: two bytes of margin
    return kit.pay(coins, [*paid, (rest - rate * (len(tx.serialize()) + 2), lock, token)])


def cash_mempool_stages(stale):
    """Unconfirmed transactions of Bitcoin Cash, which move tokens, in five
    stages, each compared on both servers once they agree with the node: see
    the head of the script."""
    rpc("setmocktime", 0)
    miner = start_miner()
    kit = generate.Kit(miner)
    chain = resumed_chain(miner, kit)
    lower_min_fee(chain)  # after an earlier run, with --reuse
    coins = mature_coinbases(chain, kit)
    k, Token, pool = kit, generate.Token, CashPool()
    address = iter(range(1, 100))
    a1, a2 = (k.pkh(f"p2pkh of the mempool {next(address)}", k.key()) for _ in range(2))
    s20 = k.sh_multisig_of("p2sh of the mempool", 1, [k.key()])
    s32 = k.sh_multisig_of("p2sh32 of the mempool", 1, [k.key()], p2sh32=True)
    # The addresses of the stages that end with no message: haskoin-store
    # differs on them alone
    evicted_from, evicted_to, expired_from, expired_to, filler = (k.pkh(f"p2pkh of the mempool {next(address)}", k.key()) for _ in range(5))
    # A new category: fungible tokens on P2PKH, an immutable NFT with a
    # commitment on P2SH, a minting NFT with none on P2SH32, and a mutable
    # NFT with fungible tokens beside it
    funds = next(coins)
    cat = funds.txid
    g, made = k.pay([funds], [
        (10_000, a1, Token(cat, 1_000)), (10_000, s20, Token(cat, 0, "none", b"\xaa")), (10_000, s32, Token(cat, 0, "minting")),
        (10_000, a2, Token(cat, 500, "mutable", b"\xcc")), (funds.amount - 40_000 - FEE, a1)])
    pool.send(g, [funds], made)
    g_ft, g_nft, _, g_both, _ = made
    # Its fungible tokens move twice: the second spender's id is the lower,
    # so it comes first in the block that holds both
    c, made = k.pay([g_ft], [(4_000, s32, Token(cat, 600)), (4_000, a2, Token(cat, 400))])
    pool.send(c, [g_ft], made)
    c_32 = made[0]
    d, made = ordered(k, [c_32], [(2_000, a1, Token(cat, 600))], lambda tx: tx.txid() < c.txid())
    pool.send(d, [c_32], made)
    # One that the next block confirms, and a new category that a conflict
    # in that block removes
    plain = next(coins)
    p, made = k.pay([plain], [(plain.amount - FEE, a2)])
    pool.send(p, [plain], made)
    lost = next(coins)
    x, made = k.pay([lost], [(10_000, a1, Token(lost.txid, 50, "minting", b"\x01")), (lost.amount - 10_000 - FEE, a2)])
    pool.send(x, [lost], made)
    conflicting, conflicting_made = k.pay([lost], [(lost.amount - 2 * FEE, a1)])
    # The coins of the stages that end with no message, on addresses of
    # their own, which the block confirms too: two new categories, and the
    # coin that fills the mempool. Their block is not the best one of those
    # stages, which each stage asks: haskoin-store would show there a coin
    # spent by a transaction that left with no message
    ev, ex, fill = next(coins), next(coins), next(coins)
    fund_ev, (ev_coin, _) = k.pay([ev], [(10_000, evicted_from, Token(ev.txid, 300)), (ev.amount - 10_000 - FEE, evicted_from)])
    fund_ex, (ex_coin, _) = k.pay([ex], [(10_000, expired_from, Token(ex.txid, 0, "none", b"\xee")), (ex.amount - 10_000 - FEE, expired_from)])
    fund_fill, (fill_coin,) = k.pay([fill], [(fill.amount - FEE, filler)])
    # Transactions to publish: an NFT that moves, one with no fee, one that
    # spends an output that a block spent, one in conflict with the
    # mempool, one that gives more tokens than it has, one in the mempool
    taken, taken_made = k.pay([g_nft], [(9_000, a1, Token(cat, 0, "none", b"\xaa"))])
    free = next(coins)
    no_fee, _ = k.pay([free], [(free.amount, a2)])
    double = rpc("createrawtransaction", [spent_in_block()], [{a1.address: "0.01"}])
    weak, _ = k.pay([g_ft], [(9_000, a2, Token(cat, 1_000))])
    unbacked, _ = k.pay([g_both], [(9_000, a1, Token(cat, 700, "mutable", b"\xcc"))])
    watched = {g.txid(), c.txid(), d.txid(), p.txid(), x.txid()}
    wait_until_agreed(watched)
    asked = pool.requests(watched) + [publish("publish", tx.hex()) for tx in (taken, no_fee, weak, unbacked, g)] + [publish("publish", double)]
    compare("unconfirmed", asked, stale, first=False)
    watched.add(pool.note(taken, [g_nft], taken_made))
    # A block that confirms four of the mempool, with the spender of tokens
    # before what it spends, and removes the new category
    block = land(chain, [p, g, c, d, conflicting, fund_ev, fund_ex, fund_fill])
    watched.add(pool.note(conflicting, [lost], conflicting_made))
    order = [tx.txid() for tx in generate.Block.parse(block.raw).txs]
    print(f"block {block.hash} confirms 4 of the mempool, removes {x.txid()}, and holds {d.txid()} at {order.index(d.txid())}, "
          f"before {c.txid()} at {order.index(c.txid())}, which it spends", flush=True)
    wait_until_agreed(watched)
    compare("after a block", pool.requests(watched), stale, first=False)
    # A reorganisation that returns to the mempool a transaction that gives
    # the mutable NFT a new commitment
    r, made = k.pay([g_both], [(8_000, s32, Token(cat, 500, "mutable", b"\xcd"))])
    watched.add(pool.send(r, [g_both], made))
    wait_until_agreed(watched)
    fork = chain.tip
    left = land(chain, [r])
    wait_until_agreed(watched)
    chain.checkout(fork)
    land(chain)
    land(chain)
    print(f"block {left.hash} left the chain, and {r.txid()} is unconfirmed again", flush=True)
    wait_until_agreed(watched)
    stale = stale + [rpc("getblock", left.hash, 2)]
    compare("after a reorganisation", pool.requests(watched), stale, first=False)
    # A block for the two left in the mempool, which the stages that end
    # with no message empty
    land(chain, [taken, r])
    wait_until_agreed(watched)
    # A full mempool evicts tokens at the lowest fee, with no message
    v, made = at_rate(k, [ev_coin], [(0, evicted_to, Token(ev.txid, 300))], 1)
    silent = {pool.send(v, [ev_coin], made)}
    wait_until_agreed(watched | silent)
    count, first = fill_mempool(k, pool, fill_coin, v.txid())
    print(f"{count} transactions filled the mempool, and {v.txid()} left it", flush=True)
    silent_stage("after an eviction", pool, watched, silent, stale)
    # Every transaction of the mempool expires: the first that filled it
    # too, the one of them that touches an address
    silent.add(first)
    # A transaction of tokens that expires, with no message: the node's
    # clock moves past the hour that it keeps a transaction
    e, made = k.pay([ex_coin], [(5_000, expired_to, Token(ex.txid, 0, "none", b"\xee"))])
    silent.add(pool.send(e, [ex_coin], made))
    wait_until_agreed(watched | silent, silent=silent - {e.txid()})
    rpc("setmocktime", int(time.time()) + 2 * 3600)
    while e.txid() in rpc("getrawmempool"):
        time.sleep(0.5)
    print(f"{e.txid()} and every other transaction of the mempool expired", flush=True)
    silent_stage("after an expiry", pool, watched, silent, stale)
    rpc("setmocktime", 0)
    lower_min_fee(chain)


def lower_min_fee(chain):
    """Brings the node's least fee of its mempool back to its floor, which a
    full mempool raised. The node lowers it only after a block, by its
    clock: it halves every 3 hours while the mempool is nearly empty. So a
    block, and the node's clock two days ahead for one reading. A
    transaction left in the mempool expires at that moment.

    Bitcoin Cash Node 29.2.0 skips its work for a block while its mempool
    is empty and holds no prioritisation (removeForBlock), and its least
    fee then never falls: a prioritisation of an id of no transaction
    makes it do that work."""
    info = rpc("getmempoolinfo")
    if info["mempoolminfee"] <= info["minrelaytxfee"]:
        return
    nothing = "00" * 32
    rpc("prioritisetransaction", nothing, 0, 1)
    land(chain)
    rpc("prioritisetransaction", nothing, 0, -1)
    rpc("setmocktime", int(time.time()) + 2 * 86400)
    info = rpc("getmempoolinfo")
    rpc("setmocktime", 0)
    if info["mempoolminfee"] > info["minrelaytxfee"]:
        sys.exit(f"the node keeps a least fee of {info['mempoolminfee']} a kB in its mempool")


def silent_stage(stage, pool, watched, silent, stale):
    """The end of a stage where transactions left the node's mempool with no
    message: once the indexer agrees with the node, and haskoin-store had
    its time, both servers are asked of the other transactions as usual, and
    of these apart, under their own cause; and the indexer's unspent outputs
    of their addresses are checked against the node's."""
    wait_until_agreed(watched | silent, silent=silent)
    names = sorted(set().union(*(pool.addresses[t] for t in silent)))
    for _ in range(SILENT_WAIT * 5):
        if all(server_fate(STORE, t) == "gone" for t in silent):
            break
        time.sleep(0.2)
    print(f"haskoin-store has {', '.join(f'{t[:8]} {server_fate(STORE, t)}' for t in sorted(silent))}", flush=True)
    indexer_agrees_with_node(names)
    compare(stage, pool.requests(watched) + pool.requests(silent, SILENT), stale, first=False)


def indexer_agrees_with_node(names):
    """Exits unless the unspent outputs of each address and its balance at
    the indexer are those of the node, which has none of them unconfirmed."""
    for name in names:
        node = {(u["txid"], u["vout"], round(u["amount"] * 10**8)) for u in rpc("scantxoutset", "start", [f"addr({name})"])["unspents"]}
        status, _, body, _ = ask(INDEX, "GET", f"/address/unspent?addresses={name}&limit=0")
        index = {(u["txid"], u["index"], u["value"]) for u in json.loads(body)} if status == 200 else None
        status, _, body, _ = ask(INDEX, "GET", f"/address/balances?addresses={name}")
        [balance] = json.loads(body)
        if index != node or (balance["confirmed"], balance["unconfirmed"], balance["utxo"]) != (sum(u[2] for u in node), 0, len(node)):
            sys.exit(f"the indexer differs from the node on {name}: {sorted(index or [])} {balance}, the node {sorted(node)}")
    print(f"the indexer agrees with the node on the unspent outputs and balances of {len(names)} addresses", flush=True)


def fill_mempool(kit, pool, coin, victim):
    """Transactions of 100 outputs at 10 satoshis a byte, each spending the
    one before, sent until the node evicts `victim`; their count, and the id
    of the first, which spends `coin`: the others touch no address."""
    rate, outputs = 10, [(1_000, kit.op_true)] * 100
    tx, (spare,) = kit.pay([coin], [(coin.amount - FEE, kit.op_true)])
    first = pool.send(tx, [coin], [spare])
    for count in range(1, 5_000):
        tx, made = at_rate(kit, [spare], [*outputs, (0, kit.op_true, None)], rate)
        try:
            rpc("sendrawtransaction", tx.hex())
        except RuntimeError as error:  # the node took it, then evicted it at once
            if "mempool full" not in str(error):
                raise
        spare = made[-1]
        if victim not in rpc("getrawmempool"):
            return count, first
    sys.exit("the mempool did not evict the transaction")


# ---------------------------------------------------------------- the one-minute blocks of Bitcoin Cash

# The time of the switch of Bitcoin Cash to one-minute blocks (CHIP-2025-03,
# 2027-05-15 12:00 UTC): a chain switches at its first block whose median
# time past is this time or later, and every block above it pays a tenth
# of the subsidy. Neither server can be given another time for regtest
FASTER_BLOCKS_TIME = 1_810_382_400


def dated(chain, when):
    """A block of the miner on its tip, at the time `when`, given to the
    node."""
    chain.time = when - generate.BLOCK_INTERVAL  # the Chain adds the interval
    return chain.extend()


def faster_blocks_stage():
    """Blocks dated across the switch to one-minute blocks, and then a
    longer branch from below the switch whose blocks reach its time later,
    so that the switch moves up; at each stage both servers are asked every
    block from below the first switch to the best, with its subsidy.
    Bitcoin Cash Node 29.2.0 has no rule of one-minute blocks: it takes the
    blocks of the full subsidy, and only the servers are compared. It
    takes back 10 blocks at most from a peer (-maxreorgdepth), and refuses
    a block more than 2 hours ahead of its clock, which follows the blocks.
    At the end, the blocks of 2027 leave the chain by invalidateblock, for
    two blocks of today: a later trial on the node, as hw_trial.py, mines
    at the clock of now."""
    if rpc("getblockheader", rpc("getbestblockhash"))["mediantime"] >= FASTER_BLOCKS_TIME:
        return print("the chain is past the switch to one-minute blocks already: no stage of it", flush=True)
    miner = start_miner()
    chain = resumed_chain(miner, generate.Kit(miner))
    today = chain.tip
    # 26 blocks 600 s apart: the 18th is dated at the switch, and the 23rd,
    # whose median time past is the time of the block 5 below it, switches
    first = [dated(chain, FASTER_BLOCKS_TIME + 600 * (i - 17)) for i in range(26)]
    both_at_best()
    low = first[0].height - 1
    compare("one-minute blocks", subsidy_requests(low), chain_facts()[2], first=False)
    # A branch of 20 blocks from the 17th, 60 s apart from 600 s before the
    # switch: it replaces 9 blocks, and its 15th block switches, the first
    # whose 11 times hold 6 at or after the switch
    fork = first[16]
    chain.checkout(fork)
    branch = [dated(chain, FASTER_BLOCKS_TIME - 600 + 60 * (k + 1)) for k in range(20)]
    both_at_best()
    print(f"blocks {first[0].height} to {first[-1].height} crossed the switch, and a branch of {len(branch)} blocks from block {fork.height} "
          f"replaced the {len(first) - 17} above it", flush=True)
    compare("one-minute blocks, after a reorganisation", subsidy_requests(low), chain_facts()[2], first=False)
    chain.checkout(today)
    rpc("invalidateblock", first[0].hash)
    now = int(time.time())
    back = [dated(chain, now + k) for k in range(2)]
    rpc("setmocktime", 0)
    miner.setmocktime(0)
    both_at_best()
    print(f"blocks {first[0].height} to {branch[-1].height} left the chain, for {len(back)} blocks of today", flush=True)
    compare("one-minute blocks taken back", subsidy_requests(low, switch=False), chain_facts()[2], first=False)


def subsidy_requests(low, switch=True):
    """The blocks from height `low` to the best, whole and without their
    transactions, and /health, which says the switch in its limit of the
    age of the best block. Prints the height where the subsidy that
    haskoin-store gives falls to a tenth, and exits if it does nowhere
    while the chain has the `switch`."""
    top = rpc("getblockcount")
    out = [("faster blocks", "GET", target, None, None)
           for target in ["/block/best", "/block/best?notx=true", "/block/latest", "/block/latest?notx=true", "/health"]]
    for i in range(low, top + 1, 25):
        heights = ",".join(str(h) for h in range(i, min(i + 25, top + 1)))
        out += [("faster blocks", "GET", f"/block/heights?heights={heights}{notx}", None, None) for notx in ("&notx=true", "")]
    _, _, body, _ = ask(STORE, "GET", "/block/heights?notx=true&heights=" + ",".join(str(h) for h in range(low, top + 1)))
    subsidies = [(block["height"], block["subsidy"]) for block in json.loads(body) if block.get("mainchain", True)]
    switched = [h for (_, before), (h, after) in zip(subsidies, subsidies[1:]) if after * 10 == before]
    if switched:
        print(f"haskoin-store gives a tenth of the subsidy from block {switched[0]} on", flush=True)
    elif switch:
        sys.exit(f"haskoin-store gives no block of {low} to {top} a tenth of the subsidy of the block before it")
    else:
        print(f"haskoin-store gives no block of {low} to {top} a tenth of the subsidy of the block before it", flush=True)
    return out


def stop():
    for name, process in reversed(started):
        if name == "store":
            for container in CONTAINERS:
                subprocess.run(["podman", "stop", "-t", "10", container], capture_output=True)
        elif name in ("node", "miner"):
            try:
                call(RPC if name == "node" else MINER, NODE if name == "node" else MINER_NODE, "stop", [])
            except Exception:
                process.terminate()
            process.wait(60)
        else:
            process.terminate()
            process.wait(30)


def stop_kept():
    """Stops what a run with --keep left in WORK: its containers, then the
    indexer and the nodes, each by the pid that it wrote there, once its
    command line shows that it is of WORK."""
    for container in CONTAINERS:
        subprocess.run(["podman", "stop", "-t", "10", container], capture_output=True)
    for name in ("indexer", "miner", "node"):
        try:
            pid = int(open(f"{WORK}/{name}.pid").read())
            command = open(f"/proc/{pid}/cmdline", "rb").read().decode(errors="replace")
        except (OSError, ValueError):
            continue
        if WORK not in command:
            continue
        os.kill(pid, signal.SIGTERM)  # a node then shuts down cleanly
        for _ in range(600):
            if not os.path.exists(f"/proc/{pid}"):
                break
            time.sleep(0.1)
        else:
            sys.exit(f"the {name}, pid {pid}, did not stop in 60 seconds")
    print(f"stopped what ran in {WORK}", flush=True)


def both_at_best():
    best = rpc("getbestblockhash")
    wait_for_best(STORE, best)
    wait_for_best(INDEX, best)


def main():
    if STOP:
        return stop_kept()
    fresh = not (REUSE and os.path.exists(f"{NODE}/regtest"))
    if fresh and os.path.exists(WORK) and os.listdir(WORK):
        sys.exit(f"{WORK} is not empty: give a new folder, or --reuse")
    os.makedirs(WORK, exist_ok=True)
    # The first comparison of a run writes differences.txt again, but after
    # --mempool-only, which adds to it
    first = not MEMPOOL_ONLY
    try:
        try:
            rpc("getblockcount")
        except Exception:
            start_node()
        if not best_hash(STORE):
            start_store()
        if fresh and CASH:
            chain = make_cash_chain()
            both_at_best()
            if not MEMPOOL_ONLY:
                blocks, paid, stale = chain_facts()
                compare("the chain, in the tip layer", requests(blocks, paid, stale), stale)
                first = False
            fold_cash_chain(chain)
        elif fresh:
            make_chain()
        if not best_hash(INDEX):
            start_indexer()
        both_at_best()
        for line in folds():
            print(f"indexer: {line}", flush=True)
        if not any("settled" in line for line in folds()):
            sys.exit("the indexer did not fold: the comparison would ask its tip layer only")
        blocks, paid, stale = chain_facts()
        if not MEMPOOL_ONLY:
            compare("the chain", requests(blocks, paid, stale), stale, first)
        (cash_mempool_stages if CASH else mempool_stages)(stale)
        if CASH:
            faster_blocks_stage()
    finally:
        if not KEEP:
            stop()


main()
