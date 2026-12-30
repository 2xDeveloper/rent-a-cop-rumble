#!/bin/bash
# Type checks the whole app for the iOS simulator. Much faster than a full Xcode build.
set -e
cd "$(dirname "$0")/.."
FILES=$(find App -name '*.swift' | sort)
xcrun --sdk iphonesimulator swiftc -typecheck -parse-as-library -swift-version 5 \
  -target arm64-apple-ios17.0-simulator $FILES
echo "typecheck ok"
