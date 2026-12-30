# stoke architecture

Status: approved 2026-12-27

The engine (release 0.1.0) and the screen text tree with its layout checks (section 9, version 0.2.0) are built.
Version 0.2.1 loads each edit with the app's screen taken down (sections 4 and 5), answers at once when the app ends during `wait`, and keeps a history of starts and waits (section 8).
This document says how stoke works, which parts were built and run, and which parts are still design.
Section 15 holds the design summary, risk and license reasoning.

Labels used below:

- **Lab** - ran on a real SwiftUI app (Xcode 27.2, Swift 6.4.2, iPhone 18 Pro simulator on iOS 27.0).
- **Built** - built in this repository and run on its test app (Xcode 27.2, iPhone 18 Pro simulator on iOS 27.2).
- **Design** - decided here, not built, not run.
- **Inference** - expected from lab numbers, not measured.

## 1. What stoke does

A developer or an agent edits a Swift file. stoke compiles only the changed declarations into a small bundle and loads it into the app already running in the simulator.
The screen redraws with the new code.
No rebuild, install or relaunch.

The reason is structural view edits.
In the lab, adding a fade modifier showed on screen 2.5 s after compile start.
InjectionLite answered "rebuild needed" for the same edit and took 16.7 s to rebuild, install and relaunch.
A value edit is faster in stoke too: InjectionLite answered a height edit at 2.7 s, and stoke's second edit loaded in 0.7 s. The gap is largest for structural edits.

stoke is developer tooling.
It changes nothing an app's users see: it is never part of a Release build.

### Non-goals

- Physical devices.
- Release builds.
- Keeping an open sheet or scroll position across a reload.
  The app root redraws, so sheets close and scroll resets.
- Running the app with no simulator.
- Adding lines to each view (the approach of Inject and HotSwiftUI).
- A menu-bar app (the approach of InjectionNext).

## 2. Parts

```mermaid
flowchart TD
    source["Swift file saved"] -- watched --> check
    settings[".stoke.json in the app repo"] -- pins and configures --> cli

    subgraph cli["stoke CLI on the Mac"]
        check{"Edit check"}
        check -- allowed --> write["Replacement file<br/>@_dynamicReplacement"]
        write --> build["swiftc, then clang -bundle"]
    end

    build -- linked --> drop["drop/gen-N.bundle"]
    check -- refused --> refused["rebuild event: a fresh rebuild, or exit 2 with --no-rebuild"]
    check -- only comments or layout --> unchanged["unchanged event, exit 0"]
    check -- syntax error outside the changed bodies --> failed
    build -- compile error --> failed["failed event, exit 1"]
    build -- link fails --> loadfail

    loader["Loader inside the simulator app"]
    loader -- "redraw notification: unload, then load" --> hook["App hook takes the root down, then builds it again"]

    drop -- dlopen --> loader
    loader -- loaded --> reloaded["reloaded event, exit 0"]
    loader -- load fails --> loadfail["rebuild event, exit 2"]
```

Every event is one line in `events.jsonl`, which `wait` turns into its exit code.
The CLI also tells the loader what the status pill shows through `control.json` (section 4).

| Part | Language | Runs where | Job |
| --- | --- | --- | --- |
| Hot build | xcodebuild settings | Mac | builds the app once with replacement enabled |
| Loader | Objective-C | inside the simulator app | loads bundles, redraws, logs, draws status pill, reads the screen |
| CLI | Swift | Mac | watches, checks edits, compiles, links, reports |
| Session folder | files | Mac, shared with the simulator | `drop/`, `control.json`, `tree.json` and `events.jsonl` (section 4) |
| Settings file | JSON | in the app repo | names the app's scheme, bundle id, module and hooks |
| App hook | Swift, 1 file | in the app repo | observes the redraw notification, takes the root down and builds it again |

Everything that touches the app is inert in a normal build.
Normal Debug and Release builds carry none of the hot flags, and a check proves it (see section 11).

## 3. Hot build

The app is built once into its own build folder.
The project file is not edited.
The flags are passed on the `xcodebuild` command line.

| Setting | Why |
| --- | --- |
| `ENABLE_DEBUG_DYLIB=NO` | Xcode's debug-dylib layout splits app code into a separate library, which breaks replacing symbols from the executable. |
| `SWIFT_ENABLE_OPAQUE_TYPE_ERASURE=YES` | Lets `some View` bodies be replaced by code whose concrete type differs. Without it, adding a modifier changes the opaque type and the replacement does not match. |
| `OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -enable-implicit-dynamic -Xfrontend -enable-private-imports'` | `-enable-implicit-dynamic` makes every function and computed property replaceable. `-enable-private-imports` lets the replacement file reach `private` and `fileprivate` members of the original file. |
| `OTHER_LDFLAGS='$(inherited) -Xlinker -export_dynamic'` | Exports the app's symbols so a loaded bundle can bind to them. |
| `SWIFT_ACTIVE_COMPILATION_CONDITIONS='$(inherited) <app condition>'` | The app's own one-line hook (section 5) compiles only here. |
| `COMPILATION_CACHE_ENABLE_CACHING=NO` | Each generation reuses the module's compile command (below), which must carry no cache flags. |
| `ONLY_ACTIVE_ARCH=YES` | One architecture, the simulator's. A project that builds every architecture in Debug would print a compile command per architecture, and a bundle built for the wrong one would not load. |

`$(inherited)` keeps the app's own flags.
Flags passed bare would replace them.

Lab: the app built and ran with these flags, project file untouched.

Cost: every function is dynamic and every `some View` is type-erased in the hot build.
It may run slower and animations may differ slightly from a normal build.
UI suites and pictures that count as evidence must come from a normal build, never from the hot build.

Built: stoke reads the module's compile command from the hot build's own output, the `builtin-SwiftDriver` line that xcodebuild prints for the module.
The design said `xcodebuild -showBuildSettings`, but its settings lack flags Xcode adds itself: the test app's command carries `-default-isolation=MainActor` and upcoming features that no listed setting names.
stoke keeps every flag about how code compiles and drops those about what the driver builds and where.
When the module was already up to date, the build prints no such line, and stoke uses the command it kept from the last build that compiled the module.
A kept command names the stoke version that read it, and another version builds the module again instead of using it.
Each compiled file is copied as built, and a file saved while the build ran makes stoke build again, so the copies are what the app runs.
Files inside the build folder do not count as saves: the build writes them itself before compiling them, such as Xcode's generated asset symbols, so a first start builds once.
stoke reads each file before it looks for such a save, so a save between that check and the copy cannot pass for the built text.
A file saved after the build, while the app is installed and launched, is loaded by the watcher when it starts.
The session lives in `.stoke/<scheme>/` beside `.stoke.json`: the build folder, the copies, each generation's files, the watcher's lock and the session folder the loader reads.
The app repo ignores `.stoke/` (section 10).

## 4. Loader

A small Objective-C dynamic library, written once, reused by every app.

**Insertion.**
The CLI launches the app with `simctl launch` and the variable `SIMCTL_CHILD_DYLD_INSERT_LIBRARIES` pointing at the loader.
The loader never links into an app, so the app's project, dependencies and shipping binary stay untouched (lab: a 40-line loader worked this way).

**Drop folder.**
The loader watches `drop/` in the session folder (section 4) for new bundles named by generation number.
When it finds new bundles it:

1. Posts the app's redraw notification with the phase `unload`, and the app hook takes the app's screen down (section 5).
2. Two frames later, loads each new bundle in generation order with `dlopen(RTLD_NOW | RTLD_LOCAL)`.
3. Posts the redraw notification with the phase `load`, and the hook builds the screen again with the new code.
4. Updates the status pill.
5. Two frames later, appends one line per bundle to `events.jsonl` (section 8), so a screenshot taken after the answer shows the new screen.

Bundles that arrive while it loads wait for the next round.

```mermaid
sequenceDiagram
    participant Loader as Loader
    participant Hook as App hook
    participant Log as events.jsonl
    Loader->>Hook: redraw notification, phase unload
    Hook->>Hook: take the root's content off the screen
    Loader->>Loader: two frames, then dlopen each new bundle
    Loader->>Hook: redraw notification, phase load
    Hook->>Hook: build the root again with a new identity
    Loader->>Log: two frames, then reloaded or rebuild per bundle
```

**Why the screen comes down first.**
Built: on the iOS 27.0 simulator, a modifier added to or removed from a shown view's body ended the app about a second after the load.
The abort is in SwiftUI's `DebugReplaceableViewChild.updateValue()`, which updates a body the hot build's type erasure wrapped: it casts the storage it already holds to the storage for the body's current type with an unconditional cast, and a replaced body has another type.
A new identity on the root did not prevent it: the abort came from a tab's own hosting view, which updated the old view in place before the root's new identity reached it.
With the screen down while the bundles load, no shown view ever meets a replaced body.
The test app's pushed screen (`TestApp/StokeTestApp/PushedScreen.swift`) ended this way under the one-step load; under the two-step load it reloads.
The iOS 27.2 simulator kept the app running in the same case.

Lab: loading took 6.2 ms for the first bundle and 3.6 ms for the second.

`RTLD_NOW` makes a bundle with an unresolved symbol fail at load, which the loader answers with a `rebuild` event naming the load error, so `wait` exits 2 as the lab app's earlier tool did.
A failed load is never reported as reloaded.

