# The thorough benchmark: haskoin-indexer or haskoin-store measured in about 2
# hours, precisely enough to say of each request, and not only of all of them
# together, whether it is faster or slower than in another run. It lies between
# the standard benchmark (standard.py, 10 minutes, the indexer alone) and the
# suite against the store (check/store_suite.py, a night).
#
#   python3 -I bench/thorough.py prepare
#   python3 -I bench/thorough.py build-store COMMIT
#   python3 -I bench/thorough.py run SUBJECT [SUBJECT...] [--quick] [--rounds N] [--anyway]
#   python3 -I bench/thorough.py compare OLD NEW
#   python3 -I bench/thorough.py list
#
#   for all: [--data FOLDER] [--standard FOLDER] [--results FOLDER];
#   for run and prepare: [--bitcoind PATH]
#
# A SUBJECT is indexer:BUILD, a build that `standard.py build` made, or
# store:COMMIT, one that `build-store` made (from the flake of haskoin-store,
# with its Valkey, in a volume of Podman). `run` takes 2 hours for each subject,
# and the rounds of two subjects in turn: A B, then B A, and so on. So a drift of
# the machine weighs on both, and `compare` compares them round by round. Each
# subject gets a run of its own, to be compared with those of other days too.
#
# Both servers are the programs that their users run, on 4 cores and 8 GiB,
# behind one node: Bitcoin Core with no network on the frozen copy of testnet4
# that `standard.py prepare-wallet` made. So the chain never moves, the requests
# (those of the standard benchmark) stay the same, and a run of today compares
# with one of next month.
#
# A run is made of rounds. Each starts the server again, asks every request
# once, then measures every test once, in an order of its own. A round is so an
# independent repeat: its figures hold the luck of a start, of the order and of
# the moment, and the spread of the rounds says how sure a figure is. The report
# gives each change with an interval of 99 %. A round also measures a pinned
# program, which never changes, to see the machine change. The indexer alone
# has parts of its own: first builds, the follower, wallet mode.
#
# `prepare` is asked once, after `standard.py prepare` and `prepare-wallet`: it
# compiles the load tool, and makes the index that the pinned program serves.
#
# bench/thorough_parts/method.py holds what is measured, and the limits of the
# report. The results are saved after each round. A test that fails has no
# value in its round and a note in the run, and a server that dies is started
# again: a run goes on without anyone there. It stops its programs at its end,
# after a signal too, and touches no other.
import argparse, contextlib, dataclasses, glob, hashlib, json, os, re, shutil, signal, statistics, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
for folder in ("thorough_parts", "standard_parts", "check", "."):
    sys.path.insert(0, os.path.join(HERE, folder))
sys.dont_write_bytecode = True
import builds, design, machine, measures, method, parts, servers, standard, verdict, wallet  # noqa: E402
from parts import say  # noqa: E402
from standard import load_json, save_json  # noqa: E402
from store_load import read_requests  # noqa: E402

HOME = os.path.expanduser("~")
YARDSTICK = [("tx1", 4), ("sync", 64)]
# What haskoin-store asks of its node beside the settings of wallet mode: news
# of its blocks, and the index that it checks a new database against
NODE_SETTINGS = """\
zmqpubhashblock=tcp://127.0.0.1:{zmq}
coinstatsindex=1
"""


# ---------------------------------------------------------------- what fails


@contextlib.contextmanager
def limited(seconds):
    """Raises a TimeoutError in the block after so many seconds."""
    def ring(*_):
        raise TimeoutError(f"no end after {seconds} s")
    before = signal.signal(signal.SIGALRM, ring)
    signal.setitimer(signal.ITIMER_REAL, seconds)
    try:
        yield
    finally:
        signal.setitimer(signal.ITIMER_REAL, 0)
        signal.signal(signal.SIGALRM, before)


def attempt(record, what, seconds, action, *arguments):
    """The result of an action, or None when it fails: then the run has a note,
    the programs that the action started are stopped, and the run goes on."""
    before = list(machine.CHILDREN)
    try:
        with limited(seconds):
            return action(*arguments)
    except Exception as failure:
        record.note(f"{what} failed: {type(failure).__name__}: {str(failure)[-400:].strip()}")
        for process in [p for p in machine.CHILDREN if p not in before]:
            process.kill()
            machine.stop(process)


# ---------------------------------------------------------------- a subject


