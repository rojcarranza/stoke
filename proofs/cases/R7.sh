#!/bin/sh
# Answers each case of R7.txt, read from standard input, with the shipped stoke. R7.py says how.
set -eu
cd "$(dirname "$0")/../.."
swift build --product stoke >&2
bin=$(swift build --show-bin-path)
xcrun clang -Wall -Wextra -Werror -dynamiclib proofs/cases/steps.c -o "$bin/steps.dylib"
STOKE=$bin/stoke STEPS_LIBRARY=$bin/steps.dylib python3 -B proofs/cases/R7.py
