// SPDX-License-Identifier: BSD-3-Clause
// Intel client CPU table, 12th Gen Core (2021) -> Panther Lake / Wildcat Lake.
//
// Model numbers are CPUID.01H:EAX[7:4] combined with EAX[19:16] (extended
// model). They are taken literally from Intel PCM src/cpucounters.h:
//     ADL 0x97 / ADL_1 0x9A / RPL 0xB7,0xBA,0xBF,0xBE / MTL 0xAA
//     LNL 0xBD / ARL 0xC5,0xC6 / PTL 0xCC / WCL 0xD5
// 0xAC is the second Meteor Lake CPUID documented by Intel (Core Ultra
// U/P/H datasheet, CPUID A06A4 / community Intel answer 1591719).
//
// DRAM RAPL (MSR 0x619) is intentionally NOT listed for any client part:
// Intel PCM dramEnergyMetricsAvailable() only enables it on server/HEDT
// (Jaketown, HaswellX, SKX, ICX, SPR, EMR, GNR, SRF, GRR ...). On client
// platforms use SYS/PLATFORM energy (MSR 0x64D) instead.
#include "cpu_models.h"

namespace ipm {

namespace {
constexpr uint32_t CLIENT_BASE =
    IPM_DOMAIN_PACKAGE | IPM_DOMAIN_CORES | IPM_DOMAIN_GRAPHICS |
    IPM_DOMAIN_SYSTEM  | IPM_DOMAIN_LIMITS | IPM_DOMAIN_TEMP |
    IPM_DOMAIN_FREQ    | IPM_DOMAIN_CSTATE | IPM_DOMAIN_THROTTLE |
    IPM_DOMAIN_TOPOLOGY;

constexpr const char *PCM = "Intel PCM 202604 / cpucounters.h";
constexpr const char *INTEL = "Intel public CPUID / datasheet";
} // namespace

static const CpuEntry kTable[] = {
    // ---------------------------------------------------------------- 12th Gen
    {6, 0x97, "Alder Lake", "12th Gen Core", "Golden Cove / Gracemont", "Desktop / Mobile",
     CPU_FLAG_HYBRID | CPU_FLAG_CLIENT | CPU_FLAG_MSR_RAPL, CLIENT_BASE,
     "ADL-S/H/P. First Intel hybrid client part; CPUID.1AH core types 0x40=P, 0x20=E. "
     "PP0=cores, PP1=GT/uncore, SYS=whole platform. DRAM RAPL not available.", PCM},

    {6, 0x9A, "Alder Lake", "12th Gen Core", "Golden Cove / Gracemont", "Desktop / Mobile",
     CPU_FLAG_HYBRID | CPU_FLAG_CLIENT | CPU_FLAG_MSR_RAPL, CLIENT_BASE,
     "ADL variant folded into PCM::ADL by checkModel(). Same RAPL layout as 0x97.", PCM},

    // ---------------------------------------------------------------- 13th/14th Gen
    {6, 0xB7, "Raptor Lake", "13th / 14th Gen Core", "Raptor Cove / Gracemont", "Desktop / HX",
     CPU_FLAG_HYBRID | CPU_FLAG_CLIENT | CPU_FLAG_MSR_RAPL, CLIENT_BASE,
     "RPL-S / RPL-HX / 14th Gen Refresh share this model; stepping distinguishes "
     "13th vs 14th Gen (B0671 vs later). PL1/PL2 read from MSR 0x610 at runtime.", PCM},

    {6, 0xBA, "Raptor Lake", "13th / 14th Gen Core", "Raptor Cove / Gracemont", "Mobile P/H/U",
     CPU_FLAG_HYBRID | CPU_FLAG_CLIENT | CPU_FLAG_MSR_RAPL, CLIENT_BASE,
     "RPL-P/H/U and Refresh (B06A2/A3/A8). Hybrid topology via CPUID.1F/1A.", PCM},

    {6, 0xBF, "Raptor Lake", "13th / 14th Gen Core", "Raptor Cove / Gracemont", "Desktop Refresh",
     CPU_FLAG_HYBRID | CPU_FLAG_CLIENT | CPU_FLAG_MSR_RAPL, CLIENT_BASE,
     "RPL_2 in PCM, folded into RPL. Same MSR layout.", PCM},

    {6, 0xBE, "Alder Lake-N / Raptor Lake-N", "Intel Core i3-N / Atom", "Gracemont (E-core only)",
     "Low power", CPU_FLAG_CLIENT | CPU_FLAG_ATOM_ONLY | CPU_FLAG_MSR_RAPL,
     CLIENT_BASE,
     "PCM labels this RPL_3 and folds it into RPL (checkModel), so it uses the same "
     "MSR RAPL / C-state layout as ADL/RPL. E-core-only SKU: no hybrid P/E grouping.", PCM},

    // ---------------------------------------------------------------- Core Ultra Series 1
    {6, 0xAA, "Meteor Lake", "Core Ultra Series 1", "Redwood Cove / Crestmont", "Mobile U/H",
     CPU_FLAG_HYBRID | CPU_FLAG_CLIENT | CPU_FLAG_LP_E_TILE | CPU_FLAG_MSR_RAPL, CLIENT_BASE,
     "First disaggregated (tile) client CPU, Intel 4. Adds a low-power E-core tile "
     "(CPUID.1AH type 0x10). PCM added MTL support in 202311. PCM's TPMI RAPL path "
     "is server-only (initRAPLTPMI checks isServerCPU), so client energy stays on MSRs.", PCM},

    {6, 0xAC, "Meteor Lake", "Core Ultra Series 1", "Redwood Cove / Crestmont", "Mobile U/H",
     CPU_FLAG_HYBRID | CPU_FLAG_CLIENT | CPU_FLAG_LP_E_TILE | CPU_FLAG_MSR_RAPL, CLIENT_BASE,
     "Second MTL CPUID documented by Intel (Core Ultra U/P/H datasheet). "
     "PCM currently maps only 0xAA explicitly; we list both to avoid misdetection.", INTEL},

    // ---------------------------------------------------------------- Core Ultra 200V
    {6, 0xBD, "Lunar Lake", "Core Ultra 200V", "Lion Cove / Skymont", "Mobile",
     CPU_FLAG_HYBRID | CPU_FLAG_CLIENT | CPU_FLAG_MSR_RAPL, CLIENT_BASE,
     "On-package LPDDR5X, 8/8 no SMT. PCM added LNL in 202405. "
     "SYS energy includes on-package memory; DRAM RAPL still not exposed.", PCM},

    // ---------------------------------------------------------------- Core Ultra 200S/H
    {6, 0xC5, "Arrow Lake", "Core Ultra 200H / 200U", "Lion Cove / Skymont", "Mobile H/U",
     CPU_FLAG_HYBRID | CPU_FLAG_CLIENT | CPU_FLAG_MSR_RAPL, CLIENT_BASE,
     "PCM::ARL (197). ARL support added in PCM 202502. "
     "Note: Core Ultra 200U is a Redwood Cove/Crestmont derivative (B0650).", PCM},

    {6, 0xC6, "Arrow Lake", "Core Ultra 200S / 200HX", "Lion Cove / Skymont", "Desktop / HX",
     CPU_FLAG_HYBRID | CPU_FLAG_CLIENT | CPU_FLAG_MSR_RAPL, CLIENT_BASE,
     "PCM::ARL_1 (198), folded into ARL. Linux uses 0xC6 for ARL as well.", PCM},

    // ---------------------------------------------------------------- Core Ultra 300 / latest
    {6, 0xCC, "Panther Lake", "Core Ultra Series 3", "Cougar Cove / Darkmont", "Mobile",
     CPU_FLAG_HYBRID | CPU_FLAG_CLIENT | CPU_FLAG_LP_E_TILE | CPU_FLAG_MSR_RAPL, CLIENT_BASE,
     "PCM::PTL (204). Added in PCM release 202604 (10 Apr 2026) together with "
     "native PCIe metrics. Newest Intel client generation supported by PCM today.", PCM},

    {6, 0xD5, "Wildcat Lake", "Core Ultra (entry)", "Cougar Cove / Darkmont", "Mobile entry",
     CPU_FLAG_HYBRID | CPU_FLAG_CLIENT | CPU_FLAG_MSR_RAPL, CLIENT_BASE,
     "PCM::WCL (213). Present in the same 202604 codebase; listed as the latest "
     "known client model constant alongside PTL.", PCM},
};

static const CpuEntry kGeneric = {
    0, 0, "Unknown Intel", "Unknown generation", "Unknown", "Unknown",
    0,
    IPM_DOMAIN_PACKAGE | IPM_DOMAIN_SYSTEM | IPM_DOMAIN_LIMITS |
    IPM_DOMAIN_TEMP | IPM_DOMAIN_FREQ | IPM_DOMAIN_THROTTLE | IPM_DOMAIN_TOPOLOGY,
    "Not in the built-in table (e.g. Nova Lake or a future generation). "
    "Only the conservative domain set above is probed: reading an MSR that does "
    "not exist would #GP on a real kext, so unknown CPUs never get speculative "
    "reads. Add the CPUID to src/cpu_db.cpp once Intel/PCM publishes it.",
    "runtime probe"
};

const CpuEntry *cpuTable() { return kTable; }
size_t cpuTableSize() { return sizeof(kTable) / sizeof(kTable[0]); }
const CpuEntry *genericCpu() { return &kGeneric; }

const CpuEntry *findCpu(uint32_t family, uint32_t model, uint32_t /*stepping*/)
{
    for (size_t i = 0; i < cpuTableSize(); ++i) {
        if (kTable[i].family == family && kTable[i].model == model)
            return &kTable[i];
    }
    return nullptr;
}

} // namespace ipm
