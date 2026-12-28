#!/bin/sh
# Replays when new code loads, among others the order that broke R5 in the spec, on the shipped loader and on the
# shipped stoke, which launches it. R5.py says how.
set -eu
cd "$(dirname "$0")/../.."
swift build --product stoke >&2
bin=$(swift build --show-bin-path)
app=$bin/frames
rm -rf "$app"
mkdir -p "$app"
printf build-1 >"$app/stoke-source-id"
loader=Sources/stoke/Loader
compile() {
  xcrun clang -fobjc-arc -Wall -Werror -Iproofs/cases/standin -Ddlopen=recorded_dlopen \
    -Ddispatch_source_set_event_handler=recorded_set_event_handler "$@"
}
# Only `main` may end without a value.
compile -Dmain=screen_main -Wno-return-type -c proofs/cases/screen.m -o "$app/screen.o"
compile "$loader/StokeLoader.m" "$loader/StokeTree.m" proofs/cases/frames.m "$app/screen.o" \
  -framework Foundation -framework CoreGraphics -o "$app/Frames"
echo 'int nothing;' | xcrun clang -x c -bundle - -o "$app/edit.bundle"
STOKE=$bin/stoke FRAMES_APP=$app python3 -B proofs/cases/R5.py