class Subject:
    """A build that is measured, with its record and the folder of its run."""

    def __init__(self, options, word, campaign):
        kind, _, name = word.partition(":")
        if kind == "indexer" and name:
            folder, facts = builds.find(options.standard, name)
            self.build = {"folder": folder}
            date = builds.git("log", "-1", "--format=%cs", facts["commit"]).strip()
        elif kind == "store" and name:
            facts = self.build = find_store(options, name)
            date = facts["date"]
        else:
            sys.exit(f"{word} is no subject: give indexer:BUILD or store:COMMIT")
        self.facts = {"kind": kind, "name": facts["name"], "commit": facts["commit"], "subject": facts["subject"], "date": date}
        self.word, self.record = word, measures.Record()
        self.rounds, self.complete = 0, False
        stem = f"{time.strftime('%Y%m%d-%H%M%S')}-{kind}-{facts['name']}"
        self.folder = os.path.join(options.results, stem)
        while os.path.exists(self.folder):
            self.folder += "-again"
        os.makedirs(self.folder)
        self.started, self.campaign = time.strftime("%Y-%m-%d %H:%M:%S"), campaign

    @property
    def indexer(self):
        return self.facts["kind"] == "indexer"

    def programs(self):
        return os.path.join(self.build["folder"], "bin")

    def save(self, options, frozen, setup):
        """Writes what the run holds so far, whole or not at all."""
        valkey = re.search(r"-valkey-([\d.]+)/", self.build.get("valkey", ""))
        setup = {**setup, "valkey": valkey and valkey[1]}
        record, digest = self.record, lambda value: hashlib.blake2b(json.dumps(value).encode(), digest_size=8).hexdigest()
        pools = {name: [len(rows), digest(rows), record.changed.get(name, 0)] for name, rows in record.answers.items()}
        run = {"thorough": method.THOROUGH, "frozen": frozen, "name": os.path.basename(self.folder), "campaign": self.campaign, "subject": self.facts,
               "started": self.started, "ended": time.strftime("%Y-%m-%d %H:%M:%S"), "complete": self.complete, "quick": options.quick, "rounds": self.rounds,
               "setting": setting_text(setup), "setup": setup, "machine": machine.facts(), "noise": record.noise, "seconds": record.seconds, "yardstick": record.yardstick, "tests": record.lists(self.rounds),
               "soak": record.soak, "answers": {"digest": digest(record.answers), "pools": pools}}
        for name, value in (("run.json", run), ("answers.json", record.answers)):
            path = os.path.join(self.folder, name)
            save_json(path + ".new", value)
            os.replace(path + ".new", path)
        with open(os.path.join(self.folder, "report.md"), "w") as out:
            out.write(verdict.summary(run))
        return run


def setting_text(setup):
    """The setting of a run in a sentence, for a page."""
    cores = setup["cores"]
    return (f"testnet4 to block {setup['height']:,}, {len(machine.cpu_list(cores['server']))} cores and {setup['server memory'].removesuffix('G')} GiB for the server, "
            f"the load client on {len(machine.cpu_list(cores['client']))} other cores")


def find_store(options, name):
    found = [path for path in glob.glob(os.path.join(options.data, "stores", "*", "STORE.json")) if (commit := load_json(path)["commit"]).startswith(name) or name.startswith(commit[:7])]
    if len(found) != 1:
        sys.exit(f"no one build of the store is named {name}: make one with thorough.py build-store COMMIT")
    return load_json(found[0])


# ---------------------------------------------------------------- a run


