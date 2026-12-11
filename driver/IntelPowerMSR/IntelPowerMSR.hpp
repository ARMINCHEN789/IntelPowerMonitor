// SPDX-License-Identifier: BSD-3-Clause
// IntelPowerMSR - IOKit service exposing a controlled MSR read/write user client.
//
// Since 0.2.0 the service also publishes the sysctl
//   debug.intelpower.sensors  ->  "tctl=<m°C> pkg_mw=<mW>"
// with the exact format ROG Control Center already parses (previously served
// by the separate IntelPower.kext). The handler samples RAPL package energy
// and thermal status on demand -- no kernel polling thread. Only one of the
// two kexts may be loaded at a time: both register the same sysctl name.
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
