#!/bin/sh
# Runs every check that CI runs. Use it before each commit.
set -e
cd "$(dirname "$0")"
swift build --build-tests
swift test --skip-build
