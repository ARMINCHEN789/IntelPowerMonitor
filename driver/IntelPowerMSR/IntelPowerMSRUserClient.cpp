// SPDX-License-Identifier: BSD-3-Clause
// Root-only MSR user client.
//
// SAFETY: rdmsr on a non-existent MSR raises #GP and panics the kernel. This
// driver therefore never lets user space probe arbitrary MSR addresses. Reads
// are restricted to a whitelist of registers that exist on Intel client parts,
// and platform-specific domains (DRAM RAPL) are gated by the CPUID model.
// Writes are restricted to the three power-control registers this project
// actually uses, and are additionally gated by the user-space control plane.
#include "IntelPowerMSRUserClient.hpp"
#include "ipm_kext_abi.h"

#include <IOKit/IOLib.h>
#include <i386/proc_reg.h>

OSDefineMetaClassAndStructors(IntelPowerMSRUserClient, IOUserClient)

namespace {

inline void cpuidRaw(uint32_t leaf, uint32_t out[4])
{
    uint32_t a = 0, b = 0, c = 0, d = 0;
    __asm__ volatile("cpuid" : "=a"(a), "=b"(b), "=c"(c), "=d"(d)
                     : "a"(leaf), "c"(0));
    out[0] = a; out[1] = b; out[2] = c; out[3] = d;
}

bool isIntelCPU()
{
    uint32_t r[4] = {0, 0, 0, 0};
    cpuidRaw(0, r);
    return (r[1] == 0x756E6547u /* Genu */ && r[3] == 0x49656E69u /* ineI */ &&
            r[2] == 0x6C65746Eu /* ntel */);
}

uint32_t hostCpuModel()
{
    static uint32_t cached = 0;
    static bool initialized = false;
    if (initialized) return cached;
    uint32_t r[4] = {0, 0, 0, 0};
    cpuidRaw(1, r);
    const uint32_t model = ((r[0] >> 4) & 0x0Fu) | (((r[0] >> 16) & 0x0Fu) << 4);
    cached = model;
    initialized = true;
    return cached;
}

// Intel client models covered by this project (7th Gen Kaby Lake -> Panther
// Lake / WCL). Keep in sync with src/cpu_db.cpp. Intel PCM 202604
// cpucounters.h defines KBL/CFL/CML/ICL/TGL/RKL plus ADL/RPL/MTL/LNL/ARL/PTL/
// WCL; 0x9A/0xBF/0xBE/0xAC/0xC6 are folded aliases.
bool isClientModel(uint32_t model)
{
    switch (model) {
        case 0x8E:                              // Kaby Lake / KBL-R / Whiskey Lake (7th/8th Gen U)
        case 0x9E:                              // Kaby Lake-S/H + Coffee Lake (7th/8th/9th Gen)
        case 0xA6:                              // Comet Lake-U (10th Gen)
        case 0xA5:                              // Comet Lake S/H (10th Gen)
        case 0x7D:                              // Ice Lake U (10th Gen)
        case 0x8C:                              // Tiger Lake U (11th Gen)
        case 0x8D:                              // Tiger Lake H (11th Gen)
        case 0xA7:                              // Rocket Lake S (11th Gen)
        case 0x97: case 0x9A:                   // Alder Lake
        case 0xB7: case 0xBA: case 0xBF: case 0xBE: // Raptor Lake / ADL-N
        case 0xAA: case 0xAC:                   // Meteor Lake
        case 0xBD:                              // Lunar Lake
        case 0xC5: case 0xC6:                   // Arrow Lake
        case 0xCC:                              // Panther Lake
        case 0xD5:                              // Wildcat Lake
            return true;
        default:
            return false;
    }
}

// PKG_C8/C9/C10 residency MSRs (0x630..0x632) are documented for ULT/ULX
// (mobile) packages. Reading them on desktop SKUs is at best undefined and at
// worst #GP, so they are only whitelisted for mobile-only CPUID models.
// Desktop-only and mixed desktop/mobile models (0x9E, 0xA5, 0xA7) must not
// probe them; the UI then simply hides those states.
bool pkgDeepCStatesAllowed(uint32_t model)
{
    switch (model) {
        case 0x8E:                              // KBL-U/Y, KBL-R, WHL-U
        case 0xA6:                              // CML-U
        case 0x7D:                              // ICL-U/Y
        case 0x8C:                              // TGL-U
        case 0x8D:                              // TGL-H
        case 0x9A:                              // ADL mobile
        case 0xBA:                              // RPL mobile
        case 0xBE:                              // ADL/RPL-N
        case 0xAA: case 0xAC:                   // MTL mobile
        case 0xBD:                              // LNL mobile
        case 0xC5:                              // ARL mobile
        case 0xCC: case 0xD5:                   // PTL / WCL mobile
            return true;
        default:
            return false;
    }
}

// CPUID.06H:EAX[7] = Hardware P-States (HWP). MSR_HWP_REQUEST (0x774) only
// exists when HWP is implemented; reading it otherwise would #GP.
bool hasHwp()
{
    static int cached = -1;
    if (cached >= 0) return cached != 0;
    uint32_t r[4] = {0, 0, 0, 0};
    cpuidRaw(0, r);
    if (r[0] < 6) { cached = 0; return false; }
    cpuidRaw(6, r);
    cached = ((r[0] >> 7) & 1u) ? 1 : 0;
    return cached != 0;
}

bool isReadableMSR(uint32_t msr, bool pmcArmed)
{
    // rdmsr64() on a non-existent MSR raises #GP and panics the kernel. Only
    // CPU generations we have verified in Intel PCM may be read at all; a new
    // CPUID must be added to BOTH src/cpu_db.cpp and isClientModel() first.
    if (!isClientModel(hostCpuModel())) {
#ifdef IPM_KEXT_ALLOW_ALL_READS
        return true; // debug only: may panic on unsupported MSRs / CPUs
#else
        return false;
#endif
    }
    switch (msr) {
        // architectural / generic
        case 0x010: // TSC
        case 0x0E2: // PKG_CST_CONFIG_CONTROL
        case 0x0E7: // MPERF
        case 0x0E8: // APERF
        case 0x198: // IA32_PERF_STATUS
        case 0x199: // IA32_PERF_CTL
        case 0x19C: // IA32_THERM_STATUS
        case 0x1A2: // TEMPERATURE_TARGET
        case 0x1AD: // TURBO_RATIO_LIMIT
        case 0x1B1: // PACKAGE_THERM_STATUS
        // C-state residency. Same layout PCM cpucounters.cpp uses
        // (pkg: 0x60D/0x3F8/0x3F9/0x3FA, core: 0x3FC/0x3FD/0x3FE, plus the
        // deep package states 0x630..0x632, which are mobile-only and are
        // gated by pkgDeepCStatesAllowed() below to keep desktop SKUs safe).
        case 0x3F8: case 0x3F9: case 0x3FA:
        case 0x3FC: case 0x3FD: case 0x3FE:
        case 0x60D:
            return true;
        case 0x630: case 0x631: case 0x632:
            return pkgDeepCStatesAllowed(hostCpuModel());
        // RAPL package / core / graphics / platform domains. Intel PCM's
        // initRAPLTPMI() is server-only, so client energy counters stay on MSRs.
        case 0x606: // RAPL_POWER_UNIT
        case 0x610: // PKG_POWER_LIMIT
        case 0x611: // PKG_ENERGY_STATUS
        case 0x614: // PKG_POWER_INFO
        case 0x639: // PP0_ENERGY_STATUS (cores)
        case 0x641: // PP1_ENERGY_STATUS (graphics/uncore)
        case 0x64D: // SYS/PLATFORM_ENERGY_STATUS
        case 0x64F: // CORE_PERF_LIMIT_REASONS
            return true;
        case 0x774: // HWP_REQUEST -- only when CPUID.06H:EAX[7] says HWP exists
            return hasHwp();
        // PMC (performance monitoring counters) used for IPC. Gated by the
        // explicit arm/disarm selector so idle machines never have counters
        // reprogrammed behind the OS's back.
        case 0x345: // IA32_PERF_CAPABILITIES (harmless capability probe)
            return true;
        case 0x309: // IA32_FIXED_CTR0  INST_RETIRED.ANY
        case 0x30A: // IA32_FIXED_CTR1  CPU_CLK_UNHALTED.CORE
        case 0x38E: // IA32_PERF_GLOBAL_STATUS
            return pmcArmed;
        // DRAM RAPL exists only on server/HEDT parts. PCM's
        // dramEnergyMetricsAvailable() lists no client model, so keep these
        // out of the whitelist entirely; the UI reports the domain as N/A.
        case 0x618: case 0x619: case 0x61B: case 0x61C:
            return false;
        default:
#ifdef IPM_KEXT_ALLOW_ALL_READS
            return true; // debug only: may panic on unsupported MSRs
#else
            return false;
#endif
    }
}

bool isWritableMSR(uint32_t msr, bool pmcArmed)
{
    if (!isClientModel(hostCpuModel())) return false;
    switch (msr) {
        case 0x610: // PKG_POWER_LIMIT (PL1 / PL2)
        case 0x199: // IA32_PERF_CTL
            return true;
        case 0x774: // HWP_REQUEST (Energy Performance Preference)
            return hasHwp();
        // PMC programming registers. Only writable while an administrator
        // client explicitly armed IPC sampling for this connection; PMI is
        // never enabled, so no interrupt storms are possible.
        case 0x38D: // IA32_FIXED_CTR_CTRL
        case 0x38F: // IA32_PERF_GLOBAL_CTRL (enable bits 32/33 only)
        case 0x390: // IA32_PERF_GLOBAL_OVF_CTRL (overflow status clear)
            return pmcArmed;
        default:
            return false;
    }
}

} // namespace

