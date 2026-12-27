"""Answers each case of R8.txt with the shipped stoke and its loader: `stoke wait --check` asks a small Mac program,
screen.m, which carries the loader's own source and shows the case's screen in the words of UIKit.

A case is how things stand and what the screen shows, in the words that proofs/cases/R8.lean reads too.
How things stand:
  unchanged, reloaded, error, refused, stale   what `wait` answers for the file
  unchecked                                    the file is unchanged, and `--check` is left out
  launched                                     the first read after a launch: the accessibility bundles are still to come
  loading, loading-broken                      the loader takes up another edit between the request and its answer
  inactive, unwritable, unreadable, silent     the scene is not active, tree.json cannot be written or read, or the
                                               loader does not answer
The screen is its windows, each `window (<views>)`, from the lowest to the topmost. A view is its kind and what UIKit
says of it, then `(<views>)` with what it holds:
  hidden, clear, faint, elements-hidden, modal   clear is an alpha of 0 and faint one of 0.02
  at=x,y,width,height                            it is an accessibility element
  +<trait>, label=<word>, hint=<word>            `label=_` is a label of spaces, and a hint is a placeholder
  listed, counted                                how it hands out what it holds, when not as subviews
The answer is the exit code and each fault, whose controls are named by their place on the screen.
"""

import json
import os
import re
import shutil
import signal
import sys
import threading
from concurrent.futures import ThreadPoolExecutor

from session import ScratchFolder, Session, digest

APP = os.environ["SCREEN_APP"]
CLASSES = {
    "window": "UIWindow", "view": "UIView", "navigation-bar": "UINavigationBar", "tab-bar": "UITabBar",
    "toolbar": "UIToolbar", "scroll": "UIScrollView", "switch": "UISwitch", "text-field": "UITextField",
    "text-view": "UITextView", "slider": "UISlider", "item": "UIAccessibilityElement",
}
FLAGS = {
    "hidden": ("hidden", True), "clear": ("alpha", 0), "faint": ("alpha", 0.02),
    "elements-hidden": ("accessibilityElementsHidden", True), "modal": ("accessibilityViewIsModal", True),
}
# In the order of the bits in standin/UIKit/UIKit.h.
TRAITS = ["button", "link", "image", "text", "search", "key", "adjustable", "header", "toggle"]
ANSWERS = ["unchanged", "reloaded", "error", "refused", "stale"]
# These leave the app in a state that no other case may meet.
ALONE = ["launched", "loading", "loading-broken", "silent"]


def views(words, place):
    """Reads views up to a `)` or the end, and names each after its place."""
    found = []
    while words and words[0] != ")":
        values, name = {"accessibilityTraits": 0}, f"{place}{len(found)}"
        view = {"class": CLASSES[words.pop(0)], "values": values}
        values["accessibilityIdentifier"] = name
        while words and words[0] not in ["(", ")"] and words[0] not in CLASSES:
            word = words.pop(0)
            key, _, value = word.partition("=")
            if word in FLAGS:
                values.__setitem__(*FLAGS[word])
            elif word in ["listed", "counted"]:
                view["holds"] = word
            elif word[0] == "+":
                values["accessibilityTraits"] |= 1 << TRAITS.index(word[1:])
            elif key == "at":
                view["frame"] = [float(number) for number in value.split(",")]
            else:
                values[{"label": "accessibilityLabel", "hint": "placeholder"}[key]] = value.replace("_", " \t\n")
        if words and words[0] == "(":
            words.pop(0)
            view["children"] = views(words, f"{name}.")
            words.pop(0)
        found.append(view)
    return found


