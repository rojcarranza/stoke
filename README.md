# stoke

Hot reload for iOS apps. Edit a Swift file, and the changed code is swapped into the app already running in the simulator, with no rebuild.

Status: the engine ([0.1.0](docs/PRD.md#61-engine)) and the screen tree with its layout checks ([0.2.0](docs/PRD.md#62-screen-tree-and-layout-checks)) are built.
0.2.1 keeps an added or removed modifier from ending the app on iOS 27.0, answers at once when the app ends during `wait`, and keeps a history for `stoke totals`.
The first app's switch to stoke comes next.
How it works is in the [architecture document](docs/ARCHITECTURE.md).

## Use

An app repository adds `.stoke.json` (see [section 10 of the architecture](docs/ARCHITECTURE.md#10-how-apps-pin-a-release)) and a one-file redraw hook under its hot compile condition, such as the test app's `TestApp/StokeTestApp/HotReloadRedraw.swift`.
The hook takes the app's root off the screen when the notification's `phase` is `unload` and builds it again when it is `load` ([section 5](docs/ARCHITECTURE.md#5-app-hook)).
A hook written for 0.2.0, which only redraws, can let iOS 27.0 end the app on an added or removed modifier.
Then, from the app repository, with an iPhone simulator booted:

```sh
stoke start                      # hot build, install, launch with the loader; returns when the app is ready
# edit a Swift file
stoke wait Sources/MyView.swift  # 0 reloaded, 1 compile error, 2 rebuild needed, 3 stale, app ended or no answer
stoke shot                       # screenshot without the status pill; prints its path
stoke tree                       # the screen's accessibility elements, one line each
stoke wait --check Sources/MyView.swift   # also one JSON line per layout fault after an exit 0
stoke stop
stoke totals                     # starts and their seconds, reloads and their median, exit 1, 2 and 3 counts
```

`start` uses the one booted iPhone simulator, or the one named by `--device <udid>` or `STOKE_DEVICE`.
Words after `--` go to the app as launch arguments, such as `stoke start -- -screen catalog`.
`stoke relaunch` starts the same build again with no loaded edits.
The session's files, including `events.jsonl`, live in `.stoke/<scheme>/` beside `.stoke.json`, which the app repository should ignore.
`history.jsonl` there keeps each start and `wait` answer across sessions; `stoke totals` adds them up for a report on how a task used hot reload.

`tree` prints each element as its role, label, identifier and frame in points, such as `button "Save" #save 81,452 140x56`.
`wait --check` reports a tap target under 44 pt, a control with no accessibility label and overlapping controls, as the [architecture document](docs/ARCHITECTURE.md#9-screen-text-tree-and-layout-checks) describes.
The tap target check compares the accessibility frame with 44 pt, so it can name a SwiftUI control whose real tap area is larger.
Confirm with Apple's hit-region audit, `performAccessibilityAudit(for: .hitRegion)` in a UI test, before changing code.

## Build and test

- `swift build --build-tests && swift test --filter StokeCoreTests` builds the tool and runs the unit tests.
- `STOKE_E2E=1 swift test --filter E2E` runs the end-to-end tests on a simulator against the test app in `TestApp`; without `STOKE_E2E=1` they are skipped.
  `AddedModifierTests` needs the iOS 27.0 simulator runtime; `STOKE_E2E_IOS27_0_DEVICE` names a simulator on it to reuse.
- `scripts/check-normal-builds.sh` shows that the test app's normal Debug and Release builds carry no hot pieces.
- `scripts/release.sh v0.2.1` builds the release binary and prints its SHA-256.
  The binary holds no path of the folder or account that built it, and the same commit gives the same SHA-256 from any folder with the same Xcode at the same install path.

## Why

In a lab run on a real app (Xcode 27.2, iPhone simulator), an edit that added a fade showed on screen in 2.5 s with no rebuild. InjectionLite needed 16.7 s for the same edit, because it falls back to a full rebuild, install and relaunch when an edit adds a modifier. InjectionLite answered a value edit at 2.7 s and stoke loaded a second edit in 0.7 s, so the largest gain is in structural view edits.

## Design summary

- **Hot build.** The app is built once into its own build folder, with the project file untouched. Flags: `ENABLE_DEBUG_DYLIB=NO`, `SWIFT_ENABLE_OPAQUE_TYPE_ERASURE=YES`, `-Xfrontend -enable-implicit-dynamic`, `-Xfrontend -enable-private-imports`, `-Xlinker -export_dynamic`, and an app-specific compile condition.
- **Loader.** A small Objective-C dynamic library is inserted into the simulator app with `SIMCTL_CHILD_DYLD_INSERT_LIBRARIES`. It watches a drop folder, asks the app's hook to take the screen down, loads each new bundle with `dlopen`, asks the hook to build the screen again, writes `events.jsonl` lines and draws a status pill. It never links into an app.
- **Command-line tool.** A Swift tool using SwiftSyntax watches the working copy, compares the edited file with the file as built, and writes a replacement file using `@_dynamicReplacement`. It compiles and links the replacement as a bundle, and a later edit is on screen about 0.7 s after the save.
- **Edit check.** Allowed: bodies of computed properties and functions on non-generic top-level types. Anything else (stored properties, added or removed members, signatures, new types, enum cases, generics) answers exit code 2 with the declaration and reason, before compiling.
- **Generations.** Each load chains on the last. After 50 loads the tool rebuilds and relaunches, because Swift cannot unload code.
- **Commands.** `start`, `relaunch`, `wait` (exit 0 reloaded, 1 compile error, 2 rebuild needed, 3 stale, app ended or no answer in time), `tree`, `shot`, `stop`, `totals`. Exit codes never claim a reload that did not happen.
- **Screen checks.** A text tree of the screen's accessibility elements, plus checks for small tap targets, unlabeled controls and overlaps.

Not goals: physical devices, Release builds, keeping open sheets across a reload.

Risk: `@_dynamicReplacement`, `@_private` imports and the two frontend flags are not public Swift. An Xcode release could break them. That stops hot reload, never the apps.

## License

stoke is licensed under the Apache License, Version 2.0. See [LICENSE](LICENSE).

Apache-2.0 was chosen because stoke follows the approach of an MIT project and an Apache-2.0 project and can carry code from both cleanly, with an explicit patent grant.
The engine copies no code from either, as section 6 of the architecture says.
