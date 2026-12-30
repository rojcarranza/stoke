#!/bin/sh
# Checks what scripts/proofs.sh does not: the six rules proved in proofs/Rules/Wait.lean itself, the kept build's rules
# in docs/proofs/KeptBuild.lean, and that docs/proofs/wait-answers.txt and rebuild-steps.txt are the tables that the
# printers of the same names in proofs/cases print. `--write` writes the tables anew. The first run downloads Lean
# (690 MB) into .build/lean.
set -eu
cd "$(dirname "$0")/.."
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

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Compiled for the printers, which import it as Rules.Wait.
mkdir "$work/Rules"
"$lean" -o "$work/Rules/Wait.olean" proofs/Rules/Wait.lean
export LEAN_PATH="$work"
check_rules proofs/cases/wait-answers.lean exit_zero_only_while_the_app_runs an_ended_app_is_answered_at_once \
  still_compiling_is_said_exactly_while_it_compiles waiting_is_said_exactly_while_another_compile_goes_on
check_rules proofs/cases/rebuild-steps.lean a_held_wait_has_a_rebuild_coming \
  a_wait_gives_up_only_on_a_rebuild_that_is_over
check_rules docs/proofs/KeptBuild.lean an_edit_is_compiled_for_the_running_app a_relaunch_installs_the_sessions_build \
  an_edit_loads_after_a_failed_rebuild a_relaunch_works_after_a_failed_start

lines=0
for name in wait-answers rebuild-steps; do
  printer=proofs/cases/$name.lean
  table=docs/proofs/$name.txt
  "$lean" --run "$printer" >"$work/all"
  # The first lines repeat the axioms printed above.
  grep -v "^'" "$work/all" >"$work/table"
  if [ "${1:-}" = --write ]; then cp "$work/table" "$table"; fi
  cmp "$work/table" "$table" || {
    echo "check-wait-proof: $table is not what $printer prints; run $0 --write and fix what the unit tests then find" >&2
    exit 1
  }
  lines=$((lines + $(wc -l <"$table")))
done
echo "check-wait-proof: the wait and kept build rules proved; $lines lines in two tables match"
