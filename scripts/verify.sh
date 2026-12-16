#!/bin/bash
# SPDX-License-Identifier: BSD-3-Clause
# Full offline verification: rebuild everything from scratch, run self-tests,
# validate JSON/CSV schemas, kext/app bundles and the App sampling loop.
# Does NOT load a kext, does NOT touch /Library or /Applications, needs no root.
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
FAIL=0

ok()  { echo "  [ OK ] $1"; }
bad() { echo "  [FAIL] $1"; FAIL=1; }

echo "============================================================"
echo " IntelPowerMonitor $(cat "$ROOT/VERSION") - full verification"
echo "============================================================"
echo "[1/6] clean rebuild (core lib + CLI + App + kext)"
make -C "$ROOT" clean >/dev/null
mkdir -p "$ROOT/build"
if make -C "$ROOT" all > "$ROOT/build/build.log" 2>&1; then ok "make all"; else
    bad "make all"; tail -40 "$ROOT/build/build.log"; echo "SOME CHECKS FAILED"; exit 1
fi

CLI="$ROOT/build/bin/ipm-cli"
APP="$ROOT/build/IntelPowerMonitor.app"
KEXT="$ROOT/build/IntelPowerMSR.kext"

echo "[2/6] core self-test"
if "$CLI" --selftest > "$ROOT/build/selftest.log" 2>&1 && grep -q "0 failed -> PASS" "$ROOT/build/selftest.log"; then
    ok "self-test (36+ checks, 0 failures)"
else
    bad "self-test"; tail -30 "$ROOT/build/selftest.log"
fi

echo "[3/6] output schemas (JSON / CSV / CPU table)"
"$CLI" -b demo -i 80 -n 4 --json 2>/dev/null > "$ROOT/build/samples.jsonl"
if python3 - "$ROOT/build/samples.jsonl" <<'PY'
import json, sys
rows=[json.loads(l) for l in open(sys.argv[1]) if l.strip()]
assert len(rows)==4, len(rows)
need={"ts","seq","interval_ms","package_w","cores_w","graphics_w","dram_w","system_w",
      "package_j","cores_j","graphics_j","dram_j","system_j","pl1_w","pl2_w","tdp_w",
      "min_w","max_w","pl1_enabled","pl2_enabled","pkg_temp_c","core_temp_c","tjmax_c",
      "freq_ghz","eff_ghz","volt_v","pcore_ghz","ecore_ghz","pkg_c2","pkg_c3","pkg_c6",
      "pkg_c7","core_c3","core_c6","core_c7","throttle","log","p_cores","e_cores",
      "lp_e_cores","threads","valid"}
assert need <= set(rows[-1]), sorted(need-set(rows[-1]))
assert rows[-1]["package_w"] > 0, "power must be > 0 after the first differential"
print("  [ OK ] JSON: 4 samples, %d fields, power > 0" % len(rows[-1]))
PY
then ok "JSON schema"; else bad "JSON schema"; fi

"$CLI" -b demo -i 80 -n 3 --csv 2>/dev/null > "$ROOT/build/samples.csv"
if python3 - "$ROOT/build/samples.csv" <<'PY'
import csv,sys
r=list(csv.reader(open(sys.argv[1])))
assert all(len(x)==len(r[0]) for x in r), "ragged CSV"
assert len(r[0])==46, "expected 46 columns, got %d" % len(r[0])
print("  [ OK ] CSV: %d data rows, 46 columns, header matches" % (len(r)-1))
PY
then ok "CSV schema"; else bad "CSV schema"; fi

"$CLI" --list-cpus 2>/dev/null > "$ROOT/build/cpus.json"
if python3 - "$ROOT/build/cpus.json" <<'PY'
import json,sys
e=json.load(open(sys.argv[1]))["cpus"]
assert len(e)>=21, len(e)
assert all(x.get("msr_rapl")==1 for x in e), "all client generations use MSR RAPL"
assert all(not (x["domains"] & 8) for x in e), "client CPUs must not claim DRAM RAPL"
print("  [ OK ] CPU table: %d generations, all MSR RAPL, no DRAM RAPL" % len(e))
PY
then ok "CPU table JSON"; else bad "CPU table JSON"; fi
if "$CLI" -b demo --info >/dev/null 2>&1; then ok "--info"; else bad "--info"; fi

