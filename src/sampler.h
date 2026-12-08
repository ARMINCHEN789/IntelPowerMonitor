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
    Prev       prev_;
    WrapExtender ext_[DOM_COUNT];
    std::vector<uint32_t> coreTypes_; // CPUID.1AH core type per logical CPU
    std::string  status_;
};

} // namespace ipm

#endif // IPM_SAMPLER_H
