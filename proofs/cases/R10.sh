#!/bin/sh
# Answers each case of R10.txt, read from standard input, with the shipped stoke. wait.py says how.
set -eu
cd "$(dirname "$0")/../.."
swift build --product stoke >&2
STOKE=$(swift build --show-bin-path)/stoke python3 -B proofs/cases/wait.py