**Status pill.**
A small overlay in the hot build only: idle, reloaded (with generation), compile error, rebuild needed.
It shows idle until a generation loads, then the newest loaded generation.
When a file goes back to a version the app already runs, the CLI sets it back to that generation, so it never keeps an error the app no longer has.
Its purpose is to make a human or a screenshot show which state the app is in.
Built: a window of its own above the app, only as large as the pill and taking no touches, at the bottom center above the safe area.
The loader is `Sources/stoke/Loader/StokeLoader.m` with its screen reader `StokeTree.m`, embedded in the `stoke` binary and compiled for the simulator at `start`.
The launch environment names the session folder (`STOKE_SESSION`) and the redraw notification (`STOKE_REDRAW_NOTIFICATION`).

**Channels between the CLI and the loader.**
The simulator shares the Mac's file system, so both sides use one session folder on the Mac.
Built:

| Direction | Channel | Carries |
| --- | --- | --- |
| CLI to loader | `drop/` folder | one bundle per generation |
| CLI to loader | `control.json`, watched by the loader | pill state the loader cannot know (compile error with a short message, rebuild needed with the reason, or back to the current generation), a request to hide or show the pill, which `shot` uses, and a request for the screen's elements (section 9) |
| CLI to loader | launch environment | the session folder path |
| CLI to app bundle | `stoke-source-id` file, written into the built app after the hot build and before install | the build's source id, which the loader reads from the installed app |
| loader to CLI | `events.jsonl` | `ready` (with the source id read from the installed app), `pill-hidden`, `reloaded`, `rebuild` for a failed load, and `tree` |
| loader to CLI | `tree.json` | the elements read for the last request |
| CLI to `events.jsonl` | same file | `building`, `rebuild-failed`, `left-behind`, `watching`, `compiling`, `failed` (compile error), `rebuild` (edit check refusal or failed link), `unchanged` and `stopped`, written by the CLI |
| `wait` to the watcher | `events.jsonl` | `rebuild-asked`: rebuild and relaunch the app (section 7) |

`start` and `relaunch` empty `drop/` before launching, so a relaunched loader never loads a bundle built against an older executable.
Both insert the loader of the stoke that runs them, also when an older stoke built the session.

**Accessibility.**
Built: at the app's launch the loader turns on the simulator's accessibility automation, the switch UI test runners set, so the text tree (section 9) can read the screen.
SwiftUI makes its accessibility elements only while it is on.
It is a simulator setting, so it stays on after the app ends.

## 5. App hook

The app repo adds one file and one call, both under the app's hot compile condition.
The file observes a named notification, whose name comes from the settings file.
Its `userInfo` names the phase:

- `unload`: the hook takes the root's content off the screen, before the loader loads new code (section 4).
- `load`: the hook puts the content back with a new identity, so SwiftUI runs the replaced bodies.

```swift
struct HotReloadRedraw: ViewModifier {
    @State private var generation = 0
    @State private var unloaded = false

    func body(content: Content) -> some View {
        ZStack {
            if !unloaded {
                content.id(generation)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("AppHotReloadRedraw"))) { note in
            if note.userInfo?["phase"] as? String == "unload" {
                unloaded = true
            } else {
                unloaded = false
                generation += 1
            }
        }
    }
}
```

Built in the test app: `TestApp/StokeTestApp/HotReloadRedraw.swift` and one `.modifier(HotReloadRedraw())` on the root, both under `STOKE_TEST_APP_HOT`.
A hook written for 0.2.0, which redraws on any notification, still loads every edit but keeps the screen up while the code loads, so on iOS 27.0 an added or removed modifier can end the app.
Only the hook's content comes down: a view the app shows outside it, such as a window of its own, is still updated in place.

The root redraw is the cheapest way to make replaced bodies show without lines in each view.
Its cost is that it resets sheets and scroll.
An earlier plan for the lab app chose it over per-view hooks, and stoke keeps that choice.

## 6. Edit check

Runs in the CLI before any compile.
Built, written for stoke after the approach of HotReloadKit's replacement planner (MIT); no code was copied, because that project's repository is no longer published.

The CLI keeps a copy of each source file **as built**.
On save it parses both the built copy and the edited file with SwiftSyntax and compares them declaration by declaration.

