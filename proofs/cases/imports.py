"""An edit that adds an import loads only when every file of the app compiles with it. Otherwise `stoke wait` answers 1
and the app goes on running the last good code. docs/PRD.md section 4 and docs/ARCHITECTURE.md section 7 say so.

Every order of two saves, out of the seven kinds of edit below, runs on the shipped stoke with a small Mac program as
the app. All the while another file on disk lacks a member that this file uses, as in the middle of a wider edit. The
app still has that member, so it never counts against the edited file. Last, with a file gone from disk too, an import
breaks an edit of another file that the app already runs."""

import os

from hotapp import HotApp, Xcode, shows
from session import ScratchFolder

UNIT = 6  # the line of `unit` in a file with no added import


def card(text, *added):
    """`unit` and `badge` are the same in every edit. `unit` is Foundation's, until the module Units has one too."""
    imports = "".join(f"import {module}\n" for module in [*added, "Foundation"])
    return imports + shows("Card", text).removesuffix("}\n") + (
        "    var unit: Unit? { nil }\n    var badge: String { Badge().title }\n}\n")


def picks(label):
    """A module that gives String a `pick` of its own. Two of them are equally good for a call with no argument, and
    Swift lets every file of an app use the one that any file imports. The client compiles the function itself, since
    this module has no library to link."""
    return (f"extension String {{\n    @_alwaysEmitIntoClient public func pick({label}: Int = 1) -> String {{ self }}\n"
            "}\n")


# The file as saved, the exit code of `wait`, what it says, and the title that the app then shows, if a new one.
EDITS = [
    (card("as built"), 0, "", "as built"),
    (card("changed"), 0, "reloaded", "changed"),
    (card("needs \\(Just(1).output)", "Combine"), 0, "reloaded", "needs 1"),
    (card("clashes", "Units"), 1, f"Card.swift:{UNIT + 1}:15: error: 'Unit' is ambiguous", None),
    (card("as built", "Units"), 2, "Units: import added with no changed body", None),
    (card("broken \\(nothing)", "Combine"), 1, "Card.swift:5:19: error: cannot find 'nothing'", None),
    (card("breaks another file", "MorePicks"), 1, "Untouched.swift:2:21: error: ambiguous use of 'pick'", None),
]
# 0 1 0 2 ... 0 6 1 2 1 3 ... 5 6 0: each edit once after each other one.
ORDER = [edit for i in range(len(EDITS)) for j in range(i + 1, len(EDITS)) for edit in (i, j)] + [0]
TAG = "import Picks\n" + shows("Tag", '\\("tag".pick())')
TAG_BREAKS = "Tag.swift:4:18: error: ambiguous use of 'pick'"

with ScratchFolder() as folder:
    os.makedirs(f"{folder}/xcode")
    os.makedirs(f"{folder}/app")
    xcode = Xcode(f"{folder}/xcode", modules={
        "Units": "public class Unit {}\n", "Picks": picks("first"), "MorePicks": picks("second")})
    hot = HotApp(f"{folder}/app", xcode, {
        "Card.swift": EDITS[0][0], "Tag.swift": shows("Tag", "as built"),
        "Untouched.swift": 'import Picks\nlet untouched = "x".pick()\n'})
    try:
        code, said = hot.start()
        if code != 0:
            raise SystemExit(f"stoke start failed: {said}")
        pid = hot.app
        hot.write("Badge.swift", "struct Badge {}\n")
        title = "as built"

        def save(what, name, text, exits, says, now_shows=None):
            global title
            hot.write(name, text)
            code, said = hot.stoke("wait", hot.path(name))
            title = now_shows or title
            shown = hot.shown()
            if code != exits or says not in said or shown["card"] != title or shown["pid"] != pid:
                raise SystemExit(
                    f"{what}: expected exit {exits} with \"{says}\" and the app {pid} showing {title!r}, got exit "
                    f"{code}: {said}and {shown}")

        for before, edit in zip([None, *ORDER], ORDER):
            save(f"edit {edit} after edit {before}", "Card.swift", *EDITS[edit])
        os.remove(hot.path("Untouched.swift"))
        save("an import in a second file", "Tag.swift", TAG, 0, "reloaded")
        for text in ["breaks an edited file", "still breaks it"]:
            save(f"an import that {text}", "Card.swift", card(text, "MorePicks"), 1, TAG_BREAKS)
    finally:
        hot.close()
print(f"ok: in {len(ORDER) + 3} saves, an edit that adds an import loads only when the whole app compiles")
