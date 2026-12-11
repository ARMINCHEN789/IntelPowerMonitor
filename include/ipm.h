// SPDX-License-Identifier: BSD-3-Clause
// IntelPowerMonitor public C ABI. Safe to import from Swift via modulemap.
//
// All numeric telemetry is SI: watts, joules, degrees Celsius, GHz, volts.
// Ratios (C-state residency) are 0.0 .. 1.0.
#ifndef IPM_H
#define IPM_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define IPM_VERSION_STRING "0.2.0"

// Maximum logical CPUs carried in a single sample (covers current client parts).
#define IPM_MAX_CORES 64

// Per-logical-core telemetry. Values are -1 when the active backend cannot
// provide that field; the UI must show N/A instead of inventing a number.
typedef struct ipm_core_sample {
    uint32_t id;              // logical processor index
    uint32_t type;            // core type: 0x40 P, 0x20 E, 0x10 LP-E
    double   freq_ghz;        // IA32_PERF_STATUS ratio
    double   temp_c;          // IA32_THERM_STATUS vs TjMax
    double   util_pct;        // APERF/MPERF delta over the sampling interval
    double   ipc;             // retired instructions / core cycle (PMC)
    double   l2_hit_pct;      // TMA L2 hit ratio (PMC)
} ipm_core_sample;

// Which fields in ipm_sample are populated by the current machine.
#define IPM_DOMAIN_PACKAGE  (1u << 0)
#define IPM_DOMAIN_CORES    (1u << 1)
#define IPM_DOMAIN_GRAPHICS (1u << 2)
#define IPM_DOMAIN_DRAM     (1u << 3)
#define IPM_DOMAIN_SYSTEM   (1u << 4)
#define IPM_DOMAIN_LIMITS   (1u << 5)
#define IPM_DOMAIN_TEMP     (1u << 6)
#define IPM_DOMAIN_FREQ     (1u << 7)
#define IPM_DOMAIN_CSTATE   (1u << 8)
#define IPM_DOMAIN_THROTTLE (1u << 9)
#define IPM_DOMAIN_TOPOLOGY (1u << 10)
#define IPM_DOMAIN_PERCORE  (1u << 11)

// Per-field validity for C-state residency counters. Bit i matches the i-th
// MSR probed by the sampler; only rows readable on this CPU are set, so the UI
// can add/remove rows instead of showing a fake 0% for a state that does not
// exist. Keep in sync with kCStateMsr[] in src/sampler.cpp.
#define IPM_CSTATE_PKG_C2   (1u << 0)
#define IPM_CSTATE_PKG_C3   (1u << 1)
#define IPM_CSTATE_PKG_C6   (1u << 2)
#define IPM_CSTATE_PKG_C7   (1u << 3)
#define IPM_CSTATE_CORE_C3  (1u << 4)
#define IPM_CSTATE_CORE_C6  (1u << 5)
#define IPM_CSTATE_CORE_C7  (1u << 6)
#define IPM_CSTATE_PKG_C8   (1u << 7)
#define IPM_CSTATE_PKG_C9   (1u << 8)
#define IPM_CSTATE_PKG_C10  (1u << 9)

enum ipm_backend {
    IPM_BACKEND_AUTO = 0, // kext -> PCM; never falls back to simulated data
    IPM_BACKEND_KEXT = 1, // IntelPowerMSR.kext (real MSR, needs root)
    IPM_BACKEND_PCM  = 2, // Intel PCM pcm-sensor-server HTTP endpoint
    IPM_BACKEND_DEMO = 3  // synthetic MSR counters, full decode pipeline
};

// Machine readable reason for the last failure. The UI maps these codes to
// localized text instead of showing English strings produced by the backends,
// which is why the English message stays available through ipm_last_error()
// as a technical detail only.
enum ipm_error_code {
    IPM_ERR_NONE            = 0,
    IPM_ERR_KEXT_NOT_LOADED = 1, // driver missing -> reinstall, elevation cannot help
    IPM_ERR_KEXT_PERMISSION = 2, // driver present, caller is not root
    IPM_ERR_KEXT_PROBE      = 3, // driver answered but probe failed
    IPM_ERR_KEXT_ABI        = 4, // driver/user-space version mismatch
    IPM_ERR_PCM_UNREACHABLE = 5, // no PCM sensor server on the endpoint
    IPM_ERR_PCM_NO_METRICS  = 6, // server answered, nothing recognised
    IPM_ERR_NO_REAL_SOURCE  = 7, // AUTO found neither kext nor PCM
    IPM_ERR_SAMPLE_FAILED   = 8, // sampling failed after a successful open
    IPM_ERR_UNKNOWN         = 9
};

