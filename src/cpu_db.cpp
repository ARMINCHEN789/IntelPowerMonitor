// SPDX-License-Identifier: BSD-3-Clause
// Intel client CPU table, 7th Gen Core Kaby Lake (2016) -> Panther Lake / WCL.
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
    // ---------------------------------------------------------------- 7th Gen
    {6, 0x8E, "Kaby Lake / Whiskey Lake", "7th / 8th Gen Core", "Kaby Lake (Skylake perf.)",
     "Mobile U/Y",
     CPU_FLAG_CLIENT | CPU_FLAG_MSR_RAPL, CLIENT_BASE,
     "KBL-U/Y (7th Gen) plus KBL-R and Whiskey Lake U parts (8th Gen i7-8550U / "
     "i7-8565U share model 0x8E). Non-hybrid: physical cores = threads/2 with "
     "Hyper-Threading. Client MSR RAPL and C-states identical to ADL layout.",
     PCM},

    {6, 0x9E, "Kaby Lake-S/H / Coffee Lake", "7th / 8th / 9th Gen Core", "Kaby Lake / Coffee Lake",
     "Desktop / Mobile H",
     CPU_FLAG_CLIENT | CPU_FLAG_MSR_RAPL, CLIENT_BASE,
     "KBL-S/H (7th Gen) and CFL (8th/9th Gen desktop, e.g. i7-8700K / i9-9900K) "
     "share CPUID model 0x9E. Same MSR RAPL / C-state plane. PKG C8/C9/C10 "
     "residency MSRs are ULT/ULX-only, so the deep package states are not "
     "probed on this model.", PCM},

    // ---------------------------------------------------------------- 8th Gen low power
    {6, 0xA6, "Comet Lake-U", "10th Gen Core", "Comet Lake (Skylake perf.)", "Mobile U",
     CPU_FLAG_CLIENT | CPU_FLAG_MSR_RAPL, CLIENT_BASE,
     "CML-U derivative (i5-10210U / i7-10510U family). PCM labels it CML_2. "
     "14nm Skylake-derived cores; same MSR layout as KBL.", PCM},

    // ---------------------------------------------------------------- 10th Gen
    {6, 0xA5, "Comet Lake", "10th Gen Core", "Comet Lake (Skylake perf.)", "Desktop / Mobile H",
     CPU_FLAG_CLIENT | CPU_FLAG_MSR_RAPL, CLIENT_BASE,
     "CML-S desktop (i7-10700K) and CML-H mobile (i7-10870H). PCM::CML. "
     "PKG C8/C9/C10 not probed: desktop/HL SKUs do not document them.", PCM},

    {6, 0x7D, "Ice Lake", "10th Gen Core", "Sunny Cove", "Mobile U/Y",
     CPU_FLAG_CLIENT | CPU_FLAG_MSR_RAPL, CLIENT_BASE,
     "ICL-U 10nm client parts (i7-1065G7 family). PCM::ICL. Sunny Cove cores "
     "with Iris Plus graphics on PP1. MSR RAPL/C-state plane unchanged.", PCM},

    // ---------------------------------------------------------------- 11th Gen
    {6, 0x8C, "Tiger Lake", "11th Gen Core", "Willow Cove", "Mobile U/H(35W)",
     CPU_FLAG_CLIENT | CPU_FLAG_MSR_RAPL, CLIENT_BASE,
     "TGL-U 10nm SuperFin (i7-1185G7 family). PCM::TGL. Last 10nm non-hybrid "
     "client generation before ADL.", PCM},

    {6, 0x8D, "Tiger Lake-H", "11th Gen Core", "Willow Cove", "Mobile H(45W)",
     CPU_FLAG_CLIENT | CPU_FLAG_MSR_RAPL, CLIENT_BASE,
     "TGL-H45 8-core parts (i7-11800H / i9-11980HK). PCM::TGL_1.", PCM},

    {6, 0xA7, "Rocket Lake", "11th Gen Core", "Cypress Cove (backport)", "Desktop",
     CPU_FLAG_CLIENT | CPU_FLAG_MSR_RAPL, CLIENT_BASE,
     "RKL-S desktop (i9-11900K family). PCM::RKL. Cypress Cove = Sunny Cove "
     "backport to 14nm. PKG C8/C9/C10 not documented for desktop, not probed.", PCM},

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
