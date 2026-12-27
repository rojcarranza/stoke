# Changelog

Release notes for each version are also on the [releases page](https://github.com/rojcarranza/stoke/releases).

## Unreleased

- `stoke wait` answers exit 2 when only a file's imports changed, or when an import was removed or changed.
  It used to answer exit 0, also for a file that no longer compiled.
- `stoke wait` exits 3 once the app has ended, also for a file nobody edited or one it had already answered, instead of 0.
- `stoke start`, `relaunch` and `stop` no longer signal the process number a past watcher left behind while a new watcher starts.
  By then it could be another program's.
- A `stoke` command that looks for the watcher while one starts no longer makes that watcher fail with "another watcher already runs".
- When the fresh rebuild after the 50th load fails, `stoke wait` answers at once and prints why.
  It used to wait out its timeout and exit 3 with no reason.
- `stoke start` and `stoke relaunch` say at once when the app ends at launch, instead of after 60 s.

## 0.2.1

- An added or removed modifier no longer ends the app on iOS 27.0.
- `stoke wait` answers at once when the app ends during the wait.
- A history of starts and `wait` answers is kept across sessions, and `stoke totals` adds it up.

## 0.2.0

The screen tree with its layout checks ([section 6.2 of the product requirements](docs/PRD.md#62-screen-tree-and-layout-checks)).

## 0.1.0

The engine ([section 6.1 of the product requirements](docs/PRD.md#61-engine)).

## Next

The first app's switch to stoke.
