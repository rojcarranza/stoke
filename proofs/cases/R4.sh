#!/bin/sh
# Replays failed edits, among them the order that broke R4 in the spec, on the shipped stoke. R4.py says how.
set -eu
cd "$(dirname "$0")/../.."
swift build --product stoke >&2
STOKE=$(swift build --show-bin-path)/stoke python3 -B proofs/cases/R4.py
