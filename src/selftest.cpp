// SPDX-License-Identifier: BSD-3-Clause
// Self test: unit decoding, 32-bit energy counter wrapping, CPU table and the
// full demo sampling pipeline (the same code path the real kext uses).
#include "backend.h"
#include "sampler.h"

#include <chrono>
#include <cmath>
#include <cstdio>
#include <thread>

namespace ipm {

namespace {
int gChecks = 0;
int gFailed = 0;

void check(bool ok, const char *what, const char *detail = "")
{
    ++gChecks;
    if (!ok) ++gFailed;
    std::printf("  [%s] %-56s %s\n", ok ? " OK " : "FAIL", what, detail);
}

bool near(double a, double b, double eps) { return std::fabs(a - b) <= eps; }
} // namespace

int runSelfTest()
{
    gChecks = gFailed = 0;
    std::printf("IntelPowerMonitor %s self test\n", IPM_VERSION_STRING);
    std::printf("------------------------------------------------------------------------\n");
    std::printf("[1] RAPL unit decoding (MSR_RAPL_POWER_UNIT 0x606)\n");
    {
        const RaplUnits u = decodeRaplUnits(0x000A0E03ULL);
        char buf[128];
        std::snprintf(buf, sizeof(buf), "W/unit=%.6f J/unit=%.9f s/unit=%.9f",
                      u.wattsPerUnit, u.joulesPerUnit, u.secondsPerUnit);
        check(near(u.wattsPerUnit, 0.125, 1e-12), "0xA0E03 power unit = 0.125 W", buf);
        check(near(u.joulesPerUnit, 1.0 / 16384.0, 1e-15),
              "0xA0E03 energy unit = 1/2^14 J", buf);
        check(near(u.secondsPerUnit, 1.0 / 1024.0, 1e-15),
              "0xA0E03 time unit = 1/2^10 s", buf);
        const RaplUnits u2 = decodeRaplUnits(0x00000000ULL);
        check(near(u2.wattsPerUnit, 1.0, 1e-12) && near(u2.joulesPerUnit, 1.0, 1e-12),
              "zero unit bits -> 1 W / 1 J per unit");
        const RaplUnits u3 = decodeRaplUnits((uint64_t(10) << 8) | 3, true);
        check(near(u3.joulesPerUnit, 1024.0 / 1e6, 1e-12),
              "microJoule variant (Cherry Trail) = 2^10 uJ");
    }

    std::printf("[2] 32-bit energy counter wrap extension\n");
    {
        WrapExtender e;
        check(e.push(1000) == 1000, "first sample seeds the accumulator");
        check(e.push(1100) == 1100, "monotonic increase (+100)");
        check(e.push(0xFFFFFFF0u) == 0xFFFFFFF0u, "large jump without wrap");
        check(e.push(0x00000010u) == uint64_t(0xFFFFFFF0u) + 32ull,
              "single wrap: 0xFFFFFFF0 -> 0x00000010 adds 32");
        const uint64_t before = e.total();
        e.push(0x00000005u); // backwards without wrap guard (delta wraps again)
        check(e.total() > before, "repeated reads keep accumulating");
        WrapExtender f;
        f.push(0xFFFFFFFEu);
        check(f.push(3u) == uint64_t(0xFFFFFFFEu) + 5ull, "wrap near max value");
    }

    std::printf("[3] CPU support table (12th Gen -> Panther Lake / WCL)\n");
    {
        check(cpuTableSize() >= 13, "table has >= 13 client entries");
        const CpuEntry *adl = findCpu(6, 0x97, 0);
        const CpuEntry *rpl = findCpu(6, 0xB7, 0);
        const CpuEntry *mtl = findCpu(6, 0xAA, 0);
        const CpuEntry *lnl = findCpu(6, 0xBD, 0);
        const CpuEntry *arl = findCpu(6, 0xC6, 0);
        const CpuEntry *ptl = findCpu(6, 0xCC, 0);
        const CpuEntry *wcl = findCpu(6, 0xD5, 0);
        check(adl && std::string(adl->codename) == "Alder Lake", "0x97 -> Alder Lake (12th Gen)");
        check(rpl && std::string(rpl->generation).find("13th") != std::string::npos,
              "0xB7 -> Raptor Lake (13th/14th Gen)");
        check(mtl && std::string(mtl->codename) == "Meteor Lake", "0xAA -> Meteor Lake");
        check(lnl && std::string(lnl->codename) == "Lunar Lake", "0xBD -> Lunar Lake");
        check(arl && std::string(arl->codename) == "Arrow Lake", "0xC6 -> Arrow Lake");
        check(ptl && std::string(ptl->codename) == "Panther Lake", "0xCC -> Panther Lake (202604)");
        check(wcl && std::string(wcl->codename) == "Wildcat Lake", "0xD5 -> Wildcat Lake");
        check(findCpu(6, 0x7F, 0) == nullptr, "unknown CPUID -> runtime probe fallback");
        check(adl && !(adl->domains & IPM_DOMAIN_DRAM),
              "client parts do NOT claim DRAM RAPL (PCM dramEnergyMetricsAvailable)");
        check(ptl && (ptl->flags & CPU_FLAG_MSR_RAPL),
              "Panther Lake uses MSR RAPL (PCM: TPMI RAPL is server-only)");
        check(adl && (adl->flags & CPU_FLAG_MSR_RAPL),
              "Alder Lake also uses MSR RAPL");
        check(genericCpu() != nullptr, "generic fallback entry always available");
    }

    std::printf("[4] Full decode pipeline via simulated MSR backend\n");
    {
        SampleSource *s = createMsrSource(createDemoAccess());
        std::string err;
        const bool opened = s->open(&err);
        check(opened, "demo source opens", err.c_str());
        if (opened) {
            ipm_sample first{}, last{};
            bool allOk = true;
            double prevJoules = -1;
            for (int i = 0; i < 6; ++i) {
                ipm_sample cur{};
                if (!s->sample(&cur, &err)) { allOk = false; break; }
                if (i == 0) first = cur;
                last = cur;
                if (prevJoules >= 0 && cur.package_joules < prevJoules) allOk = false;
                prevJoules = cur.package_joules;
                std::this_thread::sleep_for(std::chrono::milliseconds(110));
            }
            check(allOk, "6 consecutive samples succeed and energy is monotonic");
            check(last.package_watts > 1.0 && last.package_watts < 200.0,
                  "package power is a plausible watt value");
            char buf[160];
            std::snprintf(buf, sizeof(buf), "PKG=%.2fW CORES=%.2fW GFX=%.2fW SYS=%.2fW T=%.1fC f=%.2fGHz",
                          last.package_watts, last.cores_watts, last.graphics_watts,
                          last.system_watts, last.core_temp_c, last.freq_ghz);
            check(last.system_watts > last.package_watts,
                  "platform (SYS) energy exceeds package energy", buf);
            check(near(last.tdp_watts, 45.0, 0.2) && near(last.pl1_watts, 45.0, 0.2) &&
                  near(last.pl2_watts, 115.0, 0.2),
                  "PL1/PL2/TDP decoded from MSR 0x610/0x614", buf);
            check(near(last.tjmax_c, 100.0, 0.01) && last.core_temp_c > 30.0 && last.core_temp_c < 100.0,
                  "temperature decoded from DTS + MSR 0x1A2");
            check(last.voltage_v > 0.5 && last.voltage_v < 1.5, "VID voltage decoded from MSR 0x198");
            check(last.effective_freq_ghz > 0.0, "APERF/MPERF effective frequency computed");
            check((last.valid & IPM_DOMAIN_DRAM) == 0 && last.dram_watts == 0.0,
                  "unsupported DRAM domain reported as N/A, not a fake 0 W domain");
            check((last.valid & IPM_DOMAIN_PACKAGE) && (last.valid & IPM_DOMAIN_LIMITS) &&
                  (last.valid & IPM_DOMAIN_TEMP) && (last.valid & IPM_DOMAIN_FREQ) &&
                  (last.valid & IPM_DOMAIN_CSTATE) && (last.valid & IPM_DOMAIN_THROTTLE),
                  "all expected domain valid bits set");
            check((last.throttle_bits | last.throttle_log_bits) != 0,
                  "throttle reason bits decoded from MSR 0x64F");
            check(last.pkg_c6 >= 0.0 && last.pkg_c6 <= 1.0 && last.core_c6 >= 0.0 && last.core_c6 <= 1.0,
                  "C-state residency normalised to 0..1");
            check((last.cstate_valid & (IPM_CSTATE_PKG_C2 | IPM_CSTATE_PKG_C6 |
                                        IPM_CSTATE_CORE_C6 | IPM_CSTATE_PKG_C8)) != 0,
                  "per-field C-state validity mask exposes package and core rows");
            check(last.pkg_c8 >= 0.0 && last.pkg_c8 <= 1.0 &&
                  last.pkg_c9 >= 0.0 && last.pkg_c9 <= 1.0 &&
                  last.pkg_c10 >= 0.0 && last.pkg_c10 <= 1.0,
                  "PKG C8/C9/C10 residency exposed and normalised");
            {
                bool percoreOk = (last.valid & IPM_DOMAIN_PERCORE) && last.percore_count > 0;
                bool hasP = false, hasE = false, metricsOk = true;
                for (uint32_t c = 0; c < last.percore_count && c < IPM_MAX_CORES; ++c) {
                    const ipm_core_sample &cs = last.percore[c];
                    if (cs.type == msr::CORE_TYPE_CORE_P) hasP = true;
                    if (cs.type == msr::CORE_TYPE_ATOM_E) hasE = true;
                    if (!(cs.freq_ghz > 0.0 && cs.temp_c > 0.0 &&
                          cs.util_pct >= 0.0 && cs.util_pct <= 100.0 &&
                          cs.ipc >= 0.0 && cs.l2_hit_pct >= 0.0)) metricsOk = false;
                }
                char pcbuf[160];
                std::snprintf(pcbuf, sizeof(pcbuf), "N=%u P=%d E=%d f0=%.2f t0=%.1f u0=%.0f ipc0=%.2f l20=%.0f",
                              last.percore_count, hasP, hasE,
                              last.percore[0].freq_ghz, last.percore[0].temp_c,
                              last.percore[0].util_pct, last.percore[0].ipc,
                              last.percore[0].l2_hit_pct);
                check(percoreOk && hasP && hasE && metricsOk,
                      "per-core samples carry P/E freq, temp, util, IPC, L2", pcbuf);
            }
            (void)first;
        }
        delete s;
    }

    std::printf("------------------------------------------------------------------------\n");
    std::printf("Result: %d checks, %d failed -> %s\n", gChecks, gFailed,
                gFailed == 0 ? "PASS" : "FAIL");
    return gFailed == 0 ? 0 : 1;
}

} // namespace ipm
