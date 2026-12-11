#!/bin/bash
# SPDX-License-Identifier: BSD-3-Clause
#
# Build publishable artifacts for GitHub Releases:
#   dist/IntelPowerMonitor-<ver>-src.tar.gz          source + docs + build scripts
#   dist/IntelPowerMonitor-<ver>-macos-x86_64.zip   compiled app / kext / CLI / lib
#   dist/SHA256SUMS
#   dist/RELEASE_NOTES.md                            release page text
#   dist/MANIFEST.txt                               full archive listing
#
# HARD RULE: OpenCore config.plist backups live in backup/ and contain SMBIOS
# serials / UUID / MLB / ROM. They must NEVER enter a published archive.
# This script asserts that before and after packing.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
VER="$(tr -d '[:space:]' < VERSION)"
DIST="$ROOT/dist"
STAGE="$(mktemp -d /tmp/ipm-release.XXXXXX)"
trap 'rm -rf "$STAGE"' EXIT

SRC_TGZ="$DIST/IntelPowerMonitor-$VER-src.tar.gz"
BIN_ZIP="$DIST/IntelPowerMonitor-$VER-macos-x86_64.zip"
NOTES="$DIST/RELEASE_NOTES.md"

SRC_ITEMS=(README.md CHANGELOG.md LICENSE VERSION Makefile CMakeLists.txt
           .gitignore include src driver app scripts docs screenshots .github)

fail() { echo "[release] FATAL: $*" >&2; exit 1; }

mkdir -p "$DIST"
echo "[release] IntelPowerMonitor $VER"

# --- 1. preflight: source set must be complete and clean ------------------
for f in "${SRC_ITEMS[@]}"; do
    [ -e "$ROOT/$f" ] || fail "missing source item: $f"
done
for f in build/IntelPowerMonitor.app build/IntelPowerMSR.kext \
         build/bin/ipm-cli build/lib/libipmcore.a; do
    [ -e "$ROOT/$f" ] || fail "missing build product: $f (run 'make all' first)"
done

# No SMBIOS identifiers, no personal absolute paths in publishable source.
# NOTE: .gitignore and this script quote those very field names in their
# guard comments, so they are deliberately excluded from the *result* of the
# scan (the scan itself still covers every other source/document file).
LEAKS="$(grep -rIlE 'SystemSerialNumber|SystemUUID|<key>MLB</key>|/Users/' \
         "${SRC_ITEMS[@]}" 2>/dev/null \
         | grep -vE '(^|/)\.gitignore$|(^|/)package-release\.sh$' || true)"
[ -z "$LEAKS" ] || fail "sensitive / personal content in publishable source:
$LEAKS"

# No OpenCore config backup may be part of the publishable source set.
# (.DS_Store / ._* are harmless macOS metadata, excluded by tar below and
#  asserted absent from both archives after packing - not a fatal preflight.)
BAD="$(find "${SRC_ITEMS[@]}" -type f \
        \( -iname '*config.plist*' -o -iname '*.efi-*' \) \
        -print 2>/dev/null || true)"
[ -z "$BAD" ] || fail "EFI config backup inside source set:
$BAD"
DS_COUNT="$(find "${SRC_ITEMS[@]}" -type f -name '.DS_Store' -print 2>/dev/null | wc -l | tr -d ' ')"
echo "[release] preflight OK (no EFI backups, no SMBIOS data, no personal paths; $DS_COUNT .DS_Store will be excluded)"

# --- 2. source archive -----------------------------------------------------
tar -czf "$SRC_TGZ" -C "$ROOT" \
    --exclude='.DS_Store' --exclude='._*' --exclude='backup' --exclude='build' --exclude='dist' \
    "${SRC_ITEMS[@]}"
if tar -tzf "$SRC_TGZ" | grep -E '(^|/)backup/|config\.plist\.efi|\.DS_Store|/Users/'; then
    fail "source archive contains forbidden content"
fi
echo "[release] source archive: $(du -h "$SRC_TGZ" | awk '{print $1}')"

