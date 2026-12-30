"""Answers each case of R9.txt or R10.txt, read from standard input, with the shipped stoke: `stoke wait --timeout 0`,
which looks once and says "no answer" where `wait` would keep waiting.

A case is `<how> <file> <app> <watcher> <saved> | <events>`, in the words that proofs/Rules/Wait.lean reads too:
  how      written: this script writes the log and holds the watcher's lock. Any other word is one of TRACES: stoke's
           own watcher runs, meets what the word says and writes the log, which must come out as the case says
  file     built: its text is as built, edited: it is not, outside: it was not part of the hot build, unreadable: it
           was, and is gone
  app      app-runs or app-ended: the app that last reported ready
  watcher  watcher-runs or watcher-stopped
  saved    saved-before or saved-after: before or after the watcher had read the files, whether or not that save
           changed the text. The answer must not depend on it. A file that is gone counts as saved-before
  events   the lines of events.jsonl about the session, this file or another one, a generation as a number. other-1 is
           the watcher starting to compile another file as generation 1, other that it had nothing to compile there,
           and other-reloaded-1, other-failed-1 or other-load-failed-1 what became of it. dropped-1 is no line: it says
           that generation 1, which has no answer in the log, has its bundle in drop/"""

import fcntl
import json
import os
import re
import shlex
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor

from developer import DeveloperSession
from session import SCHEME, ScratchFolder, Session, digest

CARD = "struct Card {\n    var title: String { \"Card\" }\n    var count = 0\n}\n"
TEXTS = {"built": CARD, "edited": CARD.replace('"Card"', '"Edited"')}
BUILDS = {"ready": "build-1", "ready-other-build": "build-0"}


def write_log(session, words, pid):
    """Writes the log that the words say, as the watcher and the loader do. A failed rebuild's reason is its place."""
    path, start, compiled, lines = f"{session.folder}/Card.swift", time.time(), {}, []
    for place, word in enumerate(words):
        event = {"t": start + place}
        name, *rest = word.replace("left-behind", "left_behind").split("-")
        if word in BUILDS:
            event |= {"event": "ready", "sourceId": BUILDS[word], "pid": pid}
        elif word in ["building", "watching", "rebuild-asked"]:
            event |= {"event": word}
        elif word == "rebuild-failed":
            event |= {"event": word, "reason": f"reason {place}"}
        elif name == "other":
            ended = {"reloaded": "reloaded", "failed": "failed", "load": "rebuild"}
            event |= {"file": f"{session.folder}/Badge.swift", "digest": digest(b"")}
            event |= {"event": ended.get(rest[0], "compiling"), "generation": int(rest[-1])} if rest else {
                "event": "unchanged"}
        else:
            event["file"] = path
            if name in ["compiling", "unchanged", "refused", "left_behind"]:
                event |= {"event": name.replace("_", "-"), "digest": digest(TEXTS[rest[0]].encode())}
                if name == "refused":
                    event |= {"event": "rebuild", "reason": "a stored property changed"}
            if rest[-1].isdigit():
                event["generation"] = int(rest[-1])
                compiled.setdefault(rest[-1], event.get("digest"))
                event["digest"] = compiled[rest[-1]]
                if name != "compiling":
                    event["event"] = "rebuild" if name == "load" else name
                if name == "failed":
                    event["errors"] = [f"{path}:1:1: error: it does not compile"]
        lines.append(json.dumps(event))
    with open(session.events_path, "w") as log:
        log.write("".join(f"{line}\n" for line in lines))
    return start


