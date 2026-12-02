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
};

#endif // INTELPOWERMSRUSERCLIENT_HPP