class Phone:
    """A session whose app is screen.m, with a file for each answer that `wait` can give."""

    def __init__(self, folder, late=False):
        os.makedirs(folder)
        root = f"{folder}/.stoke/Replay/session"
        app = ["/usr/bin/env", f"STOKE_SESSION={root}", "STOKE_REDRAW_NOTIFICATION=redraw", f"{APP}/Screen", folder]
        self.session = Session(
            folder, {f"{name}.swift": f"let {name} = 0\n" for name in ANSWERS}, app=app + ["late"] * late)
        self.session.until("the loader", lambda: len([e for e in self.session.events() if e["event"] == "ready"]) == 2)
        self.path = {name: f"{folder}/{name}.swift" for name in ANSWERS}
        for name in ANSWERS[1:]:
            text = f"let {name} = 1\n"
            self.session.write(f"{name}.swift", text)
            about = {"file": self.path[name], "digest": digest(text.encode())}
            if name == "refused":
                self.session.event("rebuild", **about, reason="refused")
            elif name != "stale":
                self.session.event("compiling", **about, generation=0)
                outcome = {"reloaded": {"views": ["Card"], "ms": 1}, "error": {"errors": ["error: no"]}}[name]
                self.session.event({"error": "failed"}.get(name, name), **about, generation=0, **outcome)
        self.tree = f"{root}/tree.json"

    def show(self, how, screen):
        screen = {"windows": views(screen.replace("(", " ( ").replace(")", " ) ").split(), "")}
        screen[how] = True
        self.session.write("screen.new", json.dumps(screen))
        os.rename(f"{self.session.folder}/screen.new", f"{self.session.folder}/screen.json")
        # A blocked path is a folder, and one that is not empty cannot be replaced.
        if how == "unwritable":
            if os.path.exists(self.tree):
                os.remove(self.tree)
            os.makedirs(f"{self.tree}/full")

    def load(self, how):
        """Has the loader take up an edit between the request for the screen and the second frame after it."""
        held = f"{self.session.folder}/frames"
        waits = lambda number: self.session.until(f"{number} waits", lambda: self.text(held) == str(number))
        waits(1)
        drop = f"{self.session.drop}/gen-1"
        self.session.write(os.path.relpath(f"{drop}.json", self.session.folder), "{}")
        if how == "loading":
            shutil.copy(f"{APP}/edit.bundle", f"{drop}.new")
        else:
            self.session.write(os.path.relpath(f"{drop}.new", self.session.folder), "no bundle")
        os.rename(f"{drop}.new", f"{drop}.bundle")
        waits(2)
        os.remove(held)

    def text(self, path):
        with open(path) as file:
            return file.read()

    def answer(self, how, screen):
        self.show(how, screen)
        if how == "silent":
            self.session.app.send_signal(signal.SIGSTOP)
        loading = None
        if how.startswith("loading"):
            # The first read would wait for the accessibility bundles, and be over long after the load.
            self.session.wait(self.path["unchanged"], options=["--check"])
            self.session.write("frames", "")
            loading = threading.Thread(target=self.load, args=[how])
            loading.start()
        options = [] if how == "unchecked" else ["--check"]
        code, said = self.session.wait(self.path[how if how in ANSWERS else "unchanged"], options=options)
        if loading:
            loading.join()
        if how == "unwritable":
            shutil.rmtree(self.tree)
        elif how == "unreadable":
            # The next one would take over its permissions.
            os.remove(self.tree)
        added = [line for line in said.splitlines()[1:] if not line.startswith("hint: ")]
        return f"exit {code}: " + ("; ".join(sorted(map(fault, added))) or "nothing more")


def fault(line):
    if line.startswith("layout checks did not run: "):
        return "the checks did not run"
    if not line.startswith("{"):
        return line
    found = json.loads(line)
    controls = [f"{found[key]['role']} {found[key]['identifier']}" for key in ["element", "other"] if key in found]
    # Which of the two an overlap names first follows the order on the screen, and is no part of the rule.
    return " ".join([found["check"], *sorted(controls)])


def answers(share):
    """The answers of one phone to its share of the cases, or of a phone for each case that needs its own."""
    number, cases = share
    phone = None
    try:
        for index, (how, screen) in cases:
            if how in ALONE:
                alone = Phone(f"{folder}/{number}-{index}", late=how == "launched")
                try:
                    yield index, alone.answer(how, screen)
                finally:
                    alone.session.close()
                continue
            phone = phone or Phone(f"{folder}/{number}")
            yield index, phone.answer(how, screen)
    finally:
        if phone:
            phone.session.close()


cases = [(index, line.split(" ", 1)) for index, line in enumerate(sys.stdin.read().splitlines())]
# One that takes 30 s goes first in its share.
cases.sort(key=lambda case: case[1][0] != "silent")
with ScratchFolder() as folder:
    with ThreadPoolExecutor(8) as pool:
        said = dict(sum(pool.map(lambda share: list(answers(share)), enumerate(cases[start::8] for start in range(8))), []))
for index in sorted(said):
    print(said[index])
