// SPDX-License-Identifier: BSD-3-Clause
// MSR sampler: RAPL energy -> power, limits, thermal, clocks, C-states,
// throttling. All decoding happens here so the demo backend exercises the
// exact same pipeline as the real driver.
#ifndef IPM_SAMPLER_H
#define IPM_SAMPLER_H

#include <cstdint>
#include <string>
#include <vector>

#include "backend.h"

namespace ipm {

enum : uint32_t { DOM_PKG = 0, DOM_CORES = 1, DOM_GFX = 2, DOM_DRAM = 3, DOM_SYS = 4, DOM_COUNT = 5 };
enum : uint32_t { CST_PKG_C2 = 0, CST_PKG_C3, CST_PKG_C6, CST_PKG_C7,
                  CST_CORE_C3, CST_CORE_C6, CST_CORE_C7,
                  CST_PKG_C8, CST_PKG_C9, CST_PKG_C10, CST_COUNT = 10 };

class MsrSampler {
public:
    explicit MsrSampler(MsrAccess *access); // takes ownership
    ~MsrSampler();

    bool open(std::string *err);
    bool sample(ipm_sample *out, std::string *err);
    void fillInfo(ipm_cpu_info *info);
    // CPUID + sysctl only: identifies the CPU without touching any MSR, so the
    // UI can show what machine it is running on even when the driver cannot be
    // opened (no root, kext missing, ...).
    void probeIdentity();
    void setInterval(uint32_t ms) { intervalMs_ = ms; }
    const char *name() const { return access_ ? access_->name() : "none"; }

    bool allowWrites(bool allow) { allowWrites_ = allow; return true; }
    bool writePl1(double watts, std::string *err);
    bool writePl2(double watts, std::string *err);
    bool writeHwpEpp(uint32_t epp, std::string *err);

    const HostInfo &host() const { return host_; }
    RaplUnits units() const { return units_; }

private:
    bool readMsr(uint32_t core, uint32_t msr, uint64_t *out);
    bool probeDomains();
    void probeTopology();
    // Physical frequency ceiling from MSR_TURBO_RATIO_LIMIT (0x1AD); 0 when
    // unknown. APERF/MPERF-derived and PERF_STATUS readings occasionally
    // spike beyond any physical ratio (core wake transitions, garbage ratio
    // bits); they are clamped to this bound.
    double freqCeilGhz_ = 0.0;
    // IPC (PMC): arm the two architectural fixed counters on every logical
    // CPU (each arm call executes on the calling core via affinity binding)
    // and restore the OS's original IA32_PERF_GLOBAL_CTRL on shutdown.
    void pmcArmAll();
    void pmcDisarmAll();

    struct Prev {
        bool     valid = false;
        double   wall = 0.0;
        double   joules[DOM_COUNT] = {0, 0, 0, 0, 0};
        uint64_t mperf = 0;
        uint64_t aperf = 0;
        uint64_t cstate[CST_COUNT] = {0};
    };

    MsrAccess *access_ = nullptr;
    HostInfo   host_;
    bool       hostProbed_ = false;
    RaplUnits  units_;
    double     tjmax_ = msr::DEFAULT_TJMAX_C;
    uint32_t   intervalMs_ = 250;
    uint32_t   sequence_ = 0;
    bool       allowWrites_ = false;
    bool       domainOk_[DOM_COUNT] = {false, false, false, false, false};
    bool       cstateOk_[CST_COUNT] = {false};
    bool       throttleOk_ = false;
    bool       perfOk_ = false;
    bool       tempOk_ = false;
    bool       limitsOk_ = false;
    // Last successfully read C-state/throttle values. macOS thread affinity
    // is only a hint, so a single failed MSR read must not blank the whole UI
    // card: keep the last good values once a domain was confirmed at probe.
    // Sized to CST_COUNT (C2..C10, 10 entries) -- writing beyond caused heap
    // corruption when the sampler was heap-allocated inside the app.
    double     lastCstate_[CST_COUNT] = {0};
    uint32_t   lastThrottle_ = 0;
    uint32_t   lastThrottleLog_ = 0;
    Prev       prev_;
    WrapExtender ext_[DOM_COUNT];
    std::vector<uint32_t> coreTypes_; // CPUID.1AH core type per logical CPU

    // Per-logical-CPU APERF/MPERF snapshots for utilization deltas.
    struct CorePrev {
        uint64_t aperf = 0;
        uint64_t mperf = 0;
        bool     valid = false;
    } corePrev_[IPM_MAX_CORES];

    // Per-logical-CPU PMC (IPC) state. prevGlobalCtrl stores what the OS had
    // programmed in IA32_PERF_GLOBAL_CTRL before we armed, so disarm restores
    // it exactly instead of just clearing our two enable bits.
    struct PmcPrev {
        uint64_t inst = 0;   // INST_RETIRED.ANY      (0x309)
        uint64_t clk  = 0;   // CPU_CLK_UNHALTED.CORE (0x30A)
        bool     valid = false;
    } pmcPrev_[IPM_MAX_CORES];
    uint64_t pmcPrevGlobalCtrl_[IPM_MAX_CORES] = {0};
    bool     pmcCoreOk_[IPM_MAX_CORES] = {false};
    bool     pmcOk_ = false;
    std::string  status_;
};

} // namespace ipm

#endif // IPM_SAMPLER_H
