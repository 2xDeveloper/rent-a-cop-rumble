#!/bin/bash
# Builds App/Core + App/Sim + one test folder as a Mac command line program and runs it. No Xcode project, no simulator.
#   bash tools/headless.sh Tests/HeadlessSmoke mall
#   bash tools/headless.sh Tests/HeadlessAI quick
set -e
cd "$(dirname "$0")/.."
TEST=${1:?usage: tools/headless.sh Tests/FOLDER [arguments]}
shift
BIN="${TMPDIR:-/tmp}/rentacop-$(basename "$TEST")"
FILES=$(find App/Core App/Sim "$TEST" -name '*.swift' | sort)
xcrun swiftc -O -swift-version 5 -module-name Headless $FILES -o "$BIN"
"$BIN" "$@"
