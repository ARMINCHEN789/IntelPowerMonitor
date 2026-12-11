// SPDX-License-Identifier: BSD-3-Clause
// IntelPowerMonitor - MSR / CPUID register reference
//
// Addresses and bit fields verified against:
//   * Intel(R) 64 and IA-32 Architectures Software Developer's Manual, Vol. 3C/4
//   * Intel PCM master @ 8574a1f (2026-11-13), src/types.h and src/cpucounters.cpp
//     (release 202604 adds Panther Lake / PCIe metrics)
//   * Intel Power Gadget / RAPL reference notes (wenku.csdn.net/doc/rqperz6s60)
//
// IMPORTANT: RAPL energy counters are 32-bit wrapping counters. Never treat a
// single reading as "total joules" without a wrap-extender and a time delta.

#ifndef IPM_MSR_DEFS_H
#define IPM_MSR_DEFS_H

#include <stdint.h>

namespace ipm {
namespace msr {

// ---------------------------------------------------------------------------
// RAPL power / energy plane
// ---------------------------------------------------------------------------
constexpr uint32_t RAPL_POWER_UNIT      = 0x606; // package scope
//   bits  3:0  PWR_UNIT      -> 1 / 2^PWR_UNIT  Watt per power unit
//   bits 12:8  ENERGY_UNIT   -> 1 / 2^ENERGY_UNIT Joule per energy unit
//   bits 19:16 TIME_UNIT     -> 1 / 2^TIME_UNIT  second per time unit
//   Note: Cherry Trail / Bay Trail use 2^ENERGY_UNIT microJoules instead.

constexpr uint32_t PKG_POWER_LIMIT      = 0x610; // RW, package scope
//   bits 14:0  PL1 power limit (in power units)
//   bit  15    PL1 enable
//   bit  16    PL1 clamp
//   bits 23:17 PL1 time window (encoded, see SDM)
//   bits 46:32 PL2 power limit
//   bit  47    PL2 enable
//   bit  48    PL2 clamp
//   bits 55:49 PL2 time window
//   bit  63    lock (once set, writes are ignored until reset)

constexpr uint32_t PKG_ENERGY_STATUS    = 0x611; // RO, bits 31:0
constexpr uint32_t PKG_PERF_STATUS      = 0x613; // RO (model specific)
constexpr uint32_t PKG_POWER_INFO       = 0x614; // RO
//   bits 14:0  thermal spec power (TDP) in power units
//   bits 30:16 minimum power in power units
//   bits 46:32 maximum power in power units
//   bits 54:48 thermal spec time window

constexpr uint32_t DRAM_POWER_LIMIT     = 0x618; // server/platform only
constexpr uint32_t DRAM_ENERGY_STATUS   = 0x619; // RO, bits 31:0, server only
constexpr uint32_t DRAM_PERF_STATUS     = 0x61B;
constexpr uint32_t DRAM_POWER_INFO      = 0x61C;

constexpr uint32_t PP0_POWER_LIMIT      = 0x638; // client "cores" domain
constexpr uint32_t PP0_ENERGY_STATUS    = 0x639; // RO, bits 31:0
constexpr uint32_t PP0_POLICY           = 0x63A;
constexpr uint32_t PP0_PERF_STATUS      = 0x63B;

constexpr uint32_t PP1_POWER_LIMIT      = 0x640; // client "graphics/uncore" domain
constexpr uint32_t PP1_ENERGY_STATUS    = 0x641; // RO, bits 31:0
constexpr uint32_t PP1_POLICY           = 0x642;

constexpr uint32_t SYS_ENERGY_STATUS    = 0x64D; // RO, bits 31:0
//   Also referred to as MSR_PLATFORM_ENERGY_STATUS. Whole-platform energy on
//   Skylake+ client parts (ADL/RPL/MTL/LNL/ARL/PTL/WCL) and Xeon Scalable.
//   On client parts this includes memory, display, SoC fabric etc.

constexpr uint32_t CORE_PERF_LIMIT_REASONS = 0x64F; // RO / R0 (write 0 clears log)
//   Skylake+ layout (status bits 0..15, sticky log bits 16..31):
//     0 PROCHOT              1 Thermal
//     4 ResidencyStateRegulation / GraphicsDriver (gen specific)
//     5 AutonomousUtilizationBasedFrequencyControl / RunningAverageThermalLimit
//     6 VR Therm Alert       7 VR Therm Design Current
//     8 Electrical Design Point / Other
//     9 Core Power Limiting  10 Package-Level PL1
//    11 Package-Level PL2    12 Max Turbo Limit
//    13 Turbo Transition Attenuation
//   Bit meaning differs slightly between Haswell / Skylake / Atom generations;
//   we decode the Skylake+ layout and expose the raw value as well.

constexpr uint32_t PKG_CST_CONFIG_CONTROL = 0x0E2;

// ---------------------------------------------------------------------------
// Frequency / voltage / temperature
// ---------------------------------------------------------------------------
constexpr uint32_t IA32_PERF_STATUS     = 0x198; // RO
//   bits 15:8  current core ratio (x 100 MHz bus clock on client parts)
//   bits 47:32 core VID, V = VID / 2^13 (fractional bits)
constexpr uint32_t IA32_PERF_CTL        = 0x199; // RW (requested ratio)
constexpr uint32_t IA32_THERM_STATUS    = 0x19C; // RO
//   bit  31    reading valid
//   bits 22:16 digital readout = degrees BELOW TjMax
//   bit  0     thermal status        bit 1 thermal status log
//   bit  2     PROCHOT# status       bit 3 PROCHOT# log
//   bit  4     critical temp status  bit 5 critical temp log
constexpr uint32_t IA32_TEMPERATURE_TARGET = 0x1A2; // RO
//   bits 23:16 TCC activation temperature (TjMax, degrees C)
//   bits 27:24 TCC activation offset
constexpr uint32_t MSR_PACKAGE_THERM_STATUS = 0x1B1; // RO, bits 22:16 readout
constexpr uint32_t MSR_TURBO_RATIO_LIMIT   = 0x1AD; // RO, max 1C/2C/... turbo ratios
constexpr uint32_t MSR_HWP_REQUEST         = 0x774; // RW, HWP Energy Performance Preference

constexpr uint32_t IA32_MPERF           = 0x0E7; // RO, counts at TSC rate
constexpr uint32_t IA32_APERF           = 0x0E8; // RO, counts at actual core clocks
//   effective MHz = nominal MHz * dAPERF / dMPERF

constexpr uint32_t IA32_TSC             = 0x010; // use rdtsc instruction instead

// ---------------------------------------------------------------------------
// Performance monitoring (PMC) -- IPC needs two architectural fixed counters.
// Programmed by IntelPowerMSR.kext only while IPC sampling is armed; PMI is
// never enabled, so nothing here can raise kernel interrupts.
// ---------------------------------------------------------------------------
constexpr uint32_t IA32_PERF_CAPABILITIES = 0x345; // RO, PMU feature flags
constexpr uint32_t IA32_FIXED_CTR0        = 0x309; // RO, INST_RETIRED.ANY      (48-bit)
constexpr uint32_t IA32_FIXED_CTR1        = 0x30A; // RO, CPU_CLK_UNHALTED.CORE (48-bit)
constexpr uint32_t IA32_FIXED_CTR_CTRL    = 0x38D; // RW, 3 bits per fixed counter
constexpr uint32_t IA32_PERF_GLOBAL_STATUS = 0x38E; // RO, overflow flags
constexpr uint32_t IA32_PERF_GLOBAL_CTRL   = 0x38F; // RW, counter enable bits
constexpr uint32_t IA32_PERF_GLOBAL_OVF_CTRL = 0x390; // W1C, overflow flag clear
constexpr uint32_t FIXED_CTR_ENABLE_BITS   = (1u << 0) | (1u << 1); // GLOBAL_CTRL bits 32/33
constexpr uint64_t FIXED_CTR_WRAP          = 1ULL << 48; // fixed counters are 48-bit

// ---------------------------------------------------------------------------
// C-state residency counters (count at TSC rate; delta / dTSC = residency)
// ---------------------------------------------------------------------------
constexpr uint32_t PKG_C2_RESIDENCY     = 0x60D;
constexpr uint32_t PKG_C3_RESIDENCY     = 0x3F8;
constexpr uint32_t PKG_C6_RESIDENCY     = 0x3F9;
constexpr uint32_t PKG_C7_RESIDENCY     = 0x3FA;
constexpr uint32_t PKG_C8_RESIDENCY     = 0x630;
constexpr uint32_t PKG_C9_RESIDENCY     = 0x631;
constexpr uint32_t PKG_C10_RESIDENCY    = 0x632;
constexpr uint32_t CORE_C3_RESIDENCY    = 0x3FC;
constexpr uint32_t CORE_C6_RESIDENCY    = 0x3FD;
constexpr uint32_t CORE_C7_RESIDENCY    = 0x3FE;

// ---------------------------------------------------------------------------
// CPUID leaves
// ---------------------------------------------------------------------------
constexpr uint32_t CPUID_BASIC          = 0x00000000; // EAX max leaf, EBX/ECX/EDX vendor
constexpr uint32_t CPUID_VERSION        = 0x00000001; // EAX family/model/stepping
constexpr uint32_t CPUID_BRAND_1        = 0x80000002;
constexpr uint32_t CPUID_BRAND_2        = 0x80000003;
constexpr uint32_t CPUID_BRAND_3        = 0x80000004;
constexpr uint32_t CPUID_NOMINAL_FREQ   = 0x00000016; // EBX/ECX nominal/max MHz
constexpr uint32_t CPUID_PMU            = 0x0000000A; // PMU version / fixed counters
constexpr uint32_t CPUID_HYBRID         = 0x0000001A; // EAX[31:24] core type
constexpr uint32_t CPUID_EXT_TOPO       = 0x0000001F; // v2 extended topology
constexpr uint32_t CPUID_TOPO           = 0x0000000B; // v1 extended topology

// CPUID.1AH EAX[31:24] core type (Intel SDM / Linux arch/x86):
constexpr uint32_t CORE_TYPE_LP_E       = 0x10; // low-power E-core (Meteor Lake+)
constexpr uint32_t CORE_TYPE_ATOM_E     = 0x20; // Atom / E-core
constexpr uint32_t CORE_TYPE_CORE_P     = 0x40; // Core / P-core

constexpr double VID_FRACTION_BITS      = 13.0; // V = VID / 2^13
constexpr double DEFAULT_TJMAX_C       = 100.0; // fallback when 0x1A2 is unavailable
constexpr double BUS_CLOCK_MHZ         = 100.0; // client BCLK reference
constexpr uint32_t ENERGY_COUNTER_MASK = 0xFFFFFFFFu;

} // namespace msr
} // namespace ipm

#endif // IPM_MSR_DEFS_H
