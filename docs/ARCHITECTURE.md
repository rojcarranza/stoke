# stoke architecture

Status: design.
No engine code exists yet.
This document says how stoke will work, which parts a lab run has already shown, and which parts are still design.

Labels used below:

- **Lab** - ran on a real app (a real SwiftUI app, Xcode 27.2, Swift 6.4.2, iPhone 18 Pro simulator on iOS 27.0).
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

```
 app repo                         stoke                          simulator
 --------                         -----                          ---------
 .stoke.json  --- pinned ---->  stoke CLI (Swift, SwiftSyntax)
 (settings)                       |  start / relaunch / wait / tree / shot / stop
                                  |
   Swift file saved  --watch-->   edit check  --refused--> exit 2 (before compiling)
                                  |  allowed
                                  v
                                  replacement file (@_dynamicReplacement)
                                  |  swiftc -emit-object, clang -bundle
                                  v
                                  gen-N.bundle  --written to-->  drop folder
                                                                    |
                                  loader (Objective-C dylib,  <-----+  watches it
                                  inserted into the app)
                                    dlopen -> redraw notification -> events.jsonl
                                                                    |
                                  wait / tree read  <---------------+
```

| Part | Language | Runs where | Job |
| --- | --- | --- | --- |
| Hot build | xcodebuild settings | Mac | builds the app once with replacement enabled |
| Loader | Objective-C | inside the simulator app | loads bundles, redraws, logs, draws status pill |
| CLI | Swift | Mac | watches, checks edits, compiles, links, reports |
| Session folder | files | Mac, shared with the simulator | `drop/`, `control.json` and `events.jsonl` (section 4) |
| Settings file | JSON | in the app repo | names the app's scheme, bundle id, module and hooks |
| App hook | Swift, 1 file | in the app repo | observes the redraw notification, redraws the root |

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
| no compilation cache | Design. The lab app's current tool turns the cache off because the build log then holds `llvmcas://` references that InjectionLite cannot read. stoke does not read that log, so whether it needs this setting is open until the engine is built. |

`$(inherited)` keeps the app's own flags.
Flags passed bare would replace them.

Lab: the app built and ran with these flags, project file untouched.

Cost: every function is dynamic and every `some View` is type-erased in the hot build.
It may run slower and animations may differ slightly from a normal build.
UI suites and pictures that count as evidence must come from a normal build, never from the hot build.

Design: stoke reads the compile search paths, module name, target triple and SDK from `xcodebuild -showBuildSettings`, not from the build log.
Inference: InjectionLite's rescan of the build log and its retries are the likely reason it takes about 16 s to report a compile error; stoke avoids that step.

## 4. Loader

A small Objective-C dynamic library, written once, reused by every app.

**Insertion.**
The CLI launches the app with `simctl launch` and the variable `SIMCTL_CHILD_DYLD_INSERT_LIBRARIES` pointing at the loader.
The loader never links into an app, so the app's project, dependencies and shipping binary stay untouched (lab: a 40-line loader worked this way).

**Drop folder.**
The loader watches `drop/` in the session folder (section 4) for new bundles named by generation number.
For each new bundle it:

1. Loads it with `dlopen(RTLD_NOW | RTLD_LOCAL)`.
2. Posts the app's redraw notification (section 5).
3. Appends one line to `events.jsonl` (section 8).
4. Updates the status pill.

Lab: loading took 6.2 ms for the first bundle and 3.6 ms for the second.

`RTLD_NOW` makes a bundle with an unresolved symbol fail at load, which the loader answers with a `rebuild` event naming the load error, so `wait` exits 2 as today's tool does.
A failed load is never reported as reloaded.

**Status pill.**
A small overlay in the hot build only: idle, reloaded (with generation), compile error, rebuild needed.
Its purpose is to make a human or a screenshot show which state the app is in.

**Channels between the CLI and the loader.**
The simulator shares the Mac's file system, so both sides use one session folder on the Mac.
Design:

| Direction | Channel | Carries |
| --- | --- | --- |
| CLI to loader | `drop/` folder | one bundle per generation |
| CLI to loader | `control.json`, watched by the loader | pill state the loader cannot know (compile error with a short message, rebuild needed with the reason), and a request to hide or show the pill, which `shot` uses |
| CLI to loader | launch environment | the session folder path |
| CLI to app bundle | `stoke-source-id` file, written into the built app after the hot build and before install | the build's source id, which the loader reads from the installed app |
| loader to CLI | `events.jsonl` | `ready` (with the source id read from the installed app), `pill-hidden`, `reloaded`, and `rebuild` for a failed load |
| CLI to `events.jsonl` | same file | `compiling`, `failed` (compile error) and `rebuild` (edit check refusal), written by the CLI |

`start` and `relaunch` empty `drop/` before launching, so a relaunched loader never loads a bundle built against an older executable.

**Accessibility.**
In the hot build, the loader also turns accessibility on, so the text tree (section 9) can read it.
Design.

## 5. App hook

The app repo adds one file and one call, both under the app's hot compile condition.
The file observes a named notification and invalidates the root so SwiftUI re-evaluates the replaced bodies.
The notification name comes from the settings file.

