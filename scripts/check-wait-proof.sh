#!/bin/sh
# Checks the proofs of the `stoke wait` rules in docs/proofs/WaitExit.lean, of the watcher lock's rules in
# docs/proofs/WatcherLock.lean and of the kept build's rules in docs/proofs/KeptBuild.lean, and that
# docs/proofs/wait-answers.txt is the table WaitExit.lean prints. `--write` writes the table anew. The first run
# downloads Lean (690 MB) into .build/lean.
set -eu
cd "$(dirname "$0")/.."
proof=docs/proofs/WaitExit.lean
table=docs/proofs/wait-answers.txt
version=$(sed -n 's/^leanprover\/lean4:v//p' docs/proofs/lean-toolchain)
# Of lean-<version>-darwin_aarch64.tar.zst, as the release on github.com/leanprover/lean4 lists it.
sha256=0df6123af7fc756bd9f5688afebf700f1bf6412d997e581b27e341afb45c8a75
name=lean-$version-darwin_aarch64
lean=.build/lean/$name/bin/lean

if [ ! -x "$lean" ]; then
  mkdir -p .build/lean
  archive=.build/lean/$name.tar.zst
  curl -fsSL -o "$archive" "https://github.com/leanprover/lean4/releases/download/v$version/$name.tar.zst"
  echo "$sha256  $archive" | shasum -a 256 -c - >/dev/null || {
    rm -f "$archive"
    echo "check-wait-proof: $name.tar.zst does not have the expected SHA-256" >&2
    exit 1
  }
  tar -xf "$archive" -C .build/lean
  rm -f "$archive"
fi

# Checks one proof file and that the rules named after it are proved.
check_rules() {
  file=$1
  shift
  checked=$("$lean" "$file") || {
    printf '%s\n' "$checked" >&2
    exit 1
  }
  # Lean exits 0 on an unfinished proof and on one resting on a made-up axiom; only the axioms it lists tell.
  for rule in "$@"; do
    axioms=$(printf '%s\n' "$checked" | sed -n "s/^'$rule' depends on axioms: \[\(.*\)\]\$/\1/p")
    other=$(printf '%s\n' "$axioms" | tr -d ' ' | tr ',' '\n' | grep -vxE 'propext|Classical\.choice|Quot\.sound' || true)
    if [ -z "$axioms" ] || [ -n "$other" ]; then
      echo "check-wait-proof: $rule is not proved: ${other:-Lean did not list its axioms}" >&2
      exit 1
    fi
  done
}
check_rules "$proof" exit_zero_only_while_the_app_runs an_ended_app_is_answered_at_once \
  a_failed_rebuild_changes_no_answer it_waits_only_for_a_version_still_to_answer
check_rules docs/proofs/WatcherLock.lean a_past_watcher_is_never_named only_a_watcher_refuses_a_watcher \
  a_running_watcher_can_be_found
check_rules docs/proofs/KeptBuild.lean an_edit_is_compiled_for_the_running_app a_relaunch_installs_the_sessions_build \
  an_edit_loads_after_a_failed_rebuild a_relaunch_works_after_a_failed_start

printed=$(mktemp)
trap 'rm -f "$printed"' EXIT
"$lean" --run "$proof" >"$printed.all"
# The first lines repeat the axioms printed above.
grep -v "^'" "$printed.all" >"$printed"
rm -f "$printed.all"
if [ "${1:-}" = --write ]; then cp "$printed" "$table"; fi
cmp "$printed" "$table" || {
  echo "check-wait-proof: $table is not what $proof prints; run $0 --write and fix what the unit tests then find" >&2
  exit 1
}
echo "check-wait-proof: the wait, watcher lock and kept build rules proved; $(wc -l <"$table" | tr -d ' ') lines in $table match"
