#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

export TMPDIR="${TMPDIR:-/tmp}"
MOD_CACHE="${CLANG_MODULE_CACHE_PATH:-/tmp/bassbooster-mod-cache}"
export CLANG_MODULE_CACHE_PATH="$MOD_CACHE"
mkdir -p "$MOD_CACHE"

APP_DIR="$SCRIPT_DIR/build/BassBooster.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

echo "Compiling BassBooster..."
swiftc -O \
  -module-cache-path "$MOD_CACHE" \
  -target arm64-apple-macosx14.2 \
  -framework AppKit \
  -framework SwiftUI \
  -framework CoreAudio \
  -framework Combine \
  -o "$MACOS_DIR/BassBooster" \
  Sources/DSP/*.swift \
  Sources/Audio/*.swift \
  Sources/UI/*.swift \
  Sources/App/main.swift

cp Resources/Info.plist "$CONTENTS_DIR/Info.plist"
cp Resources/AppIcon.icns "$RESOURCES_DIR/AppIcon.icns"
plutil -lint "$CONTENTS_DIR/Info.plist"

echo "Signing BassBooster.app (ad-hoc)..."
codesign --force --deep --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"
touch "$APP_DIR"

echo "Build succeeded: $APP_DIR"
