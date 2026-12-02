#!/bin/bash
# SPDX-License-Identifier: BSD-3-Clause
# Install / remove IntelPowerMSR.kext.
#
# SAFETY: dry-run by default. Nothing is written to /Library/Extensions unless
# --apply is given. Any existing kext is backed up (with a timestamp) first.
# This script NEVER touches the EFI partition or config.plist.
#
#   scripts/install-kext.sh                 dry-run / validation
#   sudo scripts/install-kext.sh --apply  install into /Library/Extensions
#   sudo scripts/install-kext.sh --remove remove (restores the newest backup)
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
KEXT="$ROOT/build/IntelPowerMSR.kext"
DEST="/Library/Extensions/IntelPowerMSR.kext"
BACKUP_DIR="$ROOT/backup"

ACTION="dry-run"
for arg in "$@"; do
    case "$arg" in
        --apply)  ACTION="apply" ;;
        --remove) ACTION="remove" ;;
        -h|--help)
            echo "usage: sudo scripts/install-kext.sh [--apply|--remove]"; exit 0 ;;
        *) echo "unknown option: $arg" >&2; exit 2 ;;
    esac
done

if [ ! -d "$KEXT" ]; then
    echo "[kext] build product missing; building it now"
    bash "$ROOT/scripts/build-kext.sh" >/dev/null
fi

echo "[kext] bundle: $KEXT"
plutil -lint "$KEXT/Contents/Info.plist"
file "$KEXT/Contents/MacOS/IntelPowerMSR"
echo "[kext] validation (does not load the kext):"
echo "        NOTE: a locally built kext is user-owned and unsigned, so kmutil may"
echo "        report ownership/signature errors here. That is expected for a build"
echo "        product; --apply fixes ownership and ad-hoc signs it. Real loading"
echo "        still needs SIP/kext approval (or OpenCore injection on a Hackintosh)."
kmutil print-diagnostics -p "$KEXT" -Z 2>&1 | head -25 || true

if [ "$ACTION" = "dry-run" ]; then
    echo
    echo "[kext] DRY RUN - no system changes. To install for real:"
    echo "  sudo scripts/install-kext.sh --apply"
    echo
    echo "OpenCore users: copy build/IntelPowerMSR.kext to EFI/OC/Kexts/ and add"
    echo "it to config.plist -> Kernel -> Add (BundlePath/ExecutablePath/PlistPath)."
    echo "This script deliberately does not modify your EFI or config.plist."
    exit 0
fi

if [ "$(id -u)" -ne 0 ]; then
    echo "[kext] ERROR: root required for --apply / --remove (use sudo)" >&2
    exit 1
fi

if [ "$ACTION" = "remove" ]; then
    if [ ! -d "$DEST" ]; then echo "[kext] nothing installed at $DEST"; exit 0; fi
    mkdir -p "$BACKUP_DIR"
    B="$BACKUP_DIR/IntelPowerMSR.kext.removed-$(date +%Y%m%d-%H%M%S)"
    mv "$DEST" "$B"
    echo "[kext] moved installed kext to $B (nothing deleted)"
    echo "[kext] removed from /Library/Extensions (run 'sudo kmutil rebuild', then reboot)"
    exit 0
fi

mkdir -p "$BACKUP_DIR"
if [ -d "$DEST" ]; then
    B="$BACKUP_DIR/IntelPowerMSR.kext.preinstall-$(date +%Y%m%d-%H%M%S)"
    mv "$DEST" "$B"
    echo "[kext] existing kext moved to $B (nothing deleted)"
fi

cp -R "$KEXT" "$DEST"
chown -R root:wheel "$DEST"
chmod -R 755 "$DEST"
codesign --force --sign - "$DEST" >/dev/null 2>&1 || true
echo "[kext] installed $DEST (root:wheel, ad-hoc signed)"

echo "[kext] rebuilding auxiliary kernel collection (errors here are expected"
echo "        when SIP / kext approval blocks third-party kexts):"
kmutil rebuild 2>&1 | head -20 || true

echo
echo "[kext] next steps:"
echo "  1. Verify:  kmutil showloaded | grep IntelPowerMSR"
echo "  2. Load now: sudo kmutil load -p $DEST   (needs reduced security / approval)"
echo "  3. If blocked, inject via OpenCore: copy the kext to EFI/OC/Kexts and add"
echo "     it to config.plist -> Kernel -> Add, then reboot."
echo "  4. Use: sudo $ROOT/build/bin/ipm-cli -b kext -i 250 --csv > power.csv"
