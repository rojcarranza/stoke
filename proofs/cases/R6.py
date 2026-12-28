"""Loads 50 edits and more with the shipped stoke, with a small Mac program as the app, and reads from stoke's log, the
runs of xcodebuild and the app itself when the app was rebuilt and relaunched. Every edit has the same object file, since
only the number of loads counts here."""

import os
import signal
from concurrent.futures import ThreadPoolExecutor

from hotapp import HotApp, Xcode, shows, style
from session import ScratchFolder

PARTS = 10  # so many files the watcher finds saved in one look, which is faster than one file after another


class Loads:
    def __init__(self, folder, xcode):
        os.makedirs(folder)
        self.hot = HotApp(folder, xcode, {f"Part{i}.swift": shows(f"Part{i}", "as built") for i in range(PARTS)})
        self.saves = 0
        self.expected = []
        code, said = self.hot.start()
        if code != 0:
            raise SystemExit(f"stoke start failed: {said}")
        self.launched()

    def launched(self):
        self.app, self.loaded = self.hot.app, 0

    def load(self, count):
        """Saves `count` edits, each once the earlier edits of its file are linked, so the watcher takes them one by one."""
        while count:
            if self.loaded:
                bundle = f"{self.hot.session}/drop/gen-{self.loaded}.bundle"
                self.hot.until(f"load {self.loaded}", lambda: os.path.exists(bundle))
            batch = min(count, PARTS)
            for i in range(batch):
                self.saves += 1
                self.hot.write(f"Part{i}.swift", shows(f"Part{i}", f"edit {self.saves}"))
            self.loaded, count = self.loaded + batch, count - batch
            self.expected += [f"load {self.loaded - batch + i + 1}" for i in range(batch)]

    def then(self, *events):
        """The log says that the last load was followed by these, and by no more loads or rebuilds before it."""
        self.expected += events
        names = {"compiling": "load {generation}", "building": "rebuild", "rebuild-failed": "failed", "ready": "ready"}

        def logged():
            return [names[e["event"]].format(**e) for e in self.hot.events()[1:] if e["event"] in names]

        self.hot.until(f"{self.expected[-1]}", lambda: len(logged()) >= len(self.expected))
        if logged() != self.expected:
            raise SystemExit(f"expected {self.expected}, got {logged()}")

    def runs(self, what, build, app=None):
        shown = self.hot.shown()
        if shown["build"] != build or (app and shown["pid"] != app):
            raise SystemExit(f"{what}: expected build {build} in process {app or 'of its own'}, got {shown}")

    def next_source(self, number):
        """A new stored property: refused as an edit, so only a rebuild brings it into the app."""
        path = self.hot.path("Style.swift")
        self.hot.write("Style.swift", style(number))
        code, said = self.hot.stoke("wait", path, "--no-rebuild")
        if code != 2:
            raise SystemExit(f"a stored property should answer 2, got {code}: {said}")


def a_failed_rebuild_is_tried_again(loads):
    loads.load(49)
    loads.next_source(2)
    loads.hot.next_build("script")
    loads.load(1)
    loads.then("rebuild", "failed")
    loads.runs("after a rebuild that failed", build=1, app=loads.app)
    loads.load(1)
    loads.then("rebuild", "ready")
    loads.runs("after a rebuild that worked", build=2)
    if loads.hot.app == loads.app:
        raise SystemExit("the app was not relaunched")
    # The count begins again with the new app.
    loads.launched()
    loads.load(3)
    loads.then()
    loads.hot.until("load 3", lambda: loads.hot.count("reloaded") == 54)


def a_relaunch_begins_the_count_again(loads):
    loads.load(5)
    loads.hot.until("load 5", lambda: loads.hot.count("reloaded") == 5)
    code, said = loads.hot.stoke("relaunch")
    if code != 0:
        raise SystemExit(f"stoke relaunch failed: {said}")
    loads.expected.append("ready")
    loads.launched()
    loads.load(49)
    loads.next_source(2)
    loads.load(1)
    loads.then("rebuild", "ready")
    loads.runs("after a rebuild that worked", build=2)


def the_watcher_ends_when_the_new_app_does_not_launch(loads):
    loads.load(49)
    loads.hot.next_launch("refused")
    loads.load(1)
    loads.then("rebuild", "failed")
    loads.hot.until("the watcher to end", lambda: loads.hot.watcher is None)


def an_app_that_ended_is_relaunched_too(loads):
    loads.load(49)
    loads.hot.until("load 49", lambda: loads.hot.count("reloaded") == 49)
    loads.next_source(2)
    os.kill(loads.app, signal.SIGKILL)
    loads.load(1)
    loads.then("rebuild", "ready")
    loads.runs("after a rebuild that worked", build=2)


def a_state_file_that_refuses_the_50th_load_puts_nothing_off(loads):
    loads.load(49)
    # The watcher answers this after it wrote 49 to state.json.
    loads.next_source(2)
    loads.hot.refuse("state.json")
    loads.hot.next_build("freed")
    loads.load(1)
    loads.then("rebuild", "ready")
    loads.runs("after a rebuild that worked", build=2)


def a_state_file_that_refuses_the_new_build_keeps_the_old_one(loads):
    loads.load(49)
    loads.next_source(2)
    loads.hot.refuse("state.json")
    loads.load(1)
    loads.then("rebuild", "failed")
    loads.runs("after a rebuild that could not be saved", build=1, app=loads.app)
    loads.hot.unlock()
    loads.load(1)
    loads.then("rebuild", "ready")
    loads.runs("after a rebuild that worked", build=2)


def a_pill_that_cannot_be_written_does_not_stop_the_relaunch(loads):
    loads.load(49)
    loads.next_source(2)
    loads.hot.refuse("session/control.json")
    loads.load(1)
    loads.then("rebuild", "ready")
    loads.runs("after a rebuild that worked", build=2)


def replay(numbered):
    number, case = numbered
    loads = Loads(f"{folder}/app{number}", xcode)
    try:
        case(loads)
    except SystemExit as failure:
        return f"{case.__name__}: {failure}"
    finally:
        loads.hot.close()


with ScratchFolder() as folder:
    os.makedirs(f"{folder}/xcode")
    xcode = Xcode(f"{folder}/xcode", fast_compile=True)
    cases = [
        a_failed_rebuild_is_tried_again, a_relaunch_begins_the_count_again,
        the_watcher_ends_when_the_new_app_does_not_launch, an_app_that_ended_is_relaunched_too,
        a_state_file_that_refuses_the_50th_load_puts_nothing_off,
        a_state_file_that_refuses_the_new_build_keeps_the_old_one,
        a_pill_that_cannot_be_written_does_not_stop_the_relaunch,
    ]
    with ThreadPoolExecutor() as pool:
        failures = [failure for failure in pool.map(replay, enumerate(cases)) if failure]
    if failures:
        raise SystemExit("\n".join(failures))
print("ok: the 50th load rebuilds the app, and relaunches it once the build worked")
