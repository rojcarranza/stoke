"""Runs the shipped stoke without a simulator: a session folder as `stoke start` leaves it, stoke's own watcher and
`stoke wait`, with a small Mac program as the app. Whoever uses it writes the loader's events."""

import hashlib
import json
import os
import shutil
import subprocess
import tempfile
import time

STOKE = os.environ["STOKE"]
SCHEME = "Replay"


def digest(data):
    return hashlib.sha256(data).hexdigest()


def save(path, text):
    """Renames the text into place whole: the watcher may look at any moment, and would refuse half a file."""
    with open(f"{path}.new", "w") as file:
        file.write(text)
    os.replace(f"{path}.new", path)


class Session:
    """`built` maps each file of the hot build to its text. `compile` holds what differs from a compiler that refuses
    everything. `generation` is the newest one that the app loaded. `environment` is stoke's, or None for this one."""

    environment = None

    def __init__(self, folder, built, compile={}, executable="", app=("/bin/sleep", "3600"), generation=0):
        self.folder = folder
        self.root = f"{folder}/.stoke/{SCHEME}"
        self.drop = f"{self.root}/session/drop"
        self.events_path = f"{self.root}/session/events.jsonl"
        for name in ["session/drop", "build", "built", "gen", "module-cache", "loader", "shots"]:
            os.makedirs(f"{self.root}/{name}")
        self.settings = f"{folder}/.stoke.json"
        names = ["scheme", "bundleId", "module", "compileCondition", "redrawNotification"]
        self.write(".stoke.json", json.dumps({name: SCHEME for name in names}))
        digests = {}
        for name, text in built.items():
            path = self.write(name, text)
            digests[path] = digest(text.encode())
            copy = f"{digest(path.encode())[:16]}-{os.path.basename(path)}"
            self.write(f".stoke/{SCHEME}/built/{copy}", text)
        self.state = {
            "settingsPath": self.settings, "device": "none", "appArguments": [], "sourceId": "build-1",
            "builtDigests": digests, "appPath": "", "executablePath": executable, "loaderPath": "",
            "generation": generation,
            "compile": {
                "swiftc": "/usr/bin/false", "arguments": [], "target": "", "sdk": "", "sources": sorted(digests),
                "moduleFolder": "", "frameworkPaths": [], **compile,
            },
        }
        self.write(f".stoke/{SCHEME}/state.json", json.dumps(self.state))
        self.app = subprocess.Popen(app)
        self.watcher = None
        self.event("ready", sourceId="build-1", pid=self.app.pid)

    def write(self, name, text):
        path = f"{self.folder}/{name}"
        save(path, text)
        return path

    def event(self, event, **fields):
        """Writes one line of the log, as the loader does."""
        with open(self.events_path, "a") as log:
            log.write(json.dumps({"event": event, "t": time.time(), **fields}) + "\n")

    def events(self):
        with open(self.events_path) as log:
            return [json.loads(line) for line in log]

    def watch(self, *options):
        before = len(self.events())
        with open(f"{self.root}/watcher.log", "w") as log:
            self.watcher = subprocess.Popen(
                [STOKE, "watch-session", *options, "--settings", self.settings], stdout=log, stderr=log,
                env=self.environment)
        self.until("the watcher to start", lambda: any(e["event"] == "watching" for e in self.events()[before:]))

    def until(self, what, happened, seconds=120):
        deadline = time.time() + seconds
        while not happened():
            if time.time() > deadline:
                raise SystemExit(f"waited {seconds} s for {what}")
            time.sleep(0.05)

    def wait(self, path, timeout=120, options=()):
        """What `stoke wait --no-rebuild` answers: its exit code and what it prints. No app here can be rebuilt, and with
        an edit that could be loaded or has failed `wait` answers the same without the option."""
        done = subprocess.run(
            [STOKE, "wait", path, "--no-rebuild", *options, "--timeout", str(timeout), "--settings", self.settings],
            capture_output=True, text=True, env=self.environment)
        return done.returncode, done.stdout + done.stderr

    def end_app(self):
        self.app.kill()
        self.app.wait()

    def close(self):
        for process in [self.watcher, self.app]:
            if process and process.poll() is None:
                process.kill()
                process.wait()


class ScratchFolder:
    """A new folder in the package's own build folder: under a system one, stoke and Python name its files
    differently, as /var and /private/var."""

    def __enter__(self):
        self.path = tempfile.mkdtemp(prefix="replay.", dir=os.path.realpath(".build"))
        return self.path

    def __exit__(self, *_):
        shutil.rmtree(self.path)
