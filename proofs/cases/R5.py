"""Replays when new code loads: only two frames after the app was asked to take its screen down.

The loader is stoke's own source, compiled as it ships into a small Mac program, frames.m, that draws a frame when it is
told to. Every order of up to LENGTH of the steps below runs on it, and each must keep the rule. The last cases run the
shipped `stoke start` and `stoke relaunch`, with small scripts in place of Xcode and the simulator, and look at the
loader and the notification that they launch the app with.
"""

import itertools
import json
import os
import shlex
import subprocess
from concurrent.futures import ThreadPoolExecutor

from developer import DeveloperSession
from session import SCHEME, ScratchFolder, save

APP = os.environ["FRAMES_APP"]
LENGTH = 5
# drop: an edit's bundle arrives. broken: one that does not open. activate: the app comes to the front again. frame: the
# screen draws.
STEPS = ["drop", "broken", "activate", "frame"]
# dyld gets slower with each bundle an app holds, so an app replays this many orders.
SHARE = 100
# The order that broke the spec: a bundle arrives between the two frames that another one waits for.
BROKEN = ("drop", "frame", "drop", "frame", "frame")


class App:
    def __init__(self, folder):
        self.session = f"{folder}/session"
        self.drop = f"{self.session}/drop"
        os.makedirs(self.drop)
        self.folder = folder
        # A new file in the session folder would wake the loader.
        open(f"{self.session}/events.jsonl", "w").close()
        self.newest = 0
        self.process = subprocess.Popen(
            [f"{APP}/Frames"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1,
            env={**os.environ, "STOKE_SESSION": self.session, "STOKE_REDRAW_NOTIFICATION": "redraw"})
        self.trace = []

    def until(self, ends):
        while True:
            line = self.process.stdout.readline().strip()
            if not line:
                raise SystemExit(f"the app ended after {self.trace[-20:]}")
            if line.startswith("looked") or line.startswith("did"):
                if ends(line):
                    return
            else:
                self.trace.append(line)

    def put(self, broken=False):
        """Hands over a bundle as the watcher does."""
        self.newest += 1
        name = f"gen-{self.newest}"
        save(f"{self.drop}/{name}.json", json.dumps({"file": "/Card.swift", "digest": name, "views": ["Card"]}))
        waiting = f"{self.folder}/{name}"
        if broken:
            save(waiting, "no bundle")
        else:
            os.link(f"{APP}/edit.bundle", waiting)
        os.rename(waiting, f"{self.drop}/{name}.bundle")
        return f"{name}.bundle"

    def do(self, step):
        if step in ["drop", "broken"]:
            name = self.put(step == "broken")
            self.until(lambda line: name in line.split())
        else:
            self.process.stdin.write(f"{step}\n")
            self.until(lambda line: line == f"did {step}")

    def close(self):
        self.process.stdin.close()
        self.process.wait()


def judge(order, trace, first, newest):
    """Refuses a trace that loads new code at another moment than the rule says, or not every bundle once and in turn."""
    asked, frames, opened = None, 0, []
    for line in trace:
        if line in ["unload", "load"]:
            asked, frames = line, 0
        elif line == "frame":
            frames += 1
        elif line.startswith("open "):
            opened.append(line.split()[1])
            if asked != "unload" or frames < 2:
                raise SystemExit(f"{order}: {line} came {frames} frames after the app was asked to {asked}: {trace}")
    if opened != [f"gen-{number}.bundle" for number in range(first + 1, newest + 1)]:
        raise SystemExit(f"{order}: the app opened {opened} of the bundles after {first} up to {newest}")


def replay(folder, orders):
    app = App(folder)
    try:
        # The bundle that is there before the scene is active.
        app.put()
        app.do("activate")
        first = 0
        for order in orders:
            for step in order:
                app.do(step)
            # Two rounds of four frames each end whatever the order began.
            for _ in range(8):
                app.do("frame")
            judge(order, app.trace, first, app.newest)
            first, app.trace = app.newest, []
        with open(f"{app.session}/events.jsonl") as log:
            answers = [e["generation"] for e in map(json.loads, log) if e["event"] in ["reloaded", "rebuild"]]
        assert answers == list(range(1, app.newest + 1)), answers
    finally:
        app.close()


def launches(folder):
    """Whichever stoke built the session, the app is launched with this stoke's loader and with a name it can ask by."""
    session = DeveloperSession(folder, {"Card.swift": "let card = 0\n"})
    try:
        asked = '"$SIMCTL_CHILD_STOKE_REDRAW_NOTIFICATION:$SIMCTL_CHILD_DYLD_INSERT_LIBRARIES"'
        session.on("on_launch", f"echo {asked} >> {shlex.quote(folder)}/launched")

        def launched():
            try:
                with open(f"{folder}/launched") as file:
                    return [line.split(":") for line in file.read().splitlines()]
            except FileNotFoundError:
                return []

        def name(redraw):
            names = ["scheme", "bundleId", "module", "compileCondition"]
            session.write(".stoke.json", json.dumps({**{key: SCHEME for key in names}, "redrawNotification": redraw}))

        assert session.stoke("start"), "start failed"
        [[asks, own]] = launched()
        assert asks == SCHEME, asks
        for file in ["StokeLoader.m", "StokeTree.m"]:
            with open(f"Sources/stoke/Loader/{file}") as source, open(f"{os.path.dirname(own)}/{file}") as compiled:
                assert source.read() == compiled.read(), f"start compiled another {file}"

        # The session of an older stoke, whose loader is another file.
        with open(f"{session.root}/state.json") as file:
            state = json.load(file)
        session.write(
            f".stoke/{SCHEME}/state.json",
            json.dumps({**state, "loaderPath": session.write(f".stoke/{SCHEME}/loader/StokeLoader-older.dylib", "")}))
        assert session.stoke("relaunch"), "relaunch failed"
        assert launched()[1:] == [[SCHEME, own]], f"relaunch after an older stoke launched {launched()[1:]}, not {own}"

        for command in ["start", "relaunch"]:
            name("")
            assert not session.stoke(command), f"{command} worked with settings that name no redraw notification"
            assert len(launched()) == 2, f"{command} launched an app that nobody can ask: {launched()}"
            name(SCHEME)
    finally:
        session.close()


orders = [BROKEN, *(order for length in range(1, LENGTH + 1) for order in itertools.product(STEPS, repeat=length))]
shares = [orders[start:start + SHARE] for start in range(0, len(orders), SHARE)]
with ScratchFolder() as folder:
    with ThreadPoolExecutor(4) as pool:
        last = pool.submit(launches, f"{folder}/launches")
        list(pool.map(lambda share: replay(f"{folder}/{share[0]}", share[1]), enumerate(shares)))
        last.result()
print(f"{len(orders)} orders of steps, and the launches of start and relaunch, load new code only after the screen is down")
