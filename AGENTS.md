# stoke - instructions for agents
Hot reload for iOS apps: an edit to a Swift file is swapped into the app running in the simulator with no rebuild.
It is a Swift package and tooling project for iOS app developers.
Status: the engine and the screen tree are built (version 0.2.1); the first app's switch is next (docs/PRD.md section 6.3).
## Layout
- README.md: design summary and goals
- docs/PRD.md: who stoke serves, what it reloads, when each piece is done, what is out of scope
- docs/ARCHITECTURE.md: how the loader, edit check, compile and link, text tree and release pin fit
- LICENSE: Apache License 2.0
- Sources/StokeCore: edit check, replacement writer, compile command, events, wait answers, the watcher's lock, tree lines and layout checks
- Sources/stoke: the CLI and its watcher; Sources/stoke/Loader holds the loader and its screen reader, embedded in the binary
- TestApp: the SwiftUI test app with its `.stoke.json` (iOS 27) and `ios17.stoke.json` (iOS 17 target)
- Tests/StokeCoreTests: unit tests; Tests/E2E: end-to-end tests on a simulator
- scripts: `check.sh` runs the quick checks; `release.sh` builds the release binary and its checksum; `check-normal-builds.sh` proves normal builds clean; `check-wait-proof.sh` checks the proofs in docs/proofs
## Run and test
- Quick checks: `scripts/check.sh` runs swift-format, shellcheck and the core tests.
- Core tests alone: `swift build --build-tests && swift test --filter StokeCoreTests`
- End to end, on a simulator (minutes): `STOKE_E2E=1 swift test --filter E2E`; set `STOKE_E2E_DEVICE` to reuse a simulator. `AddedModifierTests` needs the iOS 27.0 simulator runtime; `STOKE_E2E_IOS27_0_DEVICE` names a simulator on it to reuse.
- Run it by hand: `cd TestApp && swift run --package-path .. stoke start`, then edit a file and `stoke wait <file>`.
## Working rules
- Find or create the issue first. Name the branch `<type>/<short-topic>`.
- Once per clone, run `git config core.hooksPath .githooks`. The push hook takes pushes to origin only and runs `scripts/check.sh`.
- Before pushing a change to the engine, the loader or the test app, run the end-to-end tests; run them before each release too.
- Secrets live in Infisical. Never commit one or put one on a command line.
- No code file over 1,000 lines.
- Keep the README and documents current in the same pull request.
- Read VISION.md before judging what is worth building, once it exists.
## Project rules
- Add no app code until the architecture document and the product requirements document exist.
## Maintaining this file
Keep it for what almost every session here needs.
Do not repeat the code or the personal rule file.
Prefer pruning to adding.
