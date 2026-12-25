#!/bin/sh
# The quick checks: formatting, shell lint and the core tests. .githooks/pre-push runs them before a push.
set -eu
cd "$(dirname "$0")/.."
xcrun swift-format lint -s -r Sources Tests Package.swift TestApp/StokeTestApp
shellcheck scripts/*.sh .githooks/pre-push
swift test --filter StokeCoreTests
