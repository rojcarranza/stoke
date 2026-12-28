#!/bin/bash
# e2e.sh <filter>: runs end-to-end tests and keeps a copy of stoke's logs, which the tests delete.
mkdir -p out/logs
swift build --build-tests 2>&1 | tail -3
folder=$(getconf DARWIN_USER_TEMP_DIR)
(
  while sleep 2; do
    for app in "$folder"stoke-e2e-*; do
      session="$app/.stoke/StokeTestApp"
      [ -e "$session/session/events.jsonl" ] || continue
      keep="out/logs/$(basename "$app")"
      mkdir -p "$keep"
      # The log starts again with each start and relaunch, so each one is kept under its first line's time.
      begun=$(head -1 "$session/session/events.jsonl" | cksum | cut -d' ' -f1)
      cp "$session/session/events.jsonl" "$keep/events-$begun.jsonl"
      cp "$session/watcher.log" "$session/state.json" "$keep/" 2>/dev/null
      still=$(($(date +%s) - $(stat -f %m "$session/session/events.jsonl")))
      if [ "$still" -gt 60 ] && [ ! -e "$keep/still-$begun.txt" ]; then
        {
          date
          uptime
          ls -la "$session/session" "$session/session/drop"
          ps -Ao pid,ppid,pcpu,etime,stat,command -r | cut -c1-200 | head -40
        } >"$keep/still-$begun.txt" 2>&1
        for name in StokeTestApp stoke; do
          for pid in $(pgrep -x $name); do sample "$pid" 2 -file "$keep/still-$begun-$name-$pid.txt" >/dev/null 2>&1; done
        done
        xcrun simctl io booted screenshot "$keep/still-$begun.png" >/dev/null 2>&1
      fi
    done
  done
) &
copier=$!
swift test --skip-build --filter "$1" 2>&1 | tee out/e2e.log
result=${PIPESTATUS[0]}
kill $copier
exit "$result"