class Campaign:
    """The subjects of a run, behind one node."""

    def __init__(self, options, subjects, memory, drive):
        self.options, self.subjects = options, subjects
        self.method = method.QUICK if options.quick else method.FULL
        if options.rounds:
            self.method = dataclasses.replace(self.method, rounds=options.rounds)
        self.bench = standard.Bench(options.standard, memory, drive)
        # The load tool of the standard benchmark was made when it gave its times
        # to 0.1 microsecond, 1 % of the fastest answers
        self.bench.client.tool = os.path.join(options.data, "store_load")
        self.memory, self.drive, self.cores = memory, drive, self.bench.cores
        self.client, self.routes = self.bench.client, load_json(os.path.join(options.standard, "routes.json"))
        self.chain = os.path.join(self.bench.wallet_node, wallet.CHAIN, "blocks")
        self.frozen = frozen_digest(options)
        self.node = None

    # ------------------------------------------------------------ the node and the servers

    def ensure_node(self):
        """The node of the run, started again if it ended."""
        if self.node is None or self.node.process.poll() is not None:
            self.node = wallet.Node(self.options.bitcoind, self.bench.wallet_node, standard.node_cores(self.cores), os.path.join(self.memory.path, "node.log"), NODE_SETTINGS)
            self.node.facts = self.node.when_ready()
            wallet.refuse_other_chain(self.node.facts, load_json(os.path.join(self.bench.wallet_node, "copy.json")))

    @property
    def setup(self):
        """What the servers ran on, for the record."""
        memory = int(re.search(r"MemTotal:\s*(\d+)", machine.read("/proc/meminfo"))[1]) * 1024
        return {"cores": self.cores, "server memory": method.SERVER_MEMORY, "machine memory": memory, "height": self.node.facts["height"], "node": self.node.facts["version"]}

    def files_of(self, subject):
        return os.path.join(self.drive.path, f"{self.subjects.index(subject)}-{subject.facts['kind']}")

    def start(self, subject):
        self.ensure_node()
        log = os.path.join(subject.folder, "server.log")
        return servers.SERVERS[subject.facts["kind"]](subject.build, self.files_of(subject), self.chain, self.node, self.cores["server"], log)

    def session(self, subject, number, codings):
        """A server that runs and has answered every request once, or None."""
        what = f"round {number + 1}: the start of the server"
        server = attempt(subject.record, what, method.SYNC_LIMIT, self.start, subject)
        if server is None:
            return None
        machine.warm([path for path in glob.glob(os.path.join(self.files_of(subject), "**"), recursive=True) if os.path.isfile(path)])
        session = measures.Session(subject.record, number, server, self.client, self.bench.pools, self.memory.folder("requests"), self.method)
        attempt(subject.record, f"round {number + 1}: every request once", method.PART_LIMIT, session.learn, codings)
        if not session.files:
            server.stop()
            return None
        return session

    # ------------------------------------------------------------ the parts of a run

    def timed(self, subject, name, action, *arguments):
        began = time.monotonic()
        done = action(*arguments)
        subject.record.took(name, time.monotonic() - began)
        return done

    def wait_quiet(self, record, number):
        """Waits until the other programs of the machine rest, some minutes at
        most: then the round goes on, and says so."""
        end, busy = time.monotonic() + (0 if self.options.quick else method.PATIENCE), None
        while True:
            before = machine.busy_ticks()
            time.sleep(2)
            cores, compiling = (machine.busy_ticks() - before) / machine.TICKS / 2, machine.other_builds()
            if cores <= method.OTHER_CORES and not compiling:
                return
            if time.monotonic() > end:
                break
            if not busy:
                say(f"waiting for a quiet machine: {cores:.1f} cores are busy, builds: {compiling or 'none'}")
            busy = True
            time.sleep(8)
        record.note(f"round {number + 1} started on a machine that was not quiet: {cores:.1f} cores were busy" + (f", and a build ran: {compiling[0][:80]}" if compiling else ""))

    def first_syncs(self, subject):
        """The first syncs: the last one leaves the files that the rounds read."""
        machine.warm(wallet.files_under(self.chain))
        for number in range(self.method.syncs):
            shutil.rmtree(self.files_of(subject), ignore_errors=True)
            os.makedirs(self.files_of(subject))
            say(f"{subject.word}: first sync, {number + 1} of {self.method.syncs}")
            attempt(subject.record, f"first sync {number + 1}", method.SYNC_LIMIT, measures.first_sync, subject.record, number, lambda: self.start(subject), self.files_of(subject))

    def yardstick(self, subject, number):
        """The pinned program, on two loads: when its figures move, the machine
        does."""
        index = os.path.join(self.drive.path, "yardstick")
        if not os.path.exists(index):
            shutil.copytree(os.path.join(self.options.data, "yardstick-index"), index)
        found = {}
        with machine.Server(os.path.join(self.bench.pinned, "serve-index"), self.chain, index, design.TESTNET4_BEST, self.cores["server"], design.SERVER_MEMORY,
                            os.path.join(self.memory.path, "yardstick.log")) as server:
            for workload, clients in YARDSTICK:
                done = self.client.run(server, os.path.join(self.bench.pools, workload + ".tsv"), "--connections", clients, "--warmup", 1.5, "--duration", self.method.yardstick)
                found[f"{workload}, {method.clients_word(clients)}"] = 1000 * clients / done["latency ms"]["mean"]
        for name, value in found.items():
            values = subject.record.yardstick.setdefault(name, [])
            values += [None] * (number - len(values)) + [value]

    def codings(self, record, number):
        """The codings of a round: none without an address that is not the
        loopback, for which the indexer compresses nothing."""
        self.client.source = self.bench.settings["source"] or machine.outer_address()
        if not self.client.source:
            record.note(f"round {number + 1}: this machine has no address but the loopback, so the compressed answers were not measured")
        return tuple(design.CODINGS) if self.client.source else ()

    def round(self, subject, number):
        """One round of a subject."""
        record, where = subject.record, f"{subject.word}, round {number + 1} of {self.method.rounds}"
        self.wait_quiet(record, number)
        say(f"{where}: the pinned program, and the start")
        machine.warm(wallet.files_under(self.chain))
        self.timed(subject, "yardstick", attempt, record, f"round {number + 1}: the pinned program", method.TEST_LIMIT, self.yardstick, subject, number)
        codings = self.codings(record, number)
        session = self.timed(subject, "start, and every request once", self.session, subject, number, codings)
        if session:
            tests = method.shuffled(method.tests_of(self.method, codings), number)
            passes = self.method.route_passes
            for turn in range(passes):
                say(f"{where}: routes and loads, {turn + 1} of {passes}")
                session = self.timed(subject, "routes", self.each, subject, session, codings, [(case["name"], measures.Session.route, case) for case in self.routes])
                some = tests[turn * len(tests) // passes:(turn + 1) * len(tests) // passes]
                session = self.timed(subject, "loads", self.each, subject, session, codings, [(test.name, measures.Session.run, test) for test in some])
            say(f"{where}: cold files")
            session = self.timed(subject, "cold files", self.each, subject, session, codings, [("the cold files", measures.Session.cold)] * self.method.cold_passes)
            session and session.server.stop()
        if subject.indexer:
            say(f"{where}: first builds, follower and wallet mode")
            self.timed(subject, "first builds, follower and wallet mode", self.indexer_alone, subject, number)
        subject.rounds = number + 1

    def each(self, subject, session, codings, tests):
        """Runs some tests of a round. When a server dies, another one starts,
        and the rest of the tests go on. Gives the session that is left."""
        for name, action, *arguments in tests:
            if session is None:
                break
            attempt(subject.record, f"round {session.repeat + 1}: {name}", method.TEST_LIMIT, action, session, *arguments)
            if not session.server.alive():
                subject.record.note(f"round {session.repeat + 1}: the server ended during {name}, and was started again")
                session.server.stop()
                session = self.session(subject, session.repeat, codings)
        return session

    def indexer_alone(self, subject, number):
        """The parts that only the indexer has, once."""
        record, programs, bench = subject.record, subject.programs(), self.bench
        # The files of the chain leave the page cache: with them, the first
        # builds find too little free memory in large pieces
        machine.drop(wallet.files_under(self.chain))
        limit = method.PART_LIMIT
        attempt(record, f"round {number + 1}: the first build of mainnet", limit, measures.mainnet_build, record, number, bench, programs)
        attempt(record, f"round {number + 1}: the scan of mainnet", limit, measures.mainnet_scan, record, number, bench, programs)

        def with_index(index):
            if number == 0:
                self.memory.folder("requests")
                self.codings(record, number)
                measures.work(record, bench, programs, index, self.memory.folder("work"))
        attempt(record, f"round {number + 1}: the first build of testnet4, or the follower", limit, measures.testnet4_builds, record, number, bench, programs, with_index)
        for name in ("build", "blocks", "work"):
            self.memory.folder(name)
        shutil.rmtree(os.path.join(self.drive.path, "served"), ignore_errors=True)
        self.ensure_node()
        attempt(record, f"round {number + 1}: the first sync of wallet mode", limit, measures.wallet_sync, record, number, bench, os.path.join(programs, "haskoin-indexer"), self.node)

    def ending(self, subject):
        """What is measured once, at the end: a load held for minutes, and more
        clients than a server can serve, which may kill it."""
        record, last = subject.record, self.method.rounds
        self.wait_quiet(record, last)
        machine.warm(wallet.files_under(self.chain))
        session = self.session(subject, last, ())
        if session:
            say(f"{subject.word}: the soak")
            attempt(record, "the soak", self.method.soak + method.TEST_LIMIT, session.soak)
            say(f"{subject.word}: the overload")
            session = self.each(subject, session, (), [(f"the overload of {workload}", measures.Session.overload, workload, clients) for workload, clients in method.OVERLOAD])
            session and session.server.stop()

    # ------------------------------------------------------------ the whole

    def late(self, began, number):
        """Whether another round would end the run too late: a run whose rounds
        take longer than they should has fewer of them."""
        spent = time.monotonic() - began
        if number == 0 or spent * (number + 1) / number + self.method.soak < method.HOURS * 3600 * len(self.subjects):
            return False
        for subject in self.subjects:
            subject.record.note(f"the run has {number} rounds and not {self.method.rounds}, as they took too long")
        return True

    def run(self):
        began = time.monotonic()
        self.ensure_node()
        with machine.on_cores(self.cores["client"]):
            for subject in self.subjects:
                self.timed(subject, "first syncs", self.first_syncs, subject)
                subject.save(self.options, self.frozen, self.setup)
            for number in range(self.method.rounds):
                if self.late(began, number):
                    break
                for subject in self.subjects if number % 2 == 0 else reversed(self.subjects):
                    self.round(subject, number)
                    subject.save(self.options, self.frozen, self.setup)
            for subject in self.subjects:
                self.timed(subject, "soak and overload", self.ending, subject)
                subject.complete = True
                subject.save(self.options, self.frozen, self.setup)
                machine.drop(wallet.files_under(self.chain))


# ---------------------------------------------------------------- the commands


def frozen_digest(options):
    """What tells one set of frozen things from another: those of the standard
    benchmark, the chain, and the load tool of this one."""
    digest = hashlib.blake2b(standard.frozen_digest(options.standard).encode(), digest_size=8)
    digest.update(load_json(os.path.join(options.standard, "wallet-node", "copy.json"))["hash"].encode())
    with open(os.path.join(options.data, "store_load"), "rb") as file:
        digest.update(file.read())
    return digest.hexdigest()


def prepared_or_exit(options):
    needed = {os.path.join(options.standard, "settings.json"): "standard.py prepare", os.path.join(options.standard, "wallet-node", "copy.json"): "standard.py prepare-wallet"}
    for path, command in needed.items():
        if not os.path.exists(path):
            sys.exit(f"{path} is missing: see {command}, at the head of bench/standard.py")
    if not options.bitcoind or not shutil.which(options.bitcoind):
        sys.exit("the servers need a bitcoind: give its path with --bitcoind")


@contextlib.contextmanager
def scratch(options):
    machine.stop_on_signals()
    machine.remove_left(machine.SHM)
    with machine.Scratch() as memory, machine.Scratch(os.path.join(options.data, "work")) as drive:
        try:
            yield memory, drive
        finally:
            machine.stop_all()
            servers.remove_container(f"thorough-store-{os.getpid()}")


def prepared(options):
    return all(os.path.exists(os.path.join(options.data, name)) for name in ("store_load", "yardstick-index"))


def command_prepare(options):
    prepared_or_exit(options)
    if prepared(options):
        sys.exit(f"{options.data} is prepared already. Another compiler makes another load tool, and the runs no longer compare.")
    standard.compile_client(options.data)
    kept = os.path.join(options.data, "yardstick-index")
    shutil.rmtree(kept, ignore_errors=True)
    with scratch(options) as (memory, drive):
        bench = standard.Bench(options.standard, memory, drive)
        say("the index of the pinned program")
        _, index = bench.build_testnet4(bench.pinned, bench.in_memory(bench.testnet4))
        shutil.copytree(index, kept + ".new")
        os.rename(kept + ".new", kept)
    print(f"{options.data} is prepared")


def command_build_store(options):
    print(f"made the build of the store {servers.build_store(options.data, options.commit)}")


def command_run(options):
    prepared_or_exit(options)
    if not prepared(options):
        sys.exit(f"{options.data} is not prepared: see thorough.py prepare, at the head of the script")
    noise = standard.quiet_or_exit(options)
    campaign = time.strftime("%Y%m%d-%H%M%S")
    subjects = [Subject(options, word, campaign) for word in options.subjects]
    for subject in subjects:
        subject.record.noise += [f"the run started on a machine that was not quiet: {why}" for why in noise]
    with scratch(options) as (memory, drive):
        Campaign(options, subjects, memory, drive).run()
    for subject in subjects:
        print(f"\nThe run is in {subject.folder}. Seconds of each part: " + ", ".join(f"{name}: {seconds:.0f}" for name, seconds in subject.record.seconds.items()))
    if len(subjects) > 1:
        for other in subjects[1:]:
            keep_comparison(options, subjects[0].folder, other.folder)


def stored_runs(options):
    """The folders of the runs, the newest first."""
    return sorted((os.path.dirname(path) for path in glob.glob(os.path.join(options.results, "*", "run.json"))), reverse=True)


def find_run(options, word):
    """The folder of a run, from its name, or from its subject for the newest
    whole one: store:ab09406, or ab09406."""
    if os.path.exists(os.path.join(options.results, word, "run.json")):
        return os.path.join(options.results, word)
    if os.path.exists(os.path.join(word, "run.json")):
        return word
    kind, _, name = word.rpartition(":")
    found = [(folder, load_json(os.path.join(folder, "run.json"))) for folder in stored_runs(options)]
    found = [(folder, run) for folder, run in found if run["subject"]["name"].startswith(name[:7]) and kind in ("", run["subject"]["kind"])]
    if not found:
        sys.exit(f"no run is named {word}: thorough.py list shows them")
    return next((folder for folder, run in found if run["complete"] and not run["quick"]), found[0][0])


def keep_comparison(options, old, new):
    runs = [load_json(os.path.join(folder, "run.json")) for folder in (old, new)]
    answers = [load_json(os.path.join(folder, "answers.json")) for folder in (old, new)]

    def request_of(pool, number):
        """The text of a request of a pool, or the name of a route."""
        path = os.path.join(options.standard, "pools", pool.partition("-")[0] + ".tsv")
        return " ".join(list(dict.fromkeys(map(tuple, read_requests(path))))[number][1:3])[:140] if os.path.exists(path) else pool

    text = verdict.compared(*runs, *answers, request_of)
    path = os.path.join(options.results, f"{os.path.basename(new)}-against-{os.path.basename(old)}.md")
    with open(path, "w") as out:
        out.write(text)
    print("\n" + text + f"\nThe report is in {path}")


def command_compare(options):
    keep_comparison(options, find_run(options, options.old), find_run(options, options.new))


def command_list(options):
    print("Builds of the store, in " + os.path.join(options.data, "stores"))
    for path in sorted(glob.glob(os.path.join(options.data, "stores", "*", "STORE.json"))):
        facts = load_json(path)
        print(f"  {facts['name']}  {facts['date']}  {facts['subject'][:80]}")
    print("Runs, in " + options.results)
    for folder in reversed(stored_runs(options)):
        run = load_json(os.path.join(folder, "run.json"))
        print(f"  {run['name']}  {run['rounds']} rounds{', short' if run['quick'] else ''}{'' if run['complete'] else ', not whole'}")


def parse_arguments():
    common = argparse.ArgumentParser(add_help=False)
    common.add_argument("--data", default=os.path.join(HOME, ".cache/haskoin-indexer-dev/thorough"), help="the folder of the builds of the store, of the load tool and of the pinned index")
    common.add_argument("--standard", default=os.path.join(HOME, ".cache/haskoin-indexer-dev/standard"), help="the data folder of standard.py: its builds of the indexer, its requests, its chain")
    common.add_argument("--results", default=os.path.join(HOME, "src/audits/haskoin-indexer-benchmarks/thorough"), help="the folder of the runs and the reports")
    node = argparse.ArgumentParser(add_help=False)
    node.add_argument("--bitcoind", default=shutil.which("bitcoind") or shutil.which(os.path.join(HOME, ".local/bin/bitcoind")), help="the program of the node, Bitcoin Core (default: the one of the PATH)")
    parser = argparse.ArgumentParser(description="The thorough benchmark of haskoin-indexer and haskoin-store: the head of this script says more.")
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("prepare", parents=[common, node]).set_defaults(action=command_prepare)
    build = commands.add_parser("build-store", parents=[common])
    build.set_defaults(action=command_build_store)
    build.add_argument("commit")
    run = commands.add_parser("run", parents=[common, node])
    run.set_defaults(action=command_run)
    run.add_argument("subjects", nargs="+", metavar="SUBJECT", help="indexer:BUILD or store:COMMIT")
    run.add_argument("--quick", action="store_true", help="one short round, to try the setup")
    run.add_argument("--rounds", type=int, help=f"the rounds of a run (default: {method.FULL.rounds})")
    run.add_argument("--anyway", action="store_true", help="measure on a machine that is not quiet")
    compare = commands.add_parser("compare", parents=[common])
    compare.set_defaults(action=command_compare)
    compare.add_argument("old")
    compare.add_argument("new")
    commands.add_parser("list", parents=[common]).set_defaults(action=command_list)
    return parser.parse_args()


if __name__ == "__main__":
    chosen = parse_arguments()
    chosen.action(chosen)
