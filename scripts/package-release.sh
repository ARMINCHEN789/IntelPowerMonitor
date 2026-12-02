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
IntelPowerMonitor 0.1.0 - binaries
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
  The kext's IOUserClient requires root. Running the App as a normal user will
  fall back to the clearly-labelled SIMULATED demo backend. Use `sudo ipm-cli
  -b kext` to read real MSRs.
  The kext is unsigned on purpose: OpenCore injects it into the kernel
  collection at boot, which does not require a signature. Signing/loading it
  via /Library/Extensions is neither required nor supported here.

Full documentation is in the source archive (README.md and docs/).
EOF

(cd "$STAGE/bin" && zip -qr -X "$BIN_ZIP" .)
if unzip -Z1 "$BIN_ZIP" | grep -E '(^|/)backup/|config\.plist\.efi|\.DS_Store|/Users/'; then
    fail "binaries archive contains forbidden content"
fi
echo "[release] binaries archive: $(du -h "$BIN_ZIP" | awk '{print $1}')"

# --- 4. checksums + release notes + manifest -------------------------------
(cd "$DIST" && shasum -a 256 "$(basename "$SRC_TGZ")" "$(basename "$BIN_ZIP")" > SHA256SUMS)

{
cat <<'EOF'
# IntelPowerMonitor 0.1.0

Real-time monitoring of Intel CPU power, load, frequency and temperature, and
power information for laptops and desktops. Intel 12th Gen Core -> Panther Lake /
Wildcat Lake client CPUs on macOS (Hackintosh / OpenCore, x86_64). Initial
release. Xeon / data-center CPUs are NOT supported in 0.1.0.

## Screenshots

Captured on a ROG Zephyrus M16 / i7-12700H (Alder Lake, macOS). Frames marked
"SIMULATED DATA" use the demo backend; those numbers exercise the decode path
and are not real MSR readings (real readings need root + the kext).

![Energy domains, PL limits, C-states, topology and throttle reasons](https://raw.githubusercontent.com/ARMINCHEN789/IntelPowerMonitor/main/screenshots/01-energy-domains.png)

![Live charts: package power, frequency, temperature, C6 residency](https://raw.githubusercontent.com/ARMINCHEN789/IntelPowerMonitor/main/screenshots/02-live-charts.png)

![About: architecture, data sources and notes](https://raw.githubusercontent.com/ARMINCHEN789/IntelPowerMonitor/main/screenshots/03-about.png)

## What's in this release

| File | Contents |
|---|---|
| `IntelPowerMonitor-0.1.0-src.tar.gz` | Full source: core library, CLI, kext driver, SwiftUI App, build/install scripts, docs |
| `IntelPowerMonitor-0.1.0-macos-x86_64.zip` | Compiled `IntelPowerMonitor.app`, `IntelPowerMSR.kext`, `ipm-cli`, `libipmcore.a` |

Built with Xcode 26.6 toolchain (`clang++` / `swiftc`), no cmake or KDK required.
Deployment target macOS 12. Self-contained Makefile build; `bash scripts/verify.sh`
rebuilds from scratch and runs the full check suite.

## Features

- RAPL energy -> power conversion (32-bit counter wrap handling, unit scaling)
  for PKG / PP0 cores / PP1 graphics / SYS platform domains
- PL1 / PL2 / TDP, package & core DTS temperature, APERF/MPERF effective
  frequency, VID voltage, C-state residency, `0x64F` throttling reasons
- Hybrid topology grouping: P-cores / E-cores / LP-E-cores (CPUID.1AH)
- SwiftUI real-time App: 4 live charts, energy domain cards, PL limits,
  C-state bars, throttle indicators, CSV export, backend & interval switching
- CLI with JSON (42 fields) and CSV (42 columns) output
- Three backends: kext (real MSR), Intel PCM `pcm-sensor-server` (HTTP), demo
  (simulated MSRs, reuses the exact same decode pipeline)

## Supported CPUs

13 CPUID entries: Alder Lake (06_97H/9AH), Raptor Lake (B7H/BAH/BFH/BEH),
Meteor Lake (AAH/ACH), Lunar Lake (BDH), Arrow Lake (C5H/C6H),
Panther Lake (CCH), Wildcat Lake (D5H). Unknown CPUIDs fall back to a
runtime-gated generic entry rather than fabricated readings.

## Install (Hackintosh / OpenCore)

1. Copy `IntelPowerMSR.kext` into `EFI/OC/Kexts/` and add an enabled entry to
   `config.plist -> Kernel -> Add`. Reboot.
2. Put `IntelPowerMonitor.app` in `/Applications`.
3. Verify: `kmutil showloaded | grep -i intelpowermsr`, then
   `sudo ipm-cli -b kext --info`.

**Do not put the kext in `/Library/Extensions`.** OpenCore injects it into the
kernel collection at boot; the L/E path would demand a signature, `root:wheel`
ownership, a kernel-cache rebuild and user approval, and an unsigned kext is
rejected there. See `docs/BUILD_INSTALL.md` for the full procedure and rollback.

## Known limitations

- The kext's IOUserClient enforces root. A non-root App falls back to the
  simulated backend (clearly labelled in red). Real readings require
  `sudo ipm-cli -b kext`. A privileged helper for the App is not included.
- Client CPUs (12th Gen -> WCL) have **no DRAM RAPL domain**; it is reported
  N/A rather than faked. Platform energy comes from SYS/PLATFORM `0x64D`.
  TPMI RAPL is server-only in Intel PCM; all client generations use MSR RAPL.
- Server / Xeon CPUs are not supported: the CPU table and the kext's
  isClientModel() whitelist contain only the 13 client CPUIDs above, and the
  driver refuses every MSR read on an unknown CPUID. Server-only TPMI RAPL and
  DRAM RAPL domains are not implemented. Supported machines: laptops / desktops.
- Per-core MSRs rely on macOS thread affinity hints, which are not a hard
  binding. Package-level registers are unaffected.
- The `intel` wordmark in the App icon is a hand-drawn homage, not an official
  Intel asset. This project is not affiliated with or endorsed by Intel.

## Verification status

All build artifacts were compiled locally and validated with
`bash scripts/verify.sh`: clean rebuild, 36 self-tests, JSON/CSV schemas,
13-entry CPU table, kext Mach-O / `kmod_info` / KPI symbols, App bundle /
signature / icon, and a live sampling-loop smoke test.
Real MSR readings require the kext to be loaded after reboot and are verified
on the target machine, not in CI.

## Checksums (SHA-256)

```
EOF
cat "$DIST/SHA256SUMS"
cat <<'EOF'
```

## Data sources

- Intel PCM (Performance Counter Monitor), tag 202604, commit 8574a1f -
  CPU model table, RAPL MSR definitions and unit conversion, C-state MSR
  mapping, domain availability rules.
- Intel 64 and IA-32 Architectures Software Developer's Manual (MSR / CPUID).
- CSDN reference on Intel Power Gadget-style CPU power monitoring.

## License

BSD-3-Clause. See `LICENSE` in the source archive.
EOF
} > "$NOTES"

{
echo "=== source archive: $(basename "$SRC_TGZ") ==="
tar -tzf "$SRC_TGZ"
echo
echo "=== binaries archive: $(basename "$BIN_ZIP") ==="
unzip -Z1 "$BIN_ZIP"
} > "$DIST/MANIFEST.txt"

echo "[release] done -> $DIST"
ls -lh "$DIST"
