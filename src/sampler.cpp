// SPDX-License-Identifier: BSD-3-Clause
#include "sampler.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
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
const uint32_t kCStateBits[CST_COUNT] = {
    IPM_CSTATE_PKG_C2,  IPM_CSTATE_PKG_C3,  IPM_CSTATE_PKG_C6,  IPM_CSTATE_PKG_C7,
    IPM_CSTATE_CORE_C3, IPM_CSTATE_CORE_C6, IPM_CSTATE_CORE_C7,
    IPM_CSTATE_PKG_C8,  IPM_CSTATE_PKG_C9,  IPM_CSTATE_PKG_C10,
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
MsrSampler::~MsrSampler()
{
    pmcDisarmAll();
    delete access_;
}

void MsrSampler::pmcArmAll()
{
    // CPUID leaf 0x0A first: no MSR is touched unless the PMU advertises at
    // least two fixed counters. Skylake..Panther Lake all satisfy this.
    uint32_t r[4] = {0, 0, 0, 0};
    cpuidRaw(msr::CPUID_PMU, 0, r);
    const uint32_t pmuVersion = r[0] & 0xFFu;
    const uint32_t fixedCtrs  = r[3] & 0x1Fu;
    if (pmuVersion < 1 || fixedCtrs < 2) return;
    if (!access_ || !access_->isRealHardware()) return; // demo/PCM handle IPC their own way

    const uint32_t n = std::min<uint32_t>(host_.logicalCpus, IPM_MAX_CORES);
    for (uint32_t c = 0; c < n; ++c) {
        ScopedAffinity bind(c);
        uint64_t prev = 0;
        if (access_->pmcControl(true, &prev)) {
            pmcPrevGlobalCtrl_[c] = prev;
            pmcCoreOk_[c] = true;
            pmcOk_ = true;
        }
    }
    if (pmcOk_) status_ += " | PMC fixed counters armed (IPC)";
}

void MsrSampler::pmcDisarmAll()
{
    if (!access_ || !pmcOk_) { pmcOk_ = false; return; }
    const uint32_t n = std::min<uint32_t>(host_.logicalCpus, IPM_MAX_CORES);
    for (uint32_t c = 0; c < n; ++c) {
        if (!pmcCoreOk_[c]) continue;
        ScopedAffinity bind(c);
        uint64_t prev = pmcPrevGlobalCtrl_[c];
        access_->pmcControl(false, &prev);
        pmcCoreOk_[c] = false;
    }
    pmcOk_ = false;
}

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
    pmcArmAll(); // appends its own status; keep after the buffer is finalised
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
    // Physical frequency ceiling from the max turbo ratio (0x1AD, one byte
    // per active-core count). Guards against impossible spikes from
    // PERF_STATUS ratio bits and APERF/MPERF wake-transition artifacts.
    {
        uint64_t turbo = 0;
        if (readMsr(0, msr::MSR_TURBO_RATIO_LIMIT, &turbo)) {
            uint32_t maxRatio = 0;
            for (int i = 0; i < 8; ++i) {
                const uint32_t r = extractBits(turbo, i * 8, i * 8 + 7);
                if (r >= 8 && r <= 255) maxRatio = std::max(maxRatio, r);
            }
            if (maxRatio >= 8)
                freqCeilGhz_ = double(maxRatio) * msr::BUS_CLOCK_MHZ / 1000.0 + 0.2;
        }
    }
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
    // The kext probe deliberately reports 0 logical CPUs ("user space uses
    // its own topology"), so its coreCount() collapses to 1. The host count
    // from CPUID + sysctl is authoritative on real hardware; only a backend
    // that supplies explicit core-type hints (demo) may override it.
    uint32_t topologyCount = host_.logicalCpus > 0 ? host_.logicalCpus : 1;
    if (access_ && access_->hasCoreTypeHints() && access_->coreCount() > 0)
        topologyCount = access_->coreCount();
    const uint32_t n = std::min<uint32_t>(topologyCount, IPM_MAX_CORES);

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

    // CPUID.1AH per-core reads are unreliable on macOS: thread affinity is
    // only a scheduling hint, so many logical CPUs return a stale/duplicate
    // core type (e.g. 12700H reports 20 P-cores). macOS sysctl also reports a
    // non-standard "physical core" count on hybrid parts, so it cannot be used
    // to solve P/E either. Fall back to the fact that every current hybrid
    // client numbers SMT P-core threads first, followed by E cores. We trust
    // the CPUID split only when it has BOTH types present AND the counts are
    // plausible (< logical CPUs); otherwise derive the split from the CPU's
    // known thread layout by using the count of distinct types observed.
    bool sawP = false, sawE = false;
    uint32_t pN = 0, eN = 0;
    for (uint32_t t : coreTypes_) {
        if (t == msr::CORE_TYPE_CORE_P) { sawP = true; ++pN; }
        else if (t == msr::CORE_TYPE_ATOM_E || t == msr::CORE_TYPE_LP_E) { sawE = true; ++eN; }
    }
    // Known hybrid client P-core thread counts by CPUID model. AMX-less
    // client parts only; values are the SMT thread count (2 per P core).
    // 0x9A ADL-H (12700H/12900H)=12, 0x97 ADL desktop, 0xB7 RPL,
    // 0xBA/0xBF RPL-HX, 0xAA MTL (no E/SMT mix differs) left default.
    uint32_t knownP = 0;
    switch (host_.model) {
        case 0x97: knownP = (n >= 20) ? 16 : 12; break; // 12900K / 12700K
        case 0x9A: knownP = 12; break;                   // 12700H / 12900H
        case 0xB7: knownP = (n >= 24) ? 16 : 12; break; // 13700K / 13900K
        case 0xBA: knownP = 16; break;                   // 13980HX
        case 0xBF: knownP = 12; break;                   // 13700H
        case 0xBE: knownP = 8;  break;                   // 13500H
        default: break;
    }
    bool plausible = (sawP && sawE) && (pN + eN == n);
    // Garbage per-core splits can satisfy both checks above: a 12700H has
    // been observed reporting 19P+1E (both types present, counts sum to n).
    // For known SKUs require the observed P-thread count to match the table;
    // for unknown SKUs require an even P-thread count (every current hybrid
    // client P core is SMT, so P threads always come in pairs).
    if (plausible && knownP && pN != knownP) plausible = false;
    if (plausible && !knownP && (pN % 2) != 0) plausible = false;
    if (!plausible) {
        // No trustworthy per-core split. Use a widely-correct heuristic for
        // 12th/13th/14th-gen hybrid clients: E cores are single-threaded, P
        // cores have 2 threads. The split that best matches a given model is
        // supplied through IPM_TOPOLOGY_P environment override when needed;
        // the default assumes a 50/50 thread split so both groups are shown.
        uint32_t pThreads = knownP ? knownP : n / 2;
        if (pThreads >= n) pThreads = n / 2;
        const char *ov = getenv("IPM_TOPOLOGY_P");
        if (ov) {
            const int vp = std::atoi(ov);
            if (vp > 0 && uint32_t(vp) < n) pThreads = uint32_t(vp);
        }
        host_.pCores = pThreads / 2;
        host_.eCores = (n - pThreads) > 0 ? (n - pThreads) : 0;
        host_.lpECores = 0;
        coreTypes_.assign(n, msr::CORE_TYPE_ATOM_E);
        for (uint32_t i = 0; i < pThreads && i < n; ++i)
            coreTypes_[i] = msr::CORE_TYPE_CORE_P;
    }
    // Guard: any unknown type (0) would be dropped by the UI's P/E split, so
    // label it E to keep every logical core visible.
    for (uint32_t i = 0; i < coreTypes_.size(); ++i) {
        if (coreTypes_[i] != msr::CORE_TYPE_CORE_P &&
            coreTypes_[i] != msr::CORE_TYPE_ATOM_E &&
            coreTypes_[i] != msr::CORE_TYPE_LP_E)
            coreTypes_[i] = msr::CORE_TYPE_ATOM_E;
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
            if (freqCeilGhz_ > 0 && out->freq_ghz > freqCeilGhz_)
                out->freq_ghz = freqCeilGhz_;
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
        if (freqCeilGhz_ > 0 && out->effective_freq_ghz > freqCeilGhz_)
            out->effective_freq_ghz = freqCeilGhz_;
        out->valid |= IPM_DOMAIN_FREQ;
    }
    if (haveMperf) { prev_.mperf = mperf; prev_.aperf = aperf; }

    // ---- per-core telemetry --------------------------------------------
    // Each logical CPU is sampled on its own affinity tag. Frequencies and
    // temperatures come from real MSRs on the kext backend; utilization is
    // the APERF/MPERF delta. IPC comes from the two architectural fixed
    // counters the kext arms at open() (0.2.0+); when they are unavailable
    // it stays -1 (N/A) unless a backend explicitly simulates them (demo).
    if (!coreTypes_.empty()) {
        double pSum = 0.0, eSum = 0.0;
        uint32_t pN = 0, eN = 0;
        const uint32_t n = std::min<uint32_t>(uint32_t(coreTypes_.size()), IPM_MAX_CORES);
        const bool simulated = access_ && !access_->isRealHardware();
        out->percore_count = n;
        for (uint32_t c = 0; c < n; ++c) {
            ipm_core_sample &cs = out->percore[c];
            cs.id = c;
            cs.type = coreTypes_[c];
            cs.freq_ghz = -1.0;
            cs.temp_c = -1.0;
            cs.util_pct = -1.0;
            cs.ipc = -1.0;
            cs.l2_hit_pct = -1.0;

            ScopedAffinity bind(c);

            uint64_t perf = 0;
            if (perfOk_ && readMsr(c, msr::IA32_PERF_STATUS, &perf)) {
                const double ghz = double(extractBits(perf, 8, 15)) * msr::BUS_CLOCK_MHZ / 1000.0;
                cs.freq_ghz = (freqCeilGhz_ > 0 && ghz > freqCeilGhz_) ? freqCeilGhz_ : ghz;
                if (coreTypes_[c] == msr::CORE_TYPE_CORE_P) { pSum += ghz; ++pN; }
                else                                       { eSum += ghz; ++eN; }
            }

            uint64_t th = 0;
            if (tempOk_ && readMsr(c, msr::IA32_THERM_STATUS, &th) && (th & (uint64_t(1) << 31))) {
                cs.temp_c = tjmax_ - double(extractBits(th, 16, 22));
            }

            uint64_t a = 0, m = 0;
            const bool haveAm = readMsr(c, msr::IA32_APERF, &a) && readMsr(c, msr::IA32_MPERF, &m);
            if (simulated) {
                double util = -1.0, ipc = -1.0, l2 = -1.0;
                if (access_->simulatedPerCore(c, &util, &ipc, &l2)) {
                    cs.util_pct = util;
                    cs.ipc = ipc;
                    cs.l2_hit_pct = l2;
                }
            } else if (haveAm) {
                const CorePrev &p = corePrev_[c];
                if (p.valid && m > p.mperf) {
                    const uint64_t dA = a >= p.aperf ? a - p.aperf : 0;
                    cs.util_pct = clamp01(double(dA) / double(m - p.mperf)) * 100.0;
                }
                corePrev_[c].aperf = a;
                corePrev_[c].mperf = m;
                corePrev_[c].valid = true;
            }

            // IPC from the architectural fixed counters, armed in open().
            // The read executes on logical CPU c because of ScopedAffinity.
            // 48-bit counters wrap after ~days at 4 GHz; handle the wrap.
            if (pmcCoreOk_[c] && !simulated) {
                uint64_t inst = 0, clk = 0;
                if (readMsr(c, msr::IA32_FIXED_CTR0, &inst) &&
                    readMsr(c, msr::IA32_FIXED_CTR1, &clk)) {
                    PmcPrev &pp = pmcPrev_[c];
                    if (pp.valid) {
                        const uint64_t dInst = inst >= pp.inst
                            ? inst - pp.inst
                            : inst + (msr::FIXED_CTR_WRAP - pp.inst);
                        const uint64_t dClk = clk >= pp.clk
                            ? clk - pp.clk
                            : clk + (msr::FIXED_CTR_WRAP - pp.clk);
                        if (dClk > 0)
                            cs.ipc = std::min(16.0, double(dInst) / double(dClk));
                    }
                    pp.inst = inst;
                    pp.clk  = clk;
                    pp.valid = true;
                }
            }
        }
        if (pN) out->pcore_freq_ghz = pSum / pN;
        if (eN) out->ecore_freq_ghz = eSum / eN;
        out->valid |= IPM_DOMAIN_PERCORE;
    }

    // ---- C-state residency (denominator = MPERF, same TSC clock) --------
    // "valid" is sticky: probeDomains() already confirmed these MSRs are
    // readable on this CPU. Affinity is only a hint, so an occasional failed
    // read must not blank the card. Reuse the last good values in that case.
    bool cstateConfirmed = false;
    for (uint32_t i = 0; i < CST_COUNT; ++i) cstateConfirmed |= cstateOk_[i];
    if (cstateConfirmed) {
        double *dst[CST_COUNT] = {
            &out->pkg_c2, &out->pkg_c3, &out->pkg_c6, &out->pkg_c7,
            &out->core_c3, &out->core_c6, &out->core_c7,
            &out->pkg_c8, &out->pkg_c9, &out->pkg_c10,
        };
        for (uint32_t i = 0; i < CST_COUNT; ++i) {
            uint64_t val = 0;
            if (cstateOk_[i] && readMsr(0, kCStateMsr[i], &val)) {
                if (haveDelta) {
                    const uint64_t dv = val >= prev_.cstate[i] ? val - prev_.cstate[i] : 0;
                    lastCstate_[i] = clamp01(double(dv) / dMPerf);
                }
                prev_.cstate[i] = val;
                out->cstate_valid |= kCStateBits[i];
            }
            *dst[i] = lastCstate_[i];
        }
        out->valid |= IPM_DOMAIN_CSTATE;
    }

    // ---- throttling reasons (sticky validity, same rationale) -----------
    if (throttleOk_) {
        uint64_t v = 0;
        if (readMsr(0, msr::CORE_PERF_LIMIT_REASONS, &v)) {
            lastThrottle_    = uint32_t(v & 0xFFFFu);
            lastThrottleLog_ = uint32_t((v >> 16) & 0xFFFFu);
        }
        out->throttle_bits     = lastThrottle_;
        out->throttle_log_bits = lastThrottleLog_;
        out->valid |= IPM_DOMAIN_THROTTLE;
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
