# stoke product requirements

Status: approved 2026-12-27

The engine (section 6.1) is built for release 0.1.0 and the screen tree (section 6.2) for 0.2.0, and the first app has switched to stoke (section 6.3); the second app (section 6.4) is next.
This document says who stoke is for, what it must do and how to tell each piece is done.
How it works is in the [architecture document](ARCHITECTURE.md).
If the two disagree about behavior, fix both in the same change.

## 1. Problem

Changing how an iOS screen looks means waiting for a rebuild, install and relaunch to see each try.
In a lab run on a real SwiftUI app, that took 16.7 s.
InjectionLite, the hot reload tool that app had then, showed a height edit in 2.7 s, but sent an added fade to the full rebuild.
That app's agents also left it unused: none of the 37 agent sessions that built or tested the app after the tool arrived ran it.

## 2. Who it serves

| Who | Needs |
| --- | --- |
| Coding agents changing a SwiftUI screen | commands with exit codes that say what happened, text output they can read in one pass, and a screenshot on demand |
| The developer who owns the apps | to see an edit on the simulator in seconds, and to know at a glance which state the running app is in |

Both work on a simulator, from a working copy of an app that pins one stoke release.

stoke is developer tooling.
The people who use an app never see it.

## 3. Goals

1. A view edit is on screen seconds after the save, with no rebuild, install or relaunch.
2. Structural view edits, such as an added modifier, reload live, not only changed numbers, colors and text.
3. No exit code ever claims a reload that did not happen.
4. Agents use it: a task that changes how a screen looks iterates in a hot session before it runs the app's UI tests.
5. An app's normal Debug and Release builds are unchanged.

### Time targets

Each is timed from the save of the file to the exit of `wait`, on the repository's test app, on the development Mac.
The engine meets every target.
It was measured on an iPhone 18 Pro simulator on iOS 27.2 with Xcode 27.2, while other builds kept the Mac busy (load average 60 to 140).

| Case | Target | Measured |
| --- | --- | --- |
| First edit after `start` | 6 s or less | 0.74 to 0.76 s over 3 starts; 2.9 s once, in the first session on the busy Mac |
| Later edit | 2 s or less | 0.65 to 0.75 s over 15 edits, median 0.69 s |
| Edit the check refuses (exit 2 with `--no-rebuild`) | 1 s or less | 0.06 to 0.13 s over 15 edits, median 0.07 s |
| Compile error (exit 1) | 3 s or less | 0.34 to 0.43 s over 15 edits, median 0.37 s |

