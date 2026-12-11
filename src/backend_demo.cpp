// SPDX-License-Identifier: BSD-3-Clause
// Synthetic MSR space. It feeds the *real* decode pipeline in MsrSampler, so
// the demo backend is also what the unit/self test uses to verify the maths.
// Values are clearly labelled as simulated in the UI and CLI.
#include "backend.h"

#include <algorithm>
#include <chrono>
#include <cmath>

namespace ipm {

namespace {
double nowSeconds()
{
    using clock = std::chrono::steady_clock;
    return std::chrono::duration<double>(clock::now().time_since_epoch()).count();
}

class DemoAccess : public MsrAccess {
public:
    bool open(std::string *err) override
    {
        (void)err;
        start_ = nowSeconds();
        last_ = start_;
        host_ = probeHost();
        units_ = decodeRaplUnits(kPowerUnitRaw);
        for (auto &e : energyJ_) e = 0.0;
        logical_ = std::max<uint32_t>(1, host_.logicalCpus);
        return true;
    }

    uint32_t coreCount() const override { return logical_; }
    const char *name() const override { return "SIMULATED MSR (demo backend, no hardware access)"; }
    bool isRealHardware() const override { return false; }
    bool hasCoreTypeHints() const override { return true; }
    // Mirrors a 6P+8E / 20-thread hybrid client part: 12 SMT siblings first.
    uint32_t coreTypeHint(uint32_t core) const override
    { return core < 12 ? msr::CORE_TYPE_CORE_P : msr::CORE_TYPE_ATOM_E; }
    bool simulatedPerCore(uint32_t core, double *utilPct, double *ipc, double *l2HitPct) const override
    {
        const double wave = 0.5 + 0.5 * std::sin(last_ * 0.9 + core * 1.7);
        if (utilPct) *utilPct = std::min(100.0, 4.0 + 92.0 * loadAt(last_) * (0.55 + 0.45 * wave));
        if (ipc) *ipc = 0.35 + 1.15 * wave;
        if (l2HitPct) *l2HitPct = 88.0 + 9.0 * wave;
        return true;
    }

    bool read(uint32_t core, uint32_t msrAddr, uint64_t *out) override
    {
        if (!out) return false;
        advance();
        const double load = loadAt(last_);
        const double t = last_ - start_;
        const double wattsPerUnit = units_.wattsPerUnit;
        const uint64_t pl1 = uint64_t(45.0 / wattsPerUnit);
        const uint64_t pl2 = uint64_t(115.0 / wattsPerUnit);
        const uint64_t tdp = uint64_t(45.0 / wattsPerUnit);
        const uint64_t minp = uint64_t(10.0 / wattsPerUnit);
        const uint64_t maxp = uint64_t(140.0 / wattsPerUnit);

        auto energyRaw = [&](uint32_t d) -> uint64_t {
            return uint64_t(energyJ_[d] / units_.joulesPerUnit) & 0xFFFFFFFFULL;
        };
        auto cstateRaw = [&](uint32_t i) -> uint64_t {
            return uint64_t(cstate_[i]) & 0xFFFFFFFFFFFFFFFFULL;
        };

        switch (msrAddr) {
            case msr::RAPL_POWER_UNIT:
                *out = kPowerUnitRaw; return true;
            case msr::PKG_ENERGY_STATUS:  *out = energyRaw(0); return true;
            case msr::PP0_ENERGY_STATUS:  *out = energyRaw(1); return true;
            case msr::PP1_ENERGY_STATUS:  *out = energyRaw(2); return true;
            case msr::DRAM_ENERGY_STATUS:
                // Deliberately unsupported: client 12th Gen -> Panther Lake
                // does not expose the DRAM RAPL domain (PCM dramEnergyMetricsAvailable).
                return false;
            case msr::SYS_ENERGY_STATUS:  *out = energyRaw(4); return true;

            case msr::PKG_POWER_LIMIT:
                *out = (pl2 << 32) | (uint64_t(1) << 47) | (uint64_t(0x28) << 49) |
                       (uint64_t(1) << 15) | (uint64_t(0x68) << 17) | pl1;
                return true;
            case msr::PKG_POWER_INFO:
                *out = (maxp << 32) | (minp << 16) | tdp; return true;

            case msr::IA32_PERF_STATUS: {
                // P-cores boost higher than E-cores; use the same split as
                // coreTypeHint() so the grouped readout is self-consistent.
                const bool p = (core < 12);
                // Small deterministic per-core spread so the per-core view
                // reflects that sibling cores are not clock-locked together.
                const double spread = 0.16 * std::sin(last_ * 1.3 + core * 2.1);
                const double ghz = std::max(0.2, (p ? (1.2 + 3.6 * load) : (0.8 + 2.1 * load)) + spread);
                const uint64_t ratio = uint64_t(ghz * 10.0 + 0.5);
                const double volts = 0.62 + 0.58 * (ghz / 5.0);
                const uint64_t vid = uint64_t(volts * 8192.0);
                *out = (vid << 32) | (ratio << 8);
                return true;
            }
            case msr::IA32_THERM_STATUS: {
                const double spread = 6.0 * std::sin(core * 1.1);
                const uint64_t dts = uint64_t(100.0 - (42.0 + 45.0 * load + spread));
                *out = (uint64_t(1) << 31) | (dts << 16) | (load > 0.92 ? 3ULL : 0ULL);
                return true;
            }
            case msr::MSR_PACKAGE_THERM_STATUS: {
                const uint64_t dts = uint64_t(100.0 - (40.0 + 43.0 * load));
                *out = (uint64_t(1) << 31) | (dts << 16);
                return true;
            }
            case msr::IA32_TEMPERATURE_TARGET:
                *out = uint64_t(100) << 16; return true;
            case msr::IA32_MPERF:
                *out = uint64_t(mperf_); return true;
            case msr::IA32_APERF:
                *out = uint64_t(aperf_); return true;
            case msr::CORE_PERF_LIMIT_REASONS:
                *out = (load > 0.88 ? (uint64_t(1) << 10) : 0ULL) |   // PL1 live status
                       ((t > 0.30 ? (uint64_t(1) << 26) : 0ULL));      // latched PL1 log
                return true;
            case msr::MSR_HWP_REQUEST:
                *out = uint64_t(128) << 24; return true;
            case msr::MSR_TURBO_RATIO_LIMIT:
                *out = 0x32323232ULL; return true;
            case msr::PKG_CST_CONFIG_CONTROL:
                *out = 0x00008003ULL; return true;

            case msr::PKG_C2_RESIDENCY:  *out = cstateRaw(0); return true;
            case msr::PKG_C3_RESIDENCY:  *out = cstateRaw(1); return true;
            case msr::PKG_C6_RESIDENCY:  *out = cstateRaw(2); return true;
            case msr::PKG_C7_RESIDENCY:  *out = cstateRaw(3); return true;
            case msr::CORE_C3_RESIDENCY: *out = cstateRaw(4); return true;
            case msr::CORE_C6_RESIDENCY: *out = cstateRaw(5); return true;
            case msr::CORE_C7_RESIDENCY: *out = cstateRaw(6); return true;
            case msr::PKG_C8_RESIDENCY:  *out = cstateRaw(7); return true;
            case msr::PKG_C9_RESIDENCY:  *out = cstateRaw(8); return true;
            case msr::PKG_C10_RESIDENCY: *out = cstateRaw(9); return true;
            default:
                return false;
        }
    }

