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
swift build -c release --arch arm64 --product stoke
mkdir -p dist
out="dist/stoke-$version-macos-arm64"
cp "$(swift build -c release --arch arm64 --show-bin-path)/stoke" "$out"
reported=$("$out" --version)
if [ "$reported" != "$version" ]; then
  echo "release: the binary reports $reported, not $version" >&2
  exit 1
fi
digest=$(shasum -a 256 "$out" | cut -d ' ' -f 1)
printf '%s  %s\n' "$digest" "$(basename "$out")" > "$out.sha256"
echo "$out"
echo "sha256:$digest"
