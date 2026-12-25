# What a round measures on a server, and what is measured once a run. Each
# function measures, and adds what it saw to the record: no judgement here.
import csv, os, statistics, threading, time

import design, machine, method, parts, servers, wallet
from parts import say
from store_load import read_requests, write_requests


class Record:
    """The tests of a run: for each its facts, and for each measure the values
    of each repeat. A repeat is a round, or a sync of the first ones. Several
    values of one repeat count as their mean."""

    def __init__(self):
        self.tests, self.seconds, self.noise, self.yardstick = {}, {}, [], {}
        self.answers, self.changed, self.soak = {}, {}, None

    def add(self, repeat, name, part, unit, area=None, group="", kind=None, clients=None, rate=None, heavy=None, coding=None, **measures):
        test = self.tests.setdefault(name, {"part": part, "area": area, "group": group, "kind": kind or name, "clients": clients, "rate": rate, "heavy": heavy, "coding": coding,
                                            "unit": unit, "values": {}})
        for measure, value in measures.items():
            if value is not None:
                test["values"].setdefault(measure, {}).setdefault(repeat, []).append(value)

    def note(self, sentence):
        say("NOTE: " + sentence)
        self.noise.append(sentence)

    def took(self, part, seconds):
        self.seconds[part] = round(self.seconds.get(part, 0) + seconds, 1)

    def lists(self, rounds):
        """The tests with a list of values for each measure, null where a
        repeat has none."""
        found = {}
        for name, test in self.tests.items():
            facts = {key: value for key, value in test.items() if key != "values"}
            repeats = max([rounds if test["part"] in IN_ROUNDS else 0] + [max(kept) + 1 for kept in test["values"].values()])
            found[name] = {**facts, **{measure: [statistics.fmean(kept[i]) if i in kept else None for i in range(repeats)] for measure, kept in test["values"].items()}}
        return found


# The parts whose repeats are the rounds
IN_ROUNDS = ("load", "single", "open", "mixed", "cold", "build", "follower", "wallet")


# ---------------------------------------------------------------- one load


def outcome(done, before, after, expected, closed=True):
    """The measures of a load from the account of the load tool and those of
    the server. `expected` holds the statuses that a server may give to these
    requests; a 429, or a 503 that is not one of them, is a refusal."""
    answered = sum(done["statuses"].values())
    good = sum(count for status, count in done["statuses"].items() if int(status) in expected)
    refused = sum(done["statuses"].get(status, 0) for status in ("429", "503") if int(status) not in expected)
    lost = done["timeouts"] + done["errors"]
    asked = answered + lost + done["dropped"]
    if not good:
        raise RuntimeError(f"no answer as expected: statuses {done['statuses']}, {lost} lost, {done['dropped']} not sent")
    latency = done["latency ms"]
    # The clients over the mean time of a request counts no part of a request,
    # as the count of the answers of some seconds does for slow pages. Refusals
    # come fast: with them, the good answers that ended in time count
    speed = 1000 * done["connections"] / latency["mean"] if good == asked else done["requests per second"] * good / answered
    return {"speed": speed, "p50": latency["p50"], "p99": latency["p99"], "asked": asked, "refused": refused / asked, "bad": answered - good - refused + done["mismatches"] + lost + (done["dropped"] if closed else 0),
            "unsent": None if closed else done["dropped"] / asked,
            "cpu": 1000 * (after["cpu"] - before["cpu"]) / max(1, done["in all"] * good / asked), "peak": after["peak bytes"]}


# Its answer holds the time, so its size and its bytes change
HEALTH = "/health"


def masked(target, answer):
    """The status, the size and the digest of an answer, for the record: of
    /health, the status alone."""
    return [answer[0], None, None] if target == HEALTH else list(answer)


