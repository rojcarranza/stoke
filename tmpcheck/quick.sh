#!/bin/bash
# The quick checks, the new test ten times, the proofs that cover `stoke wait`, and the reproduction before and after.
set -uo pipefail
mkdir -p out; failed=0
step() { # name, command...
  local name=$1; shift
  if "$@" >"out/$name.log" 2>&1; then echo "passed: $name"; else echo "FAILED: $name"; tail -40 "out/$name.log"; failed=1; fi
}
ten() {
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    swift test --skip-build --filter StokeCoreTests.WaitDecisionTests/testAnEditOnItsWayIsNamedAtTheTimeout || return 1
  done
}
reproduce() { # source tree
  (cd "$1" && swift build --product stoke >&2) &&
    CASES="$PWD/proofs/cases" STOKE=$(cd "$1" && swift build --show-bin-path)/stoke python3 -B tmpcheck/reproduce.py
}
step check scripts/check.sh
step ten ten
step wait-proof scripts/check-wait-proof.sh
step proofs sh scripts/proofs.sh R1 R3 R4 R9 R10
git worktree add -q "$RUNNER_TEMP/before" origin/main
step before reproduce "$RUNNER_TEMP/before"
step after reproduce "$PWD"
grep -c "' passed" out/ten.log; tail -8 out/proofs.log; cat out/before.log out/after.log
exit $failed
