#!/bin/bash
# SPDX-License-Identifier: BSD-3-Clause
# Build IntelPowerMSR.kext without an Xcode project.
#
# Header strategy (same as RogControl/source/scripts/build.sh):
#   1. MacKernelSDK  (MACKERNELSDK=... or ./build/MacKernelSDK)  -- preferred
#   2. Xcode's Kernel.framework headers                          -- fallback
# A KDK is NOT required: kexts link against the KPI stubs in the SDK.
set -euo pipefail
cd "$(dirname "$0")/.."

ROOT="$(pwd)"
KEXT_DIR="$ROOT/driver/IntelPowerMSR"
OUT="$ROOT/build/IntelPowerMSR.kext"
OBJ="$ROOT/build/obj/kext"
XCODE_SDK="$(xcrun --show-sdk-path)"

SDK_DIR="${MACKERNELSDK:-$ROOT/build/MacKernelSDK}"
if [ -d "$SDK_DIR/Headers" ]; then
    INC="-I$SDK_DIR/Headers"
    LIBDIR="$SDK_DIR/Library/x86_64"
    echo "[kext] headers: MacKernelSDK ($SDK_DIR)"
else
    KF="$XCODE_SDK/System/Library/Frameworks/Kernel.framework/Versions/A/Headers"
    [ -d "$KF" ] || { echo "[kext] ERROR: no kernel headers found" >&2; exit 1; }
    INC="-I$KF -isystem $XCODE_SDK/usr/include"
    LIBDIR=""
    echo "[kext] headers: Xcode Kernel.framework (no MacKernelSDK found)"
fi

COMMON="-arch x86_64 -mmacosx-version-min=12.0 -O2 -g -mkernel -fno-builtin \
-fno-stack-protector -nostdlib -nostdlibinc -ffreestanding \
-DKERNEL -DKERNEL_PRIVATE -DDRIVER_PRIVATE -DAPPLE -DNeXT $INC"
CXXFLAGS="-std=c++17 -fapple-kext -fno-exceptions -fno-rtti -Wno-unused-parameter"

# libkmodc++ is built for the host SDK's minimum OS; linking with a lower
# minos produces a harmless warning, so use the library's own minos.
LINK_MIN="$(otool -l "$XCODE_SDK/usr/lib/libkmodc++.a" 2>/dev/null | awk '/minos/ {print $2; exit}')"
LINK_MIN="${LINK_MIN:-12.0}"

mkdir -p "$OBJ" "$OUT/Contents/MacOS"
cp "$KEXT_DIR/Info.plist" "$OUT/Contents/Info.plist"

SRCS=(kmod_info.c IntelPowerMSR.cpp IntelPowerMSRUserClient.cpp)
OBJS=()
for src in "${SRCS[@]}"; do
    o="$OBJ/${src%.*}.o"
    case "$src" in
        *.cpp) clang++ $COMMON $CXXFLAGS -I"$KEXT_DIR" -c "$KEXT_DIR/$src" -o "$o" ;;
        *.c)   clang   $COMMON            -I"$KEXT_DIR" -c "$KEXT_DIR/$src" -o "$o" ;;
    esac
    OBJS+=("$o")
done

LINK_LIBS=(-lkmodc++ -lkmod)
[ -n "$LIBDIR" ] && [ -f "$LIBDIR/libkmod.a" ] && LINK_LIBS+=("-L$LIBDIR")

clang++ -arch x86_64 -mmacosx-version-min="$LINK_MIN" -nostdlib \
    -Xlinker -kext -Xlinker -no_data_const \
    -L"$XCODE_SDK/usr/lib" "${LINK_LIBS[@]}" "${OBJS[@]}" \
    -o "$OUT/Contents/MacOS/IntelPowerMSR"

echo "[kext] built $OUT"
file "$OUT/Contents/MacOS/IntelPowerMSR"
plutil -lint "$OUT/Contents/Info.plist"
echo "[kext] undefined symbols (must all be KPI symbols, none unresolved locally):"
nm -um "$OUT/Contents/MacOS/IntelPowerMSR" || true
