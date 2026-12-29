"""Replays on the shipped stoke the orders of events that R3 speaks of: stoke's own `start`, `relaunch`, watcher and
fresh rebuild run, with developer.py in place of Xcode and the simulator. This script is the loader and the person who
edits: `wait` must answer 3 where the rule says so, and must not where the rule gives another answer."""

from developer import DeveloperSession
from session import ScratchFolder, digest

CARD = 'struct Card {\n    var title: String { "Card" }\n    var count = 0\n}\n'
BUILT = {"Card.swift": CARD, "Badge.swift": CARD.replace("Card", "Badge")}


def edited(title):
    return CARD.replace('"Card"', f'"{title}"')


class Replay:
    def __init__(self, session):
        self.session = session

    def check(self, what, exits, says, file="Card.swift", timeout=30):
        code, said = self.session.wait(f"{self.session.folder}/{file}", timeout)
        if code != exits or says not in said:
            raise SystemExit(f"{what}: expected exit {exits} with \"{says}\", got exit {code}: {said}")
        print(f"{what}: exit {code}, {said.splitlines()[0].replace(self.session.folder + '/', '')}")

    def run(self, command, works=True):
        if self.session.stoke(command) != works:
            raise SystemExit(f"stoke {command} should have {'worked' if works else 'failed'}")

    def save(self, text, until=None):
        """Saves the file and, when told, waits until the watcher has written this event about it."""
        self.session.write("Card.swift", text)
        if until:
            version = digest(text.encode())
            self.session.until(until, lambda: any(
                e["event"] == until and e.get("digest") == version for e in self.session.events()))


def edits_and_relaunches(replay):
    session = replay.session
    replay.run("start")
    replay.check("a file as the build has it", 0, "unchanged")

    replay.save(edited("First"))
    replay.check("an edit that the loader has yet to answer", 3, "no answer", timeout=1)
    session.load(1)
    replay.check("an edit that loaded", 0, "reloaded")

    replay.run("relaunch")
    replay.check("the same edit, saved before the relaunch", 3, "stale: ")
    replay.save(edited("First"))
    replay.check("that edit, saved again without a change", 3, "stale: ")
    replay.check("a file as built, after the relaunch", 0, "unchanged", "Badge.swift")
    replay.save(edited("Second"))
    session.load(1)
    replay.check("a new edit after the relaunch", 0, "reloaded")

    session.end_app()
    replay.check("the edit that loaded, once the app ended", 3, "stale: ")
    replay.check("a file as built, once the app ended", 3, "stale: ", "Badge.swift")
    replay.save(edited("Third"))
    replay.check("an edit saved after the app ended", 3, "stale: ")
    session.on("compile", "echo 'Card.swift:2:27: error: no such thing'; exit 1")
    replay.save(edited("Fourth"), until="failed")
    replay.check("an edit that does not compile, without an app", 1, ": error: ")
    replay.save(CARD.replace("count = 0", "count = 1"), until="rebuild")
    replay.check("an edit that needs a rebuild, without an app", 2, "rebuild needed")


def edits_around_a_start(replay):
    session = replay.session
    during = session.write("developer/during.swift", edited("During"))
    session.on("on_launch", f"cp '{during}' '{session.folder}/Card.swift'")
    replay.run("start")
    replay.check("an edit saved while the app launched", 3, "no answer", timeout=1)
    session.load(1)
    replay.check("that edit, once it loaded", 0, "reloaded")

    session.stop_watcher()
    replay.check("the edit that loaded, once the watcher stopped", 0, "reloaded")
    replay.save(edited("After"))
    replay.check("an edit saved once the watcher stopped", 3, "stale: ")
    replay.check("a file as built, once the watcher stopped", 0, "unchanged", "Badge.swift")

    session.on("on_launch", "")
    session.on("install", "exit 1")
    replay.run("start", works=False)
    replay.check("a start that could not install its build", 3, "stale: ")


def fresh_rebuild(replay, install, app_ends):
    session = replay.session
    go = f"{session.tools}/go"
    session.on("build", f"while [ ! -f '{go}' ]; do sleep 0.05; done")
    session.on("install", install)
    session.watch()
    replay.save(edited("Last"))
    session.load(50)
    session.until("the rebuild", lambda: session.last("building"))
    if app_ends:
        session.end_app()
    replay.check("a file as built, during the fresh rebuild", 3, "no answer", "Badge.swift", timeout=1)
    open(go, "w").close()


def fresh_rebuild_works(replay):
    fresh_rebuild(replay, install="", app_ends=True)
    replay.check("a file as built, after the fresh rebuild", 0, "unchanged", "Badge.swift")
    replay.check("the last edit, now part of the build", 0, "unchanged")
    replay.save(edited("Next"))
    replay.session.load(1)
    replay.check("an edit after the fresh rebuild", 0, "reloaded")


def fresh_rebuild_does_not_launch(replay):
    fresh_rebuild(replay, install="exit 1", app_ends=False)
    older = "stale: the app runs an older build"
    replay.check("a file as built, when the new app did not launch", 3, older, "Badge.swift")
    replay.check("the last edit, when the new app did not launch", 3, older)


# The 50th load sets off a fresh rebuild.
for replayed, loads in [
    (edits_and_relaunches, 0), (edits_around_a_start, 0), (fresh_rebuild_works, 49),
    (fresh_rebuild_does_not_launch, 49),
]:
    with ScratchFolder() as folder:
        session = DeveloperSession(folder, BUILT, generation=loads)
        try:
            replayed(Replay(session))
        finally:
            session.close()
