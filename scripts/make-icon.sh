#!/bin/bash
# SPDX-License-Identifier: BSD-3-Clause
# Generate the app icon(s) from scripts/make-icon.swift (pure Core Graphics,
# no external image tools, no Xcode asset catalog).
#
#   ./scripts/make-icon.sh [brand|minimal|all]     default: all
#
# Outputs:
#   app/IntelPowerMonitor/Resources/AppIcon.icns           (brand, default)
#   app/IntelPowerMonitor/Resources/AppIcon-Minimal.icns   (wordmark-free)
#   app/IntelPowerMonitor/Resources/AppIcon-*-preview.png  (1024 previews, durable)
#   build/icon/*.iconset/                                  (intermediate PNG set)
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
SDK="$(xcrun --show-sdk-path)"
BUILD="$ROOT/build"
ICONDIR="$BUILD/icon"
RES="$ROOT/app/IntelPowerMonitor/Resources"
TOOL="$BUILD/bin/make-icon"

mkdir -p "$BUILD/bin" "$ICONDIR" "$RES"

xcrun swiftc -O -swift-version 5 \
    -target x86_64-apple-macosx12.0 -sdk "$SDK" \
    "$ROOT/scripts/make-icon.swift" \
    -framework AppKit -framework CoreGraphics -framework CoreText \
    -o "$TOOL"

build_one() {
    local style="$1" out="$2" preview="$3" set="$4"
    rm -rf "$set"
    "$TOOL" "$set" "$style" "$preview"
    /usr/bin/iconutil -c icns "$set" -o "$out"
    echo "[icon] $out  ($(/usr/bin/sips -g pixelWidth -g pixelHeight "$preview" 2>/dev/null | tail -2 | tr '\n' ' '))"
}

MODE="${1:-all}"
case "$MODE" in
    brand)
        build_one brand "$RES/AppIcon.icns" "$RES/AppIcon-brand-preview.png" "$ICONDIR/AppIcon.iconset"
        ;;
    minimal)
        build_one minimal "$RES/AppIcon-Minimal.icns" "$RES/AppIcon-minimal-preview.png" "$ICONDIR/AppIcon-Minimal.iconset"
        ;;
    all)
        build_one brand "$RES/AppIcon.icns" "$RES/AppIcon-brand-preview.png" "$ICONDIR/AppIcon.iconset"
        build_one minimal "$RES/AppIcon-Minimal.icns" "$RES/AppIcon-minimal-preview.png" "$ICONDIR/AppIcon-Minimal.iconset"
        ;;
    *)
        echo "usage: $0 [brand|minimal|all]" >&2; exit 2 ;;
esac

echo "[icon] previews: $RES/AppIcon-*-preview.png"
