# stoke: build plan

Status: approved 2026-12-27

stoke joined the planned way of working with its code already built.
A fix or a feature needs no piece here, unless it touches code whose rule has no proof yet ([architecture, section 11.1](ARCHITECTURE.md#111-rules-to-prove)).
The pieces of the build itself are in the [product requirements, section 6](PRD.md#6-features-and-when-each-is-done).

## Pieces

| Done | # | Piece | Needs | Rules | Check | Review | Done when |
|---|---|---|---|---|---|---|---|
| [x] | 1 | The code as it was | - | none | `scripts/check.sh` | normal | it joined |
| [x] | 2 | Prove R1 | 1 | R1 | `sh scripts/proofs.sh R1` | independent | the check passes |
| [x] | 3 | Prove R2 | 1 | R2 | `sh scripts/proofs.sh R2` | independent | the check passes |
| [x] | 4 | Prove R3 | 1 | R3 | `sh scripts/proofs.sh R3` | independent | the check passes |
| [x] | 5 | Prove R4 | 1 | R4 | `sh scripts/proofs.sh R4` | independent | the check passes |
| [x] | 6 | Prove R5 | 1 | R5 | `sh scripts/proofs.sh R5` | independent | the check passes |
| [x] | 7 | Prove R6 | 1 | R6 | `sh scripts/proofs.sh R6` | independent | the check passes |
| [x] | 8 | Prove R7 | 1 | R7 | `sh scripts/proofs.sh R7` | independent | the check passes |
| [x] | 9 | Prove R8 | 1 | R8 | `sh scripts/proofs.sh R8` | independent | the check passes |
| [x] | 10 | Prove R9 | 1 | R9 | `sh scripts/proofs.sh R9` | independent | the check passes |
| [x] | 11 | Prove R10 | 1 | R10 | `sh scripts/proofs.sh R10` | independent | the check passes |
| [x] | 12 | Prove R11 | 1 | R11 | `sh scripts/proofs.sh R11` | independent | the check passes |

Piece 2 is proved by [`proofs/tla/Wait.tla`](../proofs/tla/Wait.tla) and piece 3 by [`proofs/Rules/R2.lean`](../proofs/Rules/R2.lean).
Piece 4 is proved by [`proofs/tla/R3.tla`](../proofs/tla/R3.tla), for the actors of `Wait.tla`.
Piece 5 is proved by [`proofs/tla/Failed.tla`](../proofs/tla/Failed.tla), piece 6 by [`proofs/tla/R5.tla`](../proofs/tla/R5.tla), piece 7 by [`proofs/tla/Rebuild.tla`](../proofs/tla/Rebuild.tla), piece 8 by [`proofs/Rules/R7.lean`](../proofs/Rules/R7.lean), piece 9 by [`proofs/Rules/R8.lean`](../proofs/Rules/R8.lean) and piece 12 by [`proofs/Rules/R11.lean`](../proofs/Rules/R11.lean).
Pieces 10 and 11 are proved by [`proofs/Rules/R9.lean`](../proofs/Rules/R9.lean) and [`proofs/Rules/R10.lean`](../proofs/Rules/R10.lean), for the spec of `stoke wait` in [`proofs/Rules/Wait.lean`](../proofs/Rules/Wait.lean).

## Order

Every piece needs only piece 1, so they can be done in any order: the next is the rule whose code a change has to touch.

```mermaid
flowchart LR
    one["1: the code as it was"] --> rules["2 to 12: one proof each"]
```

The `plan-first` check runs on macOS, because the cases of a proved rule run on stoke itself and `StokeCore` imports Apple's CryptoKit.
Three files run the built `stoke` without a simulator, for the cases of any rule:
[`proofs/cases/session.py`](../proofs/cases/session.py) runs its watcher and `stoke wait` in a session folder.
[`proofs/cases/developer.py`](../proofs/cases/developer.py) runs `start`, `relaunch` and the fresh rebuild too, with small scripts in place of Xcode and the simulator, and [`proofs/cases/hotapp.py`](../proofs/cases/hotapp.py) runs them on a small Mac program that is really compiled.
Three rules bring their own: [`proofs/cases/steps.c`](../proofs/cases/steps.c) stops stoke before each file call on the watcher's locks for R7, [`proofs/cases/screen.m`](../proofs/cases/screen.m) is an app that shows R8's screens to the loader, and [`proofs/cases/frames.m`](../proofs/cases/frames.m) is one that draws a frame only when R5's replay says so.
