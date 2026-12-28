#!/bin/bash
# A real compile for a new simulator: the old and the new `stoke wait` ask at the same moment, with 1 s to wait.
set -euo pipefail
mkdir -p out
git worktree add -q "$RUNNER_TEMP/before" origin/main
(cd "$RUNNER_TEMP/before" && swift build --product stoke) | tail -1
swift build --product stoke | tail -1
old=$(cd "$RUNNER_TEMP/before" && swift build --show-bin-path)/stoke
new=$(swift build --show-bin-path)/stoke
out=$PWD/out
cp -R TestApp "$RUNNER_TEMP/app"
cd "$RUNNER_TEMP/app"
device=$(xcrun simctl create stoke-e2e "iPhone 18 Pro" 2>/dev/null)
trap '"$new" stop || true; xcrun simctl shutdown "$device" || true; xcrun simctl delete "$device" || true' EXIT
"$new" start --device "$device"
file=StokeTestApp/ContentView.swift
said=0
for round in 1 2 3 4 5 6; do
  sed -i '' "s/Text(\"Hot reload[^\"]*\")/Text(\"Hot reload $round\")/" "$file"
  "$old" wait "$file" --timeout 1 >"$out/old-$round.txt" 2>&1 & first=$!
  "$new" wait "$file" --timeout 1 >"$out/new-$round.txt" 2>&1 & second=$!
  a=0; wait $first || a=$?
  b=0; wait $second || b=$?
  {
    echo "== edit $round"
    echo "before, exit $a:"; cat "$out/old-$round.txt"
    echo "after, exit $b:"; cat "$out/new-$round.txt"
    c=0; "$new" wait "$file" --timeout 300 || c=$?
    echo "asked again, exit $c"
  } | sed "s#$RUNNER_TEMP/app/##g" | tee -a "$out/real.txt"
  if grep -q "still compiling" "$out/new-$round.txt"; then said=$((said + 1)); [ $b = 3 ] || exit 1; fi
done
cp .stoke/StokeTestApp/session/events.jsonl "$out/events.jsonl"
echo "still compiling was said for $said of 6 edits" | tee -a "$out/real.txt"
[ "$said" -gt 0 ]
