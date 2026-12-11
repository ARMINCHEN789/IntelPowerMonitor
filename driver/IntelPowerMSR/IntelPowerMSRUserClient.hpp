// SPDX-License-Identifier: BSD-3-Clause
#ifndef INTELPOWERMSRUSERCLIENT_HPP
#define INTELPOWERMSRUSERCLIENT_HPP

#include <IOKit/IOUserClient.h>

class IntelPowerMSRUserClient : public IOUserClient
{
    OSDeclareDefaultStructors(IntelPowerMSRUserClient)

public:
    virtual bool initWithTask(task_t owningTask, void *securityToken,
                              UInt32 type, OSDictionary *properties) APPLE_KEXT_OVERRIDE;
    virtual IOReturn externalMethod(uint32_t selector,
                                    IOExternalMethodArguments *arguments,
                                    IOExternalMethodDispatch *dispatch,
                                    OSObject *target, void *reference) APPLE_KEXT_OVERRIDE;
    virtual IOReturn clientClose(void) APPLE_KEXT_OVERRIDE;

private:
    task_t fOwningTask = nullptr;
    // True when the client attached with administrator privileges. Reads are
    // allowed for any user; MSR writes are not, so a driver loaded from the
    // bootloader (OpenCore) can serve a normal user-space app without a sudo
    // relaunch while still refusing to change PL1/PL2/HWP unprivileged.
    bool fAdminClient = false;
    // IPC sampling arming. While true, the fixed performance counters
    // (INST_RETIRED.ANY / CPU_CLK_UNHALTED.CORE) and their control registers
    // may be programmed/read on the calling logical CPU. PMI is never
    // enabled, so no kernel interrupt path is involved.
    bool fPmcArmed = false;

    // Arm/disarm PMC sampling on the calling logical CPU. Verifies the PMU
    // via CPUID leaf 0x0A (version >= 1, at least two fixed counters) before
    // touching any register. Returns the previous IA32_PERF_GLOBAL_CTRL in
    // *outPrev so user space can restore the OS's original programming.
    IOReturn pmcSet(bool arm, uint64_t *outPrev);
};

#endif // INTELPOWERMSRUSERCLIENT_HPP