bool IntelPowerMSRUserClient::initWithTask(task_t owningTask, void *securityToken,
                                          UInt32 type, OSDictionary *properties)
{
    if (!IOUserClient::initWithTask(owningTask, securityToken, type, properties)) return false;

    // IOUserClient::clientHasPrivilege is static, so the privilege check has to
    // be done here. In xnu, is_io_service_open_extended() passes
    // (void *)owningTask as securityID; older paths may pass NULL, in which
    // case current_task() is the right fallback.
    void *token = securityToken ? securityToken : static_cast<void *>(owningTask);
    fAdminClient = IOUserClient::clientHasPrivilege(token, kIOClientPrivilegeAdministrator)
                   == kIOReturnSuccess;
#ifdef IPM_KEXT_ROOT_ONLY
    if (!fAdminClient) {
        IOLog("IntelPowerMSR: rejected non-root user client\n");
        return false;
    }
#endif
    if (!isIntelCPU()) {
        IOLog("IntelPowerMSR: refusing to run on a non-Intel CPU\n");
        return false;
    }
    fOwningTask = owningTask;
    IOLog("IntelPowerMSR: %s client attached (model 0x%x)\n",
          fAdminClient ? "root" : "user", hostCpuModel());
    return true;
}

IOReturn IntelPowerMSRUserClient::externalMethod(uint32_t selector,
                                                 IOExternalMethodArguments *arguments,
                                                 IOExternalMethodDispatch *dispatch,
                                                 OSObject *target, void *reference)
{
    (void)dispatch; (void)target; (void)reference;
    if (!arguments) return kIOReturnBadArgument;

    switch (selector) {
        case kIPMSelectorReadMSR: {
            if (arguments->scalarInputCount < 1 || arguments->scalarOutputCount < 2 ||
                !arguments->scalarInput || !arguments->scalarOutput)
                return kIOReturnBadArgument;
            const uint32_t msr = static_cast<uint32_t>(arguments->scalarInput[0]);
            if (!isReadableMSR(msr, fPmcArmed)) return kIOReturnUnsupported;
            const uint64_t value = rdmsr64(msr);
            arguments->scalarOutput[0] = value & 0xFFFFFFFFULL;
            arguments->scalarOutput[1] = value >> 32;
            return kIOReturnSuccess;
        }
        case kIPMSelectorWriteMSR: {
            // Only an administrator may change PL1/PL2/HWP. The app still shows
            // the control plane, but a non-root instance gets a clear refusal
            // instead of silently doing nothing.
            if (!fAdminClient) return kIOReturnNotPrivileged;
            if (arguments->scalarInputCount < 3 || !arguments->scalarInput)
                return kIOReturnBadArgument;
            const uint32_t msr = static_cast<uint32_t>(arguments->scalarInput[0]);
            if (!isWritableMSR(msr, fPmcArmed)) return kIOReturnUnsupported;
            const uint64_t value = (arguments->scalarInput[1] & 0xFFFFFFFFULL) |
                                   ((arguments->scalarInput[2] & 0xFFFFFFFFULL) << 32);
            wrmsr64(msr, value);
            return kIOReturnSuccess;
        }
        case kIPMSelectorProbe: {
            if (arguments->scalarOutputCount < 2 || !arguments->scalarOutput)
                return kIOReturnBadArgument;
            arguments->scalarOutput[0] = IPM_KEXT_VERSION;
            arguments->scalarOutput[1] = 0; // user space uses its own topology
            return kIOReturnSuccess;
        }
        case kIPMSelectorPmcArm: {
            // Arming reprograms the two architectural fixed counters (enable
            // bits only, no PMI, previous GLOBAL_CTRL preserved and restored
            // on disarm). This is read-only telemetry with no power-management
            // impact, so it is allowed for any client of this user client —
            // unlike MSR writes, which stay admin-only. The caller binds
            // thread affinity so this executes on the intended core.
            if (arguments->scalarInputCount < 1 || !arguments->scalarInput)
                return kIOReturnBadArgument;
            const bool arm = arguments->scalarInput[0] != 0;
            uint64_t prev = 0;
            if (arm) {
                const IOReturn rc = pmcSet(true, &prev);
                if (rc != kIOReturnSuccess) return rc;
                fPmcArmed = true;
            } else {
                // If the caller passes the previous GLOBAL_CTRL value, restore
                // it exactly; otherwise just clear the fixed-counter enables.
                if (arguments->scalarInputCount >= 3) {
                    const uint64_t saved =
                        (arguments->scalarInput[1] & 0xFFFFFFFFULL) |
                        ((arguments->scalarInput[2] & 0xFFFFFFFFULL) << 32);
                    wrmsr64(0x38F, saved);
                } else {
                    const IOReturn rc = pmcSet(false, &prev);
                    if (rc != kIOReturnSuccess) return rc;
                }
                fPmcArmed = false;
            }
            if (arguments->scalarOutput && arguments->scalarOutputCount >= 2) {
                arguments->scalarOutput[0] = prev & 0xFFFFFFFFULL;
                arguments->scalarOutput[1] = prev >> 32;
            }
            return kIOReturnSuccess;
        }
        default:
            return kIOReturnUnsupported;
    }
}

