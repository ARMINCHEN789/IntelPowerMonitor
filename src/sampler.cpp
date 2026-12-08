// SPDX-License-Identifier: BSD-3-Clause
#include "sampler.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>

#ifdef __APPLE__
#include <mach/mach.h>
#include <mach/thread_policy.h>
#endif

namespace ipm {

namespace {
const uint32_t kEnergyMsr[DOM_COUNT] = {
    msr::PKG_ENERGY_STATUS,
    msr::PP0_ENERGY_STATUS,
    msr::PP1_ENERGY_STATUS,
    msr::DRAM_ENERGY_STATUS,
    msr::SYS_ENERGY_STATUS,
};
const uint32_t kDomainBits[DOM_COUNT] = {
    IPM_DOMAIN_PACKAGE, IPM_DOMAIN_CORES, IPM_DOMAIN_GRAPHICS,
    IPM_DOMAIN_DRAM, IPM_DOMAIN_SYSTEM,
};
const uint32_t kCStateMsr[CST_COUNT] = {
    msr::PKG_C2_RESIDENCY, msr::PKG_C3_RESIDENCY, msr::PKG_C6_RESIDENCY, msr::PKG_C7_RESIDENCY,
    msr::CORE_C3_RESIDENCY, msr::CORE_C6_RESIDENCY, msr::CORE_C7_RESIDENCY,
    msr::PKG_C8_RESIDENCY, msr::PKG_C9_RESIDENCY, msr::PKG_C10_RESIDENCY,
};

double nowSeconds()
{
    using clock = std::chrono::steady_clock;
    return std::chrono::duration<double>(clock::now().time_since_epoch()).count();
}

double unixSeconds()
{
    using clock = std::chrono::system_clock;
    return std::chrono::duration<double>(clock::now().time_since_epoch()).count();
}

// Bind the calling thread to an affinity tag. On x86 macOS the scheduler maps
// tags to logical CPUs; this is how per-core MSRs (temperature, ratio, CPUID.1AH
// core type) are sampled. Package-scoped MSRs do not need binding.
class ScopedAffinity {
public:
    explicit ScopedAffinity(uint32_t tag)
    {
#ifdef __APPLE__
        port_ = mach_thread_self();
        thread_affinity_policy_data_t p{};
        p.affinity_tag = static_cast<integer_t>(tag + 1);
        thread_policy_set(port_, THREAD_AFFINITY_POLICY,
                          reinterpret_cast<thread_policy_t>(&p),
                          THREAD_AFFINITY_POLICY_COUNT);
#else
        (void)tag;
#endif
    }
    ~ScopedAffinity()
    {
#ifdef __APPLE__
        thread_affinity_policy_data_t p{};
        p.affinity_tag = THREAD_AFFINITY_TAG_NULL;
        thread_policy_set(port_, THREAD_AFFINITY_POLICY,
                          reinterpret_cast<thread_policy_t>(&p),
                          THREAD_AFFINITY_POLICY_COUNT);
        mach_port_deallocate(mach_task_self(), port_);
#endif
    }
private:
#ifdef __APPLE__
    thread_t port_ = MACH_PORT_NULL;
#endif
};

inline double clamp01(double v) { return std::max(0.0, std::min(1.0, v)); }

} // namespace

MsrSampler::MsrSampler(MsrAccess *access) : access_(access) {}
MsrSampler::~MsrSampler() { delete access_; }

bool MsrSampler::readMsr(uint32_t core, uint32_t msrAddr, uint64_t *out)
{
    if (!access_) return false;
    return access_->read(core, msrAddr, out);
}

bool MsrSampler::open(std::string *err)
{
    probeIdentity();
    if (!access_) { if (err) *err = "no MSR access object"; return false; }
    if (!access_->open(err)) {
        status_ = std::string("MSR backend unavailable: ") + (err ? *err : "unknown");
        return false;
    }

    uint64_t rawUnit = 0;
    if (!readMsr(0, msr::RAPL_POWER_UNIT, &rawUnit)) {
        if (err) *err = "cannot read MSR_RAPL_POWER_UNIT (0x606): no MSR access";
        status_ = *err;
        return false;
    }
    units_ = decodeRaplUnits(rawUnit);

    uint64_t tgt = 0;
    if (readMsr(0, msr::IA32_TEMPERATURE_TARGET, &tgt)) {
        const uint32_t t = static_cast<uint32_t>(extractBits(tgt, 16, 23));
        if (t >= 40 && t <= 125) tjmax_ = t;
    }

    probeDomains();
    probeTopology();

    char buf[256];
    std::snprintf(buf, sizeof(buf),
                  "%s | %s | RAPL energy unit %.9f J, power unit %.6f W | %u/%u domains",
                  access_->name(), host_.entry ? host_.entry->codename : "unknown",
                  units_.joulesPerUnit, units_.wattsPerUnit,
                  static_cast<unsigned>(std::count(domainOk_, domainOk_ + DOM_COUNT, true)),
                  DOM_COUNT);
    status_ = buf;
    return true;
}

bool MsrSampler::probeDomains()
{
    // SAFETY: with the kext backend, reading a non-existent MSR raises #GP and
    // panics the kernel (rdmsr64 is not fault-tolerant). We therefore never
    // "probe by reading" an MSR that the CPU support table says is absent on
    // this generation. The kext independently enforces the same whitelist, so
    // an unexpected request is rejected with kIOReturnUnsupported instead.
    const CpuEntry *e = host_.entry ? host_.entry : genericCpu();
    const uint32_t supported = e->domains;

    for (uint32_t d = 0; d < DOM_COUNT; ++d) {
        uint64_t v = 0;
        domainOk_[d] = ((supported & kDomainBits[d]) != 0) &&
                       readMsr(0, kEnergyMsr[d], &v);
        ext_[d].reset();
    }
    for (uint32_t i = 0; i < CST_COUNT; ++i) {
        uint64_t v = 0;
        cstateOk_[i] = ((supported & IPM_DOMAIN_CSTATE) != 0) &&
                       readMsr(0, kCStateMsr[i], &v);
    }
    uint64_t v = 0;
    throttleOk_ = ((supported & IPM_DOMAIN_THROTTLE) != 0) &&
                  readMsr(0, msr::CORE_PERF_LIMIT_REASONS, &v);
    perfOk_     = ((supported & IPM_DOMAIN_FREQ) != 0) &&
                  readMsr(0, msr::IA32_PERF_STATUS, &v);
    tempOk_     = ((supported & IPM_DOMAIN_TEMP) != 0) &&
                  readMsr(0, msr::IA32_THERM_STATUS, &v);
    limitsOk_   = ((supported & IPM_DOMAIN_LIMITS) != 0) &&
                  readMsr(0, msr::PKG_POWER_LIMIT, &v) &&
                  readMsr(0, msr::PKG_POWER_INFO, &v);
    return domainOk_[DOM_PKG];
}

void MsrSampler::probeTopology()
{
    coreTypes_.clear();
    host_.pCores = host_.eCores = host_.lpECores = 0;
    const uint32_t n = std::min<uint32_t>(access_ ? access_->coreCount() : 1, 64);

    if (!host_.hybrid) {
        host_.pCores = host_.physicalCores;
        coreTypes_.assign(n, msr::CORE_TYPE_CORE_P);
        return;
    }

    const bool hints = access_ && access_->hasCoreTypeHints();
    for (uint32_t c = 0; c < n; ++c) {
        uint32_t type = 0;
        if (hints) {
            type = access_->coreTypeHint(c);
        } else {
            ScopedAffinity bind(c);
            uint32_t r[4] = {0, 0, 0, 0};
            cpuidRaw(msr::CPUID_HYBRID, 0, r);
            type = extractBits(r[0], 24, 31);
        }
        coreTypes_.push_back(type);
        if (type == msr::CORE_TYPE_CORE_P)      ++host_.pCores;
        else if (type == msr::CORE_TYPE_ATOM_E) ++host_.eCores;
        else if (type == msr::CORE_TYPE_LP_E)   ++host_.lpECores;
    }
    if (hints) return; // simulated topology is authoritative for that backend
    // CPUID.1AH is not always implemented even on hybrid parts, and thread
    // affinity does not always land on the intended core. If no split was
    // observed, fall back to a clearly-labelled heuristic rather than
    // presenting a single core type as the whole topology (documented).
    bool allSameType = !coreTypes_.empty();
    for (size_t i = 1; allSameType && i < coreTypes_.size(); ++i)
        allSameType = (coreTypes_[i] == coreTypes_[0]);
    if ((host_.pCores == 0 && host_.eCores == 0 && host_.lpECores == 0) ||
        (host_.hybrid && allSameType)) {
        const uint32_t p = std::max<uint32_t>(1, host_.physicalCores / 3);
        host_.pCores = p;
        host_.eCores = std::max<uint32_t>(0, host_.physicalCores - p);
        coreTypes_.assign(n, msr::CORE_TYPE_ATOM_E);
        for (uint32_t i = 0; i < p && i < n; ++i) coreTypes_[i] = msr::CORE_TYPE_CORE_P;
    }
}

bool MsrSampler::sample(ipm_sample *out, std::string *err)
{
    if (!out) { if (err) *err = "null output"; return false; }
    std::memset(out, 0, sizeof(ipm_sample));
    out->timestamp = unixSeconds();
    out->sequence = ++sequence_;
    out->interval_ms = intervalMs_;
    out->tjmax_c = tjmax_;
    out->p_cores = host_.pCores;
    out->e_cores = host_.eCores;
    out->lp_e_cores = host_.lpECores;
    out->threads = host_.logicalCpus;
    out->valid |= IPM_DOMAIN_TOPOLOGY;

    const double wall = nowSeconds();
    const double dt = prev_.valid ? (wall - prev_.wall) : 0.0;

    // ---- energy domains ------------------------------------------------
    for (uint32_t d = 0; d < DOM_COUNT; ++d) {
        if (!domainOk_[d]) continue;
        uint64_t raw = 0;
        if (!readMsr(0, kEnergyMsr[d], &raw)) continue;
        const uint64_t counts = ext_[d].push(static_cast<uint32_t>(raw & msr::ENERGY_COUNTER_MASK));
        const double joules = double(counts) * units_.joulesPerUnit;
        double *joulesOut = nullptr;
        double *wattsOut = nullptr;
        switch (d) {
            case DOM_PKG:   joulesOut = &out->package_joules;  wattsOut = &out->package_watts;  break;
            case DOM_CORES: joulesOut = &out->cores_joules;    wattsOut = &out->cores_watts;    break;
            case DOM_GFX:   joulesOut = &out->graphics_joules;  wattsOut = &out->graphics_watts; break;
            case DOM_DRAM:  joulesOut = &out->dram_joules;      wattsOut = &out->dram_watts;    break;
            default:        joulesOut = &out->system_joules;    wattsOut = &out->system_watts;  break;
        }
        *joulesOut = joules;
        if (dt > 1e-4) *wattsOut = std::max(0.0, (joules - prev_.joules[d]) / dt);
        prev_.joules[d] = joules;
        out->valid |= kDomainBits[d];
    }

    // ---- power limits --------------------------------------------------
    if (limitsOk_) {
        uint64_t lim = 0, info = 0;
        if (readMsr(0, msr::PKG_POWER_LIMIT, &lim) &&
            readMsr(0, msr::PKG_POWER_INFO, &info)) {
            out->pl1_watts = double(extractBits(lim, 0, 14)) * units_.wattsPerUnit;
            out->pl2_watts = double(extractBits(lim, 32, 46)) * units_.wattsPerUnit;
            out->pl1_enabled = extractBits(lim, 15, 15) ? 1.0 : 0.0;
            out->pl2_enabled = extractBits(lim, 47, 47) ? 1.0 : 0.0;
            out->tdp_watts = double(extractBits(info, 0, 14)) * units_.wattsPerUnit;
            out->min_power_watts = double(extractBits(info, 16, 30)) * units_.wattsPerUnit;
            out->max_power_watts = double(extractBits(info, 32, 46)) * units_.wattsPerUnit;
            out->valid |= IPM_DOMAIN_LIMITS;
        }
    }

    // ---- thermal -------------------------------------------------------
    if (tempOk_) {
        uint64_t th = 0;
        if (readMsr(0, msr::IA32_THERM_STATUS, &th) && (th & (uint64_t(1) << 31))) {
            out->core_temp_c = tjmax_ - double(extractBits(th, 16, 22));
        }
        if (readMsr(0, msr::MSR_PACKAGE_THERM_STATUS, &th) && (th & (uint64_t(1) << 31))) {
            out->package_temp_c = tjmax_ - double(extractBits(th, 16, 22));
        }
        if (out->package_temp_c == 0.0 && out->core_temp_c != 0.0)
            out->package_temp_c = out->core_temp_c;
        if (out->core_temp_c != 0.0 || out->package_temp_c != 0.0)
            out->valid |= IPM_DOMAIN_TEMP;
    }

    // ---- clocks / voltage ----------------------------------------------
    uint64_t mperf = 0, aperf = 0;
    const bool haveMperf = readMsr(0, msr::IA32_MPERF, &mperf) &&
                           readMsr(0, msr::IA32_APERF, &aperf);
    if (perfOk_) {
        uint64_t perf = 0;
        if (readMsr(0, msr::IA32_PERF_STATUS, &perf)) {
            const uint64_t ratio = extractBits(perf, 8, 15);
            out->freq_ghz = double(ratio) * msr::BUS_CLOCK_MHZ / 1000.0;
            const uint64_t vid = extractBits(perf, 32, 47);
            out->voltage_v = double(vid) / std::pow(2.0, msr::VID_FRACTION_BITS);
            out->valid |= IPM_DOMAIN_FREQ;
        }
    }
    // Keep the delta alive for the C-state section: prev_.mperf is refreshed
    // below, so a second `mperf > prev_.mperf` test would always be false.
    bool haveDelta = false;
    double dMPerf = 0.0;
    if (haveMperf && prev_.valid && mperf > prev_.mperf) {
        haveDelta = true;
        dMPerf = double(mperf - prev_.mperf);
        const double dA = double(aperf >= prev_.aperf ? aperf - prev_.aperf : 0);
        const double tscGHz = (host_.tscHz > 0 ? double(host_.tscHz)
                                               : double(host_.nominalMHz) * 1e6) / 1e9;
        out->effective_freq_ghz = tscGHz * dA / dMPerf;
        out->valid |= IPM_DOMAIN_FREQ;
    }
    if (haveMperf) { prev_.mperf = mperf; prev_.aperf = aperf; }

    // ---- per-core ratio grouped by hybrid core type ---------------------
    if (host_.hybrid && perfOk_ && !coreTypes_.empty()) {
        double pSum = 0.0, eSum = 0.0;
        uint32_t pN = 0, eN = 0;
        const uint32_t n = std::min<uint32_t>(uint32_t(coreTypes_.size()), 32);
        for (uint32_t c = 0; c < n; ++c) {
            ScopedAffinity bind(c);
            uint64_t perf = 0;
            if (!readMsr(c, msr::IA32_PERF_STATUS, &perf)) continue;
            const double ghz = double(extractBits(perf, 8, 15)) * msr::BUS_CLOCK_MHZ / 1000.0;
            if (coreTypes_[c] == msr::CORE_TYPE_CORE_P) { pSum += ghz; ++pN; }
            else                                       { eSum += ghz; ++eN; }
        }
        if (pN) out->pcore_freq_ghz = pSum / pN;
        if (eN) out->ecore_freq_ghz = eSum / eN;
    }

    // ---- C-state residency (denominator = MPERF, same TSC clock) --------
    if (haveDelta) {
        double *dst[7] = {&out->pkg_c2, &out->pkg_c3, &out->pkg_c6, &out->pkg_c7,
                          &out->core_c3, &out->core_c6, &out->core_c7};
        uint64_t vals[CST_COUNT] = {0};
        bool any = false;
        for (uint32_t i = 0; i < 7; ++i) {
            if (!cstateOk_[i] || !readMsr(0, kCStateMsr[i], &vals[i])) continue;
            const uint64_t dv = vals[i] >= prev_.cstate[i] ? vals[i] - prev_.cstate[i] : 0;
            *dst[i] = clamp01(double(dv) / dMPerf);
            any = true;
        }
        for (uint32_t i = 7; i < CST_COUNT; ++i) {
            if (cstateOk_[i]) readMsr(0, kCStateMsr[i], &vals[i]);
        }
        if (any) out->valid |= IPM_DOMAIN_CSTATE;
        for (uint32_t i = 0; i < CST_COUNT; ++i) prev_.cstate[i] = vals[i];
    } else {
        for (uint32_t i = 0; i < CST_COUNT; ++i) {
            uint64_t v = 0;
            if (cstateOk_[i] && readMsr(0, kCStateMsr[i], &v)) prev_.cstate[i] = v;
        }
    }

    // ---- throttling reasons --------------------------------------------
    if (throttleOk_) {
        uint64_t v = 0;
        if (readMsr(0, msr::CORE_PERF_LIMIT_REASONS, &v)) {
            out->throttle_bits = uint32_t(v & 0xFFFFu);
            out->throttle_log_bits = uint32_t((v >> 16) & 0xFFFFu);
            out->valid |= IPM_DOMAIN_THROTTLE;
        }
    }

    prev_.wall = wall;
    prev_.valid = true;
    return domainOk_[DOM_PKG];
}

void MsrSampler::probeIdentity()
{
    if (hostProbed_) return;
    host_ = probeHost();
    hostProbed_ = true;
}

void MsrSampler::fillInfo(ipm_cpu_info *info)
{
    if (!info) return;
    probeIdentity();
    const CpuEntry *e = host_.entry ? host_.entry : genericCpu();
    info->brand = host_.brand.c_str();
    info->codename = e->codename;
    info->generation = e->generation;
    info->microarch = e->microarch;
    info->backend = name();
    info->status = status_.c_str();
    info->family = host_.family;
    info->model = host_.model;
    info->stepping = host_.stepping;
    info->cores = host_.physicalCores;
    info->threads = host_.logicalCpus;
    info->hybrid = host_.hybrid ? 1u : 0u;
    info->table_known = host_.tableKnown ? 1u : 0u;
    info->supported_domains = e->domains;
    info->nominal_mhz = double(host_.nominalMHz);
}

bool MsrSampler::writePl1(double watts, std::string *err)
{
    if (!allowWrites_) { if (err) *err = "writes are disabled (enable --allow-writes first)"; return false; }
    if (!access_->isRealHardware()) { if (err) *err = "write only allowed on real hardware backend"; return false; }
    uint64_t lim = 0;
    if (!readMsr(0, msr::PKG_POWER_LIMIT, &lim)) { if (err) *err = "cannot read MSR 0x610"; return false; }
    if (lim & (uint64_t(1) << 63)) { if (err) *err = "MSR_PKG_POWER_LIMIT is locked by BIOS"; return false; }
    if (units_.wattsPerUnit <= 0 || watts < 1.0 || watts > 1000.0) { if (err) *err = "PL1 out of range (1..1000 W)"; return false; }
    const uint64_t units = uint64_t(watts / units_.wattsPerUnit + 0.5) & 0x7FFFu;
    lim = (lim & ~uint64_t(0x7FFF)) | units;
    return access_->write(0, msr::PKG_POWER_LIMIT, lim);
}

bool MsrSampler::writePl2(double watts, std::string *err)
{
    if (!allowWrites_) { if (err) *err = "writes are disabled (enable --allow-writes first)"; return false; }
    if (!access_->isRealHardware()) { if (err) *err = "write only allowed on real hardware backend"; return false; }
    uint64_t lim = 0;
    if (!readMsr(0, msr::PKG_POWER_LIMIT, &lim)) { if (err) *err = "cannot read MSR 0x610"; return false; }
    if (lim & (uint64_t(1) << 63)) { if (err) *err = "MSR_PKG_POWER_LIMIT is locked by BIOS"; return false; }
    if (units_.wattsPerUnit <= 0 || watts < 1.0 || watts > 1000.0) { if (err) *err = "PL2 out of range (1..1000 W)"; return false; }
    const uint64_t units = uint64_t(watts / units_.wattsPerUnit + 0.5) & 0x7FFFu;
    lim = (lim & ~(uint64_t(0x7FFF) << 32)) | (units << 32);
    return access_->write(0, msr::PKG_POWER_LIMIT, lim);
}

bool MsrSampler::writeHwpEpp(uint32_t epp, std::string *err)
{
    if (!allowWrites_) { if (err) *err = "writes are disabled (enable --allow-writes first)"; return false; }
    if (!access_->isRealHardware()) { if (err) *err = "write only allowed on real hardware backend"; return false; }
    uint64_t v = 0;
    if (!readMsr(0, msr::MSR_HWP_REQUEST, &v)) { if (err) *err = "cannot read MSR 0x774 (HWP may be disabled)"; return false; }
    v = (v & ~(uint64_t(0xFF) << 24)) | (uint64_t(epp & 0xFF) << 24);
    return access_->write(0, msr::MSR_HWP_REQUEST, v);
}

} // namespace ipm
