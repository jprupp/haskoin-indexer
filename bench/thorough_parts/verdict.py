# What two runs of the thorough benchmark say of each other: the change of
# each test and of each area, with the interval that the repeats leave, and
# the report. Everything here is a function of the runs alone.
import math, statistics

import design, method
from report import percent, table

# The measures of a test, in the order of the report, with the title of each.
# Of all but a rate of answers, less is better
COSTS = {"cpu": "Processor time", "peak": "Largest resident memory", "p99": "99th percentile of the time", "allocated": "Bytes allocated for a request", "reads": "Read calls for a request",
         "drive": "KiB read from the drive for a request", "live": "Live data", "disk": "Size of the files", "written": "Written to the drive"}
# The parts whose tests make the scores
SCORED = ("load", "single", "cold", "build", "follower", "wallet")


# ---------------------------------------------------------------- the statistics


def beta_fraction(a, b, x):
    """The continued fraction of the incomplete beta function (Lentz)."""
    tiny, c, d = 1e-300, 1.0, 1 - (a + b) * x / (a + 1)
    d = 1 / (d if abs(d) > tiny else tiny)
    total = d
    for m in range(1, 400):
        for top in (m * (b - m) * x / ((a + 2 * m - 1) * (a + 2 * m)), -(a + m) * (a + b + m) * x / ((a + 2 * m) * (a + 2 * m + 1))):
            d = 1 + top * d
            d = 1 / (d if abs(d) > tiny else tiny)
            c = 1 + top / c
            c = c if abs(c) > tiny else tiny
            total *= c * d
        if abs(c * d - 1) < 1e-13:
            break
    return total


def tail_of_student(t, freedom):
    """The probability that a variable of Student is beyond t, on both sides."""
    a, b, x = freedom / 2, 0.5, freedom / (freedom + t * t)
    front = math.exp(math.lgamma(a + b) - math.lgamma(a) - math.lgamma(b) + a * math.log(x) + b * math.log1p(-x)) if 0 < x < 1 else 0
    if x < (a + 1) / (a + b + 2):
        return front * beta_fraction(a, b, x) / a
    return 1 - front * beta_fraction(b, a, 1 - x) / b if x < 1 else 1.0


def student(confidence, freedom):
    """How many standard errors the interval of a mean has on each side."""
    low, high = 0.0, 1e4
    for _ in range(100):
        middle = (low + high) / 2
        low, high = (middle, high) if tail_of_student(middle, freedom) > 1 - confidence else (low, middle)
    return high


def interval(old, new, paired, confidence=method.CONFIDENCE):
    """The change from one list of values to another, on their logarithms: the
    middle, the low and the high end as factors, or None. With the rounds of one
    run the differences of each round count (paired), and else the spread of
    each list (Welch). A list may have holes."""
    if paired and len(old) == len(new):
        differences = [math.log(b / a) for a, b in zip(old, new) if a and b]
        if len(differences) < 2:
            return None
        middle, error, freedom = statistics.fmean(differences), statistics.stdev(differences) / math.sqrt(len(differences)), len(differences) - 1
    else:
        old, new = ([math.log(value) for value in values if value] for values in (old, new))
        if len(old) < 2 or len(new) < 2:
            return None
        parts_ = [statistics.variance(values) / len(values) for values in (old, new)]
        middle, error = statistics.fmean(new) - statistics.fmean(old), math.sqrt(sum(parts_))
        spread = sum(part * part / (len(values) - 1) for part, values in zip(parts_, (old, new)))
        freedom = sum(parts_) ** 2 / spread if spread else 1e6
    reach = student(confidence, freedom) * error
    return math.exp(middle), math.exp(middle - reach), math.exp(middle + reach)


def mean_with_ends(values, confidence=0.95):
    """The geometric mean of some values, and the ends of its interval, for a
    page: (mean, low, high), the ends None for a single value."""
    logs = [math.log(value) for value in values or [] if value]
    if not logs:
        return None, None, None
    middle = statistics.fmean(logs)
    if len(logs) < 2:
        return math.exp(middle), None, None
    reach = student(confidence, len(logs) - 1) * statistics.stdev(logs) / math.sqrt(len(logs))
    return math.exp(middle), math.exp(middle - reach), math.exp(middle + reach)


