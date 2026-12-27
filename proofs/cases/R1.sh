#!/bin/sh
# Replays the orders of events that broke R1 in the spec on the shipped stoke. R1.py says how.
set -eu
cd "$(dirname "$0")/../.."
swift build --product stoke >&2
STOKE=$(swift build --show-bin-path)/stoke python3 -B proofs/cases/R1.py