class Session:
    """A server that runs, with what its measures need: the load client, the
    files of the requests with the sizes that the answers had, a folder."""

    def __init__(self, record, repeat, server, client, pools, folder, chosen):
        self.record, self.repeat, self.server, self.client = record, repeat, server, client
        self.pools, self.folder, self.method = pools, folder, chosen
        self.answers, self.files, self.statuses = parts.Results(), {}, {}

    def learn(self, codings):
        """Asks every request once: it warms the server, and gives the status,
        the size and the digest of each answer, which the loads check. The
        answers of a later round must be those of the first."""
        self.files = parts.answer_pools(self.answers, self.client, self.server, self.pools, [*design.LOADS, "light"], self.folder, codings)
        for path in self.files.values():
            lines = read_requests(path)
            if any(line[2] == HEALTH for line in lines):
                write_requests(path, [line[:3] + ["-1"] + line[4:] if line[2] == HEALTH else line for line in lines])
        for name, rows in self.answers.answers.items():
            seen = {status for status, *_ in rows}
            self.statuses[name] = seen - {429}
            if 429 in seen:
                self.record.note(f"round {self.repeat + 1}: {sum(row[0] == 429 for row in rows)} requests of {name} were refused when they were asked once")
            targets = [line[2] for line in self.unique(name.partition("-")[0])]
            self.compare_with_first(name, [masked(target, row) for target, row in zip(targets, rows)])

    def unique(self, workload):
        """The requests of a pool, each once, in the order of their answers."""
        return list(dict.fromkeys(map(tuple, read_requests(os.path.join(self.pools, workload + ".tsv")))))

    def compare_with_first(self, name, rows):
        first = self.record.answers.setdefault(name, rows)
        differ = sum(a != b for a, b in zip(first, rows)) + abs(len(first) - len(rows))
        if differ:
            self.record.changed[name] = self.record.changed.get(name, 0) + differ

    def expected(self, workload, coding=None):
        return self.statuses[f"{workload}-{coding}" if coding else workload]

    def add(self, test, unit, **measures):
        self.record.add(self.repeat, test.name, test.part, unit, test.area, test.group, test.kind, test.clients, test.rate, test.heavy, test.coding, **measures)

    def disturbed(self, name, others):
        if others > method.OTHER_CORES:
            self.record.note(f"round {self.repeat + 1}: other programs kept {others} cores busy during {name}")

    # ------------------------------------------------------------ the loads

    def run(self, test):
        {"load": self.closed, "open": self.fixed_rate, "mixed": self.beside}[test.part](test)

    def closed(self, test):
        """Clients that ask again as soon as they have their answer."""
        done, before, after, others = parts.measured(self.server, lambda: self.client.run(
            self.server, self.files[test.kind, test.coding], "--connections", test.clients, "--warmup", self.method.warmup, "--duration", test.seconds, "--timeout", method.TIMEOUT, coding=test.coding))
        self.add(test, "/s", **outcome(done, before, after, self.expected(test.kind, test.coding)))
        self.disturbed(test.name, others)

    def at_rate(self, workload, rate, seconds):
        return self.client.run(self.server, self.files[workload, None], "--rate", rate, "--connections", method.CONNECTIONS, "--warmup", self.method.warmup, "--duration", seconds,
                               "--timeout", method.TIMEOUT)

    def fixed_rate(self, test):
        """Requests that start on a schedule, whatever the answers do: the time
        of each counts from when it was due. The speed is its middle value."""
        done, before, after, others = parts.measured(self.server, lambda: self.at_rate(test.kind, test.rate, test.seconds))
        measures = outcome(done, before, after, self.expected(test.kind), closed=False)
        self.add(test, "ms", **{**measures, "speed": measures["p50"]})
        self.disturbed(test.name, others)

    def beside(self, test):
        """Light requests at a fixed rate, beside clients that ask huge pages
        without a pause: what the pages take from a light request."""
        found = {}

        def both():
            loads = {"light": lambda: self.at_rate("light", test.rate, test.seconds)}
            if test.heavy:
                loads["heavy"] = lambda: self.client.run(self.server, self.files["heavytxs", None], "--connections", test.heavy, "--warmup", self.method.warmup, "--duration", test.seconds,
                                                         "--timeout", method.TIMEOUT)
            threads = [threading.Thread(target=lambda name=name, load=load: found.update({name: load()})) for name, load in loads.items()]
            for thread in threads:
                thread.start()
            for thread in threads:
                thread.join()
            if len(found) < len(loads):
                raise RuntimeError("a load beside the other one failed")
            return list(found.values())

        _, before, after, others = parts.measured(self.server, both)
        light = outcome(found["light"], before, after, self.expected("light"), closed=False)
        # What the light requests cost cannot be told from what the pages cost
        self.add(test, "ms", **{**light, "speed": found["light"]["latency ms"]["mean"], "cpu": None},
                 beside=1000 * test.heavy / found["heavy"]["latency ms"]["mean"] if test.heavy else None)
        self.disturbed(test.name, others)

    # ------------------------------------------------------------ one request at a time

    def route(self, case):
        file, rows = os.path.join(self.folder, "route.tsv"), []
        write_requests(file, [case["request"]] * max(3, round(case["times"] * self.method.route_scale)))

        def ask():
            summary, found = self.client.once(self.server, file, "--connections", 1, "--timeout", method.TIMEOUT)
            rows[:] = found
            return summary

        done, before, after, _ = parts.measured(self.server, ask)
        status = rows[0][2]
        self.compare_with_first(case["name"], [masked(case["request"][2], rows[0][2:])])
        self.record.add(self.repeat, case["name"], "single", "ms", case["area"], "routes", clients=1, **{
            **outcome(done, before, after, {status}), "speed": statistics.median(ms for _, ms, *_ in rows)})

    # ------------------------------------------------------------ the files out of memory

    def cold(self):
        """The cold loads of the standard benchmark, once: the files of the
        server and those of the node leave the memory before each."""
        seen, pools = parts.Results(), os.path.join(self.folder, "cold")
        os.makedirs(pools, exist_ok=True)
        for workload in self.method.cold:
            # The size of the answer of /health moves, and it reads no file
            kept = [(line, answer) for line, answer in zip(self.unique(workload), self.answers.answers[workload]) if line[2] != HEALTH]
            write_requests(os.path.join(pools, workload + ".tsv"), [line for line, _ in kept])
            seen.answers[workload] = [answer for _, answer in kept]
        with machine.on_cores(self.client.cores):
            parts.drive_alone(seen, self.server)
            for workload in self.method.cold:
                parts.cold(seen, self.client, self.server, pools, workload, self.folder)
        bad = {}
        for raw in seen.raw:
            bad[raw["test"]] = bad.get(raw["test"], 0) + raw["bad"]
        for name, test in seen.tests.items():
            workload, _, count = name.partition(", cold, ")
            clients = int(count.split()[0]) if count else None
            measures = {measure: statistics.median(test[measure]) for measure in ("speed", "cpu", "reads", "drive") if test.get(measure)}
            self.record.add(self.repeat, name, "cold", test["unit"], design.COLD if test["scored"] else None, test["group"], workload, clients, bad=bad.get(name), **measures)

    # ------------------------------------------------------------ once, at the end of a run

    def overload(self, workload, clients):
        """More clients than a server can serve at once: what it answers, and
        what it refuses."""
        test = method.Test(f"{workload}, {method.clients_word(clients)}, overload", "overload", workload, None, "overload", clients=clients, seconds=self.method.overload)
        self.repeat = 0
        self.closed(test)

    def soak(self):
        """The sync at one rate for minutes: the memory and the slowest
        answers of each second."""
        file, memory, ended = os.path.join(self.folder, "seconds.csv"), [], threading.Event()

        def watch():
            began = time.monotonic()
            while not ended.wait(max(0, len(memory) - (time.monotonic() - began))):
                memory.append(self.server.resident())

        watcher = threading.Thread(target=watch)
        watcher.start()
        try:
            done = self.client.run(self.server, self.files["sync", None], "--rate", method.SOAK_RATE, "--connections", method.CONNECTIONS, "--warmup", 0, "--duration", self.method.soak,
                                   "--timeout", method.TIMEOUT, "--seconds", file)
        finally:
            ended.set()
            watcher.join()
        with open(file) as lines:
            rows = {int(row["second"]): row for row in csv.DictReader(lines)}
        p99 = lambda second: float(rows[second]["p99 ms"]) if second in rows and rows[second]["p99 ms"] else None
        refused = sum(done["statuses"].get(status, 0) for status in ("429", "503")) / max(1, sum(done["statuses"].values()))
        self.record.soak = {"rate": method.SOAK_RATE, "refused": refused, "lost": done["timeouts"] + done["errors"] + done["dropped"],
                            "rows": [[second, bytes_, p99(second), None] for second, bytes_ in enumerate(memory[:round(self.method.soak)])]}


