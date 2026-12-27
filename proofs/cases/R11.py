"""Answers each case of R11.txt with the shipped stoke, with a small Mac program as the app: which build the app runs
after each step, and which build an edit was compiled for. hotapp.py says how the program tells.

The words of a case, which proofs/cases/R11.lean reads too:
  start:<build>    `stoke start`, whose build ends as named. With `:elsewhere` after it, on a second simulator
  rebuild:<build>  an edit that reaches the reload limit, and the fresh rebuild after it
  relaunch         `stoke relaunch`
  edit             an edit, with `stoke wait`
  late-watcher     the watcher of the last `start:unwatched` begins
  end-app, end-stoke  the app or the watcher is killed
A build ends as hotapp.py's BUILDS say, or it works and the app is `uninstalled` or `refused` by the simulator, or
`crashes` as it starts. During the build `met` the late watcher begins. After the build `unwatched`, `stoke start` is
stopped once its app runs and before its watcher holds the lock.
The build numbered n is the nth that a case begins, and its source has a `Style` of n values.
"""

import hashlib
import json
import os
import signal
import subprocess
import sys
import threading
from concurrent.futures import ThreadPoolExecutor

from hotapp import EDITED_FOR, STOKE, HotApp, Xcode, shows, style
from session import ScratchFolder


class Case:
    def __init__(self, folder, xcode):
        os.makedirs(folder)
        self.hot = HotApp(folder, xcode)
        self.builds = self.edits = self.looks = 0
        self.saved = ""

    def begins(self, build, elsewhere=False):
        """Prepares the next build: its number, and how it ends."""
        self.builds += 1
        self.hot.unlock()
        self.hot.write("Style.swift", style(self.builds))
        if build in ["uninstalled", "refused", "crashes"]:
            self.hot.next_launch(build, elsewhere)
        elif build != "unwatched":
            self.hot.next_build(build)

    def save(self):
        self.edits += 1
        text = shows("Card", f"edit {self.edits} for {EDITED_FOR}")
        self.hot.write("Card.swift", text)
        self.saved = hashlib.sha256(text.encode()).hexdigest()
        return self.saved

    def edited_for(self, digest):
        """The build an edit was compiled for, as the app that loaded it says, or nothing when no app took it."""
        answers = [e for e in self.hot.events() if e.get("digest") == digest and e["event"] != "compiling"]
        if not answers:
            return ""
        loaded = answers[-1].get("runs", {}).get("card", "")
        begin = f"edit {self.edits} for "
        return f", edit for {loaded[len(begin):]}" if loaded.startswith(begin) else f", edit refused: {answers[-1]}"

    def edit(self):
        digest = self.save()
        self.hot.stoke("wait", self.hot.path("Card.swift"))
        # `start` begins the log anew, so once a `start` has failed `wait` answers at once: no app reported ready.
        if self.hot.watcher and self.hot.app:
            self.hot.until("the edit to have an answer", lambda: self.edited_for(digest))
        return self.edited_for(digest)

    def nears_the_limit(self):
        """The next load is the 50th. R6.py loads the 49 before it. Here the watcher begins again with their number."""
        path = f"{self.hot.root}/state.json"
        with open(path) as file:
            state = json.load(file)
        if state["generation"] >= 49:
            return
        os.kill(self.hot.watcher, signal.SIGTERM)
        self.hot.until("the watcher to end", lambda: not self.hot.watcher)
        with open(path, "w") as file:
            json.dump({**state, "generation": 49}, file)
        watching = self.hot.count("watching")
        # Not a child of this process: an ended child that nobody waited for still has its number. The shell in between
        # ends once the watcher watches, as `start` does.
        shell = subprocess.Popen(
            ["sh", "-c", '"$@" & cat', "sh", STOKE, "watch-session", "--from-disk", "--settings",
             self.hot.path(".stoke.json")],
            stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True,
            env={**os.environ, "DEVELOPER_DIR": self.hot.xcode.developer})
        self.hot.until("the watcher", lambda: self.hot.count("watching") > watching)
        shell.communicate()

    def rebuild(self, build):
        self.nears_the_limit()
        self.begins(build, elsewhere=self.hot.app_on(self.hot.elsewhere) is not None)
        ended = self.hot.count("rebuild-failed") + self.hot.count("watching")
        runs = self.hot.app
        digest = self.save()
        if runs:
            self.hot.until("the app to load the edit", lambda: self.edited_for(digest))
        self.hot.until("the rebuild to end", lambda: not self.hot.watcher or (
            self.hot.count("rebuild-failed") + self.hot.count("watching") > ended))
        # A watcher that gives up says so before it ends, so only its answer to one more save tells that it goes on.
        self.looks += 1
        unchanged = self.hot.count("unchanged")
        self.hot.write("Badge.swift", shows("Badge", "as built") + f"// look {self.looks}\n")
        self.hot.until("the watcher to go on or end", lambda: not self.hot.watcher or (
            self.hot.count("unchanged") > unchanged))
        self.hot.write("Badge.swift", shows("Badge", "as built"))
        return self.edited_for(digest)

    def start_met(self):
        """`stoke start`, and the late watcher begins once the build folder holds the new build."""
        start = threading.Thread(target=self.hot.start)
        start.start()
        self.hot.until("the build", lambda: os.path.exists(self.hot.path("met")))
        self.hot.late_watcher_begins()
        os.remove(self.hot.path("met"))
        start.join()
        # `start` began the log anew, so an answer to the last edit is from this start.
        return self.edited_for(self.saved)

    def step(self, word):
        """Takes one step, and says what stoke and the app are at after it."""
        name, build, simulator = (word.split(":") + ["", ""])[:3]
        edited = ""
        if name == "start":
            self.begins(build, elsewhere=simulator == "elsewhere")
            if build == "met":
                edited = self.start_met()
            elif build == "unwatched":
                self.hot.start_unwatched()
            else:
                code, said = self.hot.start(elsewhere=simulator == "elsewhere")
                # The spec has no such answer, so the case fails with stoke's own reason.
                if build == "works" and code != 0:
                    edited = f", start gave exit {code}: {' '.join(said.split())}"
        elif name == "rebuild":
            edited = self.rebuild(build)
        elif name == "relaunch":
            self.hot.stoke("relaunch")
        elif name == "edit":
            edited = self.edit()
        elif name == "late-watcher":
            self.hot.late_watcher_begins()
        else:
            pid = {"end-app": self.hot.app, "end-stoke": self.hot.watcher}[name]
            os.kill(pid, signal.SIGKILL)
            self.hot.until(f"{name}", lambda: pid not in [self.hot.app, self.hot.watcher])
        apps = len(self.hot.apps)
        app = f"app {self.hot.shown()['build']}" if apps == 1 else f"{apps} apps" if apps else "no app"
        return app + (", watched" if self.hot.watcher else "") + edited


def answer(numbered):
    number, words = numbered
    case = Case(f"{folder}/app{number}", xcode)
    try:
        return "; ".join(case.step(word) for word in words.split())
    except SystemExit as failure:
        return str(failure)
    finally:
        case.hot.close()


with ScratchFolder() as folder:
    os.makedirs(f"{folder}/xcode")
    xcode = Xcode(f"{folder}/xcode")
    with ThreadPoolExecutor(max_workers=min(12, 2 * os.cpu_count())) as pool:
        for said in pool.map(answer, enumerate(sys.stdin.read().splitlines())):
            print(said, flush=True)
