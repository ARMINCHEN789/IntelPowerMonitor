// SPDX-License-Identifier: BSD-3-Clause
#include "backend.h"

#include <algorithm>
#include <cstring>
#include <cstdint>

#ifdef __APPLE__
#include <sys/sysctl.h>
#endif

namespace ipm {

RaplUnits decodeRaplUnits(uint64_t raw, bool microJouleVariant)
{
    RaplUnits u;
    u.powerUnitBits  = static_cast<uint32_t>(extractBits(raw, 0, 3));
    u.energyUnitBits = static_cast<uint32_t>(extractBits(raw, 8, 12));
    u.timeUnitBits   = static_cast<uint32_t>(extractBits(raw, 16, 19));
    u.wattsPerUnit   = 1.0 / double(uint64_t(1) << u.powerUnitBits);
    u.secondsPerUnit = 1.0 / double(uint64_t(1) << u.timeUnitBits);
    if (microJouleVariant) {
        // Cherry Trail / Bay Trail: 2^ESU microJoules per unit
        u.joulesPerUnit = double(uint64_t(1) << u.energyUnitBits) / 1e6;
    } else {
        // Modern Intel: 1 / 2^ESU Joules per unit (PCM initEnergyMonitoring)
        u.joulesPerUnit = 1.0 / double(uint64_t(1) << u.energyUnitBits);
    }
    return u;
}

uint64_t WrapExtender::push(uint32_t raw)
{
    if (!initialized_) {
        last_ = raw;
        total_ = raw;
        initialized_ = true;
        return total_;
    }
    const uint32_t delta = (raw >= last_)
        ? (raw - last_)
        : (0xFFFFFFFFu - last_) + raw + 1u;
    total_ += delta;
    last_ = raw;
    return total_;
}

HostInfo probeHost()
{
    HostInfo h;
    uint32_t r[4] = {0, 0, 0, 0};

    cpuidRaw(msr::CPUID_BASIC, 0, r);
    const uint32_t maxLeaf = r[0];
    uint32_t ext[4] = {0, 0, 0, 0};
    cpuidRaw(0x80000000u, 0, ext);
    const uint32_t maxExtLeaf = ext[0];

    // brand string (48 bytes across leaves 0x80000002..04)
    if (maxExtLeaf >= msr::CPUID_BRAND_3) {
        char brand[49] = {0};
        for (uint32_t i = 0; i < 3; ++i) {
            cpuidRaw(msr::CPUID_BRAND_1 + i, 0, r);
            std::memcpy(brand + i * 16, r, 16);
        }
        brand[48] = '\0';
        // trim leading spaces
        const char *p = brand;
        while (*p == ' ') ++p;
        h.brand = p;
    }
    if (h.brand.empty()) h.brand = "Intel(R) CPU (brand unavailable)";

    cpuidRaw(msr::CPUID_VERSION, 0, r);
    uint32_t family = static_cast<uint32_t>(extractBits(r[0], 8, 11));
    const uint32_t extFamily = static_cast<uint32_t>(extractBits(r[0], 20, 27));
    if (family == 0x0F) family += extFamily;
    h.family = family;
    h.model = static_cast<uint32_t>(extractBits(r[0], 4, 7)) |
              (static_cast<uint32_t>(extractBits(r[0], 16, 19)) << 4);
    h.stepping = static_cast<uint32_t>(extractBits(r[0], 0, 3));

    if (maxLeaf >= 0x07) {
        cpuidRaw(0x07, 0, r);
        h.hybrid = (extractBits(r[3], 15, 15) != 0); // CPUID.07H:EDX[15] Hybrid Part
    }
    if (maxLeaf >= msr::CPUID_NOMINAL_FREQ) {
        cpuidRaw(msr::CPUID_NOMINAL_FREQ, 0, r);
        h.nominalMHz = static_cast<uint32_t>(extractBits(r[0], 0, 15));
    }
    if (maxLeaf >= 0x15) {
        cpuidRaw(0x15, 0, r);
        if (r[2] != 0 && r[0] != 0) {
            h.tscHz = uint64_t(r[2]) * uint64_t(r[1]) / uint64_t(r[0]);
        }
    }
    if (h.tscHz == 0) h.tscHz = uint64_t(std::max<uint32_t>(h.nominalMHz, 100)) * 1000000ull;

#ifdef __APPLE__
    auto sysctlU32 = [](const char *name, uint32_t fallback) -> uint32_t {
        uint32_t v = 0;
        size_t len = sizeof(v);
        if (sysctlbyname(name, &v, &len, nullptr, 0) == 0 && len == sizeof(v)) return v;
        return fallback;
    };
    h.logicalCpus = sysctlU32("hw.logicalcpu", 1);
    h.physicalCores = sysctlU32("hw.physicalcpu", h.logicalCpus);
#else
    h.logicalCpus = 1;
    h.physicalCores = 1;
#endif

    h.entry = findCpu(h.family, h.model, h.stepping);
    h.tableKnown = (h.entry != nullptr);
    if (!h.entry) h.entry = genericCpu();
    if (h.entry->flags & CPU_FLAG_HYBRID) h.hybrid = true;

    return h;
}

} // namespace ipm
