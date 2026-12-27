#!/bin/sh
# Answers each case of R8.txt, read from standard input, with the shipped stoke and its loader. R8.py says how.
set -eu
cd "$(dirname "$0")/../.."
swift build --product stoke >&2
bin=$(swift build --show-bin-path)
app=$bin/screen
rm -rf "$app"
mkdir -p "$app/UIKit.axbundle" "$app/Last.axbundle"
printf build-1 >"$app/stoke-source-id"
loader=Sources/stoke/Loader
xcrun clang -fobjc-arc -Wall -Werror -Iproofs/cases/standin -Ddlopen=standin_dlopen -framework Foundation \
  -framework CoreGraphics "$loader/StokeLoader.m" "$loader/StokeTree.m" proofs/cases/screen.m -o "$app/Screen"
# Bundles with nothing in them: two that the system would load, and one for an edit.
for bundle in UIKit.axbundle/UIKit Last.axbundle/Last edit.bundle; do
  echo 'int nothing;' | xcrun clang -x c -bundle - -o "$app/$bundle"
done
STOKE=$bin/stoke SCREEN_APP=$app python3 -B proofs/cases/R8.py
