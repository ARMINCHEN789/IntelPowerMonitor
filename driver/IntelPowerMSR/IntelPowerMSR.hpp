// SPDX-License-Identifier: BSD-3-Clause
// IntelPowerMSR - IOKit service exposing a controlled MSR read/write user client.
#ifndef INTELPOWERMSR_HPP
#define INTELPOWERMSR_HPP

#include <IOKit/IOService.h>

class IntelPowerMSR : public IOService
{
    OSDeclareDefaultStructors(IntelPowerMSR)

public:
    virtual bool start(IOService *provider) APPLE_KEXT_OVERRIDE;
    virtual void stop(IOService *provider) APPLE_KEXT_OVERRIDE;
};

#endif // INTELPOWERMSR_HPP