# ---------------------------------------------------------------- the first sync


def first_sync(record, repeat, start, folder):
    """A server started on an empty folder, until it answers at the height of
    its node: what it took, and what it wrote."""
    server = start()
    try:
        used = server.used()
        measures = {"speed": server.started, "cpu": used["cpu"], "peak": used["peak bytes"], "written": server.written()}
    finally:
        server.stop()
    record.add(repeat, method.SYNC, "sync", "s", group="sync", disk=servers.size_of(folder), **measures)


# ---------------------------------------------------------------- the indexer alone


def work(record, bench, programs, index, folder):
    """The bytes allocated and the read calls of a request, by the program
    serve-index, which knows them: they hardly move between two runs, so one
    pass says enough. The live data as well."""
    results = parts.Results()
    codings = design.CODINGS if bench.client.source else ()
    with bench.server(programs, index) as server:
        files = parts.answer_pools(results, bench.client, server, bench.pools, list(design.LOADS), folder, codings)
        for workload, coding in [(w, None) for w in design.LOADS] + [("sync", c) for c in codings]:
            name = f"sync with {coding}" if coding else workload
            area = design.COMPRESSION if coding else design.LOADS[workload][0]
            parts.load(results, bench.client, server, files[workload, coding], name, area, coding or workload, method.WORK_CLIENTS, coding)
    parts.add_memory(results)
    for name, test in results.tests.items():
        kept = {measure: test[measure][0] for measure in ("allocated", "reads", "live") if test.get(measure)}
        record.add(0, name if name == method.WORK_SERVER else f"work of {name}", "work", "", test["area"] or None, test["group"], name, method.WORK_CLIENTS, **kept)


