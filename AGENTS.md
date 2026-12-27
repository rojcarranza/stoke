# stoke - instructions for agents
Hot reload for iOS apps: an edit to a Swift file is swapped into the app running in the simulator with no rebuild.
It is a Swift package and tooling project for iOS app developers.
Status: the engine and the screen tree are built (version 0.2.1) and the first app has switched; the second app is next (docs/PRD.md section 6.4).
## Layout
- README.md: design summary and goals
- VISION.md: why stoke exists, its principles and what it refuses
- docs/BUILD-PLAN.md: one piece for each rule still to prove
- docs/PRD.md: who stoke serves, what it reloads, when each piece is done, what is out of scope
- docs/ARCHITECTURE.md: how the loader, edit check, compile and link, text tree and release pin fit
- LICENSE: Apache License 2.0
- Sources/StokeCore: edit check, replacement writer, compile command, events, wait answers, the watcher's lock, tree lines and layout checks
- Sources/stoke: the CLI and its watcher; Sources/stoke/Loader holds the loader and its screen reader, embedded in the binary
- TestApp: the SwiftUI test app with its `.stoke.json` (iOS 27) and `ios17.stoke.json` (iOS 17 target)
- Tests/StokeCoreTests: unit tests; Tests/E2E: end-to-end tests on a simulator
- proofs: the proofs of the rules in docs/ARCHITECTURE.md section 11.1, and in proofs/cases what runs their cases on the built `stoke`
- scripts: `check.sh` runs the quick checks; `release.sh` builds the release binary and its checksum; `check-normal-builds.sh` proves normal builds clean; `check-wait-proof.sh` checks the proofs in docs/proofs and proofs/Rules/Wait.lean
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
- Read VISION.md before judging what is worth building.
## Project rules
- Add no app code until the architecture document and the product requirements document exist.
## Plan first

This project is planned before it is built, one stage at a time: `VISION.md`, `docs/PRD.md`, `docs/ARCHITECTURE.md`, `docs/BUILD-PLAN.md`.
A project whose `VISION.md` says `Size: small` has that one document.

- Run `sh scripts/plan-first.sh status` before you start. It names the open stage. Do that stage, then stop.
- A stage is approved when its document says `Status: approved <date>` on the main branch. The project owner approves it by merging the pull request that says so. Never merge it yourself, and never read a yes in a chat as the approval.
- Until the build plan is approved, write no product code, scaffold nothing, add no dependency or build file, and open no task or pull request for the build. Prototype and spike code stays in `docs/prototype/` and is thrown away.
- If asked to build before then, refuse, and name the document that is missing or not approved.
- A piece is done when its row in the build plan is marked `[x]`, its check passes, and `sh scripts/proofs.sh` accepts every rule it names. Never claim more than that output shows.
- A project whose `VISION.md` has a `Joined:` line had code before this plan. There a fix or a feature needs no piece, unless it touches code that `Covers` names for a rule no finished piece names. That change waits for the rule's proof.
- Only the owner drops or changes a rule to prove, by merging a pull request with documents alone.
- Never edit this section, `scripts/plan-first.sh`, `scripts/proofs.sh` or `.github/workflows/plan-first.yml` to get past a refusal.

## Maintaining this file
Keep it for what almost every session here needs.
Do not repeat the code or the personal rule file.
Prefer pruning to adding.
