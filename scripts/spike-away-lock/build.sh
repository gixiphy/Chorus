#!/bin/zsh
# 建置 L00 靠離鎖定 spike。產物在 repo 根目錄 build/spike-away-lock/，不進產品 App。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SRC="$ROOT/scripts/spike-away-lock"
OUT="$ROOT/build/spike-away-lock"
APP="$OUT/SpikeAwayLock.app"
MACOS="$APP/Contents/MacOS"

mkdir -p "$MACOS" "$APP/Contents/Resources"
cp "$SRC/Info.plist" "$APP/Contents/Info.plist"

swiftc -swift-version 6 -O \
  -framework AppKit \
  -framework CoreBluetooth \
  -framework CoreGraphics \
  -framework CryptoKit \
  -framework IOKit \
  -o "$MACOS/SpikeAwayLock" \
  "$SRC/spike-away-lock.swift"

# ad hoc 簽章加 hardened runtime，不帶 entitlement，不使用簽章身分。
codesign --force --sign - --options runtime --timestamp=none "$APP"

echo "built $APP"
codesign -d --entitlements - --verbose=2 "$APP" || true
