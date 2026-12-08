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

// Intel client models covered by this project (12th Gen -> Panther Lake / WCL).
// Keep in sync with src/cpu_db.cpp. Intel PCM 202604 cpucounters.h defines
// ADL/RPL/MTL/LNL/ARL/PTL/WCL; 0x9A/0xBF/0xBE/0xAC/0xC6 are folded aliases.
bool isClientModel(uint32_t model)
{
    switch (model) {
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

bool isReadableMSR(uint32_t msr)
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
        // C-state residency. Exact layout for ADL/RPL/MTL/LNL/ARL/PTL/WCL as
        // used by PCM cpucounters.cpp (pkg: 0x60D/0x3F8/0x3F9/0x3FA/0x630..632,
        // core: 0x3FC/0x3FD/0x3FE).
        case 0x3F8: case 0x3F9: case 0x3FA:
        case 0x3FC: case 0x3FD: case 0x3FE:
        case 0x60D: case 0x630: case 0x631: case 0x632:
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

bool isWritableMSR(uint32_t msr)
{
    if (!isClientModel(hostCpuModel())) return false;
    switch (msr) {
        case 0x610: // PKG_POWER_LIMIT (PL1 / PL2)
        case 0x199: // IA32_PERF_CTL
            return true;
        case 0x774: // HWP_REQUEST (Energy Performance Preference)
            return hasHwp();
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
            if (!isReadableMSR(msr)) return kIOReturnUnsupported;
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
            if (!isWritableMSR(msr)) return kIOReturnUnsupported;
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
        default:
            return kIOReturnUnsupported;
    }
}

IOReturn IntelPowerMSRUserClient::clientClose(void)
{
    fOwningTask = nullptr;
    return IOUserClient::clientClose();
}
