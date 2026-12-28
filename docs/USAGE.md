# stoke usage guide

The commands and their exit codes are in section 8 of the [architecture document](ARCHITECTURE.md#8-commands-events-and-exit-codes).
This page holds what an app owner needs to set up and run stoke.

## Set up an app

An app repository adds `.stoke.json` (see [section 10 of the architecture](ARCHITECTURE.md#10-how-apps-pin-a-release)) and a one-file redraw hook under its hot compile condition, such as the test app's `TestApp/StokeTestApp/HotReloadRedraw.swift`.
The hook takes the app's root off the screen when the notification's `phase` is `unload` and builds it again when it is `load` ([section 5](ARCHITECTURE.md#5-app-hook)).
A hook written for 0.2.0, which only redraws, can let iOS 27.0 end the app on an added or removed modifier.

## Run a session

From the app repository, with an iPhone simulator booted:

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
A session has one app: `start` on another simulator ends the app on the earlier one.
Words after `--` go to the app as launch arguments, such as `stoke start -- -screen catalog`.
`wait` stops after 120 s, or after `--timeout <seconds>`, and exits 3.
When its answer is then `still compiling`, the edit is on its way, as on a busy Mac: run `stoke wait` again, with no new save.
`stoke relaunch` starts the same build again with no loaded edits.
After 50 loads stoke rebuilds and relaunches the app by itself.
When that fails, `wait` prints `fresh rebuild failed:` and the reason under its answer, whatever the exit code: fix it, then run `stoke start`.
When `stoke start` fails to build, `stoke relaunch` still runs the last build that worked.
When stoke is stopped during `stoke start` or that rebuild, `stoke relaunch` exits 1 until a `stoke start` works.
The session's files, including `events.jsonl`, live in `.stoke/<scheme>/` beside `.stoke.json`, which the app repository should ignore.
`history.jsonl` there keeps each start and `wait` answer across sessions; `stoke totals` adds them up for a report on how a task used hot reload.

## Screen tree and layout checks

`tree` prints each element as its role, label, identifier and frame in points, such as `button "Save" #save 81,452 140x56`.
`wait --check` reports a tap target under 44 pt, a control with no accessibility label and overlapping controls, as the [architecture document](ARCHITECTURE.md#9-screen-text-tree-and-layout-checks) describes.
The tap target check compares the accessibility frame with 44 pt, so it can name a SwiftUI control whose real tap area is larger.
Confirm with Apple's hit-region audit, `performAccessibilityAudit(for: .hitRegion)` in a UI test, before changing code.
