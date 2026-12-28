"""Starts the shipped stoke on one simulator and then on another, with a small Mac program as the app on each: only the
app of the last start loads edits and answers `stoke wait`, and an app of another working copy stays. R1.sh runs it."""

import os
import signal
import subprocess

from hotapp import EDITED_FOR, NAME, HotApp, Xcode, shows, style
from session import ScratchFolder

with ScratchFolder() as folder:
    os.makedirs(f"{folder}/xcode")
    xcode = Xcode(f"{folder}/xcode")
    hot, other = HotApp(f"{folder}/app", xcode), HotApp(f"{folder}/other", xcode)
    card = hot.path("Card.swift")

    def start(what, works=True, elsewhere=False):
        code, said = hot.start(elsewhere)
        if (code == 0) != works:
            raise SystemExit(f"{what}: stoke start gave exit {code}: {said.strip()}")

    def check(what, exits, says, timeout="120"):
        code, said = hot.stoke("wait", card, "--timeout", timeout)
        if code != exits or says not in said:
            raise SystemExit(f"{what}: expected exit {exits} with \"{says}\", got exit {code}: {said.strip()}")

    def loaded(what, generation, build):
        """One app took the generation, and it was made from the build the edit was compiled for."""
        runs = [e["runs"] for e in hot.events() if e["event"] == "reloaded" and e["generation"] == generation]
        if [(run["build"], run["card"]) for run in runs] != [(build, f"{what} for {build}")]:
            raise SystemExit(f"{what}: expected one app of build {build} to load it, got {runs}")

    try:
        other.start()
        others = other.apps
        start("the first simulator")
        first = hot.app
        hot.write("Card.swift", shows("Card", f"one for {EDITED_FOR}"))
        check("an edit on the first simulator", 0, "reloaded")
        loaded("one", 1, build=1)

        # It empties the log, so the next start cannot read there which app the first simulator runs.
        hot.write("Style.swift", style(2))
        hot.next_build("compile")
        start("a build for the second simulator that fails", works=False, elsewhere=True)
        if hot.apps != [first]:
            raise SystemExit(f"a build that failed should leave the first app, {first}, and {hot.apps} run")

        start("the second simulator", elsewhere=True)
        second = hot.app_on(hot.elsewhere)
        if hot.apps != [second]:
            raise SystemExit(f"only the app on the second simulator, {second}, should run, and {hot.apps} do")

        # Only another app could answer now.
        os.kill(second, signal.SIGSTOP)
        hot.write("Card.swift", shows("Card", f"two for {EDITED_FOR}"))
        hot.until("the edit", lambda: os.path.exists(f"{hot.session}/drop/gen-1.bundle"))
        check("an edit that the app on the second simulator has not loaded", 3, "no answer", timeout="2")
        os.kill(second, signal.SIGCONT)
        check("an edit that the app on the second simulator loaded", 0, "reloaded")
        loaded("two", 1, build=2)

        # The first app still runs when a start was stopped after it wrote state.json, or was stoke 0.2.1's.
        first = subprocess.Popen(
            [f"{hot.folder}/installed/{NAME}.app/{NAME}"], env={**os.environ, "STOKE_SESSION": hot.session})
        code, said = hot.stoke("relaunch")
        left = first.poll() is None
        first.kill()
        if code != 0 or left:
            still = "still runs" if left else "ended"
            raise SystemExit(f"stoke relaunch should end the first app, which {still}; exit {code}: {said.strip()}")

        if len(others) != 1 or other.apps != others:
            raise SystemExit(f"the other working copy's app, {others}, should still run, and {other.apps} do")
    finally:
        hot.close()
        other.close()
print("ok: after a start on another simulator, only the new app loads edits and answers stoke wait")
