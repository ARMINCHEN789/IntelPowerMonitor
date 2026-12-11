// SPDX-License-Identifier: BSD-3-Clause
#include "IntelPowerMSR.hpp"
#include "ipm_kext_abi.h"

#include <IOKit/IOLib.h>
#include <i386/proc_reg.h>
#include <kern/clock.h>
#include <sys/systm.h>
#include <sys/sysctl.h>

OSDefineMetaClassAndStructors(IntelPowerMSR, IOService)

namespace {

// RAPL / thermal MSRs. Kept in sync with include/msr_defs.h; the kext build
// intentionally avoids including the user-space headers.
constexpr uint32_t MSR_RAPL_POWER_UNIT   = 0x606;
constexpr uint32_t MSR_PKG_ENERGY_STATUS = 0x611;
constexpr uint32_t MSR_IA32_THERM_STATUS = 0x19C;
constexpr uint32_t MSR_TEMPERATURE_TARGET = 0x1A2;

// CPU models this kext may read on. Must stay in sync with
// isClientModel() in IntelPowerMSRUserClient.cpp: the sysctl plane bypasses
// the per-call whitelist, so the model gate has to exist here too.
bool sysctlModelSupported(uint32_t model)
{
    switch (model) {
        case 0x8E: case 0x9E:                   // 7th/8th/9th Gen
        case 0xA5: case 0xA6: case 0x7D:        // 10th Gen
        case 0x8C: case 0x8D: case 0xA7:        // 11th Gen
        case 0x97: case 0x9A:                   // Alder Lake
        case 0xB7: case 0xBA: case 0xBF: case 0xBE:
        case 0xAA: case 0xAC:                   // Meteor Lake
        case 0xBD:                              // Lunar Lake
        case 0xC5: case 0xC6:                   // Arrow Lake
        case 0xCC: case 0xD5:                   // Panther / Wildcat Lake
            return true;
        default:
            return false;
    }
}

uint32_t hostCpuModel()
{
    uint32_t r[4] = {0, 0, 0, 0};
    __asm__ volatile("cpuid" : "=a"(r[0]), "=b"(r[1]), "=c"(r[2]), "=d"(r[3]) : "a"(1), "c"(0));
    return ((r[0] >> 4) & 0x0Fu) | (((r[0] >> 16) & 0x0Fu) << 4);
}

// Sampling state. A sysctl read races only with another sysctl read; the
// worst case is a stale power figure, so a lock is not worth the complexity.
struct SensorState {
    bool     haveUnit = false;
    uint32_t energyUnit = 0;    // cached for diagnostics
    uint32_t tjmaxC = 100;
    bool     haveEnergy = false;
    uint32_t lastEnergy = 0;    // PKG_ENERGY_STATUS wraps at 32 bits
    bool     haveTime = false;
    uint64_t lastNs = 0;
    uint32_t lastDE = 0;        // diagnostics: last raw energy delta
    uint32_t lastDtMs = 0;      // diagnostics: last sample interval
    uint64_t cachedMW = 0;      // last computed package power (see below)
};
SensorState g_sensor;

// ROG Control Center parses: split on ' ', then '=', Double() the value;
// tctl in milli-Celsius (v > -1), pkg_mw in milli-watts (v > 0).
int sensorsHandler SYSCTL_HANDLER_ARGS
{
    char buf[128];
    int32_t tctlMC = -1;
    uint64_t pkgMW = 0;

    if (sysctlModelSupported(hostCpuModel())) {
        // RAPL unit discovery. The first read after boot can return garbage
        // (0xFFFFFFFF observed on some XCPM setups), which would poison the
        // cached energy unit and zero out every subsequent power figure.
        // Validate the unit and retry on the next call instead of caching.
        if (!g_sensor.haveUnit) {
            uint32_t lo = 0, hi = 0;
            if (rdmsr_carefully(MSR_RAPL_POWER_UNIT, &lo, &hi) == KERN_SUCCESS) {
                const uint64_t unit = (uint64_t(hi) << 32) | lo;
                const uint32_t energyUnit = uint32_t((unit >> 8) & 0x1Fu);
                if (energyUnit >= 8 && energyUnit <= 20) {
                    g_sensor.energyUnit = energyUnit;
                    if (rdmsr_carefully(MSR_TEMPERATURE_TARGET, &lo, &hi) == KERN_SUCCESS) {
                        const uint64_t tgt = (uint64_t(hi) << 32) | lo;
                        const uint32_t t = uint32_t((tgt >> 16) & 0xFFu);
                        if (t >= 40 && t <= 125) g_sensor.tjmaxC = t;
                    }
                    g_sensor.haveUnit = true;
                }
            }
        }

        if (g_sensor.haveUnit) {
            // Package power: energy delta since the previous read / elapsed time.
            uint64_t nowUp = 0, nowNs = 0;
            clock_get_uptime(&nowUp);
            absolutetime_to_nanoseconds(nowUp, &nowNs);
            uint32_t lo = 0, hi = 0;
            uint32_t energy = g_sensor.lastEnergy;
            bool energyOk = false;
            if (rdmsr_carefully(MSR_PKG_ENERGY_STATUS, &lo, &hi) == KERN_SUCCESS) {
                energy = lo; // counter is 32 bits at 0x611
                energyOk = true;
            }

            // Rate-limited integration. Userland sysctl(3) invokes this
            // handler TWICE per call (size probe, then data copy) a few
            // microseconds apart; the second pass used to fail the dt window
            // and deliver pkg_mw=0 while the first pass's result was
            // discarded — that is exactly the "always 0 W" symptom.
            // Recompute only when at least 100 ms of energy has integrated,
            // anchor the sample then, and hand every other caller the cached
            // figure.
            if (energyOk && !g_sensor.haveEnergy) {
                // First valid sample: anchor only.
                g_sensor.lastEnergy = energy;
                g_sensor.lastNs = nowNs;
                g_sensor.haveEnergy = true;
                g_sensor.haveTime = true;
            } else if (energyOk && g_sensor.haveTime && nowNs > g_sensor.lastNs) {
                // uint32 subtraction is modulo 2^32, which handles counter
                // wrap-around (even multiple wraps) without a branch.
                const uint32_t dE = energy - g_sensor.lastEnergy;
                const uint64_t dNs = nowNs - g_sensor.lastNs;
                // Integer-only power math, strictly 64-bit. The earlier
                // 128-bit version emitted a call to __udivti3, which the
                // kernel does not export: the kext failed to link at boot
                // and was silently dropped, so neither consumer saw data.
                // mW = dE * 1e12 / (2^u * dNs); u in [8,20] so
                // (1e12 >> u) >= 953674 > 0, and dE < 2^32 keeps
                // dE * scale below 2^54 — no overflow, no 128-bit ops.
                const uint64_t scale = 1000000000000ull >> g_sensor.energyUnit;
                if (dNs >= 10000000000ull) {
                    // Stale anchor (consumer idle for >10 s): re-anchor
                    // without computing, so the next interval is clean.
                    g_sensor.lastEnergy = energy;
                    g_sensor.lastNs = nowNs;
                } else if (dNs >= 100000000ull && scale > 0) {
                    const uint64_t mw = ((uint64_t)dE * scale) / dNs;
                    g_sensor.cachedMW = mw;
                    g_sensor.lastDE = dE;
                    g_sensor.lastDtMs = uint32_t(dNs / 1000000ull);
                    g_sensor.lastEnergy = energy;
                    g_sensor.lastNs = nowNs;
                }
                // dNs < 100 ms (the sysctl second pass, or a rapid poll):
                // keep the anchor so the next real interval integrates across
                // it, and deliver the cached mW below.
            }
            pkgMW = g_sensor.cachedMW;

            // Temperature: DTS readout of the calling logical CPU.
            lo = 0; hi = 0;
            if (rdmsr_carefully(MSR_IA32_THERM_STATUS, &lo, &hi) == KERN_SUCCESS) {
                const uint64_t th = (uint64_t(hi) << 32) | lo;
                if (th & (uint64_t(1) << 31)) {
                    const uint32_t digital = uint32_t((th >> 16) & 0x7Fu);
                    const int32_t t = int32_t(g_sensor.tjmaxC) - int32_t(digital);
                    if (t > -40 && t < 150) tctlMC = t * 1000;
                }
            }
        }
    }

    // Trailing fields are diagnostics for field debugging; the consumer
    // (ROG Control Center) parses k=v pairs and ignores unknown keys.
    snprintf(buf, sizeof(buf), "tctl=%d pkg_mw=%llu u=%u sc=%llu e=%08x dE=%u dt=%ums",
             tctlMC, (unsigned long long)pkgMW,
             g_sensor.energyUnit,
             (unsigned long long)(g_sensor.haveUnit ? (1000000000000ull >> g_sensor.energyUnit) : 0),
             g_sensor.lastEnergy,
             g_sensor.lastDE, g_sensor.lastDtMs);
    return sysctl_handle_string(oidp, buf, (int)sizeof(buf), req);
}

SYSCTL_NODE(_debug, OID_AUTO, intelpower, CTLFLAG_RW | CTLFLAG_LOCKED, 0,
            "IntelPowerMSR telemetry");
SYSCTL_PROC(_debug_intelpower, OID_AUTO, sensors,
            CTLTYPE_STRING | CTLFLAG_RD | CTLFLAG_LOCKED, 0, 0,
            sensorsHandler, "A", "tctl mdegC + package power mW (ROG Control Center)");

} // namespace

bool IntelPowerMSR::start(IOService *provider)
{
    if (!IOService::start(provider)) return false;
    sysctl_register_oid(&sysctl__debug_intelpower);
    sysctl_register_oid(&sysctl__debug_intelpower_sensors);
    IOLog("IntelPowerMSR 0.2.0: MSR telemetry started (ABI 0x%x, sysctl debug.intelpower.sensors)\n",
          IPM_KEXT_VERSION);
    registerService();
    return true;
}

void IntelPowerMSR::stop(IOService *provider)
{
    sysctl_unregister_oid(&sysctl__debug_intelpower_sensors);
    sysctl_unregister_oid(&sysctl__debug_intelpower);
    IOLog("IntelPowerMSR: service stopped\n");
    IOService::stop(provider);
}
