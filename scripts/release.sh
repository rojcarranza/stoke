#!/bin/sh
# Builds stoke's release binary and prints its SHA-256, which an app pins in its .stoke.json.
# Usage: scripts/release.sh [vX.Y.Z]   (with a tag, refuses one that differs from the version in the code)
set -eu
cd "$(dirname "$0")/.."
version=$(sed -n 's/^let stokeVersion = "\(.*\)"$/\1/p' Sources/stoke/main.swift)
if [ -n "${1:-}" ] && [ "$1" != "v$version" ]; then
  echo "release: tag $1 does not match version $version in Sources/stoke/main.swift" >&2
  exit 1
fi
# No debug info: its debug map names every source and object file by full path, which would publish the folder the
# release was built in, with the account name when that is a home folder, and tie the checksum to that folder.
swift build -c release --arch arm64 --product stoke -debug-info-format none
mkdir -p dist
out="dist/stoke-$version-macos-arm64"
cp "$(swift build -c release --arch arm64 --show-bin-path)/stoke" "$out"
# Refuse a binary that names its build folder or the home folder, so no later setting or toolchain brings one back.
for dir in "$PWD" "$(pwd -P)" "${HOME:-}"; do
  # An empty or root home would match every path in the binary.
  case $dir in "" | /) continue ;; esac
  if LC_ALL=C grep -q -a -F "$dir" "$out"; then
    rm -f "$out" "$out.sha256"
    echo "release: the binary names $dir; it is removed" >&2
    exit 1
  fi
done
reported=$("$out" --version)
if [ "$reported" != "$version" ]; then
  echo "release: the binary reports $reported, not $version" >&2
  exit 1
fi
digest=$(shasum -a 256 "$out" | cut -d ' ' -f 1)
printf '%s  %s\n' "$digest" "$(basename "$out")" > "$out.sha256"
echo "$out"
echo "sha256:$digest"