| Edit | Answer |
| --- | --- |
| Body of a function or computed property on a non-generic top-level type, `private` ones included | allowed, replaced |
| Import added, with a changed body in the same file | allowed: the compiler then checks the whole app with it ([section 7](#7-compile-and-link)) |
| Only import lines changed, or an import removed or changed | exit 2, names the import |
| Stored property added, removed or changed | exit 2, names the declaration |
| Member added or removed | exit 2 |
| Signature changed (name, parameters, return type, or a property's accessors and whether they throw or wait) | exit 2 |
| Stored properties, enum cases or `#if` blocks in another order | exit 2 |
| A syntax error outside the changed bodies, such as a missing last brace | exit 1, names its line and column |
| A changed `override` | exit 2: a replacement of an override is not reached through the superclass |
| New type, enum case, nested type | exit 2 |
| Generic type or generic function, also one with a `some` parameter | exit 2 |
| Protocol, or extension of a protocol or of a type the build does not declare | exit 2 |
| Body of an `App` or `Scene` type | exit 2: it runs once at launch, so a replacement would never show |
| A changed declaration with an attribute other than result builders, `@MainActor`, `@available` and a few like them | exit 2: the attribute may be a macro or an entry point a replaced body does not reach |
| Top-level code | exit 2 |
| File not in the built set | exit 2 |

The exit 2 in this table is what `wait --no-rebuild` answers.
Without that option `wait` has the app rebuilt for each of these edits ([section 7](#7-compile-and-link)).

Every refusal names the declaration (or the file) and the reason, before compiling.
Refusing early is why "rebuild needed" answers in under a second: built, 0.06 to 0.13 s from the save (median 0.07 s, [product requirements, section 3](PRD.md#time-targets)).

Unless an import was added since the build ([section 7](#7-compile-and-link)), only the changed bodies are compiled, so no compiler would report a syntax error outside them.
The check reports it instead, with the place and the words that Swift's own parser library gives.
That library accepts two layouts that the compiler refuses, so the check looks for them itself: a `#if` on the line of the expression it follows, and code on the line of a `#warning` or `#error`.
Such an error comes before every refusal but that of a file not in the built set: without the closing brace of one function, the next function reads as removed.
A syntax error inside a changed body goes to the compiler.

The check is conservative on purpose.
It may refuse an edit that would have worked.
It must never allow one that cannot be replaced correctly, because the failure mode of a wrong allow is a reload that looks done and is not.

Only top-level types and their extensions are compared member by member, so a nested type's members, generic outer type or not, are refused as a changed nested type.
Comments never count as an edit, and layout only where it changes the code: `a - b` is one value, and `a` with `-b` on the next line is two.
So the check compares the parsed code, not its text.
Each row that the product requirements list ([section 4](PRD.md#4-what-it-reloads)) has a unit test in `Tests/StokeCoreTests/EditCheckTests.swift`.
The rows that are not listed there (protocols, undeclared extensions, `App` and `Scene` bodies, attributes and overrides) are this design's own caution and have no test yet.

A generation compiles only the changed bodies, with the edited file's imports.
A declaration that stays as built is not compiled again, so nothing would notice that it needs an import that is gone, and an edit to imports alone would not be compiled at all.
Both answer exit 2.
An added import can also break a declaration that stays as built, in this file or another, for example by making a name in it ambiguous.
The check cannot tell that from the text, so the compile step does.

## 7. Compile and link

For each accepted edit the CLI writes a replacement file, compiles it and links it.

**Replacement file.**
Built, shaped by the lab's hand-written files:

```swift
@_private(sourceFile: "MyView.swift") import MyApp
import SwiftUI            // the original file's imports, copied

extension MyView {
    @_dynamicReplacement(for: body)
    var __stoke_body: some View { /* edited body */ }

    @_dynamicReplacement(for: tile(_:selected:))
    private func __stoke_tile(_ p: Item, selected: Bool) -> some View { /* edited */ }
}
```

Each changed body, computed property or function gets one replacement, private ones included.
The replacement must not keep the member's name: built, a same-named replacement compiled with no error, loaded, and changed nothing on screen.
`#sourceLocation` lines map every line back to the edited file, so a compile error names the real path, line and column.
Each generation also replaces again every member an earlier generation replaced, so an edit undone back to the built text replaces the earlier version instead of keeping it.

**Compile.**

```
swiftc <the module's flags from the hot build> -emit-object -parse-as-library \
       -module-name Stoke_<app>_gen<N> -I <folder of the app's .swiftmodule> replacement.swift
```

A unique module name per generation avoids symbol collisions between generations.

**Whole-app check.**
Swift lets one file use the members that another file's import adds.
So an added import can break a file nobody edited, for example by making a call there ambiguous, or a later edit of another file.
While the app has an import that the build lacks, or an edit adds one, each edit is therefore compiled a second time, beside the first: the whole edited file, as part of the app's own module.

```
swiftc <the module's flags from the hot build> -emit-sil -module-name <app> \
       -vfsoverlay gen-<N>-overlay.json MyView.swift -o /dev/null -Xfrontend <each other file>
```

An edit that changes its file's imports also gets a type check of every file, beside those two.
A changed body can't break another file, so the later edits with the same imports skip this step.

```
swiftc <the module's flags from the hot build> -typecheck -enable-batch-mode -j <cores> -module-name <app> \
       -vfsoverlay gen-<N>-overlay.json <every file>
```

The overlay gives the compiler each file as the app runs it, at the file's own path: the edited text of this file, the text last loaded of a file edited earlier, and the copy as built of every other one.
So an error names the real path and line, and an unfinished edit in another file does not count against this one.
When one of them fails, the edit answers exit 1 with its errors, also those in other files, and nothing loads.
The cause may be in another file, so once an edit of another file compiles, the watcher tries this one again without a new save.
It writes `compiling` for this one before it hands that other edit to the loader, so whoever has `wait`'s answer for the other file no longer gets the old error for this one.

Two cases are left out:

- An added import can change what unchanged code means and still compile, for example by bringing a closer overload.
  The unchanged code keeps running as built until the next build.
- A type check leaves out what the compiler checks last, such as a missing `return` or a value sent to another actor and used again.
  An import that breaks only such a check, in a file nobody edited, loads, and the next full build fails.

Measured on a hosted Mac with three cores, on copies of the test app's files: the type check of every file took 0.7 to 1.1 s for 11 files, 1.3 to 2.1 s for 110 and 2.3 to 2.7 s for 220.
The edited file alone took 0.4 to 0.8 s at each size.
A full compile of every file that writes nothing runs in one process, and took 9.6 to 11.0 s for 220.

**Link.**

```
clang -bundle -bundle_loader <app executable> -undefined dynamic_lookup -o gen-<N>.bundle gen-<N>.o
```

`-bundle_loader` binds the bundle to the running app's executable, which is why the hot build exports its symbols.
`-undefined dynamic_lookup` leaves a symbol the executable lacks for `dlopen` to find, so such a bundle fails at load with an error naming the symbol (section 4).
Without it, the link fails instead, and also on frameworks such as SwiftUICore that only Apple's own products may link directly.

**Warm-up.**
`start` compiles a file that imports what the app's sources import, while the app installs and launches.
The first edit then finds the module cache warm.

**Generations.**
Each load chains on the previous one.
When generation 2 replaces the same body, it replaces generation 1's replacement.
Lab: a second generation loaded 0.71 s from compile start.
Three more compiles took 0.63 to 0.65 s.

**Fresh rebuild.**
The watcher rebuilds the app from the files on disk and relaunches it with the launch arguments of `start`, for either of two reasons.

- Swift cannot unload code, so every loaded generation stays in memory: the watcher does it after 50 loads.
- An edit that the edit check refuses, or a new Swift file, is in the app only after a rebuild: the watcher does it when `wait` asks.

`wait` asks with a `rebuild-asked` line in `events.jsonl` and then looks at the log again as before, so its exit 0 comes from the same check of the running app as every other.
It does not build itself, because it can be stopped or run out of time at any moment: the watcher finishes the rebuild all the same, and leaves no half-built app.
Several waits at once share one rebuild, since a line that a `building` or a `ready` follows is settled.
A bundle that does not link or load asks for nothing: the app goes on with the last good code (rule R4) and `wait` answers 2.
A new hot build also resets the built-copy baseline for the edit check.
The limit is HotReloadKit's; tune it from measurement.

The rebuild compiles every file on disk, so it can fail where the edits themselves loaded.
It can also fail after Xcode replaced files that edits are compiled against.
Built, with a stored property added in one file:

- A script that the project runs after the link failed: the build folder held the new Swift module and executable, and the next edit was compiled for a type the running app does not have.
- Another file's call did not link: the module was new and the executable gone, so no edit could link.
- Another file did not compile: the module that edits read was still the running app's.

So before the rebuild the watcher copies what edits are compiled against, linked to and compared with (the build folder, the copies as built and the compile command) to `kept-build` in `.stoke/<scheme>/`.
On APFS the copy shares the files' storage.
When the build fails the watcher puts the copy back, and when it works the watcher drops the copy once `state.json` describes the new build.
`start` does the same around its build, so after a `start` that failed, `relaunch` runs the last build that worked.

**Rule: an edit is compiled only against the build the running app was made from.**
While `kept-build` exists the build folder may hold parts of two builds, wherever stoke ended.
`relaunch` then refuses with exit 1, and `start` builds again and drops the copy.
A `start` that finds such a copy, or finds no build to copy, has nothing it may put back: when it fails too, `kept-build` stays and `relaunch` goes on refusing.
If the copy cannot be put back, the watcher ends, so no edit loads until `start`.
A `start` or `relaunch` that is stopped before its watcher holds the lock (section 8) leaves a watcher that the next `start` does not see.
So a watcher first asks whether the command that began it still runs, and ends when it does not: it may have begun during the next build, or after that build was stopped halfway.
[`proofs/Rules/R11.lean`](../proofs/Rules/R11.lean) proves the rule for this design ([section 11](#11-testing)), and `KeptBuildTests` stops the Swift code at every step.

The watcher then writes `rebuild-failed` with the reason, and what holds next depends on how far the rebuild came:

- The build failed, for example because another file does not compile, or `state.json` could not be written to describe it: the app was not touched and keeps its old build with every edit loaded so far, and the build folder holds that build again.
  Edits go on loading. After the 50th, each load tries the rebuild again; one that `wait` asked for is tried again when a `wait` asks again.
- The build worked and the app did not come up, for example because the code on disk crashes at launch: no app runs the new build, so no edit can load.
  The watcher ends, and `start` begins again.
  An app that ends at launch is noticed at once; one that runs and never reports `ready` is given 60 s.

**Compile errors.** swiftc output is parsed into `path:line:column: error: message`, written as a `failed` event with an `errors` field, and answered as exit 1. The app keeps running the previous generation.
Built: answered 0.34 to 0.43 s after the save (median 0.37 s).

**Lab totals.**
First edit with a cold compile: 4.7 s. First edit, warm: 2.48 s from compile start to loaded.
Second edit: 0.71 s.

**Built totals,** from the save to the exit of `wait`: the first edit after `start` 0.74 to 0.76 s, with the warm-up; later edits 0.65 to 0.75 s.

## 8. Commands, events and exit codes

Commands. `start`, `wait`, `shot` and `stop` keep the behavior of the tool the lab app had before stoke (`hot_reload.sh` and `hot_reload_wait.py`), so its callers did not change. `tree` and `wait --check` are new.

| Command | Does |
| --- | --- |
| `start` | hot build, install, launch with the loader, watch; returns after the `ready` event |
| `relaunch` | relaunch the app without a rebuild, empty `drop/`, generation back to 0; exit 1 while `start` or a fresh rebuild builds, or after such a build was stopped halfway (section 7) |
| `wait <file.swift>` | block until the version of the file on disk has an answer, then exit with its code; an edit that cannot be loaded, or a new Swift file, has the app rebuilt and relaunched first (section 7), and `--no-rebuild` answers 2 instead; `--timeout` sets how long, 120 s by default; `wait --event <name>` waits for the next event of that name; `--check` adds the layout checks to an exit 0 (section 9) |
| `tree` | print the screen's text tree (section 9) |
| `shot` | hide the pill, save a simulator screenshot, show the pill |
| `stop` | stop the watcher and the app |
| `totals` | add up this working copy's history: starts and their seconds, reloads and their median time from save to reload, the rebuilds that `wait` answered with, and how many waits exited 1, 2 and 3 |

Every command finds `.stoke.json` from `--settings`, `STOKE_SETTINGS` or the nearest one above the working folder.
`start` takes the simulator from `--device`, `STOKE_DEVICE` or the one booted iPhone simulator, and passes anything after `--` to the app as launch arguments.

**Rule: a session has one app.**
`simctl launch` ends only the app on the simulator it launches on.
An app that an earlier `start` left on another simulator would go on loading edits compiled for the new app, and `wait` would take its answer for the new app's.
So `start`, once its build worked, and `relaunch` end every app of the session before they launch, on whichever simulator it runs.
They find these apps by the session folder in `STOKE_SESSION`, which each was launched with.
They kill those apps, and exit 1 when one still runs 10 seconds later.
The bundle id would also find the app of another working copy, and the process number in the last `ready` is gone after a `start` that emptied the log and then failed to build.
A `start` that fails to build leaves the earlier app running.

`start` runs the watcher as a background process that outlives it; `stop` ends it.
While it runs, the watcher holds a lock on `watcher.lock` in `.stoke/<scheme>/`.
`start`, `relaunch`, `wait` and `stop` find the watcher through that lock: only while it is held do they read the watcher's process number from the file.
A second lock, on `watcher.lock.guard`, is held while a watcher takes the first one and writes its number, and while a command looks.
So a command never reads the number a past watcher left, and its look never makes a starting watcher fail.
A watcher ends as it begins when the `start` or `relaunch` that began it was stopped; run `start` again then.
Two gaps remain: a watcher can end between the look and the signal, and the watcher of stoke 0.2.1 or older does not take the second lock while it starts.
Each `start` begins a new `events.jsonl`, so the log grows only for one session.

Exit codes of `wait`:

| Code | Meaning |
| --- | --- |
| 0 | reloaded: the bundle loaded and the loader confirmed it; or unchanged: only comments or layout changed, so the app already runs this version; or rebuilt: the app was rebuilt from the files on disk and relaunched, printed with its seconds and why |
| 1 | compile error, printed as `path:line:column: error: message`; when the edit needed a rebuild, the error may be in another file |
| 2 | rebuild needed, with the declaration or file and the reason, and no rebuild brought the edit into the app: it failed without a compile error, the file is not part of the app after it either, no watcher runs, or `--no-rebuild`; or the load error |
| 3 | stale, the app ended, the file cannot be read, or nothing came back in time; prints a hint |

**Rule: an exit code never claims a reload that did not happen.**
0 needs the loader's confirmation event for that generation, not just a finished compile.
An unchanged answer prints that the app already runs this version, and claims no reload.
Both hold only while the app that last reported `ready` still runs: once it has ended, `wait` never exits 0.

**Rule: `wait` never waits for a fresh rebuild that has failed.**
Once a fresh rebuild failed, or the watcher that ran it stopped, `wait` answers as if it had never been tried.
While the old app runs, that is 0 for a file version it runs, and an edit still loads.
When the app has ended or the watcher is gone, it is 3 as the stale check below says.
It is 3 too when the rebuild built and its app did not come up: `state.json` then describes the new build, so an old app that still runs is one of another build.
Under every answer `wait` then prints `fresh rebuild failed:` with the reason, such as the compile errors, until an app reports `ready` again.
That includes the 2 for a file that is not part of the hot build, such as an added file that stopped the rebuild itself, the 3 for a file that cannot be read, and the answers while the next load tries the rebuild again.

**Rule: at its timeout `wait` says that an edit is still compiling, or waits for another compile, exactly while that compile goes on.**
The exit code is 3 whatever became of the edit, and the words after `no answer:` say which of these holds:

- the watcher still compiles this version: `is still compiling: its compile began N s ago and goes on`, with the hint to run `wait` again;
- its bundle is in `drop/` and the app has not loaded it: `compiled as generation N, and the app has not loaded it yet`;
- the watcher still compiles an earlier save: `waits for the compile of` that file, or of `its earlier save`, `which began N s ago and goes on`, with the hint to run `wait` again;
- anything else, such as an edit that waits for a fresh rebuild: `nothing came back`.

The watcher does one thing at a time, so its compile of a version is over, or yet to come, once it has started on another file or a fresh rebuild.
So the log also tells a busy watcher from one that has not seen a save yet: while a compile goes on, the watcher takes up no other version, and once that has ended it looks at every file within a moment.
An edit whose rebuild `wait` asked for waits for that compile too.
An edit about to be tried again (section 7) counts as compiling from the event that says so until the watcher starts on something else.

**events.jsonl.**
One JSON object per line, written by the loader and the CLI, with that earlier tool's names and fields kept: `event`, `t`, `file`, `ms`, `reason` and `views`.
New fields: `generation`, `sourceId`, `pid` on `ready`, `seq` on `pill-hidden` and `tree`, `errors` on `failed` and on a `rebuild-failed` with a compile error, and `digest`, the SHA-256 of the file version an event is about.
`wait` takes its exit code from this file, so a human, an agent and a test see the same facts.
Only at its timeout does it look into `drop/` too: the watcher writes no event when a compile ends in a bundle.

| Event | Written by | When |
| --- | --- | --- |
| `ready` | loader | the app's first scene is active and the loader watches `drop/` |
| `left-behind` | CLI | after `relaunch`, a file differs from the build and the watcher does not load it |
| `watching` | CLI | the watcher has handled every file that differed from the build and watches for saves |
| `compiling` | CLI | an allowed edit starts compiling as generation N, or is about to be tried again (section 7), or the edit check found a syntax error and `failed` follows |
| `reloaded` | loader | generation N loaded and two frames were drawn since the `load` notification |
| `failed` | CLI | the edit did not compile; `errors` holds the lines |
| `rebuild` | CLI or loader | the edit check refused the edit, the bundle did not link, or it did not load |
| `unchanged` | CLI | only comments or layout changed, so there is nothing to load |
| `rebuild-asked` | CLI | `wait` asks the watcher for a fresh rebuild; `reason` says which edit needs it |
| `building` | CLI | a fresh rebuild started; `reason` says why |
| `rebuild-failed` | CLI | that rebuild did not build, or its app did not come up; `reason` says why |
| `pill-hidden` | loader | the pill is off screen, two frames later, for `shot` |
| `tree` | loader | `tree.json` holds the screen's elements for request `seq`; a `reason` says why it could not be read |
| `stopped` | CLI | `stop` ran |

`wait` answers the version of the file on disk now, never an earlier one.
The watcher handles the versions of a file in the order they were saved, and writes `compiling`, `unchanged` or a refusal's `rebuild` when it starts on one, or starts on it again, and `left-behind` when `relaunch` finds one it will not load.
`wait` takes the newest of those for the file.
When its digest is the file's digest, the answer is that event, or the outcome of its generation once the loader or linker writes it; otherwise the watcher has not reached this version yet.
An older answer for the same text does not count: when a file goes back to text an earlier generation loaded, the app runs a later one until the watcher loads that text again.

**Stale check.**
Built, after the approach of simless (Apache-2.0); no code was copied.
Each hot build records a source id derived from the files it built.
The CLI writes it into the built app as `stoke-source-id`, and the loader reads it from the installed app and reports it in the `ready` event.
`wait` exits 3 with a hint to run `stoke start` when:

- the `ready` event names another source id than the session's build, so the app runs another build;
- the watcher is not running and the file has no answer yet;
- the watcher left this version of the file behind and has started on no other since.
  After `start` and the fresh rebuild the watcher loads every file that differs from the build, so this happens after `relaunch`: the relaunched app runs the build, not the edits.
  `wait` compares the file's text, never its time: saving the file again without a change gives it a new time and the watcher nothing to load.
- the file cannot be read, for example because it was removed.
- the app that reported `ready` has ended, whether the file was reloaded, had nothing to load or has no answer yet.
  `wait` checks the `ready` event's process each time it reads the log, every 0.05 s, and prints `stale: the app ended (pid N)`.
  An app that ended counts as ended before the simulator has collected its process, and so does one whose process number a later program took over.
  A version that does not compile still answers 1 and one that needs a rebuild 2, since both hold without the app.

None of these holds during a fresh rebuild, which ends the app on purpose: `wait` waits for the new app instead.
A rebuild that `wait` asked for counts as under way from the moment it asked; the watcher looks for an ask ten times a second.
That rebuild is over once it failed or its watcher stopped, and these answers then hold again.

**History.**
Each working copy keeps `history.jsonl` in `.stoke/<scheme>/`, which `start` does not empty, so it outlives sessions.
`start` appends a line once the app is ready, with its seconds and whether it was cold: a cold start found no build folder and compiled the whole app.
`wait <file>` appends a line with its exit code, and for a reload the seconds from the file's save to the loader's `reloaded` event.
For a rebuild it holds the seconds from the build's start to the new app's `ready`, and `totals` then prints `rebuilds by wait: 2, 14.1 s in all` under the reloads.
`stoke totals` adds them up for a report on how a task used hot reload:

```
starts: 2, 16.7 s in all
  cold 11.7 s, warm 5.1 s
reloads: 3, median 0.7 s from save to reload
exit 1, compile error: 1
exit 2, rebuild needed: 1
exit 3, stale or no answer: 1
history: .../.stoke/StokeTestApp/history.jsonl since 2026-12-11T09:45:51Z
```

Two waits that answer one reload, or one rebuild, count it once; each wait counts toward its exit code.
The fresh rebuild after the 50th load and `relaunch` are not starts.

## 9. Screen text tree and layout checks

Built, after the approach of simless (Apache-2.0); no code was copied.

```mermaid
sequenceDiagram
    participant CLI as stoke CLI
    participant Loader as Loader in the app
    CLI->>Loader: control.json: treeSeq + 1
    Loader->>Loader: wait two frames, and for the accessibility bundles after a launch
    Loader->>Loader: walk the windows' accessibility elements
    Loader->>CLI: tree.json, then a tree event
    CLI->>CLI: ask again when a bundle in drop/ had no answer before that event
    CLI->>CLI: print one line per element, or one JSON line per fault
```

**Reading the screen.**
The loader walks every window of the active scene, the pill's left out, as assistive technology would: hidden views, hidden elements and what lies under a modal view are skipped, and so are elements wholly off the screen.
A view with an alpha under 0.01 counts as hidden, and a hidden modal view covers nothing.
Each window is read by itself, so a modal view covers nothing in the windows below its own.
Turning accessibility on makes the simulator load its accessibility bundles over the next seconds, and until then a UIKit control such as a stepper has no elements.
A read waits for them, until UIKit's bundle has loaded and a second has passed with no further one.
Where no bundle carries that name, it waits five seconds from the switch.
The app has no screen between the two steps of a load (section 4), so a read that the loader answered while it had a bundle to load does not count, and the CLI asks again.
The CLI gives a read 30 s in all before it reports that the loader did not answer.
Built: the first read right after a launch answered in about 1.5 to 3 s, longer on a busy computer, and later ones in under 0.3 s.

**Tree lines.**
`tree` prints one line per element, top to bottom, then left to right: role, label, identifier and frame.

```
text "Overlapping controls" 64.2,394.2 273.7x33.7
button "Save" 81,452 140x56
button "" #record 169,448 64x64
```

The label is always quoted, so a missing one shows as `""`; an element with no identifier has no `#` part; the frame is `x,y widthxheight` in screen points.
The roles are `button`, `link`, `switch`, `textfield`, `searchfield`, `slider`, `adjustable`, `key`, `header`, `image`, `text` and `element`.
A text field with no label of its own shows its placeholder, which is what VoiceOver reads.
Text is preferred over JSON or pictures for agents because it is small, diffable and reads in one pass.

**Layout checks.**
`wait --check` runs them on the same elements after any exit 0, and prints one JSON line per fault after the answer line.
A control is a button, link, switch, text field, search field, slider or adjustable element.

| `check` | Reported when | Left out |
| --- | --- | --- |
| `small-tap-target` | the width or height of a control's accessibility frame is under 44 pt, to the tenth of a point that the line prints | controls in a navigation bar, tab bar or toolbar: the system draws a 44 pt button around a smaller element |
| `unlabeled-control` | a control's label is empty or only spaces | nothing |
| `overlapping-controls` | two controls share more than half a point each way | two controls in bars, which the system lays out, and a bar's control over content that scrolls under it, a text view included |

```json
{"check":"small-tap-target","element":{"frame":{"height":18,"width":18,"x":192,"y":471},"identifier":"settings","label":"Settings","role":"button"},"note":"The accessibility frame is under 44 pt. A SwiftUI control may take taps over a larger area, so confirm with Apple's hit-region audit (performAccessibilityAudit(for: .hitRegion)) before changing code."}
```

A `small-tap-target` line carries that `note`.
An overlap names its second control in `other`.
A screen with no fault adds no line.
Findings never change the exit code, which answers the reload.
When the screen cannot be read, `wait --check` prints `layout checks did not run:` with the reason, so silence always means no fault was found.

**Limits.**
This is an accessibility tree, not pixels.
It helps an agent confirm structure and finds common faults.
It does not replace pictures from the UI suites.

- A size is the element's accessibility frame, not where a tap lands.
  A SwiftUI control can take taps past that frame, so `small-tap-target` can name a control whose real tap area is 44 pt or more.
  One 28 pt segment on an iOS simulator took taps across about 60 pt, and Apple's hit-region audit reported nothing for it.
  Confirm with that audit, `performAccessibilityAudit(for: .hitRegion)` in a UI test, before changing code.
- Standard controls report their own frames, so some are named small: on iOS 27.2 a slider is 31 pt high, a segmented control 32 pt, each stepper button about 31 to 32 pt and a plain text field 22 pt.
- A read does not wait for an animation to end, so a screen caught mid-transition reads as it is then.

## 10. How apps pin a release

Built: the settings file, which the CLI reads, and the release binary with its SHA-256 (`scripts/release.sh`).
Built in the first app: its launcher script, which fetches and checks the pinned release.

**Settings file.** `.stoke.json` in the app repo:

```json
{
  "stoke": "1.0.0",
  "checksum": "sha256:<digest of the release binary>",
  "scheme": "MyApp",
  "bundleId": "com.example.myapp",
  "module": "MyApp",
  "compileCondition": "APP_HOT_RELOAD",
  "redrawNotification": "AppHotReloadRedraw"
}
```

Optional keys: `project` or `workspace`, relative to the settings file, when its folder holds more than one; and `configuration` (default `Debug`).
The CLI reads the app's facts and leaves `stoke` and `checksum` to the launcher script.
The app repo adds `.stoke/` to its ignore file: stoke keeps the session there, beside `.stoke.json`.
The test app's settings are `TestApp/.stoke.json`.
An empty `redrawNotification` is refused, since the loader could not ask the app to take its screen down (section 4).

**Pin.** `stoke` is an exact version, never a range.
The app's thin launcher script reads it, fetches that tagged release, caches it by version, and refuses a binary whose SHA-256 differs from `checksum` in `.stoke.json`.
The digest lives in the app repo, not with the release, so a replaced release file is caught.
A build from source records the tag's commit id the same way, since a tag can move.
The loader runs inside the app and the CLI runs with the developer's rights, which is why the pin is checked.

**Release binary.** `scripts/release.sh` builds it with no debug info.
A debug map would name every source and object file by its full path, so the binary would publish the folder it was built in, with the account name when that folder is in a home folder.
The script refuses a binary that names its build folder, as given or resolved, or the home folder of whoever runs it.
With no build path inside, one commit gives the same SHA-256 from any folder when built with the same Xcode at the same install path, which the binary keeps as a library search path.

**Why exact.**
The Swift features in section 12 can change in any Xcode release.
Pinning means an app keeps working until its owner chooses to move, and an upgrade is one reviewed change to one file.

**What an app owns.**
The settings file, the one-file app hook under its compile condition, and the rules that tell screen tasks to iterate in a hot session before running their UI suite.
Everything else lives in stoke.

**What stoke owns.**
The loader, the CLI, the edit check, the event format, and the exit codes.
Apps never copy them.

## 11. Testing

- Unit tests in `Tests/StokeCoreTests`, run by the quick check (`swift test --filter StokeCoreTests`):
  - the edit check: one per allowed and one per refused kind the product requirements list, using the test app's files as fixtures
  - one of those files with each of its signs cut and each line joined to the next: `swiftc` says which of them do not parse, and exactly those answer a compile error
  - reading the compile command from a project in a folder whose name has a space
  - `wait` after a file goes back to text an earlier generation loaded
  - `wait` when the app has ended, for a file with and without an answer or an edit, and when the fresh rebuild ended it on purpose
  - `wait` when the fresh rebuild did not build, when its app ended at launch and when its watcher stopped
  - `wait` on every case of the tables its written spec prints (below), for its answer and for when it asks for a rebuild
  - which rebuild a `wait` reports, and which lines of a failed build are compile errors
  - what `wait` says at its timeout of an edit whose compile took 114 s, and of one saved during that compile
  - whether the app runs, for one that ended a moment ago and for a later program with its process number
  - the watcher's lock: a look halfway through a watcher's start, a watcher's start halfway through a look, and a second watcher
  - `totals` on the history the test app's sessions wrote
  - the tree lines and layout checks, on what the loader read from the test app's layout screens (`Tests/StokeCoreTests/Readings`)
- End to end in `Tests/E2E` (`STOKE_E2E=1 swift test --filter E2E`), on a simulator against the test app in `TestApp/`, as one session in order:
  - a value edit, an added modifier on top of it, a `private` function and a model's computed property each answer 0, and the screen shows the edit
  - a stored-property edit answers 2 with `--no-rebuild` and names the property
  - a bundle with a symbol the app lacks answers 2 with the load error, and the screen keeps the last good code
  - a compile error, and a missing last brace, each answer 1 with the edited file's path and line
  - an added import that breaks unchanged code answers 1 and the screen keeps the last good code; one that a changed body needs answers 0
  - `shot` leaves the pill out of the picture
  - the 50th load triggers the fresh rebuild and relaunch
  - when another file does not compile at the 50th load, a file nobody edited answers 0 and names the failure, and the next load rebuilds once every file compiles
  - when the rebuilt app crashes at launch, `wait` answers 3 and names the failure, also for a later edit
  - when an added file does not compile at the 50th load, `wait` names the failure under each kind of answer but the one at the timeout, also under the 2 for that file
  - after a `start` that failed in a script after the link, or at the link, `relaunch` runs the last build that worked and an edit is compiled for it
  - after a `start` stopped during its build, `relaunch` exits 1 until a `start` works
  - after `relaunch`, an edit made before it answers 3
  - after the app ended, a file nobody edited answers 3
- Rebuilds end to end (`Tests/E2E/RebuildTests.swift`), on the test app's catalog screen, which only its launch arguments open:
  - after one `wait`, a stored-property edit is on the screen of an app relaunched with the same arguments, and the answer names the seconds and the reason
  - a new file joins the app, and a later edit that uses it reloads live
  - an error in another file answers 1 with its line and leaves the app running, and the next `wait` rebuilds
- The simulators these tests create (`Tests/E2E/CreatedSimulatorTests.swift`): each is deleted again, and starts without the services in `Tests/E2E/UnneededServices.swift`.
  Those index, sync and render for minutes after a new simulator's first boot, and on a Mac with few CPUs an edit's compile can then outlast `wait`'s 120 s.
  A simulator named with `STOKE_E2E_DEVICE` keeps its services.
- A second simulator end to end (`Tests/E2E/SecondSimulatorTests.swift`): after a `start` there, an edit answers 0 only once the app on it loaded the edit, the screen shows the edit and no other app loads it
- A written spec of what `wait` answers, `proofs/Rules/Wait.lean`, in Lean 4.
  R9 and R10 below are proved for it, and in the file itself four more rules, for every event log:
  - `wait` never exits 0 once the app that last reported `ready` has ended
  - unless a fresh rebuild is under way, `wait` then answers at once, with 1 or 2 when that is the file's answer and 3 otherwise
  - at its timeout, `wait` says that a version is still compiling exactly while the watcher compiles it (section 8)
  - at its timeout, `wait` says that a version waits for a compile exactly while the watcher compiles another version or file, unless the app has yet to load this version's bundle

  And two for a `wait` whose edit needs a rebuild:
  - it holds only while the watcher runs, and a rebuild is under way or is one that the watcher takes up next
  - it gives up on a rebuild only once the one it asked for is over, or the watcher stopped

  The proofs are about the spec, not the Swift code: the unit tests run the code on two tables of cases that `proofs/cases/wait-answers.lean` and `rebuild-steps.lean` print from the spec, `docs/proofs/wait-answers.txt` and `rebuild-steps.txt`.
- A written spec of the build kept while `start` or a fresh rebuild builds (section 7), `docs/proofs/KeptBuild.lean`, in Lean 4.
  It proves two rules for any number of rebuilds, starts and failures, wherever stoke ends: an edit is compiled only against the build the running app was made from, and `relaunch` never installs a build other than the one the session describes.
  This proof is about the spec too: `KeptBuildTests` stops the Swift code at every step.
  `proofs/Rules/R11.lean` below proves the same two rules and is the one that runs against `stoke`; this file stays while comments in the code name it.
  `R11.lean` also proves that a session never has two apps running, on any number of simulators (section 8).
- The proofs of the rules in section 11.1, run by `sh scripts/proofs.sh`.
  Each has a second half that runs the built `stoke` without a simulator.
  For R4, R6 and R11 that is `start`, `relaunch`, `wait`, the watcher and the fresh rebuild, with the real compiler and linker (`proofs/cases/hotapp.py`).
  Stand-ins take the place of `xcodebuild`, of `simctl` and of the simulator's app, which is a small Mac program here.
  It opens each bundle with the loader's own function, cut from `StokeLoader.m`; the rest of the loader runs in the replays of R5 and R8, and in the end-to-end tests.
  For R3, R7, R9 and R10 small scripts take the place of Xcode and the simulator (`proofs/cases/developer.py`): they build, install and launch, and fail when told to.
  - R1: `proofs/tla/Wait.tla` is a written spec of a person who saves a file, the watcher, the loader, the app, `start`, `relaunch` and `wait`, each acting at any moment.
    TLC tries every order of up to three saves, each with or without a change, or new tries of the same version, one fresh rebuild and one `start` or `relaunch`, with the app, the watcher, a compile, a load, a build and a launch failing anywhere.
    `proofs/cases/R1.py` replays the orders that broke a weakened spec on `stoke`, with a small Mac program as the app, and plays the loader itself.
    The spec has one app, since a session has no more (section 8, proved under R11), and `proofs/cases/simulators.py` replays a `start` on another simulator.
    A rebuild that `wait` asks for is the spec's fresh rebuild, which may begin whenever the watcher is idle.
    `proofs/cases/rebuild.py` asks for them on `stoke`, among others from three waits at once, with an edit saved again meanwhile, with a build or a launch that fails and with the watcher killed, and asks the app what it runs after each exit 0.
    `wait` reads the log before it asks whether the app runs, so the rule holds for the code the app ran when `wait` read the log.
  - R2: `proofs/Rules/R2.lean` proves the rule for a written spec of the edit check, for every file and edit.
    `proofs/cases/R2.txt` lists edits, and the spec and `stoke` must answer each one alike.
    The refusals this rule does not name, such as `App` bodies, overrides and attributes, are not in the spec.
  - R3: `proofs/tla/R3.tla` adds to the spec of R1 what held while `wait` looked, and TLC tries every order of up to two saves, each with or without a change, or new tries, one fresh rebuild and one `start` or `relaunch`.
    A save that leaves the text as it was is no change of the file, so an edit made before `relaunch` stays one however often the file is saved again.
    One look of `wait` reads several files, one after another, so each condition of the rule is one that held during the whole look.
    An edit saved while `start` launches the app is older than the watcher's first read of the files, and that read takes it up all the same.
    It loads, so `wait` waits for it and exits 3 only at its timeout; `wait` waits too until that first read is over.
    A file outside the hot build answers 2 whichever build runs, as R2 says, and one that cannot be read answers 3.
    `proofs/cases/R3.py` replays the rule's cases on `stoke start`, `stoke relaunch`, the watcher and a fresh rebuild.
  - R4: `proofs/tla/Failed.tla` watches the actors of `Wait.tla`, in every order R1 tries, and keeps the last code that loaded whole.
    A failure leaves the app running and is noted down, the app always runs that code, and `wait` answers 1 for a version that does not compile and 2 for one that does not link or load.
    The spec takes from `dlopen` that a bundle loads whole or not at all.
    `proofs/cases/R4.py` replays edits that do not compile, link or load, among others a missing last brace, which the edit check answers itself, and two bundles that the loader takes at once, and asks the app what it runs.
    `proofs/cases/imports.py` does the same for added imports, in every order of two out of seven kinds of edit: one loads only when the whole app compiles with it.
    All the while another file on disk lacks a member that the edited one uses, and that never counts against it.
    Then two edited files break each other, in either order, and each loads once the other no longer stands in its way.
    Last, an edit takes an added import away that a file nobody edited needs by then, and does not load.
    `wait` answers so from the moment the failure is in the log: when the app ended before that, it answers 3.
    It also answers 3 when the app runs another build than the session's (section 8).
    The spec leaves out the pill's file and `state.json`: `R4.py` tries a disk that refuses to write them, and every answer stays the same.
  - R5: `proofs/tla/R5.tla` is a written spec of the loader's rounds: TLC tries every order of up to five bundles and three launches, with any number of frames and edits of the settings between them.
    `proofs/cases/R5.py` runs the loader's two files as they ship in a small Mac program, `proofs/cases/frames.m`, that draws a frame when it is told to.
    It tries every order of up to five steps, each a bundle that opens, one that does not, a frame or the app coming to the front.
    It also runs `stoke start` and `stoke relaunch`, and reads which loader and which notification the app is launched with.
    The rule is about what the loader asks and when: that the hook then takes the screen down shows only end to end.
    An app that an older stoke launched keeps that stoke's loader until the next `start` or `relaunch`.
  - R6: `proofs/tla/Rebuild.tla` counts to 50 as `stoke` does, in every order of up to 103 loads, one rebuild that `wait` asks for and one `start` or `relaunch`, with the app, the watcher, a build and a launch failing anywhere.
    A load is a bundle handed to the loader, and one that did not open counts too.
    The disk may refuse to write the count to `state.json` at the 49th to 51st load.
    The rebuild follows the 50th load, and each later one while a rebuild fails, before the watcher takes another save.
    With fewer loads, one begins only when `wait` asked, and no ask is left lying while the watcher runs.
    `proofs/cases/R6.py` loads 50 edits and more: the rebuild fails and then works, `relaunch` begins the count again, the simulator refuses the new app, the app ended before the 50th load, and the disk refuses `state.json` at the 50th load or until the build is done, or the pill's file.
    Every edit there gets the same object file in place of the compiler's, since only the number of loads counts.
  - R7: `proofs/Rules/R7.lean` proves the rule for a written spec of the watcher's lock, for any number of watchers and commands, whose file calls come in any order and which may end at any of them.
    `proofs/cases/R7.txt` lists who goes next, and `proofs/cases/steps.c`, loaded into the built `stoke`, stops its watcher, `start`, `stop`, `relaunch` and `wait` before each file call on the two locks.
    The spec and `stoke` must take each step alike and come to the same end.
    A command that found a watcher ends there, before it signals it.
    The kernel is taken at its word that a process that ends drops its locks, and the cases kill one at every step.
    A watcher of stoke 0.2.1 or older takes no guard, and both halves of the rule fail for it, as the spec shows.
  - R8: `proofs/Rules/R8.lean` says what a fault is, in the words of section 9, and proves that a spec of the loader's walk and of the three checks finds each one and nothing else, for every screen.
    `proofs/cases/R8.txt` lists screens and how things stand, and the spec and `stoke wait --check` must answer each one alike.
    The loader's two files run as they ship, compiled for a small Mac program, `proofs/cases/screen.m`, that shows each screen in the words of UIKit.
    So the proof takes UIKit at its word: that it has a view's elements ready a second after its accessibility bundles loaded, and that its labels, traits and frames are what a person meets.
    An element that two views hold is not in the spec: the loader reads it once.
    Nor is the order of the lines.
  - R9 and R10: `proofs/Rules/R9.lean` and `proofs/Rules/R10.lean` prove them for the spec of `wait` above, for every event log.
    `proofs/cases/R9.txt` and `R10.txt` list logs with what `wait` finds beside them, and the spec and `stoke wait` must answer each one alike, with what `wait` says at its timeout.
    The script writes most of these logs itself.
    In the others stoke's own watcher loads or refuses an edit, is held up in its compile or in an earlier one, or tries it again later, or its fresh rebuild fails, and the log it writes must be the one in the list.
    That rebuild fails while it copies the kept build, builds, puts the kept build back, installs or launches, or because the watcher is killed, and once the next load tries it again.
    R10 is about waiting for the answer: after an exit 0, `wait --check` also waits up to 30 s for the screen's tree, which that proof leaves out.
- `scripts/check-wait-proof.sh` checks the proof in `docs/proofs`, the six rules proved in `Wait.lean` itself and the tables.
  Run it after a change to `WaitDecision.swift`, `KeptBuild.swift`, `docs/proofs` or `proofs/Rules/Wait.lean`.
- A build check, `scripts/check-normal-builds.sh`: normal Debug and Release builds of the test app carry none of the hot flags, the loader or the hook.
- The screen tree end to end (`Tests/E2E/ScreenTreeTests.swift`), on the screens in `TestApp/StokeTestApp/LayoutScreens.swift`:
  - the tree lists the screen without the pill
  - after a reload, each fault screen reports its one fault and the clean screen reports nothing
  - the first read after `start` holds a sheet's stepper and not the button the sheet covers
  - checks that cannot run say so
- The two-step load end to end (`Tests/E2E/AddedModifierTests.swift`), on an iOS 27.0 simulator with the test app's pushed screen:
  - a modifier added to and then removed from the pushed detail screen each answers 0, the screen shows it and the app keeps running
  - an app that ends while `wait` waits is answered with exit 3 in under 2 s

The [product requirements](PRD.md#61-engine) hold the full list of what the first release must show.
Tests assert behavior of the CLI and the app.
A pass at exit 0 requires the picture to show the edit.

### 11.1 Rules to prove

Each rule is one sentence from the [product requirements](PRD.md) or this document, and the owner approves it by merging it.
`Covers` names the code that could break it.
A change to that code waits for the rule's proof, until a piece in the [build plan](BUILD-PLAN.md) that names the rule is done.
`sh scripts/proofs.sh` runs the proofs.

| Rule | In plain words | Tool | Covers |
|---|---|---|---|
| R1 | No exit code of `stoke wait` claims a reload that did not happen: 0 means the loader confirmed this version of the file, or the app already runs it, and it never exits 0 once the app has ended. | TLA+ | `Package.swift`, `Sources/stoke/Commands.swift`, `Sources/stoke/Generation.swift`, `Sources/stoke/HotBuild.swift`, `Sources/stoke/Loader/StokeLoader.m`, `Sources/stoke/Session.swift`, `Sources/stoke/Shell.swift`, `Sources/stoke/Watcher.swift`, `Sources/stoke/main.swift`, `Sources/StokeCore/AppProcess.swift`, `Sources/StokeCore/BuildSources.swift`, `Sources/StokeCore/CompileCommand.swift`, `Sources/StokeCore/EditCheck.swift`, `Sources/StokeCore/Events.swift`, `Sources/StokeCore/JSONLines.swift`, `Sources/StokeCore/KeptBuild.swift`, `Sources/StokeCore/ReplacementWriter.swift`, `Sources/StokeCore/Settings.swift`, `Sources/StokeCore/SourceModel.swift`, `Sources/StokeCore/WaitDecision.swift`, `Sources/StokeCore/WatcherLock.swift` |
| R2 | A stored property added, removed or changed, a member added or removed, a changed signature, a new type, nested type or enum case, a generic type or function, top-level code, an import removed or changed, a file where only import lines changed or a file outside the hot build is never loaded: it answers rebuild needed. | Lean | `Package.swift`, `Sources/stoke/Commands.swift`, `Sources/stoke/HotBuild.swift`, `Sources/stoke/Session.swift`, `Sources/stoke/Watcher.swift`, `Sources/stoke/main.swift`, `Sources/StokeCore/BuildSources.swift`, `Sources/StokeCore/CompileCommand.swift`, `Sources/StokeCore/EditCheck.swift`, `Sources/StokeCore/Events.swift`, `Sources/StokeCore/JSONLines.swift`, `Sources/StokeCore/KeptBuild.swift`, `Sources/StokeCore/SourceModel.swift`, `Sources/StokeCore/WaitDecision.swift` |
| R3 | Except during the fresh rebuild, the command `stoke wait` answers 3 when the app runs another build than the session's; when the app has ended and the file version neither fails to compile nor needs a rebuild; and when a file version has no answer and either the watcher is stopped, or the file differs from the build and changed before the watcher last began reading. | TLA+ | `Sources/stoke/Commands.swift`, `Sources/stoke/HotBuild.swift`, `Sources/stoke/Loader/StokeLoader.m`, `Sources/stoke/Session.swift`, `Sources/stoke/Watcher.swift`, `Sources/stoke/main.swift`, `Sources/StokeCore/AppProcess.swift`, `Sources/StokeCore/BuildSources.swift`, `Sources/StokeCore/Events.swift`, `Sources/StokeCore/JSONLines.swift`, `Sources/StokeCore/KeptBuild.swift`, `Sources/StokeCore/WaitDecision.swift`, `Sources/StokeCore/WatcherLock.swift` |
| R4 | A compile error answers 1 and a failed load answers 2, and both leave the app running the last good code. | TLA+ | `Package.swift`, `Sources/stoke/Commands.swift`, `Sources/stoke/Generation.swift`, `Sources/stoke/Loader/StokeLoader.m`, `Sources/stoke/Session.swift`, `Sources/stoke/Shell.swift`, `Sources/stoke/Watcher.swift`, `Sources/stoke/main.swift`, `Sources/StokeCore/AppProcess.swift`, `Sources/StokeCore/Events.swift`, `Sources/StokeCore/JSONLines.swift`, `Sources/StokeCore/KeptBuild.swift`, `Sources/StokeCore/ReplacementWriter.swift`, `Sources/StokeCore/SourceModel.swift`, `Sources/StokeCore/WaitDecision.swift` |
| R5 | stoke loads new code only two frames after it has asked the app to take its screen down. | TLA+ | `Sources/stoke/HotBuild.swift`, `Sources/stoke/Loader/StokeLoader.m`, `Sources/StokeCore/Settings.swift` |
| R6 | The 50th load triggers a fresh rebuild, and a relaunch of the app once that build worked. | TLA+ | `Sources/stoke/Commands.swift`, `Sources/stoke/HotBuild.swift`, `Sources/stoke/Session.swift`, `Sources/stoke/Watcher.swift`, `Sources/StokeCore/KeptBuild.swift` |
| R7 | A command never reads the process number a past watcher left, and its look never makes a starting watcher fail, when the watcher is newer than stoke 0.2.1. | Lean | `Sources/stoke/Commands.swift`, `Sources/stoke/main.swift`, `Sources/StokeCore/WatcherLock.swift` |
| R8 | With `--check`, `stoke wait` reports each fault its three layout checks describe, and says so when they could not run. | Lean | `Sources/stoke/Commands.swift`, `Sources/stoke/Loader/StokeLoader.m`, `Sources/stoke/Loader/StokeTree.m`, `Sources/stoke/Session.swift`, `Sources/stoke/main.swift`, `Sources/StokeCore/AppProcess.swift`, `Sources/StokeCore/Events.swift`, `Sources/StokeCore/JSONLines.swift`, `Sources/StokeCore/LayoutChecks.swift`, `Sources/StokeCore/ScreenTree.swift` |
| R9 | The command `stoke wait` never waits for a fresh rebuild that has failed: once it failed, or the watcher that ran it stopped, `wait` answers from the app and the watcher as they are now, as if the rebuild had never been tried, and prints why until an app reports `ready` again. | Lean | `Sources/stoke/Commands.swift`, `Sources/stoke/HotBuild.swift`, `Sources/stoke/Loader/StokeLoader.m`, `Sources/stoke/Session.swift`, `Sources/stoke/Shell.swift`, `Sources/stoke/Watcher.swift`, `Sources/stoke/main.swift`, `Sources/StokeCore/AppProcess.swift`, `Sources/StokeCore/BuildSources.swift`, `Sources/StokeCore/Events.swift`, `Sources/StokeCore/JSONLines.swift`, `Sources/StokeCore/KeptBuild.swift`, `Sources/StokeCore/WaitDecision.swift`, `Sources/StokeCore/WatcherLock.swift` |
| R10 | With no fresh rebuild under way, `stoke wait` keeps waiting only while the app and the watcher run and this version of the file has no answer yet. | Lean | `Sources/stoke/Commands.swift`, `Sources/stoke/HotBuild.swift`, `Sources/stoke/Loader/StokeLoader.m`, `Sources/stoke/Session.swift`, `Sources/stoke/Watcher.swift`, `Sources/stoke/main.swift`, `Sources/StokeCore/AppProcess.swift`, `Sources/StokeCore/BuildSources.swift`, `Sources/StokeCore/Events.swift`, `Sources/StokeCore/JSONLines.swift`, `Sources/StokeCore/WaitDecision.swift`, `Sources/StokeCore/WatcherLock.swift` |
| R11 | An edit is compiled only against the build the running app was made from. | Lean | `Sources/stoke/Commands.swift`, `Sources/stoke/Generation.swift`, `Sources/stoke/HotBuild.swift`, `Sources/stoke/Session.swift`, `Sources/stoke/Shell.swift`, `Sources/stoke/Watcher.swift`, `Sources/stoke/main.swift`, `Sources/StokeCore/AppProcess.swift`, `Sources/StokeCore/CompileCommand.swift`, `Sources/StokeCore/KeptBuild.swift`, `Sources/StokeCore/Settings.swift`, `Sources/StokeCore/WatcherLock.swift` |

Where each rule comes from: R1 PRD goal 3 and section 8 here; R2 PRD section 4; R3 PRD section 6.1 and section 8 here; R4 PRD sections 4 and 6.1; R5 section 4 here; R6 PRD section 6.1 and section 7 here; R7 section 8 here; R8 PRD section 6.2 and section 9 here; R9 PRD section 6.1 and section 8 here; R10 section 11 here; R11 PRD section 6.1 and section 7 here.

R1 to R11 are proved in [`proofs/`](../proofs) ([section 11](#11-testing)).

What a proof takes as given or leaves out is at the top of its spec.

## 12. What stoke relies on, and what breaks

The first six rows are not public Swift.
The next three are documented Xcode and simctl behavior that can still change.
The last is a private simulator call.
The failure column is inference from how Swift and the tools behave; no change was tried.

| Feature | Relied on for | If an Xcode release changes it |
| --- | --- | --- |
| `@_dynamicReplacement(for:)` | swapping bodies at runtime | hot reload stops; every edit loads wrongly or fails to load |
| `@_private(sourceFile:) import` | reaching private members | replacement of private members fails to compile; exit 1 |
| `-enable-implicit-dynamic` | making all functions replaceable | Swift rejects `@_dynamicReplacement` of a declaration not marked dynamic; compile error, exit 1 |
| `-enable-private-imports` | letting `@_private(sourceFile:) import` compile | every replacement fails to compile; exit 1 |
| `SWIFT_ENABLE_OPAQUE_TYPE_ERASURE` | `some View` replacement | added modifiers fail to bind |
| `swiftc -vfsoverlay`, a flag its help hides | checking the whole app with an edit that is not in the build | an edit that adds an import answers exit 1; other edits load |
| `ENABLE_DEBUG_DYLIB=NO` | one executable | symbols live elsewhere; bundles fail to bind |
| `SIMCTL_CHILD_DYLD_INSERT_LIBRARIES` | loader insertion | no loader, `start` fails |
| the `builtin-SwiftDriver` line in `xcodebuild` output | the module's compile command | no line found, `start` fails |
| `_AXSSetAutomationEnabled` in `libAccessibility.dylib` | making SwiftUI build its accessibility elements for the tree | `tree` prints little or nothing; reloading still works |

A break stops hot reload.
It never affects an app's normal builds, because the flags and the hook live only in the hot build.
Mitigation: pinned versions, a test app run against each new Xcode, and failing loudly at `start` instead of at the first edit.
HotReloadKit's README says Xcode Previews use the same replacement feature, which makes a removal less likely but not impossible.
That is inference.

Other limits: simulator only; Swift cannot unload code, so memory grows until the 50-load rebuild.

## 13. Decisions with more than one sound direction

For each: what was chosen, what was left, and why.

1. **Check edits with SwiftSyntax before compiling, versus compile and see.**
   Chosen: check first.
   It answers "rebuild needed" in well under a second and names the declaration, which an agent can act on.
   Cost: a SwiftSyntax dependency, pinned exactly, and a check that can be too strict.
   Left: compile first and catch link failures, which reports late and cannot see edits that compile but bind wrongly.
2. **Swift's own replacement, versus a runtime like InjectionLite's interposing.**
   Chosen: replacement with type erasure.
   It reloads added modifiers live, which interposing cannot.
   Cost: non-public features (section 12).
   Left: interposing, which uses only linker features but needs a full rebuild for structural edits.
3. **A separate loader inserted at launch, versus a package the app links.**
   Chosen: inserted.
   The app project stays untouched, and a normal build cannot carry it.
   Cost: the simulator only.
   Left: a linked package, which would also work on devices but would sit in app targets.
4. **Compile command from the hot build's output, versus `-showBuildSettings`.**
   Chosen, once built: the module's own `builtin-SwiftDriver` line, read once per hot build.
   It holds every flag the module compiled with, including those Xcode adds that no setting lists.
   Left: `-showBuildSettings`, the design's first choice, which missed the default actor isolation and upcoming features and so compiled replacements differently from the app.
5. **Whole-root redraw, versus per-view hooks.**
   Chosen: root redraw.
   Keeps views clean.
   Cost: sheets close, scroll resets.
   Left: per-view hooks, roughly one added line in each of about 220 views in the lab app.
6. **Text tree for agents, versus JSON or screenshots.**
   Chosen: compact text lines, with JSON lines only for check findings.
   Smaller for agents, readable by humans.
   Left: pictures, which stay the evidence from UI suites.
7. **Settings file and a thin script per app, versus a global install.**
   Chosen: per-app exact pin, so every app moves on its own schedule.
8. **Take the screen down while code loads, versus redraw after loading.**
   Chosen, in 0.2.1: the loader asks the hook to take the screen down, loads, then asks it to build the screen again.
   It keeps iOS 27.0 from ending the app on an added or removed modifier (section 4).
   Cost: apps change their hook once, and the screen is empty for a few frames on each load.
   Left: redraw after loading, which 0.2.0 did and which iOS 27.2 tolerates.
9. **Read the tree inside the app, versus from the Mac.**
   Chosen: the loader reads it, since it is already in the app and needs nothing installed.
   Cost: one private call to turn accessibility on.
   Left: an outside tool such as a UI test runner, which would add a build and a dependency to each read.

## 14. Cases the lab did not try

Built, each on the repository's test app with Xcode 27.2, as the [product requirements](PRD.md#61-engine) ask.
Times run from the save to the exit of `wait`.

| Case | Result |
| --- | --- |
| The SwiftSyntax edit check | built; a unit test for each kind of edit the product requirements list (section 6) |
| A stored-property edit | refused before compiling, naming the property and the reason; `wait` then rebuilds and relaunches the app |
| A large view file: the 437-line catalog view | a color and a text edit in its header answered 0 in 0.85 s, then 0.87 s, with the change on screen |
| Model code outside views | an edit to a computed property of an `@Observable` model answered 0, with the change on screen |
| An iPad simulator (iPad Pro 11-inch, iOS 27.2) | a value edit and an added modifier each answered 0 in 1.7 s on a just-booted simulator, with the change on screen |
| An added or removed modifier on a pushed screen, iOS 27.0 simulator | with the one-step load the app ended and `wait` waited out its timeout; with the two-step load and the phase hook each answered 0 with the change on screen (section 4) |
| An app that targets iOS 17 | the test app's iOS 17 target compiled replacements for `arm64-apple-ios17.0-simulator`; a value edit and an added modifier answered 0 in 0.72 s and 0.66 s, with the change on screen |

The iOS 17 target ran on the iOS 27.2 simulator: no iOS 17 simulator runtime was installed, so an iOS 17 runtime is still untried.
Also unmeasured: the cost of the hot build's type erasure and dynamic calls.

## 15. Design summary, non-goals, risk and license

Moved here from the README.

### Design summary

- **Hot build.**
  The app is built once into its own build folder, with the project file untouched.
  Flags: `ENABLE_DEBUG_DYLIB=NO`, `SWIFT_ENABLE_OPAQUE_TYPE_ERASURE=YES`, `-Xfrontend -enable-implicit-dynamic`, `-Xfrontend -enable-private-imports`, `-Xlinker -export_dynamic`, and an app-specific compile condition.
- **Loader.**
  A small Objective-C dynamic library is inserted into the simulator app with `SIMCTL_CHILD_DYLD_INSERT_LIBRARIES`.
  It watches a drop folder, asks the app's hook to take the screen down, loads each new bundle with `dlopen`, asks the hook to build the screen again, writes `events.jsonl` lines and draws a status pill.
  It never links into an app.
- **Command-line tool.**
  A Swift tool using SwiftSyntax watches the working copy, compares the edited file with the file as built, and writes a replacement file using `@_dynamicReplacement`.
  It compiles and links the replacement as a bundle, and a later edit is on screen about 0.7 s after the save.
- **Edit check.**
  Allowed: bodies of computed properties and functions on non-generic top-level types.
  Anything else (stored properties, added or removed members, signatures, new types, enum cases, generics) is refused with the declaration and reason, before compiling, and `wait` has the app rebuilt and relaunched.
- **Generations.**
  Each load chains on the last.
  After 50 loads the tool rebuilds and relaunches, because Swift cannot unload code.
- **Commands.** `start`, `relaunch`, `wait` (exit 0 reloaded or rebuilt, 1 compile error, 2 rebuild needed, 3 stale, app ended or no answer in time), `tree`, `shot`, `stop`, `totals`.
  Exit codes never claim a reload that did not happen.
- **Screen checks.**
  A text tree of the screen's accessibility elements, plus checks for small tap targets, unlabeled controls and overlaps.

### Why

In a lab run on a real app (Xcode 27.2, iPhone simulator), an edit that added a fade showed on screen in 2.5 s with no rebuild.
InjectionLite needed 16.7 s for the same edit, because it falls back to a full rebuild, install and relaunch when an edit adds a modifier.
InjectionLite answered a value edit at 2.7 s and stoke loaded a second edit in 0.7 s, so the largest gain is in structural view edits.

### Not goals

Physical devices, Release builds, keeping open sheets across a reload.

### Risk

`@_dynamicReplacement`, `@_private` imports and the two frontend flags are not public Swift.
An Xcode release could break them.
That stops hot reload, never the apps.

### License

stoke is licensed under the Apache License, Version 2.0.
See [LICENSE](../LICENSE).

Apache-2.0 was chosen because stoke follows the approach of an MIT project and an Apache-2.0 project and can carry code from both cleanly, with an explicit patent grant.
The engine copies no code from either, as section 6 of this document says.
