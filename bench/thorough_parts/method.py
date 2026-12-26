# The method of the thorough benchmark: what it measures, for how long, and
# from which change on it speaks. A change of anything here but the limits and
# the number of repeats makes the runs of another day no longer comparable: raise THOROUGH with it.
import dataclasses, random

import design

THOROUGH = 1

# ---------------------------------------------------------------- the limits
#
# A change is real when its interval of this confidence leaves out 0, and when
# it is above the limit of its kind of test: two runs of one build differ by
# more than their rounds say, as a run has a day, a temperature and a layout of
# the memory of its own. Two runs of 42e4418, 6 hours apart, set these limits:
# the middle test differed by 0.2 %, the worst load by 2.6 %, the worst route by
# 2.3 %, the worst fixed rate by 7 % and the light requests alone by 19 %
CONFIDENCE = 0.99
SCORE_LIMIT = 0.01
LIMITS = {"load": 0.02, "single": 0.03, "open": 0.10, "mixed": 0.20, "cold": 0.05, "sync": 0.10, "build": 0.02, "follower": 0.02, "wallet": 0.03, "overload": 0.05, "work": design.WORK_LIMIT}
# From this share of refused requests on, a test has no speed to compare
REFUSED = 0.01
# The cores that other programs may keep busy, and the seconds that a round
# waits for them to stop
OTHER_CORES, PATIENCE = design.OTHER_CORES, 600

# ---------------------------------------------------------------- the setting

SERVER_MEMORY = "8G"
# Of these, haskoin-store gives its Valkey at most
VALKEY_MEMORY = "2gb"
# The memory that the first build of the indexer plans with: by default half of
# what the machine has free, which moves
BUILD_MEMORY = "6G"
# Both servers call a node whose best block is older than this unhealthy, and
# that of the frozen chain gets older each day
BLOCK_TIMEOUT = 1_000_000_000
# The seconds after which a first sync, a test and a part of the indexer alone have failed
SYNC_LIMIT, TEST_LIMIT, PART_LIMIT = 1200, 420, 900
# The hours for each server after which a run begins no other round
HOURS = 2.1

# ---------------------------------------------------------------- the tests

LIGHT = [name for name in design.LOADS if name not in ("heavytxs", "heavyunspent")]
HEAVY = ["heavytxs", "heavyunspent"]
SYNC, WORK_SERVER = "first sync of testnet4", design.SERVER


@dataclasses.dataclass(frozen=True)
class Method:
    """The lengths of a run, in seconds where nothing else is said."""
    rounds: int
    # The seconds before the measure, and those of the measure
    warmup: float
    light: float
    heavy: float
    open: float
    mixed: float
    overload: float
    soak: float
    # The numbers of clients
    clients: tuple
    heavy_clients: tuple
    coded_clients: tuple
    # The syncs a second of the open loop
    rates: tuple
    # The clients of heavytxs beside the light requests
    beside: tuple
    # How many times the frozen count of a route is asked in a pass, and the passes of a round
    route_scale: float
    route_passes: int
    cold: tuple
    cold_passes: int
    syncs: int
    yardstick: float


FULL = Method(rounds=9, warmup=0.5, light=4, heavy=7, open=5, mixed=5, overload=10, soak=240,
              clients=(1, 2, 4, 8, 16, 32, 64, 128), heavy_clients=(1, 2, 4, 8, 16), coded_clients=(1, 4, 16, 64, 128),
              rates=(1000, 2000, 4000, 6000, 8000, 12000, 16000), beside=(0, 2, 8),
              route_scale=2.5, route_passes=2, cold=tuple(design.COLD_LOADS), cold_passes=2, syncs=5, yardstick=4)
# The same parts, short, to try a setup: its figures are not for a report
QUICK = dataclasses.replace(FULL, rounds=1, light=1, heavy=2, open=1.5, mixed=2, overload=3, soak=10, clients=(1, 4, 64), heavy_clients=(1, 4), coded_clients=(4, 64),
                            rates=(1000, 4000, 16000), beside=(0, 2), route_scale=0.5, route_passes=1, cold=("tx1", "sync", "blocktxs"), cold_passes=1, syncs=1, yardstick=1)

# The overload: more clients than a server can serve at once
OVERLOAD = [("sync", 256), ("sync", 512), ("heavytxs", 64), ("heavyunspent", 64)]
# The soak: one rate for every server, one that each of them carries
SOAK_RATE = 3000
# The connections of a fixed rate, enough that no request waits for a free one
# while a server holds the rate, and the seconds after which a request is lost
CONNECTIONS, TIMEOUT = 256, 60
# The clients of the pass that counts the bytes allocated and the reads
WORK_CLIENTS = 4


def clients_word(count):
    return f"{count} client{'s' if count > 1 else ''}"


@dataclasses.dataclass(frozen=True)
class Test:
    """One load of a round."""
    name: str
    part: str
    kind: str
    area: str = None
    group: str = ""
    clients: int = None
    rate: int = None
    heavy: int = None
    coding: str = None
    seconds: float = 0


def tests_of(method, codings):
    """The loads of a round, in the order of the report."""
    found = []
    for kind, (area, _) in design.LOADS.items():
        heavy = kind in HEAVY
        for count in method.heavy_clients if heavy else method.clients:
            seconds = method.heavy if heavy or kind == "blocktxs" else method.light
            found.append(Test(f"{kind}, {clients_word(count)}", "load", kind, area, kind, clients=count, seconds=seconds))
    for coding in codings:
        for count in method.coded_clients:
            found.append(Test(f"sync with {coding}, {clients_word(count)}", "load", "sync", design.COMPRESSION, coding, clients=count, coding=coding, seconds=method.light))
    for rate in method.rates:
        found.append(Test(f"sync, {rate:,} a second", "open", "sync", group="open", rate=rate, seconds=method.open))
    for count in method.beside:
        found.append(Test(f"light requests beside {clients_word(count) if count else 'no client'} of heavytxs", "mixed", "light", group="mixed", rate=design.MIXED_RATE, heavy=count,
                          seconds=method.mixed))
    return found


def shuffled(tests, number):
    """The tests in the order of a round: another one in each round, and the
    same for every server, so that what ran before a test is no part of the
    difference of two servers."""
    return random.Random(number).sample(tests, len(tests))