def read_log(session, path, versions):
    """The words for the log, as far as it is about the session or this file, and each line's reason."""
    with open(f"{session.root}/state.json") as state:
        build = json.load(state)["sourceId"]
    words, reasons = [], []
    for event in session.events():
        name, version, number = event["event"], versions.get(event.get("digest")), event.get("generation")
        if event.get("file") not in [None, path]:
            if name == "left-behind":
                continue
            ended = {"compiling": "", "reloaded": "reloaded-", "failed": "failed-", "rebuild": "load-failed-"}
            name = "other" if number is None else f"other-{ended[name]}{number}"
        elif name == "ready":
            name = "ready" if event["sourceId"] == build else "ready-other-build"
        elif name == "rebuild" and number is None:
            name = f"refused-{version}"
        elif name in ["unchanged", "left-behind"]:
            name = f"{name}-{version}"
        elif name == "compiling":
            name = f"compiling-{version}-{number}"
        elif name in ["reloaded", "failed", "rebuild"]:
            name = f"{'load-failed' if name == 'rebuild' else name}-{number}"
        words.append(name)
        reasons.append(event.get("reason"))
    # The last word with each number: after a compile that failed, the next one takes its number.
    last = {word.split("-")[-1]: word for word in words}
    for number, word in last.items():
        if re.fullmatch(r"compiling-.*|other-\d+", word) and os.path.exists(f"{session.drop}/gen-{number}.bundle"):
            words.append(f"dropped-{number}")
    return words, reasons


def at_the_timeout(session, path, said, asked):
    """What `wait` says of a version with no answer. The compile it names is the one the log began last, and the seconds
    are those since then."""
    if "has not loaded it yet" in said:
        return ", compiled and not loaded"
    own = re.search(r"is still compiling: its compile began (\d+) s ago", said)
    earlier = re.search(r"waits for the compile of (.+), which began (\d+) s ago", said)
    if not own and not earlier:
        return ""
    began = [event for event in session.events() if event["event"] == "compiling"][-1]
    file, seconds = (path, own[1]) if own else (earlier[1].replace("its earlier save", path), earlier[2])
    least, most = (max(0, int(moment - began["t"])) for moment in [asked, time.time()])
    if file != began["file"] or not least <= int(seconds) <= most:
        return f", names the compile of {file} for {seconds} s"
    return ", still compiling" if own else ", waits for a compile"


def answer(session, path, reasons):
    asked = time.time()
    code, said = session.wait(path, timeout=0)
    first = said.split(":")[0]
    found = {
        (0, "reloaded"): "exit 0, reloaded", (0, "unchanged"): "exit 0, unchanged", (2, "rebuild needed"): "exit 2",
        (3, "stale"): "exit 3", (3, "no answer"): "waits",
    }.get((code, first), "exit 1" if code == 1 and ": error: " in said else f"exit {code}: {said!r}")
    unanswered = at_the_timeout(session, path, said, asked)
    if "fresh rebuild failed: " not in said:
        return found + unanswered
    why = said.split("fresh rebuild failed: ")[1].split("\nhint: ")[0]
    if why == "the watcher stopped before the rebuild finished":
        return f"{found}, fresh rebuild failed as the watcher stopped{unanswered}"
    # The last one with these words, since the same failure may come twice.
    places = [place for place, reason in enumerate(reasons) if reason == why]
    return f"{found}, fresh rebuild failed for reason {places[-1] if places else repr(why)}{unanswered}"


# What the watcher meets. The app has loaded 49 generations when a fresh rebuild is to come: the next edit is the 50th.
TRACES = {
    "loads": {}, "refused": {}, "same-code": {}, "left-behind": {},
    "still-compiles": {"compile": "while :; do sleep 1; done"},
    # The edit is saved while the compile of an earlier save, of this file or of another one, goes on.
    "saved-again": {"compile": "while :; do sleep 1; done"},
    "saved-behind": {"compile": "while :; do sleep 1; done"},
    "does-not-compile": {"compile": "echo 'Card.swift:2:27: error: no such thing'; exit 1"},
    # The edit adds an import and does not compile, so it is tried again once another file's edit compiles. By then a
    # third file is saved, and its compile comes first and never ends.
    "tried-later": {"compile": "echo 'Card.swift:3:27: error: no such thing'; exit 1"},
    "build-fails": {"build": "exit 65"},
    "install-fails": {"install": "exit 1"},
    "launch-fails": {"on_launch": "exit 1"},
    # Nothing can remove a file or folder with this flag, so the copy cannot be made, or not be put back.
    "copy-fails": {},
    "restore-fails": {"build": 'chflags uchg "$derived"; exit 65'},
    "watcher-killed": {"build": "while :; do sleep 1; done"},
    # The first rebuild fails, and the next load sets off one that never ends.
    "tries-again": {"build": '[ -f "$0.failed" ] || { : > "$0.failed"; exit 65; }; while :; do sleep 1; done'},
}
TAKEN_UP = {
    "loads": "compiling", "still-compiles": "compiling", "saved-again": "compiling", "saved-behind": "compiling",
    "refused": "rebuild", "same-code": "unchanged", "does-not-compile": "failed", "tried-later": "failed"}
