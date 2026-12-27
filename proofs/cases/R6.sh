#!/bin/sh
# Replays the 50th load, among others the order that broke R6 in the spec, on the shipped stoke. R6.py says how.
set -eu
cd "$(dirname "$0")/../.."
swift build --product stoke >&2
STOKE=$(swift build --show-bin-path)/stoke python3 -B proofs/cases/R6.py
