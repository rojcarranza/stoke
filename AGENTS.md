# stoke - instructions for agents
Hot reload for iOS apps: an edit to a Swift file is swapped into the app running in the simulator with no rebuild.
It is a Swift package and tooling project for iOS app developers.
Status: design only, no code yet (see README.md).
## Layout
- README.md: design summary and goals
- docs/PRD.md: who stoke serves, what it reloads, when each piece is done, what is out of scope
- docs/ARCHITECTURE.md: how the loader, edit check, compile and link, text tree and release pin fit
- LICENSE: Apache License 2.0
## Run and test
- Nothing to run yet: no code exists.
- Tests and the quick check come with the first code; add them to `.baseline/profile.json` then.
<!-- baseline:start v2 - kept current by baseline -->
## Working rules
- Find or create the issue first. Name the branch `<type>/<short-topic>`.
- Run the quick check, then push once through the gate: no-mistakes.
- Secrets live in Infisical. Never commit one or put one on a command line.
- No code file over 1,000 lines.
- Keep the README and documents current in the same pull request.
- Read VISION.md before judging what is worth building, once it exists.
- Write and fix tests by the test rules in `~/.baseline/rules/test-rules.md`.
<!-- baseline:end -->
## Project rules
- Add no app code until the architecture document and the product requirements document exist.
## Maintaining this file
Keep it for what almost every session here needs.
Do not repeat the code or the personal rule file.
Prefer pruning to adding.
