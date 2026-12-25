#!/bin/zsh
# 建置橫向視窗列 spike。產物在 repo 根目錄 build/spike-window-strip/，不進產品 App。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SRC="$ROOT/scripts/spike-window-strip/spike-window-strip.swift"
OUT="$ROOT/build/spike-window-strip"
mkdir -p "$OUT"

swiftc -swift-version 6 -warnings-as-errors -parse-as-library -O \
  -framework AppKit \
  -framework ApplicationServices \
  -framework CoreGraphics \
  -o "$OUT/spike-window-strip" \
  "$SRC"

echo "built $OUT/spike-window-strip"
