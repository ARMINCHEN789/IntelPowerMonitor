// SPDX-License-Identifier: BSD-3-Clause
// macOS user-space client for IntelPowerMSR.kext.
#include "backend.h"
#include "../driver/IntelPowerMSR/ipm_kext_abi.h"

#include <IOKit/IOKitLib.h>
#include <mach/mach.h>
#include <unistd.h>
#include <cstdio>
#include <cstring>

namespace ipm {

namespace {
// kIOMainPortDefault is a const (not a macro) on macOS 12+, so an #ifndef
// test does not see it. MACH_PORT_NULL (0) is the master/main port value on
// both old and new SDKs and avoids the deprecated kIOMasterPortDefault alias.
#ifndef kIOMainPortDefault
#define kIOMainPortDefault 0
#endif

class KextAccess : public MsrAccess {
public:
    KextAccess() = default;
    ~KextAccess() override
    {
        if (connect_) IOServiceClose(connect_);
        if (service_) IOObjectRelease(service_);
    }

    bool open(std::string *err) override
    {
        CFDictionaryRef matching = IOServiceMatching(IPM_KEXT_SERVICE_CLASS);
        if (!matching) {
            setErrorCode(IPM_ERR_KEXT_NOT_LOADED);
            fail(err, "IOServiceMatching failed");
            return false;
        }
        service_ = IOServiceGetMatchingService(kIOMainPortDefault, matching);
        if (!service_) {
            setErrorCode(IPM_ERR_KEXT_NOT_LOADED);
            fail(err, "IntelPowerMSR.kext is not loaded. Install it with "
                      "scripts/install.sh (root) and check kextstat / kmutil showloaded.");
            return false;
        }
        kern_return_t kr = IOServiceOpen(service_, mach_task_self(), 0, &connect_);
        if (kr != kIOReturnSuccess) {
            // The user client rejects non-root callers, so a permission-ish
            // failure while not running as root is the "just needs sudo" case
            // the UI turns into an administrator relaunch offer.
            const bool permission = (geteuid() != 0)
                || kr == kIOReturnNotPrivileged
                || kr == kIOReturnNotPermitted;
            setErrorCode(permission ? IPM_ERR_KEXT_PERMISSION : IPM_ERR_KEXT_PROBE);
            char buf[256];
            std::snprintf(buf, sizeof(buf),
                          "IOServiceOpen failed: 0x%x (%s). The user client requires "
                          "root privileges; run the CLI with sudo or use the PCM backend.",
                          kr, mach_error_string(kr));
            fail(err, buf);
            return false;
        }
        uint64_t out[2] = {0, 0};
        uint32_t outCount = 2;
        kr = IOConnectCallScalarMethod(connect_, kIPMSelectorProbe, nullptr, 0, out, &outCount);
        if (kr != kIOReturnSuccess) {
            setErrorCode(IPM_ERR_KEXT_PROBE);
            char buf[192];
            std::snprintf(buf, sizeof(buf), "driver probe failed: 0x%x (%s)", kr, mach_error_string(kr));
            fail(err, buf);
            return false;
        }
        if (out[0] != IPM_KEXT_VERSION) {
            setErrorCode(IPM_ERR_KEXT_ABI);
            char buf[192];
            std::snprintf(buf, sizeof(buf),
                          "kext ABI mismatch: driver 0x%llx, library 0x%x. Reinstall the kext.",
                          (unsigned long long)out[0], IPM_KEXT_VERSION);
            fail(err, buf);
            return false;
        }
        logical_ = out[1] > 0 ? uint32_t(out[1]) : 1;
        snprintf(statusBuf_, sizeof(statusBuf_), "IntelPowerMSR.kext ABI 0x%x, root=%s",
                 IPM_KEXT_VERSION, geteuid() == 0 ? "yes" : "no");
        setErrorCode(IPM_ERR_NONE);
        return true;
    }

    bool read(uint32_t core, uint32_t msrAddr, uint64_t *out) override
    {
        (void)core; // package-scoped MSRs are identical on every core; the
                    // sampler binds the calling thread for per-core registers.
        if (!connect_ || !out) return false;
        uint64_t in[1] = {msrAddr};
        uint64_t vals[2] = {0, 0};
        uint32_t outCount = 2;
        const kern_return_t kr = IOConnectCallScalarMethod(
            connect_, kIPMSelectorReadMSR, in, 1, vals, &outCount);
        if (kr != kIOReturnSuccess || outCount < 2) return false;
        *out = (vals[1] << 32) | vals[0];
        return true;
    }

    bool write(uint32_t core, uint32_t msrAddr, uint64_t value) override
    {
        (void)core;
        if (!connect_) return false;
        uint64_t in[3] = {msrAddr, value & 0xFFFFFFFFu, value >> 32};
        uint32_t outCount = 0;
        const kern_return_t kr = IOConnectCallScalarMethod(
            connect_, kIPMSelectorWriteMSR, in, 3, nullptr, &outCount);
        return kr == kIOReturnSuccess;
    }

    // Arm/disarm the architectural fixed counters on the calling logical
    // CPU. The sampler binds thread affinity before calling, so the kext's
    // rdmsr64/wrmsr64 execute on the intended core. On disarm the caller
    // passes back the previous GLOBAL_CTRL we returned while arming, so the
    // OS's original PMU programming (if any) is restored exactly.
    bool pmcControl(bool arm, uint64_t *prevGlobalCtrl) override
    {
        if (!connect_) return false;
        uint64_t in[3];
        uint32_t inCount;
        if (arm) {
            in[0] = 1;
            inCount = 1;
        } else if (prevGlobalCtrl) {
            in[0] = 0;
            in[1] = *prevGlobalCtrl & 0xFFFFFFFFu;
            in[2] = *prevGlobalCtrl >> 32;
            inCount = 3;
        } else {
            in[0] = 0;
            inCount = 1;
        }
        uint64_t out[2] = {0, 0};
        uint32_t outCount = 2;
        const kern_return_t kr = IOConnectCallScalarMethod(
            connect_, kIPMSelectorPmcArm, in, inCount, out, &outCount);
        if (kr != kIOReturnSuccess || outCount < 2) return false;
        if (prevGlobalCtrl) *prevGlobalCtrl = (out[1] << 32) | out[0];
        return true;
    }

    uint32_t coreCount() const override { return logical_; }
    const char *name() const override { return statusBuf_; }
    bool isRealHardware() const override { return true; }

private:
    static void fail(std::string *err, const char *msg)
    {
        if (err) *err = msg;
    }
    io_service_t service_ = 0;
    io_connect_t connect_ = 0;
    uint32_t logical_ = 1;
    char statusBuf_[160] = "IntelPowerMSR.kext";
};
} // namespace

MsrAccess *createKextAccess() { return new KextAccess(); }

} // namespace ipm