typedef struct ipm_sample {
    double timestamp;             // unix seconds, monotonic-ish wall clock
    uint32_t sequence;            // sample counter
    uint32_t interval_ms;         // requested sampling interval

    // --- energy / power -------------------------------------------------
    double package_watts;         // PKG  domain (MSR 0x611)
    double cores_watts;           // PP0  domain (MSR 0x639)
    double graphics_watts;        // PP1  domain (MSR 0x641)
    double dram_watts;            // DRAM domain (MSR 0x619, server only)
    double system_watts;          // SYS/platform domain (MSR 0x64D)

    double package_joules;        // cumulative, wrap-extended
    double cores_joules;
    double graphics_joules;
    double dram_joules;
    double system_joules;

    // --- power limits ---------------------------------------------------
    double pl1_watts;             // long term limit (MSR 0x610)
    double pl2_watts;             // short term limit
    double tdp_watts;             // thermal spec power (MSR 0x614)
    double min_power_watts;
    double max_power_watts;
    double pl1_enabled;
    double pl2_enabled;

    // --- thermal --------------------------------------------------------
    double package_temp_c;
    double core_temp_c;
    double tjmax_c;

    // --- clocks / voltage -----------------------------------------------
    double freq_ghz;              // instantaneous ratio from MSR 0x198
    double effective_freq_ghz;    // APERF/MPERF based
    double voltage_v;             // VID from MSR 0x198
    double pcore_freq_ghz;        // hybrid: average over P-cores
    double ecore_freq_ghz;        // hybrid: average over E-cores

    // --- residency ------------------------------------------------------
    double pkg_c2, pkg_c3, pkg_c6, pkg_c7;
    double pkg_c8, pkg_c9, pkg_c10;
    double core_c3, core_c6, core_c7;
    uint32_t cstate_valid;        // mask of IPM_CSTATE_* fields

    // --- throttling -----------------------------------------------------
    uint32_t throttle_bits;       // live status bits of MSR 0x64F
    uint32_t throttle_log_bits;   // sticky log bits of MSR 0x64F

    // --- topology -------------------------------------------------------
    uint32_t p_cores, e_cores, lp_e_cores, threads;

    // --- per-logical-core telemetry (IPM_DOMAIN_PERCORE) ----------------
    uint32_t percore_count;
    ipm_core_sample percore[IPM_MAX_CORES];

    uint32_t valid;               // bitmask of IPM_DOMAIN_*
} ipm_sample;

typedef struct ipm_cpu_info {
    const char *brand;            // CPUID brand string
    const char *codename;         // e.g. "Alder Lake"
    const char *generation;       // e.g. "12th Gen Core"
    const char *microarch;        // e.g. "Golden Cove / Gracemont"
    const char *backend;          // active backend name
    const char *status;           // human readable driver/backend status
    uint32_t family;
    uint32_t model;
    uint32_t stepping;
    uint32_t cores;
    uint32_t threads;
    uint32_t hybrid;
    uint32_t table_known;         // 1 = exact CPUID match in the built-in table
    uint32_t supported_domains;   // statically expected RAPL domains
    double   nominal_mhz;         // CPUID leaf 0x16 base frequency
} ipm_cpu_info;

typedef void *ipm_handle;

// backend: see enum ipm_backend. endpoint is only used by the PCM backend
// (e.g. "http://127.0.0.1:9738"); pass NULL for defaults.
// Returns NULL on failure; use ipm_last_error(NULL) for the reason.
ipm_handle ipm_create(int backend, const char *endpoint);
void       ipm_destroy(ipm_handle h);

int        ipm_get_cpu_info(ipm_handle h, ipm_cpu_info *out);
// CPU identity without a handle and without privileges: CPUID + sysctl only.
// Fills brand / codename / family / model / stepping / cores / threads so the
// UI can name the machine even when no backend could be opened. Returns 0 on
// success; `out->backend` is left empty.
int        ipm_probe_cpu_info(ipm_cpu_info *out);
int        ipm_read_sample(ipm_handle h, ipm_sample *out); // 0 = ok
int        ipm_set_interval_ms(ipm_handle h, uint32_t ms);
const char *ipm_last_error(ipm_handle h);             // never NULL, English detail
int        ipm_last_error_code(void);                 // see enum ipm_error_code
// Which backend actually serves the samples. In AUTO mode this resolves to
// KEXT or PCM, so the UI never has to guess from a status string.
int        ipm_active_backend(ipm_handle h);          // see enum ipm_backend

// Optional control plane. Writes are disabled by default and must be enabled
// explicitly (CLI --allow-writes). Only PL1/PL2/HWP-EPP are exposed.
int        ipm_allow_writes(ipm_handle h, int allow);
int        ipm_write_pl1(ipm_handle h, double watts);
int        ipm_write_pl2(ipm_handle h, double watts);
int        ipm_write_hwp_epp(ipm_handle h, uint32_t epp); // 0=perf 255=energy

// Diagnostics / introspection
int         ipm_selftest(void);            // 0 = all checks passed
const char *ipm_version(void);
const char *ipm_cpu_table_json(void);      // static JSON, valid for process lifetime

#ifdef __cplusplus
} // extern "C"
#endif

#endif // IPM_H