# ---------------------------------------------------------------- the changes


def is_rate(test, measure):
    return measure == "speed" and test["unit"] == "/s"


def refused(test):
    """Whether a server refused too much of a test for its speed to count."""
    return any((share or 0) >= method.REFUSED for share in test.get("refused", ()))


def overrun(test):
    """Whether a server did not hold the rate of a test."""
    return any((share or 0) >= method.REFUSED for share in test.get("unsent", ()))


def drive_change(old, new):
    """The change of a plain read of the drive between two runs, when it is
    real. A solid-state drive reads the same bytes in 41 or in 68 microseconds,
    after the kind of cells that it wrote them to, and a run writes its files
    once: all its rounds have one speed or the other, so their spread does not
    show it. The cold files of two such runs do not compare."""
    change = change_of(old, new, design.DRIVE, "speed")
    return change if is_real(change, method.LIMITS["cold"]) else None


def paired_runs(old, new):
    return old["campaign"] == new["campaign"]


def change_of(old, new, name, measure):
    """The change of a measure of one test between two runs, as `interval`
    gives it: a speed above 1 is faster, whatever its unit; of the other
    measures, the plain ratio. None where there is nothing to compare."""
    a, b = old["tests"].get(name), new["tests"].get(name)
    if not a or not b or not a.get(measure) or not b.get(measure) or a["unit"] != b["unit"] or any(refused(t) or overrun(t) for t in (a, b)):
        return None
    if a["part"] == "cold" and name != design.DRIVE and measure in ("speed", "cpu") and drive_change(old, new):
        return None
    if a["part"] == "work":
        # Counted in one pass, as it hardly moves: no interval, and the limit alone judges
        return (b[measure][0] / a[measure][0],) * 3 if a[measure][0] and b[measure][0] else None
    turned = measure == "speed" and not is_rate(a, measure)
    values = (b[measure], a[measure]) if turned else (a[measure], b[measure])
    return interval(*values, paired_runs(old, new))


def limit_of(test):
    return method.LIMITS[test["part"]]


def is_real(change, limit):
    """Whether a change is more than noise: its interval leaves out no change
    at all, and it is above the limit."""
    return change is not None and (change[1] > 1 or change[2] < 1) and abs(math.log(change[0])) > math.log(1 + limit)


def scores(old, new, measure):
    """The change of each area, and of all of them ("ALL"), with intervals: in
    each round, the mean of the logarithms of the tests of a group, then of
    the groups. So the noise that all tests of a round share stays in the
    interval, which the changes of the tests one by one would hide. ALL leaves
    out the first sync of wallet mode, as in the standard benchmark: that is one
    long test of another mode, and would count as much as all the lists."""
    areas = {}
    for name, a in old["tests"].items():
        b = new["tests"].get(name)
        if a["part"] in SCORED and a["area"] and b and change_of(old, new, name, measure):
            if all(a[measure]) and all(b[measure]):
                areas.setdefault(a["area"], {}).setdefault(a["group"], []).append((a, b))
    found, whole = {}, ([], [])

    def series(groups, side):
        """One value a round for an area, as a factor."""
        rounds = min(len(pair[side][measure]) for tests in groups.values() for pair in tests)
        sign = lambda test: 1 if measure != "speed" or is_rate(test, measure) else -1
        return [statistics.fmean(statistics.fmean(sign(pair[side]) * math.log(pair[side][measure][i]) for pair in tests) for tests in groups.values()) for i in range(rounds)]

    for area in design.AREAS + design.APART:
        if area in areas:
            sides = [series(areas[area], side) for side in (0, 1)]
            found[area] = interval(*([math.exp(value - statistics.fmean(sides[0])) for value in side] for side in sides), paired_runs(old, new))
            for kept, side in zip(whole, sides) if area in design.AREAS else ():
                kept.append([value - statistics.fmean(sides[0]) for value in side])
    if len(whole[0]) > 1:
        sides = [[math.exp(statistics.fmean(values)) for values in zip(*kept)] for kept in whole]
        found["ALL"] = interval(*sides, paired_runs(old, new))
    return {area: change for area, change in found.items() if change}