REBUILDS = [
    "build-fails", "install-fails", "launch-fails", "copy-fails", "restore-fails", "watcher-killed", "tries-again"]
EDITS = {
    "refused": CARD.replace("count = 0", "count = 1"),
    "same-code": CARD.replace("    var count", "    // A comment.\n    var count"),
    "tried-later": f"import Added\n{TEXTS['edited']}",
}


def trace(folder, how, file, app, watcher, saved):
    """Lets the shipped watcher write the log, and gives the case as it came out and what `wait` answers."""
    built = {f"{name}.swift": CARD.replace("Card", name) for name in ["Badge", "Card", "Footer"]}
    session = DeveloperSession(folder, built, generation=49 if how in REBUILDS else 0)
    outside = session.write("Outside.swift", "struct Outside {}\n")
    unedited = f"{folder}/Badge.swift"
    path = {"built": unedited, "unreadable": unedited, "edited": f"{folder}/Card.swift", "outside": outside}[file]
    if how == "saved-again":
        path = f"{folder}/Card.swift"
    edited = EDITS.get(how, TEXTS["edited"])
    versions = {digest(edited.encode()): "edited", **{digest(text.encode()): "built" for text in built.values()}}
    try:
        for step, shell in TRACES[how].items():
            session.on(step, shell)
        if how == "copy-fails":
            subprocess.run(["chflags", "uchg", session.write(f".stoke/{SCHEME}/kept-build.partial", "")], check=True)
        if how == "left-behind":
            session.write("Card.swift", edited)
            session.watch("--from-disk")
            if saved == "saved-after":
                session.write("Card.swift", edited)
                # Taken up after Card.swift, so by then the watcher has seen that save too.
                session.write("Footer.swift", built["Footer.swift"].replace('"Footer"', '"Edited"'))
                session.until("the watcher to go on", lambda: session.last("compiling"))
        else:
            session.watch()
            if how == "saved-behind":
                session.write("Badge.swift", built["Badge.swift"].replace('"Badge"', '"Edited"'))
                session.until("its compile", lambda: session.last("compiling"))
            session.write("Card.swift", edited)
        if how in REBUILDS:
            session.load(50)
            session.until("the rebuild", lambda: session.last("building"))
            if how == "watcher-killed":
                session.stop_watcher()
            session.until("the rebuild to end", lambda: how == "watcher-killed" or session.last("rebuild-failed"))
            if how in ["install-fails", "launch-fails", "restore-fails"]:
                session.watcher.wait(60)
            if how == "tries-again":
                session.write("Footer.swift", built["Footer.swift"].replace('"Footer"', '"Edited"'))
                session.load(51)
                session.until("the next rebuild", lambda: session.events()[-1]["event"] == "building")
        elif how != "left-behind":
            session.until("the watcher to take the edit up", lambda: session.last(TAKEN_UP[how]))
            if how == "saved-again":
                session.write("Card.swift", built["Card.swift"])
            if how == "loads":
                session.until("the bundle", lambda: os.path.exists(f"{session.drop}/gen-1.bundle"))
            if how == "tried-later":
                go = f"{folder}/go"
                session.on("compile", 'case "$*" in *gen-2*) while :; do sleep 1; done ;; esac\n'
                           f"while [ ! -f {shlex.quote(go)} ]; do sleep 0.05; done")
                for name in ["Footer", "Badge"]:
                    session.write(f"{name}.swift", built[f"{name}.swift"].replace(f'"{name}"', '"Edited"'))
                    if name == "Footer":
                        session.until("its compile", lambda: session.last("compiling")["file"].endswith("Footer.swift"))
                session.write("go", "")
                session.until("the third file", lambda: session.last("compiling")["file"].endswith("Badge.swift"))
        if file == "unreadable":
            os.remove(path)
        if app == "app-ended":
            session.end_app()
        if watcher == "watcher-stopped":
            session.stop_watcher()
        words, reasons = read_log(session, path, versions)
        gone = not os.path.exists(path)
        found = [
            how, file if gone or file == "outside" else versions[digest(open(path, "rb").read())],
            "app-runs" if session.app.poll() is None else "app-ended",
            "watcher-runs" if session.watcher.poll() is None else "watcher-stopped",
            "saved-before" if gone or os.stat(path).st_mtime <= session.last("watching")["t"] else "saved-after"]
        return f"{' '.join(found)} | {' '.join(words)}", answer(session, path, reasons)
    finally:
        session.close()


