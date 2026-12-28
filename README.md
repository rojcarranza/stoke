# stoke

Hot reload for iOS apps: edit a Swift file and the new code appears in the simulator, with no rebuild.

```text
$ stoke totals
reloads: 3, median 0.7 s from save to reload
exit 2, rebuild needed: 1
```

Xcode rebuilds and relaunches the app after most edits, and swap-in tools do too when an edit adds a modifier.
stoke compiles only the changed declarations into a small bundle and loads it into the app already running in the simulator.

- **Fast structural edits** - an added modifier is on screen in 2.5 s; InjectionLite took 16.7 s for the same edit.
- **Fast later edits** - the next edit loads in 0.7 s.
- **Rebuilds by itself** - for an edit that cannot be swapped in, such as a new stored property or file, `stoke wait` rebuilds and relaunches the app and answers once its screen is up.
- **Honest exit codes** - `stoke wait` never claims a reload that did not happen.
- **Project file untouched** - the app is built into its own build folder.

## Install

Needs a Mac with Apple silicon, macOS 15 or later, and Xcode 27 with an iPhone simulator.

```sh
v=0.2.1
base=https://github.com/rojcarranza/stoke/releases/download/v$v
curl -fLO $base/stoke-$v-macos-arm64 -O $base/stoke-$v-macos-arm64.sha256
shasum -a 256 -c stoke-$v-macos-arm64.sha256
install -m 755 stoke-$v-macos-arm64 ~/.local/bin/stoke   # needs ~/.local/bin on PATH
```

To build from source, see [CONTRIBUTING.md](CONTRIBUTING.md#build-and-test).
To pin a release for a whole team, see [section 10 of the architecture](docs/ARCHITECTURE.md#10-how-apps-pin-a-release).

## Quick start

Add `.stoke.json` and a one-file redraw hook to your app, as [the usage guide](docs/USAGE.md#set-up-an-app) describes.
Then, from the app repository, with an iPhone simulator booted:

```sh
stoke start                      # hot build, install, launch; returns when the app is ready
# edit a Swift file
stoke wait Sources/MyView.swift  # exit 0: the app runs the edit
stoke stop
```

## Usage

```sh
stoke start                      # hot build, install, launch with the loader
stoke wait Sources/MyView.swift  # 0 reloaded or rebuilt, 1 compile error, 2 rebuild needed, 3 stale, app ended or no answer
stoke wait --no-rebuild Sources/MyView.swift   # answers 2 at once instead of rebuilding
stoke wait --check Sources/MyView.swift   # also one JSON line per layout fault after an exit 0
stoke shot                       # screenshot without the status pill; prints its path
stoke tree                       # the screen's accessibility elements, one line each
stoke relaunch                   # the same build again, with no loaded edits
stoke totals                     # starts and reloads with their times, and counts of exit 1, 2 and 3
stoke stop
```

Options, session files and the layout checks are in [the usage guide](docs/USAGE.md).

## Documentation

- [Usage guide](docs/USAGE.md) - how to set up an app, and every option and output.
- [How it works](docs/ARCHITECTURE.md) - design, limits and risk.
- [Vision](VISION.md) - why stoke exists and what it refuses.
- [Product requirements](docs/PRD.md) - who stoke serves and what is out of scope.
- [Build plan](docs/BUILD-PLAN.md) - the rules still to prove.
- [Changelog](CHANGELOG.md) - what changed in each release.

## Contributing

`swift build --build-tests && swift test --filter StokeCoreTests` builds the tool and runs the unit tests.
See [CONTRIBUTING.md](CONTRIBUTING.md) for the end-to-end tests and releases.

## License

Apache-2.0. See [LICENSE](LICENSE).
