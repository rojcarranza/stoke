#!/bin/sh
# Replays failed edits on the shipped stoke: R4.py those of the spec, among them the order that broke R4 there, and
# imports.py those where only the code around the edit does not compile. Each says how.
set -eu
cd "$(dirname "$0")/../.."
swift build --product stoke >&2
STOKE=$(swift build --show-bin-path)/stoke
export STOKE
python3 -B proofs/cases/R4.py
python3 -B proofs/cases/imports.py
