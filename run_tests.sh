#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

export TMPDIR="${TMPDIR:-/tmp}"
MOD_CACHE="${CLANG_MODULE_CACHE_PATH:-/tmp/bassbooster-mod-cache}"
export CLANG_MODULE_CACHE_PATH="$MOD_CACHE"
mkdir -p "$MOD_CACHE"

mkdir -p "$SCRIPT_DIR/build"
TEST_BIN="$SCRIPT_DIR/build/DSPTests"

echo "Compiling DSP unit tests..."
swiftc -O -parse-as-library \
  -module-cache-path "$MOD_CACHE" \
  -target arm64-apple-macosx14.2 \
  -o "$TEST_BIN" \
  Sources/DSP/*.swift \
  Tests/DSPTests.swift

echo "Running DSP unit tests..."
"$TEST_BIN"
