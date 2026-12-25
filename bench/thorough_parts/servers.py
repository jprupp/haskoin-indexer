# The two servers, each the program that its users run, behind one node whose
# chain never moves: haskoin-indexer, and haskoin-store with its Valkey. What
# a server uses is read from its cgroup, which holds all its processes.
import glob, json, os, re, shutil, subprocess, sys, time, urllib.error, urllib.request

import machine, method
from store_load import cgroup_of, cpu_list

# haskoin-store and Valkey are built by the Nix flake of the store, in the
# volume that the trials against the store fill as well, and run in this image
NIX_IMAGE = "docker.io/nixos/nix:2.36.0@sha256:746280551ddc1c72177d1a597c05eacac86dfaa18d5d649bf86411278bcd5470"
NIX_VOLUME = "testbed-nix-746280551ddc"
RUN_IMAGE = "docker.io/library/busybox:1.37.0@sha256:a7dbc319b1438115a207e11930dc4bb3e643dcb3ec0bdd694bb36cd8fad289ec"
FLAKE = "github:jprupp/haskoin-store"
STORE_REPOSITORY = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))), "haskoin-store")
# What the scripts in the container are told of
SOCKET = "/tmp/valkey.sock"
# An address that the chain has paid: a server answers about it once its index is whole
QUESTION = "/address/balances?addresses=mkpZhYtJu2r87Js3pDiWJDmPte2NRZ8bJV"


def ask(port, target, timeout=30):
    """The status and the body of an answer, or None while nothing listens."""
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{port}{target}", timeout=timeout) as answer:
            return answer.status, answer.read()
    except urllib.error.HTTPError as refused:
        return refused.code, refused.read()
    except OSError:
        return None


class Running:
    """A server that runs. Its interface is that of `machine.Server`, so that
    the parts of the standard benchmark measure it as well: `used` has no
    bytes allocated, which only the program serve-index knows."""

    def __init__(self, folder, blocks, node, cores, log):
        self.folder, self.node, self.cores, self.log = folder, node, cores, log
        self.port, self.folders, self.files = machine.free_port(), (blocks, folder), []
        self.url = f"http://127.0.0.1:{self.port}"
        self.began = time.monotonic()
        self.process = self.start()
        try:
            self.wait()
        except BaseException:
            self.stop()
            raise
        self.started = time.monotonic() - self.began
        self.cgroup = cgroup_of(self.pid())
        self.wait_healthy()

    def wait(self):
        """Waits until the server answers at the height of the node."""
        while True:
            best = ask(self.port, "/block/best?notx=true")
            if best and best[0] == 200 and json.loads(best[1])["height"] == self.node.facts["height"]:
                answer = ask(self.port, QUESTION)
                if answer and answer[0] == 200:
                    return
            if self.process.poll() is not None or time.monotonic() - self.began > method.SYNC_LIMIT:
                raise RuntimeError(f"the server did not reach the height of the node: {(machine.read(self.log) or '')[-1500:]}")
            time.sleep(0.05)

    def wait_healthy(self):
        """Waits for the first good /health, some time after the first answers:
        a server hears the notifications of its node a little later. One that
        stays unhealthy is measured as it is."""
        end = time.monotonic() + 15
        while (ask(self.port, "/health") or (None,))[0] != 200 and time.monotonic() < end:
            time.sleep(0.1)

    def alive(self):
        return self.process.poll() is None

    def pids(self):
        return (machine.read(os.path.join(self.cgroup, "cgroup.procs")) or "").split()

    def of_processes(self, file, field):
        """The sum of a number that the system keeps for each process."""
        found = (re.search(rf"^{field}:\s*(\d+)", machine.read(f"/proc/{pid}/{file}") or "", re.M) for pid in self.pids())
        return sum(int(number[1]) for number in found if number)

    def cpu(self):
        return int(re.search(r"^usage_usec (\d+)", machine.read(os.path.join(self.cgroup, "cpu.stat"), "usage_usec 0"), re.M)[1]) / 1e6

    def used(self):
        cpu = self.cpu()
        return {"cpu before": cpu, "cpu": cpu, "allocated bytes": 0, "reads": self.of_processes("io", "syscr"), "drive bytes": self.of_processes("io", "read_bytes"),
                "peak bytes": 1024 * self.of_processes("status", "VmHWM")}

    def written(self):
        return self.of_processes("io", "write_bytes") - self.of_processes("io", "cancelled_write_bytes")

    def resident(self):
        return 1024 * self.of_processes("status", "VmRSS")

    def forget_peak(self):
        for pid in self.pids():
            try:
                with open(f"/proc/{pid}/clear_refs", "w") as out:
                    out.write("5")
            except OSError:
                # The process ended
                pass

    # Both servers write new files while they start, and no more while they serve
    drop_files = machine.Server.drop_files

    def stop(self):
        for file in self.files:
            os.close(file)
        self.files = []
        if self.process in machine.CHILDREN:
            machine.stop(self.process)

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.stop()


class Indexer(Running):
    def __init__(self, build, *arguments):
        self.program = os.path.join(build["folder"], "bin", "haskoin-indexer")
        super().__init__(*arguments)

    def start(self):
        count = len(cpu_list(self.cores))
        command = machine.scope(method.SERVER_MEMORY) + [
            "taskset", "-c", self.cores, self.program, "--net", "btctest4", "--node", self.node.folder, "--node-rpc", f"http://127.0.0.1:{self.node.port}", "--dir", self.folder,
            "--port", str(self.port), "--cores", str(count), "--build-cores", str(count), "--build-memory", method.BUILD_MEMORY, "--block-timeout", str(method.BLOCK_TIMEOUT),
            "+RTS", f"-N{count}", "-RTS"]
        with open(self.log, "a") as out:
            return machine.start(command, patience=30, stdin=subprocess.DEVNULL, stdout=out, stderr=out)

    def pid(self):
        return self.process.pid


