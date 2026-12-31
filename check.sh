#!/bin/sh
# Runs every check that CI runs. Use it before each commit.
set -e
cd "$(dirname "$0")"
swift build --build-tests
# One after the other on the machine that runs CI. It is slow, and some tests measure time while others start programs.
swift test --skip-build ${CI:+--no-parallel}