def moved(old, new, measure):
    """The tests with a real change of a measure, the largest first."""
    found = []
    for name, test in old["tests"].items():
        change = change_of(old, new, name, measure)
        if is_real(change, limit_of(test)):
            values = [mean_with_ends(run["tests"][name][measure])[0] for run in (old, new)]
            found.append((name, *values, change))
    return sorted(found, key=lambda row: -abs(math.log(row[3][0])))


# ---------------------------------------------------------------- the trust


def notes_of(label, run):
    notes = []
    if not run["complete"]:
        notes.append(f"the run is not whole: {run['rounds']} rounds")
    if run["quick"]:
        notes.append("the run is a short one, to try the setup: its figures say nothing")
    for name, values in run["yardstick"].items():
        kept = [value for value in values if value]
        if len(kept) > 1 and max(kept) / min(kept) > 1.1:
            notes.append(f"the pinned program moved by {100 * (max(kept) / min(kept) - 1):.0f} % from one round to another on {name}")
    bad = {name: sum(value or 0 for value in test["bad"]) for name, test in run["tests"].items() if test["part"] != "overload" and sum(value or 0 for value in test.get("bad", ()))}
    if bad:
        notes.append(f"{sum(bad.values()):,.0f} answers were wrong or lost, in {', '.join(list(bad)[:5])}")
    if any(count for _, _, count in run["answers"]["pools"].values()):
        notes.append("the answers of a later round differ from those of the first: " + ", ".join(name for name, (_, _, count) in run["answers"]["pools"].items() if count)[:300])
    return [f"{label}: {note}." for note in notes + run["noise"][:12]] + ([f"{label}: and {len(run['noise']) - 12} more notes in run.json."] if len(run["noise"]) > 12 else [])


def yardstick_line(old, new):
    """How much the machine moved between two runs, by the pinned program."""
    pieces = []
    for name, values in old["yardstick"].items():
        change = interval(values, new["yardstick"].get(name, []), paired_runs(old, new))
        if change:
            pieces.append(f"{name} {percent(change[0] - 1)} ({ends(change)})")
    return "The pinned program, which never changes: " + ("; ".join(pieces) + "." if pieces else "not measured twice.")


# ---------------------------------------------------------------- the report


def ends(change):
    return f"{percent(change[1] - 1)} to {percent(change[2] - 1)}"


def figure(value, measure, unit):
    if value is None:
        return ""
    if measure in ("peak", "live", "disk", "written"):
        return f"{value / 2**20:,.4g} MiB"
    if measure == "allocated":
        return f"{value / 1024:,.4g} KiB"
    units = {"cpu": "s" if unit == "s" else "ms", "p50": "ms", "p99": "ms", "speed": unit}
    return f"{value:,.0f} {units.get(measure, '')}".strip() if value >= 1000 else f"{value:.4g} {units.get(measure, '')}".strip()


def label_of(run, other):
    name = f"{run['subject']['kind']} {run['subject']['name']}"
    return name if (run["subject"]["kind"], run["subject"]["name"]) != (other["subject"]["kind"], other["subject"]["name"]) else run["name"]


def answer_lines(old, new, old_answers, new_answers, request_of):
    """What differs between the answers of two runs, with the first request of
    each pool. Two servers may write one answer in other bytes, and compress it
    otherwise: of them, the statuses and the sizes of the plain answers count."""
    lines, same_kind = [], old["subject"]["kind"] == new["subject"]["kind"]
    seen = (lambda row: row) if same_kind else (lambda row: row[:2])
    for name, rows in old_answers.items():
        others = new_answers.get(name)
        if others is None or (not same_kind and name.startswith("sync-")):
            continue
        differ = [i for i, (a, b) in enumerate(zip(rows, others)) if seen(a) != seen(b)]
        if differ:
            i = differ[0]
            lines.append(f"- {name}: {len(differ):,} of {len(rows):,} answers differ. The first: {request_of(name, i)}: {seen(rows[i])}, now {seen(others[i])}")
    return lines or [f"The two runs gave the same {'answers' if same_kind else 'statuses and sizes'}."]