class Store(Running):
    """haskoin-store and its Valkey in one container, on the cores and under
    the memory limit of the setting: the first program of the container ends
    when the store does. The process here is the client of Podman, which gives
    the container the signals that it gets."""

    def __init__(self, build, *arguments):
        self.build, self.name = build, f"thorough-store-{os.getpid()}"
        super().__init__(*arguments)

    def start(self):
        remove_container(self.name)
        blocks = self.folders[0]
        with open(os.path.join(self.node.folder, "testnet4", ".cookie")) as file:
            rpc = f"http://{file.read().strip()}@127.0.0.1:{self.node.port}/"
        inside = f"""{self.build['valkey']} --port 0 --unixsocket {SOCKET} --unixsocketperm 777 --save '' --appendonly no \
            --maxmemory {method.VALKEY_MEMORY} --maxmemory-policy volatile-lru > /tmp/valkey.log 2>&1 &
            for i in $(seq 100); do [ -S {SOCKET} ] && break; sleep 0.05; done
            exec {self.build['store']} --net btctest4 --dir {self.folder} --host 127.0.0.1 --port {self.port} --node-blocks {blocks} \
            --redis-url unix:{SOCKET} --no-blockchain-info --block-timeout {method.BLOCK_TIMEOUT} +RTS -N{len(cpu_list(self.cores))} -RTS"""
        command = ["taskset", "-c", self.cores, "podman", "run", "--rm", "--name", self.name, "--init", "--network=host", "--user", "0:0",
                   "--memory", method.SERVER_MEMORY.lower(), "--memory-swap", method.SERVER_MEMORY.lower(), "--pids-limit", "-1",
                   "--volume", f"{NIX_VOLUME}:/nix:ro", "--volume", f"{blocks}:{blocks}:ro", "--volume", f"{self.folder}:{self.folder}", "--env", f"NODE_RPC={rpc}",
                   RUN_IMAGE, "sh", "-c", inside]
        with open(self.log, "a") as out:
            return machine.start(command, patience=60, stdin=subprocess.DEVNULL, stdout=out, stderr=out)

    def pid(self):
        return int(subprocess.run(["podman", "inspect", "-f", "{{.State.Pid}}", self.name], check=True, capture_output=True, text=True).stdout)

    def stop(self):
        super().stop()
        remove_container(self.name)


SERVERS = {"indexer": Indexer, "store": Store}


def remove_container(name):
    if shutil.which("podman"):
        subprocess.run(["podman", "rm", "-f", "-i", "-t", "20", name], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def size_of(folder):
    return sum(os.path.getsize(path) for path in glob.glob(os.path.join(folder, "**"), recursive=True) if os.path.isfile(path))


# ---------------------------------------------------------------- the builds of the store


def git_facts(commit):
    """The first line and the date of a commit of the store, from the
    repository beside this one, when it has it."""
    done = subprocess.run(["git", "-C", STORE_REPOSITORY, "log", "-1", "--format=%s%n%cs", commit], capture_output=True, text=True)
    subject, date = done.stdout.strip().split("\n") if done.returncode == 0 else ("", "")
    return {"subject": subject, "date": date}


def record_store(data, commit, paths):
    """Keeps where the programs of a commit are in the volume."""
    folder = os.path.join(data, "stores", commit[:7])
    os.makedirs(folder, exist_ok=True)
    facts = {"name": commit[:7], "commit": commit, **git_facts(commit), "made": time.strftime("%Y-%m-%d %H:%M:%S"),
             "store": os.path.join(paths["haskoin-store"], "bin/haskoin-store"), "valkey": os.path.join(paths["valkey"], "bin/valkey-server")}
    with open(os.path.join(folder, "STORE.json"), "w") as out:
        json.dump(facts, out, indent=1)
    return facts["name"]


def nix_package(commit, package):
    """The expression of a package of the flake. The store goes without its
    test suite: at ab094063, 2 of its 1,970 tests fail on this machine by flaws
    of their own, and no program comes out. The program is the same."""
    found = f'(builtins.getFlake "{FLAKE}/{commit}").packages.x86_64-linux.{package}'
    return f"({found}.overrideAttrs (_: {{ doCheck = false; }}))" if package == "haskoin-store" else found


def build_store(data, commit):
    """Compiles a commit of the store and its Valkey from its flake."""
    if not re.fullmatch(r"[0-9a-f]{40}", commit):
        done = subprocess.run(["git", "-C", STORE_REPOSITORY, "rev-parse", "--verify", commit + "^{commit}"], capture_output=True, text=True)
        if done.returncode:
            sys.exit(f"{commit} is no commit of {STORE_REPOSITORY}: give its 40 digits")
        commit = done.stdout.strip()
    paths = {}
    for package in ("haskoin-store", "valkey"):
        print(f"compiling {package} of {commit[:7]}", flush=True)
        done = subprocess.run(["podman", "run", "--rm", "--memory", "26g", "--volume", f"{NIX_VOLUME}:/nix", NIX_IMAGE,
                               "nix", "--extra-experimental-features", "nix-command flakes", "build", "--accept-flake-config", "--impure", "--no-link", "--print-out-paths",
                               "--expr", nix_package(commit, package)], stdout=subprocess.PIPE, text=True)
        paths[package] = (done.stdout.split() or [""])[-1]
        if done.returncode or not paths[package].startswith("/nix/store/"):
            sys.exit(f"the build of {package} failed")
    return record_store(data, commit, paths)
