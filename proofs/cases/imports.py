"""An edit that adds an import loads only when every file of the app compiles with it. Otherwise `stoke wait` answers 1
and the app goes on running the last good code. docs/PRD.md section 4 and docs/ARCHITECTURE.md section 7 say so.

Every order of two saves, out of the seven kinds of edit below, runs on the shipped stoke with a small Mac program as
the app. All the while another file on disk lacks a member that this file uses, as in the middle of a wider edit. The
app still has that member, so it never counts against the edited file. Last, with a file gone from disk too, two files
that both run edits break each other, in either order, and each loads once the other no longer stands in its way, and
an import that keeps a call clear can't go while another file's import needs it."""

import os

from hotapp import HotApp, Xcode, shows
from session import ScratchFolder

UNIT = 6  # the line of `unit` in a file with no added import


def card(text, *added):
    """`unit` and `badge` are the same in every edit. `unit` is Foundation's, until the module Units has one too."""
    imports = "".join(f"import {module}\n" for module in [*added, "Foundation"])
    return imports + shows("Card", text).removesuffix("}\n") + (
        "    var unit: Unit? { nil }\n    var badge: String { Badge().title }\n}\n")


def adds(function, parameter):
    """The text of a module that gives String this function. Two of them with a parameter are equally good for a call
    with no argument, and one with none is better. Swift lets every file of an app use the one that any file imports.
    The client compiles the function itself, since the module has no library to link."""
    return (f"extension String {{\n    @_alwaysEmitIntoClient public func {function}({parameter}) -> String "
            "{ self }\n}\n")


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
TAG = "import Lifts\n" + shows("Tag", "as built")
TAG_CALLS = TAG.replace("as built", '\\("tag".lift())')
TAG_BREAKS = "Tag.swift:4:18: error: ambiguous use of 'lift'"

with ScratchFolder() as folder:
    os.makedirs(f"{folder}/xcode")
    os.makedirs(f"{folder}/app")
    xcode = Xcode(f"{folder}/xcode", modules={
        "Units": "public class Unit {}\n", "Picks": adds("pick", "first: Int = 1"),
        "MorePicks": adds("pick", "second: Int = 1"), "ClearPicks": adds("pick", ""),
        "Lifts": adds("lift", "first: Int = 1"), "MoreLifts": adds("lift", "second: Int = 1")})
    hot = HotApp(f"{folder}/app", xcode, {
        "Card.swift": EDITS[0][0], "Tag.swift": TAG,
        "Untouched.swift": 'import Picks\nlet untouched = "x".pick()\n'})
    try:
        code, said = hot.start()
        if code != 0:
            raise SystemExit(f"stoke start failed: {said}")
        pid = hot.app
        hot.write("Badge.swift", "struct Badge {}\n")
        title = "as built"

        def check(what, name, exits, says, now_shows=None):
            global title
            code, said = hot.stoke("wait", hot.path(name), "--no-rebuild")
            title = now_shows or title
            shown = hot.shown()
            if code != exits or says not in said or shown["card"] != title or shown["pid"] != pid:
                raise SystemExit(
                    f"{what}: expected exit {exits} with \"{says}\" and the app {pid} showing {title!r}, got exit "
                    f"{code}: {said}and {shown}")

        def save(what, name, text, *answer):
            hot.write(name, text)
            check(what, name, *answer)

        for before, edit in zip([None, *ORDER], ORDER):
            save(f"edit {edit} after edit {before}", "Card.swift", *EDITS[edit])
        os.remove(hot.path("Untouched.swift"))
        save("an edit that does not compile", "Card.swift", *EDITS[5])
        save("a call in a second file", "Tag.swift", TAG_CALLS, 0, "reloaded")
        save("an import that breaks the second file", "Card.swift", card("lifts", "MoreLifts"), 1, TAG_BREAKS)
        save("the second file, as the import is not in the app", "Tag.swift", TAG_CALLS.replace("tag", "tags"), 0,
             "reloaded")
        save("the second file mended", "Tag.swift", TAG_CALLS.replace("lift()", "lift(first: 2)"), 0, "reloaded")
        # `wait` answers from the log, so the first file's error may not be its last word there any more once the second
        # file has its answer.
        log = [(event["event"], os.path.basename(event.get("file", ""))) for event in hot.events()]
        answered = len(log) - log[::-1].index(("reloaded", "Tag.swift"))
        if [event for event, file in log[:answered] if file == "Card.swift"][-1] == "failed":
            raise SystemExit("the second file is mended and answered, and the first still has its old error")
        check("the import, not saved again", "Card.swift", 0, "reloaded", "lifts")
        save("the call that breaks, after the import", "Tag.swift", TAG_CALLS, 1, TAG_BREAKS)
        save("the import gone", "Card.swift", card("as built"), 0, "reloaded", "as built")
        check("the call, not saved again", "Tag.swift", 0, "reloaded")
        save("an import that keeps a call clear", "Card.swift", card("clear", "ClearPicks"), 0, "reloaded", "clear")
        save("an import that needs it", "Tag.swift", "import MorePicks\n" + TAG_CALLS, 0, "reloaded")
        save("the import that keeps the call clear gone", "Card.swift", card("as built"), 1, EDITS[6][2])
    finally:
        hot.close()
print(f"ok: in {len(ORDER) + 10} saves, an edit that adds an import loads only when the whole app compiles")
