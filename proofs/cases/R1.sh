#!/bin/sh
# Replays on the shipped stoke the orders of events that broke R1 in the spec, and a start on another simulator. R1.py
# and simulators.py say how.
set -eu
cd "$(dirname "$0")/../.."
swift build --product stoke >&2
STOKE=$(swift build --show-bin-path)/stoke
export STOKE
python3 -B proofs/cases/R1.py
python3 -B proofs/cases/simulators.py
