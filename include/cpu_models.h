// SPDX-License-Identifier: BSD-3-Clause
// Built-in CPU support table: Intel 12th Gen -> latest (Panther Lake / WCL).
// Values cross-checked with Intel PCM src/cpucounters.h (master 8574a1f,
// release 202604), Intel public CPUID guidance and Intel datasheets.
#ifndef IPM_CPU_MODELS_H
#define IPM_CPU_MODELS_H

#include <stdint.h>
#include <stddef.h>
#include "ipm.h"

namespace ipm {

constexpr uint32_t CPU_FLAG_HYBRID     = 1u << 0;
constexpr uint32_t CPU_FLAG_CLIENT     = 1u << 1;
constexpr uint32_t CPU_FLAG_LP_E_TILE  = 1u << 2; // MTL+ low-power E-core tile
constexpr uint32_t CPU_FLAG_MSR_RAPL   = 1u << 3; // RAPL exposed via MSR 0x606..0x64D.
// Intel PCM initRAPLTPMI() returns early unless isServerCPU(): the TPMI RAPL
// interface is server-only. Every client generation we support (ADL..WCL)
// therefore reads energy counters through MSRs, not TPMI.
constexpr uint32_t CPU_FLAG_ATOM_ONLY  = 1u << 4; // E-core-only SKU

struct CpuEntry {
    uint32_t     family;
    uint32_t     model;        // CPUID.1 EAX model = ext_model<<4 | model_number
    const char  *codename;
    const char  *generation;
    const char  *microarch;
    const char  *segment;
    uint32_t     flags;
    uint32_t     domains;      // expected RAPL domains (IPM_DOMAIN_*)
    const char  *notes;
    const char  *source;
};

// Exact model lookup. Returns a conservative generic fallback entry when the
// CPUID is not in the table; it restricts probing to a known-safe domain set.
const CpuEntry *findCpu(uint32_t family, uint32_t model, uint32_t stepping);
const CpuEntry *cpuTable();
size_t          cpuTableSize();
const CpuEntry *genericCpu();

} // namespace ipm

#endif // IPM_CPU_MODELS_H
