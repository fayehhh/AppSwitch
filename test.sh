#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
bash build.sh
export CLANG_MODULE_CACHE_PATH="$PWD/build/ModuleCache"
mkdir -p build/tests
# Include the application delegate without starting NSApplication.
sed '/^if CommandLine.arguments/,$d' client/main.swift > build/tests/main.swift
cat tests/checks.swift >> build/tests/main.swift
sources=()
for f in client/*.swift; do
    [[ "$f" == client/main.swift ]] || sources+=("$f")
done
xcrun swiftc -swift-version 5 -target arm64-apple-macosx14.0 -import-objc-header client/Bridge.h \
    "${sources[@]}" build/tests/main.swift build/Bridge.o -o build/tests/checks
build/tests/checks
