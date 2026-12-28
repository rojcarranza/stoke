"""An edit that adds an import loads only when the whole edited file compiles with it. Otherwise `stoke wait` answers 1
and the app goes on running the last good code. docs/PRD.md section 4 and docs/ARCHITECTURE.md section 7 say so.

Every order of two saves, out of the six kinds of edit below, runs on the shipped stoke with a small Mac program as the
app. All the while another file on disk lacks a member that this file uses, as in the middle of a wider edit. The app
still has that member, so it never counts against the edited file."""

import os

from hotapp import HotApp, Xcode, shows
from session import ScratchFolder

UNIT = 6  # the line of `unit` in a file with no added import


def card(text, *added):
    """`unit` and `badge` are the same in every edit. `unit` is Foundation's, until the module Units has one too."""
    imports = "".join(f"import {module}\n" for module in [*added, "Foundation"])
    return imports + shows("Card", text).removesuffix("}\n") + (
        "    var unit: Unit? { nil }\n    var badge: String { Badge().title }\n}\n")


# The file as saved, the exit code of `wait`, what it says, and the title that the app then shows, if a new one.
EDITS = [
    (card("as built"), 0, "", "as built"),
    (card("changed"), 0, "reloaded", "changed"),
    (card("needs \\(Just(1).output)", "Combine"), 0, "reloaded", "needs 1"),
    (card("clashes", "Units"), 1, f"Card.swift:{UNIT + 1}:15: error: 'Unit' is ambiguous", None),
    (card("as built", "Units"), 2, "Units: import added with no changed body", None),
    (card("broken \\(nothing)", "Combine"), 1, "Card.swift:5:19: error: cannot find 'nothing'", None),
]
# 0 1 0 2 ... 0 5 1 2 1 3 ... 4 5 0: each edit once after each other one.
ORDER = [edit for i in range(len(EDITS)) for j in range(i + 1, len(EDITS)) for edit in (i, j)] + [0]

with ScratchFolder() as folder:
    os.makedirs(f"{folder}/xcode")
    os.makedirs(f"{folder}/app")
    xcode = Xcode(f"{folder}/xcode", modules={"Units": "public class Unit {}\n"})
    hot = HotApp(f"{folder}/app", xcode, {"Card.swift": EDITS[0][0]})
    try:
        code, said = hot.start()
        if code != 0:
            raise SystemExit(f"stoke start failed: {said}")
        pid = hot.app
        hot.write("Badge.swift", "struct Badge {}\n")
        title = "as built"
        for before, edit in zip([None, *ORDER], ORDER):
            text, exits, says, now_shows = EDITS[edit]
            hot.write("Card.swift", text)
            code, said = hot.stoke("wait", hot.path("Card.swift"))
            title = now_shows or title
            shown = hot.shown()
            if code != exits or says not in said or shown["card"] != title or shown["pid"] != pid:
                raise SystemExit(
                    f"edit {edit} after edit {before}: expected exit {exits} with \"{says}\" and the app {pid} showing "
                    f"{title!r}, got exit {code}: {said}and {shown}")
    finally:
        hot.close()
print(f"ok: in {len(ORDER)} saves, an edit that adds an import loads only when the whole file compiles")