def compared(old, new, old_answers, new_answers, request_of):
    """The report of a run, the new one, against another."""
    first, second = label_of(old, new), label_of(new, old)
    speeds, costs = scores(old, new, "speed"), scores(old, new, "cpu")
    word = lambda change, better, worse: "same" if not is_real(change, method.SCORE_LIMIT) else better if change[0] > 1 else worse
    rows = [[area, percent(change[0] - 1), ends(change), word(change, "FASTER", "SLOWER"),
             *([percent(costs[area][0] - 1), ends(costs[area]), word(costs[area], "MORE", "LESS")] if area in costs else ["", "", ""])] for area, change in speeds.items()]
    parts = [f"# {second} against {first}"]
    if old["thorough"] != new["thorough"] or old["frozen"] != new["frozen"]:
        parts.append("**The two runs did not measure the same things**: the method, or a frozen thing, changed between them.")
    parts.append(yardstick_line(old, new) + (" The rounds of the two were taken in turn, and are compared one by one." if paired_runs(old, new) else ""))
    notes = notes_of(first, old) + notes_of(second, new)
    if notes:
        parts.append("**Read this first**\n\n" + "\n".join(f"- {note}" for note in notes))
    drive = drive_change(old, new)
    if drive:
        parts.append(f"**The cold files are not compared**: the speed of a plain read of the drive, without a server, changed by {percent(drive[0] - 1)} ({ends(drive)}). The drive kept the files of the two runs in cells of another speed.")
    parts.append("## Scores\n\nSpeed: above 0 is better. Processor time: below 0 is better.\n\n" + (table(["Area", "Speed", "interval", "", "Processor time", "interval", ""], rows) if rows else "None."))
    for measure, title in {"speed": "Speed", **COSTS}.items():
        changes = moved(old, new, measure)
        if changes or measure == "speed":
            unit = lambda name: old["tests"][name]["unit"]
            parts.append(f"## {title}: the tests that moved\n\n" + (table(["Test", first, second, "Change", "interval"], [
                [name, figure(a, measure, unit(name)), figure(b, measure, unit(name)), percent(change[0] - 1), ends(change)] for name, a, b, change in changes]) if changes else "None."))
    out = [[name, *(f"{100 * max((s or 0) for s in run['tests'][name].get('refused') or [0]):.1f} %" for run in (old, new)), *(f"{100 * max((s or 0) for s in run['tests'][name].get('unsent') or [0]):.1f} %" for run in (old, new))]
           for name in old["tests"] if name in new["tests"] and any(refused(run["tests"][name]) or overrun(run["tests"][name]) for run in (old, new))]
    if out:
        parts.append("## Refused, or not sent in time\n\nThese tests have no speed to compare.\n\n" + table(["Test", f"{first}: refused", f"{second}: refused", f"{first}: not sent", f"{second}: not sent"], out))
    parts.append("## Answers\n\n" + "\n".join(answer_lines(old, new, old_answers, new_answers, request_of)))
    parts.append("## How to read this\n\n" + "\n".join([
        f"- An interval holds the true change with a probability of {100 * method.CONFIDENCE:.0f} %, as far as the rounds of the runs can say.",
        f"- A change is real when its interval leaves out 0 and it is above a limit: {100 * method.SCORE_LIMIT:.0f} % for a score, and for a test " + ", ".join(f"{part} {100 * limit:.0f} %" for part, limit in method.LIMITS.items()) + ".",
        "- The score of an area is the geometric mean over its groups of tests, and ALL that of the areas but the wallet sync."]))
    return "\n\n".join(parts) + "\n"


def summary(run):
    """The report of one run alone: each test with the spread of its rounds."""
    rows = []
    for name, test in run["tests"].items():
        value, low, high = mean_with_ends(test.get("speed"))
        spread = f"± {100 * (math.sqrt(high / low) - 1):.1f} %" if low else ""
        shares = [100 * max(value or 0 for value in test.get(measure) or [0]) for measure in ("refused", "unsent")]
        rows.append([name, test["part"], figure(value, "speed", test["unit"]), spread, *(figure(mean_with_ends(test.get(m))[0], m, test["unit"]) for m in ("p99", "cpu", "peak")),
                     *(f"{share:.1f} %" if share else "" for share in shares)])
    notes = notes_of(run["name"], run)
    return "\n\n".join([f"# {run['name']}", *(["**Read this first**\n\n" + "\n".join(f"- {note}" for note in notes)] if notes else []),
                        table(["Test", "Part", "Speed", "95 %", "p99", "Processor time", "Peak memory", "Refused", "Not sent"], rows, left=2)]) + "\n"
