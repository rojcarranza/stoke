#!/bin/sh
# Replays on the shipped stoke the orders of events that R3 speaks of. R3.py says how.
set -eu
cd "$(dirname "$0")/../.."
swift build --product stoke >&2
STOKE=$(swift build --show-bin-path)/stoke python3 -B proofs/cases/R3.py
