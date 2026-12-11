// SPDX-License-Identifier: BSD-3-Clause
// Internal backend / platform abstractions.
#ifndef IPM_BACKEND_H
#define IPM_BACKEND_H

#include <cstdint>
#include <string>
#include <vector>

#include "ipm.h"
#include "cpu_models.h"
#include "msr_defs.h"

namespace ipm {

// ---------------------------------------------------------------------------
// Failure reporting shared by every backend
// ---------------------------------------------------------------------------
// Backends record why they failed through this code before returning false;
// the public ABI exposes it as ipm_last_error_code() so the UI can localize
// the message instead of printing the English detail string.
void setErrorCode(int code);
int  lastErrorCode();

// ---------------------------------------------------------------------------
// Low level instructions (user space can execute CPUID/RDTSC on x86)
// ---------------------------------------------------------------------------
inline void cpuidRaw(uint32_t leaf, uint32_t subleaf, uint32_t out[4])
{
#if defined(__x86_64__) || defined(__i386__)
    uint32_t a = 0, b = 0, c = 0, d = 0;
    __asm__ volatile("cpuid"
                     : "=a"(a), "=b"(b), "=c"(c), "=d"(d)
                     : "a"(leaf), "c"(subleaf));
    out[0] = a; out[1] = b; out[2] = c; out[3] = d;
#else
    (void)leaf; (void)subleaf;
    out[0] = out[1] = out[2] = out[3] = 0;
#endif
}

inline uint64_t rdtscRaw()
{
#if defined(__x86_64__) || defined(__i386__)
    uint32_t lo = 0, hi = 0;
    __asm__ volatile("rdtsc" : "=a"(lo), "=d"(hi));
    return (uint64_t(hi) << 32) | lo;
#else
    return 0;
#endif
}

template <typename T>
inline T extractBits(T value, unsigned low, unsigned high)
{
    const unsigned width = high - low + 1;
    if (width >= (sizeof(T) * 8)) return value >> low;
    return (value >> low) & ((T(1) << width) - 1);
}

// ---------------------------------------------------------------------------
// Host identification
// ---------------------------------------------------------------------------
struct HostInfo {
    uint32_t family = 0;
    uint32_t model = 0;       // extended model << 4 | model number
    uint32_t stepping = 0;
    uint32_t logicalCpus = 1;
    uint32_t physicalCores = 1;
    uint32_t nominalMHz = 0;
    uint64_t tscHz = 0;
    bool     hybrid = false;
    uint32_t pCores = 0;
    uint32_t eCores = 0;
    uint32_t lpECores = 0;
    std::string brand;
    const CpuEntry *entry = nullptr;
    bool tableKnown = false;
};

HostInfo probeHost();

// ---------------------------------------------------------------------------
// MSR access (kernel driver or synthetic simulator)
// ---------------------------------------------------------------------------
class MsrAccess {
public:
    virtual ~MsrAccess() = default;
    virtual bool open(std::string *err) = 0;
    virtual bool read(uint32_t core, uint32_t msr, uint64_t *out) = 0;
    virtual bool write(uint32_t core, uint32_t msr, uint64_t value) = 0;
    virtual uint32_t coreCount() const = 0;
    virtual const char *name() const = 0;
    virtual bool isRealHardware() const = 0;
    // Optional simulation hook: a backend that fakes per-core MSRs also tells
    // the sampler which logical CPUs are P/E cores, so grouped frequencies
    // stay consistent with the topology it reports.
    virtual bool hasCoreTypeHints() const { return false; }
    virtual uint32_t coreTypeHint(uint32_t core) const { (void)core; return 0; }
    // Optional synthetic per-core metrics for the simulated backend. Real
    // hardware leaves these unset (-1 in ipm_sample) because IPC / L2 hits
    // require performance counters that are deliberately not in the kext MSR
    // whitelist. Returns false when the backend cannot provide them.
    virtual bool simulatedPerCore(uint32_t core, double *utilPct, double *ipc, double *l2HitPct) const
    { (void)core; (void)utilPct; (void)ipc; (void)l2HitPct; return false; }
    // Optional IPC (PMC) support: arm/disable the two architectural fixed
    // counters (INST_RETIRED.ANY / CPU_CLK_UNHALTED.CORE) on the CALLING
    // logical CPU. The sampler binds thread affinity before calling, so the
    // implementation must program/read registers that execute on the current
    // core. Returns the previous IA32_PERF_GLOBAL_CTRL so the caller can
    // restore the OS's original programming on disarm. Backends without PMC
    // support return false.
    virtual bool pmcControl(bool arm, uint64_t *prevGlobalCtrl)
    { (void)arm; (void)prevGlobalCtrl; return false; }
};

MsrAccess *createKextAccess();
MsrAccess *createDemoAccess();

// ---------------------------------------------------------------------------
// Sample source (MSR-based or PCM HTTP-based)
// ---------------------------------------------------------------------------
class SampleSource {
public:
    virtual ~SampleSource() = default;
    virtual bool open(std::string *err) = 0;
    virtual bool sample(ipm_sample *out, std::string *err) = 0;
    virtual void fillInfo(ipm_cpu_info *info) = 0;
    virtual const char *name() const = 0;
    virtual void setInterval(uint32_t ms) { (void)ms; }
    virtual bool allowWrites(bool allow) { (void)allow; return !allow; }
    virtual bool writePl1(double watts, std::string *err) { (void)watts; if (err) *err = "write not supported by this backend"; return false; }
    virtual bool writePl2(double watts, std::string *err) { (void)watts; if (err) *err = "write not supported by this backend"; return false; }
    virtual bool writeHwpEpp(uint32_t epp, std::string *err) { (void)epp; if (err) *err = "write not supported by this backend"; return false; }
};

SampleSource *createMsrSource(MsrAccess *access); // takes ownership
SampleSource *createPcmSource(const std::string &endpoint);

// ---------------------------------------------------------------------------
// Unit decoding + wrap extension (exposed for unit tests)
// ---------------------------------------------------------------------------
struct RaplUnits {
    double joulesPerUnit = 0.0;
    double wattsPerUnit = 0.0;
    double secondsPerUnit = 0.0;
    uint32_t energyUnitBits = 0;
    uint32_t powerUnitBits = 0;
    uint32_t timeUnitBits = 0;
};

RaplUnits decodeRaplUnits(uint64_t raw, bool microJouleVariant = false);

class WrapExtender {
public:
    WrapExtender() = default;
    uint64_t push(uint32_t raw);      // cumulative counts, handles 32-bit wrap
    uint64_t total() const { return total_; }
    void reset() { total_ = 0; last_ = 0; initialized_ = false; }
private:
    uint32_t last_ = 0;
    uint64_t total_ = 0;
    bool initialized_ = false;
};

// Self test entry (returns 0 on success, prints a report on stdout).
int runSelfTest();

} // namespace ipm

#endif // IPM_BACKEND_H