# --- 3. binaries archive ---------------------------------------------------
mkdir -p "$STAGE/bin"
cp -R "$ROOT/build/IntelPowerMonitor.app" "$STAGE/bin/"
cp -R "$ROOT/build/IntelPowerMSR.kext" "$STAGE/bin/"
cp "$ROOT/build/bin/ipm-cli" "$STAGE/bin/"
cp "$ROOT/build/lib/libipmcore.a" "$STAGE/bin/"
xattr -cr "$STAGE/bin" 2>/dev/null || true   # never ship local quarantine xattrs
find "$STAGE/bin" -name '.DS_Store' -delete 2>/dev/null || true

cat > "$STAGE/bin/INSTALL.txt" <<'EOF'
IntelPowerMonitor 0.1.1 - binaries
==================================

Contents
  IntelPowerMonitor.app   SwiftUI real-time monitor (macOS 12+, x86_64, ad-hoc signed)
  IntelPowerMSR.kext      IOKit MSR driver for OpenCore injection (unsigned, by design)
  ipm-cli                 command-line sampler (JSON / CSV)
  libipmcore.a            static core library for developers

Quick start
  1. Drag IntelPowerMonitor.app to /Applications.
  2. For real hardware readings, inject IntelPowerMSR.kext through OpenCore:
       copy to EFI/OC/Kexts/ and add an entry in config.plist -> Kernel -> Add
       (BundlePath: IntelPowerMSR.kext,
        ExecutablePath: Contents/MacOS/IntelPowerMSR,
        PlistPath: Contents/Info.plist, Enabled: true), then reboot.
     Do NOT install the kext into /Library/Extensions on a Hackintosh.
  3. Verify after reboot:
       kmutil showloaded | grep -i intelpowermsr
       sudo ./ipm-cli -b kext --info
       sudo ./ipm-cli -b kext -i 200 --csv

Important
  As of 0.1.1 the kext's IOUserClient accepts non-root clients: whitelisted
  power / temperature / frequency MSRs are readable without sudo, so `ipm-cli
  -b kext` works as a normal user. WRITES (PL1 / PL2 / HWP EPP) still require
  root. The App asks for administrator rights on its own when it needs them,
  and never substitutes simulated numbers for missing real readings.
  The kext is unsigned on purpose: OpenCore injects it into the kernel
  collection at boot, which does not require a signature. Signing/loading it
  via /Library/Extensions is neither required nor supported here.

Full documentation is in the source archive (README.md and docs/).
EOF
python3 -c 'import io,sys; p=sys.argv[1]; s=io.open(p,encoding="utf-8").read(); io.open(p,"w",encoding="utf-8").write(s.replace("IntelPowerMonitor 0.1.1","IntelPowerMonitor "+sys.argv[2],1))' "$STAGE/bin/INSTALL.txt" "$VER"

(cd "$STAGE/bin" && zip -qr -X "$BIN_ZIP" .)
if unzip -Z1 "$BIN_ZIP" | grep -E '(^|/)backup/|config\.plist\.efi|\.DS_Store|/Users/'; then
    fail "binaries archive contains forbidden content"
fi
echo "[release] binaries archive: $(du -h "$BIN_ZIP" | awk '{print $1}')"

# --- 4. checksums + release notes + manifest -------------------------------
(cd "$DIST" && shasum -a 256 "$(basename "$SRC_TGZ")" "$(basename "$BIN_ZIP")" > SHA256SUMS)

# Release page text lives in docs/RELEASE_NOTES.md (Chinese + English) so it is
# reviewed in the repo instead of being buried in this script. The
# <!-- CHECKSUMS --> marker is expanded here: hashes are only known after packing.
NOTES_SRC="$ROOT/docs/RELEASE_NOTES.md"
[ -f "$NOTES_SRC" ] || fail "missing release notes: docs/RELEASE_NOTES.md"
SUMS="$(cat "$DIST/SHA256SUMS")"
: > "$NOTES"
while IFS= read -r line || [ -n "$line" ]; do
    if [ "$line" = "<!-- CHECKSUMS -->" ]; then
        printf '```\n%s\n```\n' "$SUMS" >> "$NOTES"
    else
        printf '%s\n' "$line" >> "$NOTES"
    fi
done < "$NOTES_SRC"

{
echo "=== source archive: $(basename "$SRC_TGZ") ==="
tar -tzf "$SRC_TGZ"
echo
echo "=== binaries archive: $(basename "$BIN_ZIP") ==="
unzip -Z1 "$BIN_ZIP"
} > "$DIST/MANIFEST.txt"

echo "[release] done -> $DIST"
ls -lh "$DIST"