class Written:
    """One session folder and its app, in which one log after another is written."""

    def __init__(self, folder):
        self.session = Session(folder, {"Card.swift": CARD})
        self.session.write("Outside.swift", "struct Outside {}\n")
        ended = subprocess.Popen(["/usr/bin/true"])
        ended.wait()
        self.pids = {"app-runs": self.session.app.pid, "app-ended": ended.pid}
        # A watcher that runs is, for `wait`, a lock that another process holds on this file and a number in it.
        self.lock = open(f"{self.session.root}/watcher.lock", "w")
        print(os.getpid(), file=self.lock, flush=True)

    def answer(self, file, app, watcher, saved, words):
        for name in os.listdir(self.session.drop):
            os.remove(f"{self.session.drop}/{name}")
        for word in words:
            if word.startswith("dropped-"):
                self.session.write(f".stoke/{SCHEME}/session/drop/gen-{word.split('-')[1]}.bundle", "")
        words = [word for word in words if not word.startswith("dropped-")]
        start = write_log(self.session, words, self.pids[app])
        path = self.session.write("Card.swift", TEXTS.get(file, CARD))
        moment = start - 10 if saved == "saved-before" else start + len(words) + 10
        os.utime(path, (moment, moment))
        if file == "unreadable":
            os.remove(path)
        fcntl.flock(self.lock, fcntl.LOCK_EX if watcher == "watcher-runs" else fcntl.LOCK_UN)
        reasons = [f"reason {place}" if word == "rebuild-failed" else None for place, word in enumerate(words)]
        return answer(self.session, f"{self.session.folder}/Outside.swift" if file == "outside" else path, reasons)


cases = [line.split(" | ") for line in sys.stdin.read().splitlines()]
answers = [""] * len(cases)


def answer_written(numbers):
    with ScratchFolder() as folder:
        written = Written(folder)
        try:
            for number in numbers:
                _, *found = cases[number][0].split()
                answers[number] = written.answer(*found, cases[number][1].split())
        finally:
            written.session.close()


def answer_trace(number):
    with ScratchFolder() as folder:
        found, said = trace(folder, *cases[number][0].split())
    asked = " | ".join(cases[number])
    answers[number] = said if found == asked else f"stoke came to: {found}"


WORKERS = 4
written = [number for number, case in enumerate(cases) if case[0].startswith("written ")]
traced = [number for number in range(len(cases)) if number not in written]
with ThreadPoolExecutor(WORKERS) as pool:
    done = [pool.submit(answer_written, written[worker::WORKERS]) for worker in range(WORKERS)]
    done += [pool.submit(answer_trace, number) for number in traced]
    for each in done:
        each.result()
print("\n".join(answers))
