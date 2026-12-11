// SPDX-License-Identifier: BSD-3-Clause
// Shared ABI between IntelPowerMSR.kext and the user-space library.
// Keep this file in sync on both sides; selectors are part of the contract.
#ifndef IPM_KEXT_ABI_H
#define IPM_KEXT_ABI_H

#define IPM_KEXT_SERVICE_CLASS      "IntelPowerMSR"
#define IPM_KEXT_USERCLIENT_CLASS   "IntelPowerMSRUserClient"
#define IPM_KEXT_PROVIDER_CLASS     "IOResources"
#define IPM_KEXT_BUNDLE_ID          "cn.aming.driver.IntelPowerMSR"
#define IPM_KEXT_VERSION            0x00020000u  // 0.2.0

// IOUserClient selectors (IOConnectCallScalarMethod)
enum {
    kIPMSelectorReadMSR = 0,
    //  input  scalarInput[0] = MSR address
    //  output scalarOutput[0] = low  32 bits
    //         scalarOutput[1] = high 32 bits
    kIPMSelectorWriteMSR = 1,
    //  input  scalarInput[0] = MSR address
    //         scalarInput[1] = low  32 bits
    //         scalarInput[2] = high 32 bits
    kIPMSelectorProbe = 2,
    //  output scalarOutput[0] = driver ABI version
    //         scalarOutput[1] = kernel-reported logical CPU count
    kIPMSelectorPmcArm = 3,
    //  input  scalarInput[0] = 1 arm / 0 disarm (calling logical CPU)
    //         scalarInput[1..2] (disarm only, optional) previous
    //                             IA32_PERF_GLOBAL_CTRL low/high to restore
    //  output scalarOutput[0] = low  32 bits of previous GLOBAL_CTRL
    //         scalarOutput[1] = high 32 bits of previous GLOBAL_CTRL
    kIPMSelectorCount = 4
};

#endif // IPM_KEXT_ABI_H
