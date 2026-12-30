# Changelog

Release notes for each version are also on the [releases page](https://github.com/rojcarranza/stoke/releases).

## Unreleased

- `stoke wait` rebuilds the app by itself when an edit cannot be loaded, such as a new type, stored property, enum case, member or file.
  It relaunches the app with the same launch arguments and exits 0 once the new screen is up, saying why it rebuilt and how long that took.
  It used to exit 2 and leave the rebuild to a `stoke start` by hand.
  A compile error in any file exits 1; `--no-rebuild` exits 2 at once, as before.
- `stoke totals` counts the rebuilds that `stoke wait` answered with and their seconds.
- `stoke wait` answers exit 1 with `path:line:column` for a file with a syntax error outside the changed bodies, such as a missing last brace, an open comment or conflict markers.
  It used to answer exit 0, as already running, or to load the changed body beside it.
- `stoke wait` no longer answers exit 0 when an edit only joins two lines that the compiler wants apart, such as a view and the `#if` after it.
- `stoke wait` no longer answers exit 0 for a change of layout that changes the code, such as `a - b` split into `a` and `-b` on the next line, or for enum cases or stored properties in another order.
- A changed body of a function with a `some` parameter, a second type of a name the file already has, and a property that gains or loses a setter or begins to throw now answer exit 2.
  They used to be loaded.
- `stoke wait` answers exit 1, with the compiler's error, when an added import breaks code that the edit did not touch, in the same file or another one, such as a name that two modules now have.
  It used to load the changed body and answer exit 0, although the app no longer compiled.
  Once an edit of the other file mends that, the first one loads without another save.
- `stoke wait` answers exit 2 when only a file's imports changed, or when an import was removed or changed.
  It used to answer exit 0, also for a file that no longer compiled.
- `stoke wait` exits 3 once the app has ended, also for a file nobody edited or one it had already answered, instead of 0.
- When `stoke wait` reaches its timeout, it says so when the edit is still compiling, and since when, or when it compiled and the app has not loaded it yet.
  For an edit that waits for the compile of an earlier save, of the same file or of another one, it names that compile and says since when it runs.
  It used to say that nothing came back, as for an edit that stoke missed.
  The exit code stays 3.
- After `stoke relaunch`, `stoke wait` answers exit 3 at once for an edit made before it, also when the file was saved again without a change.
  It used to wait out its timeout after such a save.
- `stoke start`, `relaunch` and `stop` no longer signal the process number a past watcher left behind while a new watcher starts.
  By then it could be another program's.
- A `stoke` command that looks for the watcher while one starts no longer makes that watcher fail with "another watcher already runs".
- When the fresh rebuild after the 50th load fails, `stoke wait` answers at once and prints why.
  It used to wait out its timeout and exit 3 with no reason.
- After such a failure `stoke wait` also prints why for a file that is not part of the hot build, such as an added file that does not compile.
  It used to exit 2 without the reason or the hint to run `stoke start`.
- It prints why for a file it cannot read too, and `stoke totals` counts that answer.
- `stoke wait` goes on printing why the last fresh rebuild failed while the next load tries it again, until an app reports ready.
  It used to drop the reason for the time that rebuild ran.
- An edit after a failed fresh rebuild is compiled against the build the running app has.
  When the rebuild failed in a script after the link, the edit used to be compiled against the new build, and could answer exit 0 for code that did not fit the app.
  When it failed at the link, every later edit was refused.
- `stoke relaunch` exits 1 while a fresh rebuild runs, or after one was stopped halfway, instead of installing a half-built app.
- `stoke relaunch` after a `stoke start` that failed to build runs the last build that worked.
  It used to install whatever the failed build had left.
  After a `stoke start` stopped during its build it exits 1.
- `stoke start` and `stoke relaunch` say at once when the app ends at launch, instead of after 60 s.
- `stoke tree` and `stoke wait --check` no longer read the screen while the app loads another edit.
  The app takes its screen down for that, so `--check` could find an empty screen and print no fault.
- `stoke tree` and `stoke wait --check` read what lies under a modal view that has faded out to an alpha of 0.
  They used to leave it out, so its faults were not reported.
- `stoke start` on another simulator ends the session's app on the earlier one.
  That app used to go on loading edits, and `stoke wait` could exit 0 for an edit that only it had loaded.
- An edit is no longer compiled against a half-finished build when a `stoke start` was stopped just before its watcher began.
  That watcher could begin during the next `stoke start`, or after that one was stopped too; now it ends.
- `stoke wait` gives the same answer when the status pill or `state.json` cannot be written, such as exit 1 for a compile error.
  It used to exit 2 with "stoke failed".
- The fresh rebuild after the 50th load no longer waits for the next load when `state.json` cannot be written at that moment.
  When the new build cannot be saved either, the app keeps the old build and edits go on loading.
- An app launches also when the status pill's file cannot be written.
- `stoke relaunch` after an update of stoke launches the app with the new stoke's loader.
  It used to insert the one that the older stoke had compiled, and the loader of 0.2.0 or older loads an edit while the app's screen is still up, which can end the app on iOS 27.0.
- stoke refuses settings whose `redrawNotification` is empty.
  It used to start all the same, and loaded each edit with the app's screen still up.

## 0.2.1

- An added or removed modifier no longer ends the app on iOS 27.0.
- `stoke wait` answers at once when the app ends during the wait.
- A history of starts and `wait` answers is kept across sessions, and `stoke totals` adds it up.

## 0.2.0

The screen tree with its layout checks ([section 6.2 of the product requirements](docs/PRD.md#62-screen-tree-and-layout-checks)).

## 0.1.0

The engine ([section 6.1 of the product requirements](docs/PRD.md#61-engine)).

## Next

The second app pins stoke ([section 6.4 of the product requirements](docs/PRD.md#64-second-app-pins-stoke)).
