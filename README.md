# stoke

Hot reload for iOS apps. Edit a Swift file, and the changed code is swapped into the app already running in the simulator, with no rebuild.

Status: design only. This repository holds no code yet. The [architecture document](docs/ARCHITECTURE.md) is written. The product requirements document comes next, then the engine.

## Why

In a lab run on a real app (Xcode 27.2, iPhone simulator), an edit that added a fade showed on screen in 2.5 s with no rebuild. InjectionLite needed 16.7 s for the same edit, because it falls back to a full rebuild, install and relaunch when an edit adds a modifier. InjectionLite answered a value edit at 2.7 s and stoke loaded a second edit in 0.7 s, so the largest gain is in structural view edits.

## Design summary

- **Hot build.** The app is built once into its own build folder, with the project file untouched. Flags: `ENABLE_DEBUG_DYLIB=NO`, `SWIFT_ENABLE_OPAQUE_TYPE_ERASURE=YES`, `-Xfrontend -enable-implicit-dynamic`, `-Xfrontend -enable-private-imports`, `-Xlinker -export_dynamic`, and an app-specific compile condition.
- **Loader.** A small Objective-C dynamic library is inserted into the simulator app with `SIMCTL_CHILD_DYLD_INSERT_LIBRARIES`. It watches a drop folder, loads each new bundle with `dlopen`, posts the app's redraw notification, writes `events.jsonl` lines and draws a status pill. It never links into an app.
- **Command-line tool.** A Swift tool using SwiftSyntax watches the working copy, compares the edited file with the file as built, and writes a replacement file using `@_dynamicReplacement`. It compiles and links the replacement as a bundle in well under a second (0.63 s measured).
- **Edit check.** Allowed: bodies of computed properties and functions on non-generic top-level types. Anything else (stored properties, added or removed members, signatures, new types, enum cases, generics) answers exit code 2 with the declaration and reason, before compiling.
- **Generations.** Each load chains on the last. After 50 loads the tool rebuilds and relaunches, because Swift cannot unload code.
- **Commands.** `start`, `relaunch`, `wait` (exit 0 reloaded, 1 compile error, 2 rebuild needed, 3 stale or no answer in time), `shot`, `stop`. Exit codes never claim a reload that did not happen.
- **Screen checks (later).** A text tree of the screen's accessibility elements, plus checks for small tap targets, unlabeled controls and overlaps.

Not goals: physical devices, Release builds, keeping open sheets across a reload.

Risk: `@_dynamicReplacement`, `@_private` imports and the two frontend flags are not public Swift. An Xcode release could break them. That stops hot reload, never the apps.

## License

stoke is licensed under the Apache License, Version 2.0. See [LICENSE](LICENSE).

Apache-2.0 was chosen because stoke adapts code from an MIT project and an Apache-2.0 project, and it carries both cleanly, with an explicit patent grant.

## Third-party notices

stoke will adapt code from these projects. Their license texts are in [LICENSES](LICENSES) and [NOTICE](NOTICE).

| Project | License | Used for |
| --- | --- | --- |
| [HotReloadKit](https://github.com/erzailham/hotreloadkit) | MIT | the edit check (replacement planning) |
| [simless](https://github.com/abacusai/simless) | Apache-2.0 | the screen text tree and stale check |

Also studied, with no code taken: InjectionLite, InjectionNext, Inject and HotSwiftUI.
