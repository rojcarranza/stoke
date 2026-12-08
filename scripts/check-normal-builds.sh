#!/bin/sh
# Builds the test app the normal way, in Debug and in Release, and fails if either carries a piece of the hot
# build: the source id file, the loader, the redraw hook, or the dynamic replacement entry points.
# Usage: scripts/check-normal-builds.sh            build both and inspect them
#        scripts/check-normal-builds.sh <app>...   inspect built apps only, such as a hot build to see the check fail
set -eu
cd "$(dirname "$0")/.."

inspect() {
  app=$1
  failed=0
  if [ -e "$app/stoke-source-id" ]; then echo "$app: has stoke-source-id"; failed=1; fi
  binaries=$(find "$app" -maxdepth 1 -type f \( -perm -u+x -o -name '*.dylib' \))
  while IFS= read -r binary; do
    [ -n "$binary" ] || continue
    file "$binary" | grep -q 'Mach-O' || continue
    name=$(basename "$binary")
    symbols=$(xcrun nm -a "$binary" 2>/dev/null || true)
    # The hook's type is HotReloadRedraw; the loader's functions start with Stoke and its variables name STOKE_.
    hook=$(printf '%s\n' "$symbols" | grep -c 'HotReloadRedraw' || true)
    loader=$( (printf '%s\n' "$symbols"; strings -a "$binary") | grep -c -E 'StokeLoader|STOKE_SESSION' || true)
    # -enable-implicit-dynamic gives each function a replacement variable, whose mangled name ends in Tx.
    replaceable=$(printf '%s\n' "$symbols" | grep -c -E 'Tx$' || true)
    erased=$(printf '%s\n' "$symbols" | grep -c 'DebugReplaceableView' || true)
    echo "$name: hook symbols $hook, loader names $loader, replacement variables $replaceable, type-erased views $erased"
    if [ "$hook" != 0 ] || [ "$loader" != 0 ] || [ "$replaceable" != 0 ] || [ "$erased" != 0 ]; then failed=1; fi
  done <<BINARIES
$binaries
BINARIES
  return $failed
}

if [ "$#" -gt 0 ]; then
  status=0
  for app in "$@"; do inspect "$app" || status=1; done
  exit $status
fi

derived=$(mktemp -d)
trap 'rm -rf "$derived"' EXIT
status=0
for configuration in Debug Release; do
  xcodebuild build -project TestApp/StokeTestApp.xcodeproj -scheme StokeTestApp -configuration "$configuration" \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath "$derived" -quiet
  app="$derived/Build/Products/$configuration-iphonesimulator/StokeTestApp.app"
  echo "== $configuration"
  inspect "$app" || status=1
done
[ $status = 0 ] && echo "normal builds carry no hot pieces"
exit $status
