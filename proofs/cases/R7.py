"""Answers each case of R7.txt with the shipped stoke: its own watcher, `stop`, `start`, `relaunch` and `wait`, each
stopped before every file call on the watcher's two locks by steps.c. Xcode and the simulator are stand-ins.

A case is what `watcher.lock` holds first, then who goes next, in the words that proofs/cases/R7.lean reads too:
  missing, empty, past             no file, an empty one, or one with a past watcher's number
  w1, w2                           a watcher takes its next step
  stop1, start1, relaunch1, wait1  a command takes its next step
  half1                            `relaunch`, where a build that did not finish left its copy
  w1!                              the process is killed
  w1+                              the watcher starts a compiler that outlives it
The answer names what came of each step, and with a process's last one, what it concluded.
"""

import contextlib
import os
import re
import signal
import subprocess
import sys
import threading
from concurrent.futures import ThreadPoolExecutor

from developer import DeveloperSession
from session import STOKE, ScratchFolder

# Above the highest process number macOS gives out, so it is nobody's.
PAST = "999999"
LAST = "drops the guard"


class Actor:
    """One stoke process, which goes on only when told to."""

    def __init__(self, case, name):
        self.case, self.name, self.kind = case, name, name.rstrip("0123456789")
        said, say = os.pipe()
        go, self.go = os.pipe()
        for end in [say, go]:
            os.set_inheritable(end, True)
        command = {
            "w": ["watch-session", "--from-disk"], "half": ["relaunch"],
            "wait": ["wait", case.edited, "--timeout", "0"],
        }.get(self.kind, [self.kind])
        self.output = open(f"{case.hot.folder}/{name}.log", "w+")
        self.process = subprocess.Popen(
            [STOKE, *command, "--settings", case.hot.settings], pass_fds=[say, go], stdout=self.output,
            stderr=self.output,
            env={**case.hot.environment, "STEPS": f"{say},{go}", "DYLD_INSERT_LIBRARIES": os.environ["STEPS_LIBRARY"]})
        os.close(say)
        os.close(go)
        self.said = os.fdopen(said)
        self.over = False
        self.until_next()

    def until_next(self):
        """What the process says until it stands before its next step or has ended."""
        lines = []
        # A stoke that leaves out a step says nothing more, and a watcher never ends by itself.
        limit = threading.Timer(120, self.process.kill)
        limit.start()
        for line in self.said:
            if line.startswith("at "):
                break
            lines.append(line.rstrip("\n"))
            # Nothing it does after its look or its start is a step.
            if lines[-1] == LAST and self.kind == "w":
                break
        if limit.finished.is_set():
            raise SystemExit(f"{self.name} took no step for 120 s after: {', '.join(lines) or 'nothing'}")
        limit.cancel()
        return lines

    def step(self):
        if self.over:
            return "is over"
        # One that ended by itself is told below, by its output.
        with contextlib.suppress(BrokenPipeError):
            os.write(self.go, b"g")
        lines = self.until_next()
        if LAST in lines:
            self.over = True
            return f"{LAST}, {self.concludes(lines)}"
        return self.case.named(", ".join(lines)) or f"ends with {self.process.wait()}: {self.printed()}"

    def printed(self):
        self.output.seek(0)
        return self.output.read().replace("\n", " ")

    def concludes(self, lines):
        if self.kind == "w":
            # Only one watcher at a time writes the log, so while another runs, its `watching` says nothing of this one.
            self.case.hot.until(
                f"{self.name} to watch or end",
                lambda: self.process.poll() is not None or (not self.case.running and self.case.watched()))
            if self.process.poll() is None:
                self.case.running = self
                return "watches"
            refused = "another watcher already runs for this session" in self.printed()
            return "fails" if refused else f"fails: {self.printed()}"
        self.case.hot.until(f"{self.name} to end", lambda: self.process.poll() is not None)
        signalled = [line.removeprefix("signals ") for line in lines if line.startswith("signals ")]
        if self.kind == "wait":
            return "finds none" if "the watcher is not running" in self.printed() else "finds one"
        if self.kind == "half":
            return "finds one" if "a fresh rebuild is under way" in self.printed() else "finds none"
        return self.case.named(f"finds {signalled[0]}") if signalled else "finds none"

    def end(self):
        if self.process.poll() is None:
            self.process.send_signal(signal.SIGKILL)
        self.process.wait()
        self.over = True
        if self.case.running is self:
            self.case.running = None
            # So that the next watcher's `watching` is its own.
            open(self.case.hot.events_path, "w").close()
            self.case.hot.event("ready", sourceId="build-1", pid=self.case.hot.app.pid)
        return "ends"

    def compiles(self):
        """Has the watcher start a compiler, and waits until it runs."""
        hot, started = self.case.hot, f"{self.case.hot.folder}/compiling"
        # The folder's name in its command line is how the session finds it to end it.
        hot.on("compile", f': > "{started}"; exec perl -e "sleep 3600" "{started}"')
        hot.write("Card.swift", self.case.text.replace("0", "2"))
        hot.until("the compiler to start", lambda: os.path.exists(started))
        return "compiles"

    def close(self):
        self.end()
        self.said.close()
        self.output.close()
        os.close(self.go)


class Case:
    text = "struct Card {\n    func size() -> Int { 0 }\n}\n"

    def __init__(self, folder, words):
        os.makedirs(folder)
        self.hot = DeveloperSession(folder, {"Card.swift": self.text})
        # A command that found no watcher goes on to these. Neither may reach a second look.
        for step in ["build", "install"]:
            self.hot.on(step, "exit 1")
        self.edited = self.hot.write("Card.swift", self.text.replace("0", "1"))
        if words[0] != "missing":
            self.hot.write(f"{self.hot.root}/watcher.lock"[len(folder) + 1:], "" if words[0] == "empty" else f"{PAST}\n")
        if any(word.startswith("half") for word in words):
            os.makedirs(f"{self.hot.root}/kept-build")
        self.actors, self.running, self.words = {}, None, words[1:]

    def named(self, text):
        """The same text, with the name of each process in place of its number."""
        names = {str(actor.process.pid): name for name, actor in self.actors.items()} | {PAST: "past"}
        text = re.sub(r"\d+", lambda number: names.get(number[0], number[0]), text)
        return "reads nothing" if text == "reads " else text

    def watched(self):
        # `start` deletes the log.
        return os.path.exists(self.hot.events_path) and any(e["event"] == "watching" for e in self.hot.events())

    def answer(self):
        said = []
        for word in self.words:
            name = word.rstrip("!+")
            if name not in self.actors:
                self.actors[name] = Actor(self, name)
            actor = self.actors[name]
            said.append(actor.end() if word[-1] == "!" else actor.compiles() if word[-1] == "+" else actor.step())
        return "; ".join(said)

    def close(self):
        for actor in self.actors.values():
            actor.close()
        self.hot.close()


def answer(numbered):
    number, line = numbered
    case = Case(f"{folder}/{number}", line.split())
    try:
        return case.answer()
    except SystemExit as failure:
        raise SystemExit(f"case {number + 1}, {line}: {failure}")
    finally:
        case.close()


with ScratchFolder() as folder:
    with ThreadPoolExecutor(8) as pool:
        try:
            for said in pool.map(answer, enumerate(sys.stdin.read().splitlines())):
                print(said, flush=True)
        finally:
            # A case that waited in vain ends the run: each of the others may wait as long.
            pool.shutdown(wait=False, cancel_futures=True)
