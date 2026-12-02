#!/bin/bash
# SPDX-License-Identifier: BSD-3-Clause
# Install the App + CLI into /Applications and /usr/local/bin.
# Dry-run by default; existing installs are MOVED into ./backup (never deleted).
#
#   scripts/install-app.sh                 dry-run
#   sudo scripts/install-app.sh --apply   real install
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
APP="$ROOT/build/IntelPowerMonitor.app"
CLI="$ROOT/build/bin/ipm-cli"
DEST_APP="/Applications/IntelPowerMonitor.app"
DEST_CLI="/usr/local/bin/ipm-cli"
BACKUP_DIR="$ROOT/backup"
APPLY=0

for arg in "$@"; do
    case "$arg" in
        --apply) APPLY=1 ;;
        -h|--help) echo "usage: sudo scripts/install-app.sh [--apply]"; exit 0 ;;
        *) echo "unknown option: $arg" >&2; exit 2 ;;
    esac
done

[ -d "$APP" ] || { echo "[app] missing build product, run: make app" >&2; exit 1; }
[ -x "$CLI" ] || { echo "[app] missing CLI, run: make cli" >&2; exit 1; }

if [ "$APPLY" -eq 0 ]; then
    echo "[app] DRY RUN - no changes."
    echo "  would install: $APP -> $DEST_APP"
    echo "  would install: $CLI -> $DEST_CLI"
    echo "  run with: sudo scripts/install-app.sh --apply"
    exit 0
fi

[ "$(id -u)" -eq 0 ] || { echo "[app] root required for --apply (use sudo)" >&2; exit 1; }
mkdir -p "$BACKUP_DIR" "$(dirname "$DEST_CLI")"

if [ -d "$DEST_APP" ]; then
    B="$BACKUP_DIR/IntelPowerMonitor.app.preinstall-$(date +%Y%m%d-%H%M%S)"
    mv "$DEST_APP" "$B"
    echo "[app] existing app moved to $B"
fi
if [ -e "$DEST_CLI" ]; then
    B="$BACKUP_DIR/ipm-cli.preinstall-$(date +%Y%m%d-%H%M%S)"
    mv "$DEST_CLI" "$B"
    echo "[app] existing CLI moved to $B"
fi

cp -R "$APP" "$DEST_APP"
cp "$CLI" "$DEST_CLI"
chmod 755 "$DEST_CLI"
xattr -dr com.apple.quarantine "$DEST_APP" 2>/dev/null || true
echo "[app] installed $DEST_APP"
echo "[app] installed $DEST_CLI"
echo "[app] verify: ipm-cli -b demo -n 3 --json && open -a IntelPowerMonitor"