The first edit is fast because `start` compiles a warm-up file while the app launches ([architecture, section 7](ARCHITECTURE.md#7-compile-and-link)).

## 4. What it reloads

| Edit to a Swift file | Result |
| --- | --- |
| A number, color or text inside a view body | reloads live |
| A modifier added to or removed from a view | reloads live |
| The body of a function or computed property on a non-generic top-level type, `private` ones included | reloads live |
| An import added in the same file as a changed body | reloads live when the whole app compiles with it |
| Only import lines changed, or an import removed or changed | rebuilds |
| A stored property added, removed or changed | rebuilds |
| A member added or removed, or a signature changed | rebuilds |
| A new type, nested type or enum case | rebuilds |
| A generic type or generic function, or top-level code | rebuilds |
| Stored properties or enum cases in another order | rebuilds |
| A file that was not part of the hot build | rebuilds |
| Code that does not compile, also unchanged code that an added import breaks, in any file | exit 1: `path:line:column: error: message` |
| A change that compiles but fails to load | exit 2, with the load error |

A file of the hot build with a syntax error answers exit 1 whatever else changed in it, since what a broken file declares cannot be told.
For an edit that rebuilds, `wait` says why, naming the declaration or file and the reason.
It then builds the files on disk, relaunches the app with the same launch arguments and exits 0 once the new screen is up, saying how long that took.
When a file does not compile it exits 1 with the error, and when the build fails otherwise it exits 2 with the reason; both leave the app on its last good code.
With `--no-rebuild`, `wait` exits 2 at once instead, with the same reason.
When stoke is unsure whether an edit can be replaced correctly, it rebuilds.

A reload redraws the app from its root, so open sheets close and scroll positions reset.

## 5. How a screen task uses it

```mermaid
flowchart TD
    start["stoke start"] --> edit["Edit a Swift file"]
    edit --> wait["stoke wait"]
    wait -- "0: reloaded" --> look["Look: shot or tree"]
    look -- "not right yet" --> edit
    wait -- "1: compile error" --> edit
    wait -- "needs a rebuild" --> rebuild["stoke rebuilds and relaunches the app"]
    rebuild -- "0: rebuilt" --> look
    rebuild -- "1: compile error" --> edit
    wait -- "2: failed load, or the rebuild failed" --> edit
    wait -- "3: stale, app ended or no answer" --> start
    look -- "right" --> stop["stoke stop"]
    stop --> suite["UI tests on a normal build"]
```

The hot session is for iterating.
UI tests and pictures that count as evidence come from a normal build.

## 6. Features and when each is done

Four pieces ship in this order.
Each starts when the one before it has merged.

```mermaid
flowchart LR
    engine["Engine<br/>first tagged release"] --> tree["Screen tree<br/>next release"]
    tree --> first["First app<br/>switches to stoke"]
    first --> second["Second app<br/>pins stoke"]
```

A check is done only when someone ran it and kept the output or picture that shows it.
A pass at exit 0 also needs a picture that shows the edit.

### 6.1 Engine

The hot build, loader, command-line tool and edit check.

- `start`, `relaunch`, `wait`, `shot` and `stop` behave as the [architecture document](ARCHITECTURE.md#8-commands-events-and-exit-codes) describes, and `events.jsonl` records each step.
- The status pill shows idle, reloaded with the generation, compile error or rebuild needed, and `shot` saves a screenshot without it.
- On a small SwiftUI test app kept in this repository, on an iPhone simulator:
  - a value edit and an added modifier each answer 0, with before and after pictures
  - an edit to a `private` function of a view answers 0
  - a second edit loads on top of the first
  - a stored-property edit answers 2 with `--no-rebuild` and names the property
  - without it, a stored-property edit and a new file each answer 0 after one `wait`: the app was rebuilt and relaunched with the same launch arguments, the screen shows the edit, and the answer names the reason and the seconds
  - when another file does not compile during that rebuild, `wait` answers 1 with that file's path and line, and the app keeps running the last good code
  - a bundle that compiles but fails to load answers 2 with the load error, and the app keeps running the last good code
  - a compile error answers 1 with `path:line:column: error: message`, and the app keeps running the last good code
  - an app running older code than the files on disk answers 3
  - the 50th load triggers a fresh rebuild and relaunch
  - when that rebuild fails, `wait` says so at once with the reason, and answers 0 only for a file version the app still runs
  - an edit after a failed rebuild is compiled against the build the running app has, never against what the failed one wrote
- The edit check has one unit test for each kind of edit it allows or refuses in section 4.
- Cases the lab did not try each have a result written down: a large view file (over 400 lines), model code outside views, an iPad simulator, and an app that targets iOS 17.
  Each either works or answers exit 2 or 1.
  None answers 0 without the change on screen.
- The time targets in section 3 are measured and written down.
  A missed target is fixed, or changed here with the measurement as the reason.
- Normal Debug and Release builds of the test app carry none of the hot flags, the loader or the redraw hook.
- Code copied or ported from another project keeps that project's copyright and license notice.
- A first release is tagged, with a SHA-256 checksum an app can pin.

The results for the cases the lab did not try are in [section 14 of the architecture](ARCHITECTURE.md#14-cases-the-lab-did-not-try).

### 6.2 Screen tree and layout checks

- `tree` prints the current screen's accessibility elements, one line each: role, label, identifier and frame.
- After a reload, `wait` can report, as one JSON line per finding with the element and its frame:
  - a tap target under 44 pt, measured on the accessibility frame, which a SwiftUI control's real tap area can exceed
  - a control with no accessibility label
  - overlapping controls
- The test app has a fixture screen for each of the three faults and one screen with none.
  Each fault screen reports its fault, and the clean screen reports nothing.
- A release that includes both is tagged.

What counts as a control, what each check leaves out and the limits are in [section 9 of the architecture](ARCHITECTURE.md#9-screen-text-tree-and-layout-checks).

### 6.3 First app switches to stoke

The first app is the one the lab ran on.
It had InjectionLite before the switch.

- Its hot reload script is a thin launcher that fetches the exact release named in `.stoke.json` and refuses a binary whose checksum differs.
- `.stoke.json` names the scheme, bundle id, module, compile condition and redraw notification.
- InjectionLite, its dependency pins, the shim that loads it and its warm-up file are gone.
  The redraw hook and its one line in the app stay, in the form that takes the screen down while code loads (0.2.1).
- The app's agent instructions tell a task that changes how a screen looks to iterate in a hot session before it runs the UI tests.
  Its documents that describe hot reload say the same.
- On one of its real screens: a value edit and an added modifier answer 0 with pictures, a stored-property edit answers 2, a compile error answers 1, and a second edit loads on the first.
- Its normal Debug and Release builds carry none of the hot flags, the loader or the hook.

### 6.4 Second app pins stoke

The second app targets iOS 17 and Swift 6.0, and has no hot reload today.
This piece starts only once a release answers 0 for a value edit and an added modifier on an app that targets iOS 17.
If the engine answered 1 or 2 there, the engine is fixed first, and both apps pin the release that has the fix.

- It has a `.stoke.json` that pins the same release as the first app, and the same thin launcher.
- It has the redraw hook under its own compile condition.
- Its agent instructions carry the same rule for screen changes.
- On one of its real screens: a value edit and an added modifier answer 0 with pictures, and a stored-property edit answers 2.
- Its normal Debug and Release builds carry none of the hot flags, the loader or the hook.

## 7. Success measure

Two weeks after the first app switches, read the agent sessions on that app, as was done for InjectionLite.
Count the sessions that changed how a screen looks, and how many of them ran a hot session.

- Before the switch: 0 of 37 sessions that built or tested the app used the tool it had.
- Success: sessions that change a screen's look run a hot session as a matter of course, and a session that skips it says why.
- If almost none use it, look again at whether stoke is worth keeping.

## 8. Out of scope

- Physical devices.
- Release builds.
- Keeping an open sheet or scroll position across a reload.
- Running an app with no simulator.
- Adding lines to each view.
- A menu-bar app.
- Support made for UIKit screens, macOS apps or other Apple platforms.
- Replacing UI tests or their pictures with the screen tree.

## 9. Risks

stoke relies on Swift features that are not public, so an Xcode release could break it.
A break stops hot reload, never an app's normal builds.
Each app pins an exact release and moves when its owner chooses.
The [architecture document](ARCHITECTURE.md#12-what-stoke-relies-on-and-what-breaks) lists each feature.