The root redraw is the cheapest way to make replaced bodies show without lines in each view.
Its cost is that it resets sheets and scroll.
An earlier plan for the lab app chose it over per-view hooks, and stoke keeps that choice.

## 6. Edit check

Runs in the CLI before any compile.
Design, ported from HotReloadKit's replacement planner (MIT, see NOTICE).

The CLI keeps a copy of each source file **as built**.
On save it parses both the built copy and the edited file with SwiftSyntax and compares them declaration by declaration.

| Edit | Answer |
| --- | --- |
| Body of a function or computed property on a non-generic top-level type, `private` ones included | allowed, replaced |
| Stored property added, removed or changed | exit 2, names the declaration |
| Member added or removed | exit 2 |
| Signature changed (name, parameters, return type) | exit 2 |
| New type, enum case, nested type | exit 2 |
| Generic type or generic function | exit 2 |
| Top-level code | exit 2 |
| File not in the built set | exit 2 |

Every refusal names the declaration and the reason, before compiling.
Refusing early is why "rebuild needed" answers in under a second (lab with InjectionLite: 0.92 s, though stoke's check is not built yet).

The check is conservative on purpose.
It may refuse an edit that would have worked.
It must never allow one that cannot be replaced correctly, because the failure mode of a wrong allow is a reload that looks done and is not.

**Open point.**
Whether a type that is generic by its context (a member of a generic outer type) is refused or only warned.
First version refuses.

Not tried: stored-property edits, model code outside views, large files (a 424-line view file is the first test).

## 7. Compile and link

For each accepted edit the CLI writes a replacement file, compiles it and links it.

**Replacement file.**
Design, shaped by the lab's hand-written files:

```swift
@_private(sourceFile: "MyView.swift") import MyApp
import SwiftUI            // the original file's imports, copied

extension MyView {
    @_dynamicReplacement(for: body)
    var stoke_body: some View { /* edited body */ }

    @_dynamicReplacement(for: tile(_:selected:))
    private func stoke_tile(_ p: Item, selected: Bool) -> some View { /* edited */ }
}
```

Each changed body, computed property or function gets one replacement, private ones included.

**Compile.**

```
swiftc -emit-object -parse-as-library -module-name Stoke_<app>_gen<N> \
       <paths, target, SDK, conditions from -showBuildSettings> replacement.swift
```

A unique module name per generation avoids symbol collisions between generations.

**Link.**

```
clang -bundle -bundle_loader <app executable> -o gen-<N>.bundle gen-<N>.o
```

`-bundle_loader` binds the bundle to the running app's executable, which is why the hot build exports its symbols.

**Generations.**
Each load chains on the previous one.
When generation 2 replaces the same body, it replaces generation 1's replacement.
Lab: a second generation loaded 0.71 s from compile start.
Three more compiles took 0.63 to 0.65 s.

**Fresh rebuild.**
Swift cannot unload code, so every loaded generation stays in memory.
After 50 loads the CLI rebuilds and relaunches.
A new hot build also resets the built-copy baseline for the edit check.
The limit is HotReloadKit's; tune it from measurement.

**Compile errors.** swiftc output is parsed into `path:line:column: error: message`, written as a `failed` event with an `errors` field, and answered as exit 1. The app keeps running the previous generation.
Inference: reported in about 1 s, since a good compile takes 0.63 s. Not measured.

**Lab totals.**
First edit with a cold compile: 4.7 s. First edit, warm: 2.48 s from compile start to loaded.
Second edit: 0.71 s.

## 8. Commands, events and exit codes

Commands. `start`, `wait`, `shot` and `stop` keep the behavior of the lab app's current tool (`hot_reload.sh` and `hot_reload_wait.py`) so callers do not change. `tree` is new.

| Command | Does |
| --- | --- |
| `start` | hot build, install, launch with the loader, watch; returns after the `ready` event |
| `relaunch` | relaunch the app without a rebuild, empty `drop/`, generation back to 0 |
| `wait <file.swift>` | block until the first reload of that file that began after its last change, then exit with its code; `wait --event <name>` waits for a named event, as `start` and `shot` do for `ready` and `pill-hidden` |
| `tree` | new: print the screen's text tree (section 9) |
| `shot` | hide the pill, save a simulator screenshot, show the pill |
| `stop` | stop the watcher and the session |

Exit codes of `wait`:

| Code | Meaning |
| --- | --- |
| 0 | reloaded: the bundle loaded and the loader confirmed it |
| 1 | compile error, printed as `path:line:column: error: message` |
| 2 | rebuild needed, with the declaration and reason |
| 3 | stale, or nothing came back in time; prints a hint |

**Rule: an exit code never claims a reload that did not happen.**
0 needs the loader's confirmation event for that generation, not just a finished compile.

**events.jsonl.**
One JSON object per line, written by the loader and the CLI, with today's names and fields kept: `event` (`ready`, `compiling`, `reloaded`, `failed`, `rebuild`, `pill-hidden`), `t`, `file`, `ms`, `reason` and `views`.
New fields: `generation`, `sourceId` and, on `failed`, `errors` (the CLI compiles, so it has them; today's tool reads them from the app's output). `wait` reads this file and nothing else, so a human, an agent and a test see the same facts.

**Stale check.**
Design, from simless (Apache-2.0).
Each hot build records a source id derived from the files it built.
The CLI writes it into the built app as `stoke-source-id`, and the loader reads it from the installed app and reports it in the `ready` event. `wait` compares that `sourceId` with the files on disk, and exits 3 with a warning when the app runs older code than the files.
This catches a watcher that died, an edit made before `start`, and a relaunch from an old build.

## 9. Screen text tree and layout checks

Design, from simless's approach (Apache-2.0).
Planned as the second milestone, after the engine.

`tree` prints the accessibility elements of the current screen as compact text, one line per element: role, label, identifier and frame.
Text is preferred over JSON or pictures for agents because it is small, diffable and reads in one pass.

After a reload, `wait` can add layout checks, as JSON lines naming the element and frame:

- tap target under 44 pt
- control with no accessibility label
- overlapping controls

The checks run on the same tree.
Tests use fixture screens with each fault and one with none.

Limit: this is an accessibility tree, not pixels.
It helps an agent confirm structure and finds common faults.
It does not replace pictures from the UI suites.

## 10. How apps pin a release

Design.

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

**Pin.** `stoke` is an exact version, never a range.
The app's thin launcher script reads it, fetches that tagged release, caches it by version, and refuses a binary whose SHA-256 differs from `checksum` in `.stoke.json`.
The digest lives in the app repo, not with the release, so a replaced release file is caught.
A build from source records the tag's commit id the same way, since a tag can move.
The loader runs inside the app and the CLI runs with the developer's rights, which is why the pin is checked.

**Why exact.**
The Swift features in section 12 can change in any Xcode release.
Pinning means an app keeps working until its owner chooses to move, and an upgrade is one reviewed change to one file.

**What an app owns.**
The settings file, the one-file app hook under its compile condition, and the rules that tell screen tasks to iterate in a hot session before running their UI suite.
Everything else lives in stoke.

**What stoke owns.**
The loader, the CLI, the edit check, the event format, and the exit codes.
Apps never copy them.

Rollout order: the lab app first, replacing its current tool, then other apps.
An app with no code yet pins it when it has some.

## 11. Testing

- Unit tests of the edit check: one per allowed and one per refused kind, from real Swift fixtures.
- End to end on a simulator against a small SwiftUI test app kept in this repository:
  - value edit and added modifier answer 0, with pictures
  - stored-property edit answers 2
  - compile error answers 1 with `path:line:column: error: message`
  - second generation loads on the first
  - the 50th load triggers the fresh rebuild
- A build check: normal Debug and Release builds of the test app carry none of the hot flags, the loader or the hook.
- Screen-tree fixtures, once built.

Tests assert behavior of the CLI and the app.
A pass at exit 0 requires the picture to show the edit.

## 12. What stoke relies on, and what breaks

The first five rows are not public Swift.
The last three are documented Xcode and simctl behavior that can still change.
The failure column is inference from how Swift and the tools behave; no change was tried.

| Feature | Relied on for | If an Xcode release changes it |
| --- | --- | --- |
| `@_dynamicReplacement(for:)` | swapping bodies at runtime | hot reload stops; every edit loads wrongly or fails to load |
| `@_private(sourceFile:) import` | reaching private members | replacement of private members fails to compile; exit 1 |
| `-enable-implicit-dynamic` | making all functions replaceable | Swift rejects `@_dynamicReplacement` of a declaration not marked dynamic; compile error, exit 1 |
| `-enable-private-imports` | letting `@_private(sourceFile:) import` compile | every replacement fails to compile; exit 1 |
| `SWIFT_ENABLE_OPAQUE_TYPE_ERASURE` | `some View` replacement | added modifiers fail to bind |
| `ENABLE_DEBUG_DYLIB=NO` | one executable | symbols live elsewhere; bundles fail to bind |
| `SIMCTL_CHILD_DYLD_INSERT_LIBRARIES` | loader insertion | no loader, `start` fails |
| `xcodebuild -showBuildSettings` | compile settings | settings missing, `start` fails |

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
4. **Compile settings from `-showBuildSettings`, versus the build log.**
   Chosen: settings.
   Deterministic and quick.
   Left: log parsing, which is the likely (inferred, not measured) reason InjectionLite takes about 16 s to report an error.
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

## 14. Third-party code

Adapted code keeps its notices in `NOTICE` and `LICENSES`:

- HotReloadKit, MIT: the edit check and the 50-load rebuild limit.
- simless, Apache-2.0: the text tree, the layout checks and the stale check.

InjectionLite, InjectionNext, Inject, HotSwiftUI and SwiftReload were studied.
No code is taken from them.
SwiftReload has no license, so only its idea (SwiftPM apps only) is noted.

## 15. Not yet tried

The lab did not try: the SwiftSyntax edit check itself, a stored-property edit, a large view file, model code outside views, the iPad, or an older iOS target such as iOS 17.
Each is a test in section 11 before the first release.
Also unmeasured: a compile error's report time, and the cost of the hot build's type erasure and dynamic calls.
