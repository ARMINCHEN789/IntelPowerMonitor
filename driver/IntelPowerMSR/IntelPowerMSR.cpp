// SPDX-License-Identifier: BSD-3-Clause
#include "IntelPowerMSR.hpp"
#include "ipm_kext_abi.h"

#include <IOKit/IOLib.h>

OSDefineMetaClassAndStructors(IntelPowerMSR, IOService)

bool IntelPowerMSR::start(IOService *provider)
{
    if (!IOService::start(provider)) return false;
    IOLog("IntelPowerMSR 0.1.0: MSR telemetry service started (ABI 0x%x)\n",
          IPM_KEXT_VERSION);
    registerService();
    return true;
}

void IntelPowerMSR::stop(IOService *provider)
{
    IOLog("IntelPowerMSR: service stopped\n");
    IOService::stop(provider);
}
