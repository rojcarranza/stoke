"""Replays on the shipped stoke the orders of events that broke R1 in the spec, with a small Mac program as the app.
stoke checks, compiles, links and drops each edit itself. This script is the loader: it writes the answer, or none."""

import os
import subprocess

from session import ScratchFolder, Session

APP = """import Foundation

struct Card {
    var title: String { "Card" }
}

struct Badge {
    var title: String { "Badge" }
}

@main struct Replay {
    static func main() { while true { sleep(1) } }
}
"""


def run(*command):
    return subprocess.run(command, check=True, capture_output=True, text=True).stdout.strip()


def build(folder):
    """Builds the app as the hot build does: everything replaceable, private code importable, symbols exported."""
    source = f"{folder}/App.swift"
    with open(source, "w") as file:
        file.write(APP)
    swiftc = run("xcrun", "--find", "swiftc")
    sdk = run("xcrun", "--sdk", "macosx", "--show-sdk-path")
    target = f"{os.uname().machine}-apple-macosx14.0"
    flags = ["-target", target, "-sdk", sdk]
    run(swiftc, *flags, "-parse-as-library", "-module-name", "Replay", "-Xfrontend", "-enable-implicit-dynamic",
        "-Xfrontend", "-enable-private-imports", "-Xlinker", "-export_dynamic", "-emit-module", "-emit-module-path",
        f"{folder}/Replay.swiftmodule", "-emit-executable", source, "-o", f"{folder}/Replay")
    return {"swiftc": swiftc, "arguments": flags, "target": target, "sdk": sdk, "moduleFolder": folder}


with ScratchFolder() as folder:
    compile = build(folder)
    session = Session(folder, {"App.swift": APP}, compile, f"{folder}/Replay", app=[f"{folder}/Replay"])
    path = f"{folder}/App.swift"

    def check(what, exits, says, timeout=120):
        code, said = session.wait(path, timeout)
        if code != exits or says not in said:
            raise SystemExit(f"{what}: expected exit {exits} with \"{says}\", got exit {code}: {said}")

    def save(title, generation):
        """Saves an edit and returns its version once stoke has compiled, linked and dropped it."""
        session.write("App.swift", APP.replace('"Card"', f'"{title}"'))
        bundle = f"{session.drop}/gen-{generation}.bundle"

        def last(event):
            return [e for e in session.events() if e["event"] == event and e.get("generation") == generation][-1:]

        session.until(
            f"generation {generation}", lambda: os.path.exists(bundle) or last("failed") or last("rebuild")
            or session.events()[-1]["event"] == "unchanged")
        if not os.path.exists(bundle):
            raise SystemExit(f"stoke did not drop generation {generation}: {session.events()[-1]}")
        return last("compiling")[0]["digest"]

    def loader(event, version, generation, **fields):
        session.event(event, file=path, digest=version, generation=generation, **fields)

    try:
        session.watch()
        check("a file nobody edited", 0, "unchanged")

        first = save("First", 1)
        check("compiled and dropped, and the loader has not answered", 3, "no answer", timeout=2)
        loader("reloaded", first, 1)
        check("the loader confirmed it", 0, "reloaded")

        second = save("Second", 2)
        check("an older version's answer", 3, "no answer", timeout=2)
        loader("rebuild", second, 2, reason="the bundle did not load")
        check("the bundle did not load", 2, "the bundle did not load")

        save("First", 3)
        check("an older answer for the same text", 3, "no answer", timeout=2)
        loader("reloaded", first, 3)
        check("the loader confirmed the same text again", 0, "reloaded")

        built = save("Card", 4)
        check("the text as built, while the app runs an edit", 3, "no answer", timeout=2)
        loader("reloaded", built, 4)
        check("the loader confirmed the text as built", 0, "reloaded")

        session.write("App.swift", APP + "/* a comment with no end\n")
        check("a file that does not compile outside its bodies", 1, f"{path}:14:1: error: ")
        session.write("App.swift", APP)
        session.until("the text as built again", lambda: os.path.exists(f"{session.drop}/gen-5.bundle"))
        loader("reloaded", built, 5)
        check("the loader confirmed the text as built again", 0, "reloaded")

        session.event("ready", sourceId="build-0", pid=session.app.pid)
        check("an app of another build", 3, "older build")
        session.event("ready", sourceId="build-1", pid=session.app.pid)
        check("the session's own app", 0, "unchanged")

        session.end_app()
        check("the app ended, the file as built", 3, "the app ended")
        session.event("compiling", file=path, digest=built, generation=6)
        loader("reloaded", built, 6)
        check("the app ended after it loaded this version", 3, "the app ended")
    finally:
        session.close()
print("ok: stoke wait answers 0 only for what the loader confirmed or the app already runs")