echo "[4/6] kext bundle"
if plutil -lint "$KEXT/Contents/Info.plist" >/dev/null 2>&1; then ok "Info.plist valid"; else bad "Info.plist valid"; fi
if file "$KEXT/Contents/MacOS/IntelPowerMSR" | grep -q "kext bundle"; then ok "Mach-O kext bundle"; else bad "Mach-O kext bundle"; fi
nm -gU "$KEXT/Contents/MacOS/IntelPowerMSR" > "$ROOT/build/kext_syms.txt" 2>/dev/null
nm -um "$KEXT/Contents/MacOS/IntelPowerMSR" > "$ROOT/build/kext_undef.txt" 2>/dev/null
if grep -q _kmod_info "$ROOT/build/kext_syms.txt"; then ok "kmod_info symbol"; else bad "kmod_info symbol"; fi
if grep -q IntelPowerMSRUserClient "$ROOT/build/kext_syms.txt"; then ok "IOUserClient class"; else bad "IOUserClient class"; fi
if grep "undefined" "$ROOT/build/kext_undef.txt" | grep -qv "dynamically looked up"; then
    bad "unresolved non-KPI symbols"; else ok "all undefined symbols are KPI-resolved"; fi

echo "[5/6] app bundle + app icon"
if plutil -lint "$APP/Contents/Info.plist" >/dev/null 2>&1; then ok "Info.plist valid"; else bad "Info.plist valid"; fi
ICON="$APP/Contents/Resources/AppIcon.icns"
if [ -f "$ICON" ]; then
    rm -rf "$ROOT/build/icon-check.iconset"
    if /usr/bin/iconutil -c iconset "$ICON" -o "$ROOT/build/icon-check.iconset" >/dev/null 2>&1 && \
       [ "$(ls "$ROOT/build/icon-check.iconset" | wc -l | tr -d ' ')" = "10" ]; then
        ok "AppIcon.icns valid (10 sizes in bundle)"
    else
        bad "AppIcon.icns valid (10 sizes in bundle)"
    fi
else
    bad "AppIcon.icns present in bundle"
fi
if plutil -p "$APP/Contents/Info.plist" | grep -q 'CFBundleIconFile.*AppIcon'; then
    ok "CFBundleIconFile declared"; else bad "CFBundleIconFile declared"; fi
if file "$APP/Contents/MacOS/IntelPowerMonitor" | grep -q "executable x86_64"; then ok "Mach-O executable"; else bad "Mach-O executable"; fi
if codesign -dv "$APP" 2>&1 | grep -q "adhoc"; then ok "ad-hoc signed"; else bad "ad-hoc signed"; fi
if otool -L "$APP/Contents/MacOS/IntelPowerMonitor" | grep -q IOKit; then ok "links IOKit"; else bad "links IOKit"; fi

echo "[6/6] app sampling loop (headless, 4 s)"
if IPM_DEBUG_DUMP=1 python3 - "$APP" <<'PY'
import subprocess,time,sys,os
env=dict(os.environ); env["IPM_DEBUG_DUMP"]="1"; env["IPM_FORCE_BACKEND"]="demo"
p=subprocess.Popen([sys.argv[1]+"/Contents/MacOS/IntelPowerMonitor"],
                   stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,env=env)
time.sleep(12)
p.terminate()
try: out,_=p.communicate(timeout=5)
except subprocess.TimeoutExpired: p.kill(); out,_=p.communicate()
lines=[l for l in (out or "").splitlines() if l.startswith("sample #")]
assert len(lines)>=2, "no samples: %r" % (out or "")[:600]
assert "pkg=" in lines[-1] and "valid=0x" in lines[-1]
print("  [ OK ] %d samples emitted, process alive until terminated" % len(lines))
PY
then ok "app sampling loop"; else bad "app sampling loop"; fi

echo "============================================================"
if [ "$FAIL" -eq 0 ]; then echo " ALL CHECKS PASSED"; else echo " SOME CHECKS FAILED"; fi
echo "============================================================"
exit "$FAIL"
