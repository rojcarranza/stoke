"""Edits that only a rebuild brings into the app, on the shipped stoke with a small Mac program as the app: `stoke wait`
has the watcher rebuild and relaunch it, and exits 0 only once the app itself says that it runs the edit. When the
rebuild fails, nobody can run it, or `wait` is out of time, the exit code says so."""

import os
import signal
import subprocess
import time

from hotapp import STOKE, HotApp, Xcode, shows, style
from session import ScratchFolder

with ScratchFolder() as folder:
    os.makedirs(f"{folder}/xcode")
    os.makedirs(f"{folder}/app")
    hot = HotApp(f"{folder}/app", Xcode(f"{folder}/xcode"))
    source, card = hot.path("Style.swift"), hot.path("Card.swift")
    environment = {**os.environ, "DEVELOPER_DIR": hot.xcode.developer}

    def begin(path, *options):
        return subprocess.Popen(
            [STOKE, "wait", path, *options, "--settings", hot.path(".stoke.json")], stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, env=environment)

    def end(waiting, what, exits, *says):
        said = waiting.communicate()[0]
        if waiting.returncode != exits or any(text not in said for text in says):
            raise SystemExit(f"{what}: expected exit {exits} with {says}, got exit {waiting.returncode}: {said}")

    def check(what, path, exits, *says, options=(), rebuilds=0):
        before = hot.count("building")
        end(begin(path, *options), what, exits, *says)
        if hot.count("building") - before != rebuilds:
            raise SystemExit(f"{what}: expected {rebuilds} rebuilds, got {hot.count('building') - before}")

    def runs(what, **expected):
        shown = hot.shown()
        if any(shown[name] != value for name, value in expected.items()):
            raise SystemExit(f"{what}: the app should run {expected}, and it runs {shown}")

    def held_build(what, *waits):
        """Begins these waits, and returns once the build they asked for is held."""
        hot.next_build("met")
        waiting = [begin(*wait) for wait in waits]
        hot.until(f"the build of {what}", lambda: os.path.exists(hot.path("met")))
        return waiting

    try:
        code, said = hot.start()
        if code != 0:
            raise SystemExit(f"stoke start failed: {said}")
        first = hot.app

        hot.write("Style.swift", style(2))
        check("a stored property with --no-rebuild", source, 2, "hint: run stoke start", options=["--no-rebuild"])
        runs("a stored property with --no-rebuild", build=1, pid=first)
        hot.write("Card.swift", shows("Card", "beside it"))
        check("a stored property", source, 0, "rebuilt: ", "stored property", rebuilds=1)
        runs("a stored property", build=2, card="beside it")
        if hot.app == first:
            raise SystemExit("the app was not relaunched")
        check("the edit saved with it", card, 0, "unchanged: ")
        check("the stored property, asked again", source, 0, "unchanged: ")

        extra = hot.path("Extra.swift")
        hot.write("Extra.swift", "struct Extra {}\n")
        check("a new file", extra, 0, "rebuilt: ", "not part of the hot build", rebuilds=1)
        hot.write("Card.swift", shows("Card", "\\(Extra.self)"))
        check("an edit that uses the new file", card, 0, "reloaded: ")
        runs("an edit that uses the new file", card="Extra")

        # The first rebuild leaves such a file out, as an Xcode project does that does not name it.
        os.makedirs(hot.path("Unlisted"))
        hot.write("Unlisted/Other.swift", "struct Other {}\n")
        check("a file that no build compiles", hot.path("Unlisted/Other.swift"), 2, "also after a rebuild",
              "add the file to the app's target", rebuilds=1)
        check("a file that is not there", hot.path("Mistyped.swift"), 2, "not part of the hot build")
        check("a file that is not Swift", hot.path(".stoke.json"), 2, "not part of the hot build")

        app = hot.app
        hot.write("Style.swift", style(3))
        hot.next_build("compile")
        check("an error in another file", source, 1, "Badge.swift:3:9: error: ", "fresh rebuild failed: ", rebuilds=1)
        hot.next_build("link")
        check("an app that does not link", source, 2, "error: the app does not link", "then run stoke wait again",
              rebuilds=1)
        runs("a rebuild that failed", build=2, pid=app)
        check("the same edit once the app builds", source, 0, "rebuilt: ", rebuilds=1)
        runs("the same edit once the app builds", build=3)

        app = hot.app
        hot.write("Card.swift", shows("Card", "unloadable \\(missing())"))
        check("an edit that does not load", card, 2, "load failed: ", "hint: run stoke start")
        runs("an edit that does not load", build=3, pid=app)
        hot.write("Card.swift", shows("Card", "as built"))
        check("a good edit after it", card, 0, "reloaded: ")

        hot.write("Style.swift", style(4))
        before = hot.count("building")
        late, *both = held_build("three waits", (source, "--timeout", "3"), (source,), (source,))
        end(late, "a wait that is out of time", 3, "no answer: ", "the rebuild goes on without this command")
        runs("while the build is held", build=3)
        os.remove(hot.path("met"))
        for waiting in both:
            end(waiting, "two waits for one edit", 0, "rebuilt: ")
        runs("two waits for one edit", build=4)
        if hot.count("building") != before + 1:
            raise SystemExit(f"three waits for one edit made {hot.count('building') - before} rebuilds")

        # Saved while the build runs, so that rebuild answers for the older text and `wait` for the newer one.
        hot.write("Style.swift", style(5))
        waiting, = held_build("an edit saved again", (source,))
        hot.write("Style.swift", style(6))
        os.remove(hot.path("met"))
        end(waiting, "an edit saved again while it was built", 0)
        runs("an edit saved again while it was built", build=6)

        hot.write("Style.swift", style(7))
        waiting, = held_build("a watcher that is killed", (source,))
        os.kill(hot.watcher, signal.SIGKILL)
        begun = time.time()
        end(waiting, "a watcher killed during the rebuild", 2, "stored property", "hint: run stoke start")
        os.remove(hot.path("met"))
        if time.time() - begun > 60:
            raise SystemExit("wait went on after the watcher was killed")
        check("no watcher", source, 2, "stored property", "run stoke start")
        code, said = hot.start()
        if code != 0:
            raise SystemExit(f"stoke start failed: {said}")

        hot.write("Style.swift", style(8))
        hot.next_launch("refused")
        check("an app that does not launch", source, 3, "fresh rebuild failed: ", "run stoke start", rebuilds=1)
    finally:
        hot.close()
print("ok: wait rebuilds and relaunches the app for an edit that cannot be loaded, and exits 0 once the app runs it")
