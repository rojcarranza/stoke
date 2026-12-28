"""Replays edits that do not compile, link or load on the shipped stoke, with a small Mac program as the app. After each
one the app says what it runs: the last good code, in the same process. A disk that refuses the pill's file or
state.json changes no answer."""

import os
import signal

from hotapp import FILES, HotApp, Xcode, shows
from session import ScratchFolder

BROKEN = "broken \\(nothing)"
UNLOADABLE = "unloadable \\(missing())"

with ScratchFolder() as folder:
    os.makedirs(f"{folder}/xcode")
    os.makedirs(f"{folder}/app")
    hot = HotApp(f"{folder}/app", Xcode(f"{folder}/xcode"))
    card, badge = hot.path("Card.swift"), hot.path("Badge.swift")

    def save(text, name="Card"):
        hot.write(f"{name}.swift", shows(name, text))

    def check(what, exits, says, path=card, timeout="120"):
        code, said = hot.stoke("wait", path, "--no-rebuild", "--timeout", timeout)
        if code != exits or says not in said:
            raise SystemExit(f"{what}: expected exit {exits} with \"{says}\", got exit {code}: {said}")

    def runs(what, **expected):
        shown = hot.shown()
        for name, value in {**expected, "pid": pid}.items():
            if shown[name] != value:
                raise SystemExit(f"{what}: the app should run {name} {value!r}, and it runs {shown}")

    def dropped(generation):
        bundle = f"{hot.session}/drop/gen-{generation}.bundle"
        hot.until(f"generation {generation}", lambda: os.path.exists(bundle))

    not_loaded = "load failed: "
    not_compiled = f"{card}:3:19: error: "

    try:
        code, said = hot.start()
        if code != 0:
            raise SystemExit(f"stoke start failed: {said}")
        pid = hot.app
        runs("after start", card="as built", badge="as built", loads=0)

        # The order that broke the spec: the first edit since the launch, and its bundle does not load.
        save(UNLOADABLE)
        check("an edit that does not load", 2, not_loaded)
        runs("an edit that does not load", card="as built", loads=1)
        save(BROKEN)
        check("an edit that does not compile", 1, not_compiled)
        runs("an edit that does not compile", card="as built", loads=1)
        # No compile reads the file outside its changed bodies, so this answer is the edit check's own.
        hot.write("Card.swift", shows("Card", "unclosed").rstrip().removesuffix("}"))
        check("a file without its last brace", 1, "error: expected '}' to end")
        runs("a file without its last brace", card="as built", loads=1)

        # The next generation takes the number of the one that did not compile.
        save("one")
        check("a good edit", 0, "reloaded")
        runs("a good edit", card="one", loads=2)
        save(BROKEN)
        check("the same text that did not compile", 1, not_compiled)
        runs("the same text that did not compile", card="one", loads=2)
        save("two", "Badge")
        check("a good edit of another file", 0, "reloaded", path=badge)
        check("the file that does not compile, after another file loaded", 1, not_compiled)
        runs("a good edit of another file", card="one", badge="two", loads=3)
        save(UNLOADABLE)
        check("the same text that did not load", 2, not_loaded)
        check("the other file", 0, "reloaded", path=badge)
        runs("the same text that did not load", card="one", badge="two", loads=4)

        # Both bundles wait until the app goes on, so the loader takes them in one round.
        os.kill(pid, signal.SIGSTOP)
        save("three")
        dropped(5)
        save(UNLOADABLE)
        dropped(6)
        check("the loader has not answered", 3, "no answer", timeout="1")
        os.kill(pid, signal.SIGCONT)
        check("a good bundle and one that does not load", 2, not_loaded)
        runs("a good bundle and one that does not load", card="three", badge="two", loads=6)

        products = f"{hot.root}/build/Build/Products"
        os.rename(products, f"{products}.away")
        save("unlinked")
        check("an edit that does not link", 2, "link failed: ")
        os.rename(f"{products}.away", products)
        runs("an edit that does not link", card="three", loads=6)
        save("four")
        check("a good edit after all of these", 0, "reloaded")
        runs("a good edit after all of these", card="four", badge="two", loads=7)

        # `wait` may answer before the watcher tries to write the refused file. The watcher takes one edit at a time, so
        # each file is asked about again once the other one has its answer.
        style, no_pill = hot.path("Style.swift"), "without the pill's file"
        hot.refuse("session/control.json")
        save(BROKEN)
        check(f"an edit that does not compile, {no_pill}", 1, not_compiled)
        hot.write("Style.swift", FILES["Style.swift"].replace("value0", "other"))
        check(f"a stored property, {no_pill}", 2, "stored property", path=style)
        check(f"the edit that does not compile, asked again {no_pill}", 1, not_compiled)
        save("four")
        check(f"a good edit {no_pill}", 0, "reloaded")
        check(f"the stored property, asked again {no_pill}", 2, "stored property", path=style)
        hot.write("Style.swift", FILES["Style.swift"])
        check(f"the file as built, {no_pill}", 0, "unchanged", path=style)
        runs(f"all of these {no_pill}", card="four", badge="two", loads=8)
        hot.unlock()
        hot.refuse("state.json")
        save("five")
        check("a good edit that state.json does not count", 0, "reloaded")
        check("the file as built, asked again", 0, "unchanged", path=style)
        runs("a good edit that state.json does not count", card="five", loads=9)
        hot.unlock()

        # Both answers hold without the app, from the moment that the log has them. Until then `wait` says that the app ended.
        save(UNLOADABLE)
        check("an edit that does not load", 2, not_loaded)
        os.kill(pid, signal.SIGKILL)
        hot.until("the app to end", lambda: hot.app is None)
        check("an edit that did not load, once the app ended", 2, not_loaded)
        failed = hot.count("failed")
        save(BROKEN)
        hot.until("the compiler's answer", lambda: hot.count("failed") > failed)
        check("an edit that does not compile, once the app ended", 1, not_compiled)
    finally:
        hot.close()
print("ok: an edit that does not compile answers 1, one that does not load answers 2, and the app runs the last good code")
