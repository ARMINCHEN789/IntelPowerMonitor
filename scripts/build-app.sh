#!/bin/bash
# SPDX-License-Identifier: BSD-3-Clause
# Build IntelPowerMonitor.app with swiftc (no Xcode project / no SPM needed).
# The C core library is consumed through app/IntelPowerMonitor/IPMCore/module.modulemap.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
SDK="$(xcrun --show-sdk-path)"
MINVER="12.0"
APP="$ROOT/build/IntelPowerMonitor.app"
SRC="$ROOT/app/IntelPowerMonitor/Sources"
MOD="$ROOT/app/IntelPowerMonitor/IPMCore"
LIB="$ROOT/build/lib/libipmcore.a"

if [ ! -f "$LIB" ]; then
    echo "[app] core library missing, building it first"
    make -C "$ROOT" core cli >/dev/null
fi

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/app/IntelPowerMonitor/Resources/Info.plist" "$APP/Contents/Info.plist"

# App icon. Default is the brand variant; set IPM_ICON=minimal for the
# wordmark-free version. Missing icons are regenerated from the vector source.
ICON_SRC="$ROOT/app/IntelPowerMonitor/Resources/AppIcon.icns"
if [ "${IPM_ICON:-brand}" = "minimal" ]; then
    ALT="$ROOT/app/IntelPowerMonitor/Resources/AppIcon-Minimal.icns"
    [ -f "$ALT" ] && ICON_SRC="$ALT"
fi
if [ ! -f "$ICON_SRC" ]; then
    echo "[app] icons missing, generating from scripts/make-icon.swift"
    bash "$ROOT/scripts/make-icon.sh" >/dev/null
fi
cp "$ICON_SRC" "$APP/Contents/Resources/AppIcon.icns"

xcrun swiftc -swift-version 5 -parse-as-library -O \
    -target "x86_64-apple-macosx$MINVER" -sdk "$SDK" \
    -I "$MOD" \
    "$SRC/AppMain.swift" \
    "$SRC/MonitorEngine.swift" \
    "$SRC/Localization.swift" \
    "$SRC/LanguagePack+Chinese.swift" \
    "$SRC/LanguagePack+English.swift" \
    "$SRC/PrivilegedLauncher.swift" \
    "$SRC/Charts.swift" \
    "$SRC/DashboardTheme.swift" \
    "$SRC/CpuTableSheet.swift" \
    "$SRC/ContentView.swift" \
    "$LIB" \
    -framework SwiftUI -framework AppKit -framework IOKit -framework CoreFoundation \
    -Xlinker -lc++ \
    -o "$APP/Contents/MacOS/IntelPowerMonitor"

# Ad-hoc signature: lets the app launch locally without a Developer ID.
codesign --force --sign - "$APP" >/dev/null 2>&1 || true

echo "[app] built $APP"
file "$APP/Contents/MacOS/IntelPowerMonitor"
plutil -lint "$APP/Contents/Info.plist"
codesign -dv "$APP" 2>&1 | head -4 || true
