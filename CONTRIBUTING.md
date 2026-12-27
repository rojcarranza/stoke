# Contributing

## Build and test

- `swift build --build-tests && swift test --filter StokeCoreTests` builds the tool and runs the unit tests.
- `STOKE_E2E=1 swift test --filter E2E` runs the end-to-end tests on a simulator against the test app in `TestApp`; without `STOKE_E2E=1` they are skipped.
  `AddedModifierTests` needs the iOS 27.0 simulator runtime; `STOKE_E2E_IOS27_0_DEVICE` names a simulator on it to reuse.
- `scripts/check.sh` runs swift-format, shellcheck (install it first) and the unit tests.
  Run `git config core.hooksPath .githooks` once per clone: the push hook then runs it before a push to origin.
  The hook does not run the end-to-end tests.
- `scripts/check-wait-proof.sh` checks the proofs in `docs/proofs`, of the watcher's lock and of the build kept during a new build, and the table of what `stoke wait` answers that the unit tests run on; its first run downloads Lean (690 MB) into `.build/lean`.
  Run it after a change to `Sources/StokeCore/WaitDecision.swift`, `Sources/StokeCore/WatcherLock.swift`, `Sources/StokeCore/KeptBuild.swift`, `docs/proofs` or `proofs/Rules/Wait.lean`.
- `sh scripts/plan-first.sh guard origin/main` and `sh scripts/proofs.sh` are what the `plan-first` check runs on each pull request.
  `sh scripts/proofs.sh R1 R2` checks single rules; it needs Java 11 or newer, and its first run downloads Lean and the TLA+ tools.
  Run it after a change to the edit check, the watcher, the fresh rebuild, `start`, `relaunch` or `stoke wait`, or to `proofs`.
  A change to code whose [rule](docs/ARCHITECTURE.md#111-rules-to-prove) has no proof yet is refused.
- `scripts/check-normal-builds.sh` shows that the test app's normal Debug and Release builds carry no hot pieces.

## Release

`scripts/release.sh v0.2.1` builds the release binary and prints its SHA-256.
The binary holds no path of the folder or account that built it, and the same commit gives the same SHA-256 from any folder with the same Xcode at the same install path.

## Documents

Update the README and the documents in `docs/` in the same pull request as the change.
Add the release's notes to [CHANGELOG.md](CHANGELOG.md).