    bool write(uint32_t, uint32_t, uint64_t) override
    {
        return false; // demo never touches hardware; control plane is blocked upstream
    }

private:
    // 0x000A0E03 is a very common client RAPL_POWER_UNIT value:
    //   PWR_UNIT=3 -> 0.125 W, ENERGY_UNIT=14 -> 1/16384 J, TIME_UNIT=10
    static constexpr uint64_t kPowerUnitRaw = 0x000A0E03ULL;

    static double loadAt(double t)
    {
        const double wave = 0.5 + 0.5 * std::sin(t * 0.85);
        const double burst = std::fmod(t, 9.0) < 1.6 ? 0.45 : 0.0;
        const double idle = 0.14;
        return std::max(0.02, std::min(1.0, idle + 0.62 * wave + burst));
    }

    void advance()
    {
        const double now = nowSeconds();
        double dt = now - last_;
        if (dt <= 0.0) return;
        if (dt > 2.0) dt = 2.0; // avoid a huge jump after the process was paused
        const double load = loadAt(now);
        const double pkg  = 6.0 + 52.0 * load;
        const double pp0  = 2.0 + 0.68 * pkg;
        const double pp1  = 0.8 + 5.0 * load;
        const double sys  = pkg * 1.28;
        energyJ_[0] += pkg  * dt;
        energyJ_[1] += pp0  * dt;
        energyJ_[2] += pp1  * dt;
        energyJ_[4] += sys  * dt;

        const double tscHz = host_.tscHz > 0 ? double(host_.tscHz)
                                             : double(host_.nominalMHz) * 1e6;
        const double ghz = (1.2 + 3.6 * load);
        mperf_ += tscHz * dt;
        aperf_ += tscHz * dt * (ghz * 1e9 / tscHz);

        const double active = 0.15 + 0.80 * load;
        const double idle = 1.0 - active;
        cstate_[0] += tscHz * dt * idle * 0.10; // PKG C2
        cstate_[1] += tscHz * dt * idle * 0.05; // PKG C3
        cstate_[2] += tscHz * dt * idle * 0.45; // PKG C6
        cstate_[3] += tscHz * dt * idle * 0.30; // PKG C7
        cstate_[4] += tscHz * dt * idle * 0.08; // CORE C3
        cstate_[5] += tscHz * dt * idle * 0.55; // CORE C6
        cstate_[6] += tscHz * dt * idle * 0.22; // CORE C7
        cstate_[7] += tscHz * dt * idle * 0.03; // PKG C8
        cstate_[8] += tscHz * dt * idle * 0.02; // PKG C9
        cstate_[9] += tscHz * dt * idle * 0.01; // PKG C10
        last_ = now;
    }

    HostInfo host_;
    RaplUnits units_;
    double start_ = 0.0;
    double last_ = 0.0;
    double energyJ_[5] = {0, 0, 0, 0, 0};
    double cstate_[10] = {0};
    double mperf_ = 0.0;
    double aperf_ = 0.0;
    uint32_t logical_ = 1;
};
} // namespace

MsrAccess *createDemoAccess() { return new DemoAccess(); }

} // namespace ipm