def add_build(record, repeat, name, group, done):
    record.add(repeat, name, "build", "s", design.BUILD, group, group, speed=done["seconds"], cpu=done["cpu"], peak=done["peak"])
    for step, cost in done["steps"].items():
        # No area: a step has no part in a score, beside the build that holds it
        record.add(repeat, f"{name}: {step}", "build", "s", None, group, step, speed=cost["seconds"], cpu=cost["cpu"])


def mainnet_build(record, repeat, bench, programs):
    """The first build of the early blocks of mainnet, after one that only
    brings the headers of the blocks in the page cache."""
    for number in range(2):
        done = parts.first_build(programs, bench.mainnet, bench.memory.folder("build"), bench.cores["build"], ["--network", "btc", "--best", design.MAINNET_BEST], 0)
        if number:
            add_build(record, repeat, "mainnet to block 300,000", "mainnet", done)
    bench.memory.folder("build")


def mainnet_scan(record, repeat, bench, programs):
    blocks = bench.in_memory(bench.mainnet, design.SCAN_FILES)
    done = parts.scan(programs, blocks, bench.cores["build"], design.SCAN_FILES)
    record.add(repeat, "scan of recent blocks of mainnet", "build", "s", design.BUILD, "scan", "scan", speed=done["seconds"], cpu=done["cpu"], peak=done["peak"])
    bench.memory.folder("blocks")


def testnet4_builds(record, repeat, bench, programs, then=lambda index: None):
    """The first build of testnet4, and the follower on an index that ends
    1,000 blocks lower. `then` gets the index of the build."""
    blocks = bench.in_memory(bench.testnet4)
    done, index = bench.build_testnet4(programs, blocks)
    add_build(record, repeat, "testnet4", "testnet4", done)
    then(index)
    _, index = bench.build_testnet4(programs, blocks, design.FOLLOWER_UNSETTLED)
    results = parts.Results()
    parts.add_follow(results, parts.follow(programs, blocks, index, bench.cores["build"], bench.settings["hashes"]))
    for name, test in results.tests.items():
        record.add(repeat, name, "follower", "s", design.FOLLOWER, test["group"], **{m: test[m][0] for m in ("speed", "cpu", "peak") if m in test})
    for name in ("build", "blocks"):
        bench.memory.folder(name)


def wallet_sync(record, repeat, bench, program, node):
    """The first sync of wallet mode, behind the node of the run."""
    machine.warm(wallet.files_under(os.path.join(node.folder, wallet.CHAIN, "blocks")))
    done, _, _ = wallet.first_sync(program, node, bench.drive.folder("wallet"), bench.cores["server"], bench.cores["client"])
    record.add(repeat, design.SYNC, "wallet", "s", design.WALLET, "sync", speed=done["seconds"], cpu=done["cpu"], peak=done["peak"], written=done["written"], disk=done["size"])
    bench.drive.folder("wallet")