IOReturn IntelPowerMSRUserClient::pmcSet(bool arm, uint64_t *outPrev)
{
    // PMU capability check without touching any MSR: CPUID leaf 0x0A gives
    // the architectural PMU version (EAX[7:0]) and the number of fixed
    // counters (EDX[4:0]). Skylake..Panther Lake all report >= 3.
    uint32_t r[4] = {0, 0, 0, 0};
    cpuidRaw(0x0A, r);
    const uint32_t pmuVersion = r[0] & 0xFFu;
    const uint32_t fixedCtrs  = r[3] & 0x1Fu;
    if (pmuVersion < 1 || fixedCtrs < 2) return kIOReturnUnsupported;

    if (arm) {
        const uint64_t prevGlobalCtrl = rdmsr64(0x38F);
        if (outPrev) *outPrev = prevGlobalCtrl;
        // FIXED_CTR_CTRL: enable fixed ctr0 (INST_RETIRED.ANY) and ctr1
        // (CPU_CLK_UNHALTED.CORE), any-thread, PMI disabled => 0b0011_0011.
        wrmsr64(0x38D, 0x33ULL);
        // Enable both fixed counters in GLOBAL_CTRL (bits 32/33), preserving
        // whatever the OS (e.g. kperf) had programmed for other counters.
        wrmsr64(0x38F, prevGlobalCtrl | (1ULL << 32) | (1ULL << 33));
        // Clear any stale overflow flags for the two fixed counters.
        wrmsr64(0x390, (1ULL << 32) | (1ULL << 33));
    } else {
        const uint64_t prevGlobalCtrl = rdmsr64(0x38F);
        if (outPrev) *outPrev = prevGlobalCtrl;
        wrmsr64(0x38F, prevGlobalCtrl & ~((1ULL << 32) | (1ULL << 33)));
    }
    return kIOReturnSuccess;
}

IOReturn IntelPowerMSRUserClient::clientClose(void)
{
    fOwningTask = nullptr;
    return IOUserClient::clientClose();
}
