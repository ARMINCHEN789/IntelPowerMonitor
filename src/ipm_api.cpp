// SPDX-License-Identifier: BSD-3-Clause
// Public C ABI implementation.
#include "ipm.h"
#include "backend.h"
#include "sampler.h"
#include "cpu_models.h"

#include <unistd.h>
#include <cstdio>
#include <cstring>
#include <atomic>
#include <sstream>
#include <string>

namespace ipm {

static std::atomic<int> gErrorCode{IPM_ERR_UNKNOWN};

void setErrorCode(int code) { gErrorCode.store(code); }
int lastErrorCode() { return gErrorCode.load(); }

class MsrSource : public SampleSource {
public:
    explicit MsrSource(MsrAccess *access) : sampler_(access) {}
    bool open(std::string *err) override { return sampler_.open(err); }
    bool sample(ipm_sample *out, std::string *err) override { return sampler_.sample(out, err); }
    void fillInfo(ipm_cpu_info *info) override { sampler_.fillInfo(info); }
    const char *name() const override { return sampler_.name(); }
    void setInterval(uint32_t ms) override { sampler_.setInterval(ms); }
    bool allowWrites(bool allow) override { return sampler_.allowWrites(allow); }
    bool writePl1(double w, std::string *err) override { return sampler_.writePl1(w, err); }
    bool writePl2(double w, std::string *err) override { return sampler_.writePl2(w, err); }
    bool writeHwpEpp(uint32_t e, std::string *err) override { return sampler_.writeHwpEpp(e, err); }
private:
    MsrSampler sampler_;
};

SampleSource *createMsrSource(MsrAccess *access) { return new MsrSource(access); }

} // namespace ipm

namespace {

struct IpmHandle {
    ipm::SampleSource *source = nullptr;
    std::string error;
    std::string statusNote;
    int kind = IPM_BACKEND_AUTO; // backend actually serving samples
};

std::string gLastCreateError = "no error";

// A refused MSR write has no error string from the driver: the user client only
// returns kIOReturnNotPrivileged. Classify it here so the UI can say "needs an
// administrator" instead of showing an empty message.
void noteWriteFailure(IpmHandle *h, const std::string &err)
{
    const bool root = geteuid() == 0;
    h->error = err.empty()
        ? (root ? std::string("MSR write failed") : std::string("MSR write requires administrator privileges"))
        : err;
    ipm::setErrorCode(root ? IPM_ERR_SAMPLE_FAILED : IPM_ERR_KEXT_PERMISSION);
}

std::string jsonEscape(const std::string &s)
{
    std::string out;
    for (char c : s) {
        switch (c) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            default: out += c;
        }
    }
    return out;
}

bool openOrDelete(ipm::SampleSource *s, std::string *err, ipm::SampleSource **out)
{
    std::string e;
    if (s->open(&e)) { *out = s; return true; }
    *err = e;
    delete s;
    *out = nullptr;
    return false;
}

} // namespace

extern "C" {

ipm_handle ipm_create(int backend, const char *endpoint)
{
    auto *h = new IpmHandle();
    const std::string ep = endpoint ? endpoint : "";
    ipm::setErrorCode(IPM_ERR_UNKNOWN);

    auto makeKext = []() -> ipm::SampleSource * {
        return ipm::createMsrSource(ipm::createKextAccess());
    };
    auto makePcm = [&]() -> ipm::SampleSource * {
        return ipm::createPcmSource(ep);
    };
    auto makeDemo = []() -> ipm::SampleSource * {
        return ipm::createMsrSource(ipm::createDemoAccess());
    };

    if (backend == IPM_BACKEND_KEXT || backend == IPM_BACKEND_PCM ||
        backend == IPM_BACKEND_DEMO) {
        ipm::SampleSource *s = (backend == IPM_BACKEND_KEXT) ? makeKext()
                             : (backend == IPM_BACKEND_PCM)  ? makePcm()
                                                             : makeDemo();
        std::string err;
        if (!openOrDelete(s, &err, &h->source)) {
            h->error = err;
            gLastCreateError = err;
            delete h;
            return nullptr;
        }
        h->kind = backend;
        ipm::setErrorCode(IPM_ERR_NONE);
        return h;
    }

    // AUTO: real hardware only. A simulated stream is never substituted
    // silently: if neither the kext nor a PCM server is reachable, creation
    // fails so the UI can explain how to get real data or let the user pick
    // the simulated backend explicitly.
    std::string err;
    int kextCode = IPM_ERR_UNKNOWN;
    if (!openOrDelete(makeKext(), &err, &h->source)) {
        kextCode = ipm::lastErrorCode();
        h->statusNote = "kext: " + err;
    } else {
        h->kind = IPM_BACKEND_KEXT;
    }
    if (!h->source && !openOrDelete(makePcm(), &err, &h->source)) {
        h->statusNote += " | pcm: " + err;
    } else if (h->source && h->kind == IPM_BACKEND_AUTO) {
        h->kind = IPM_BACKEND_PCM;
    }
    if (!h->source) {
        h->error = h->statusNote;
        gLastCreateError = h->statusNote;
        // The kext reason is the actionable one: "not loaded" means reinstall,
        // "permission" means the UI should offer an administrator relaunch.
        ipm::setErrorCode(kextCode != IPM_ERR_UNKNOWN && kextCode != IPM_ERR_NONE
                              ? kextCode : IPM_ERR_NO_REAL_SOURCE);
        delete h;
        return nullptr;
    }
    if (!h->statusNote.empty()) h->error = h->statusNote;
    ipm::setErrorCode(IPM_ERR_NONE);
    return h;
}

void ipm_destroy(ipm_handle handle)
{
    auto *h = static_cast<IpmHandle *>(handle);
    delete h->source;
    delete h;
}

int ipm_get_cpu_info(ipm_handle handle, ipm_cpu_info *out)
{
    auto *h = static_cast<IpmHandle *>(handle);
    if (!h || !h->source || !out) return -1;
    std::memset(out, 0, sizeof(ipm_cpu_info));
    h->source->fillInfo(out);
    // In AUTO mode surface the fallback chain (why real MSR access was not used).
    if (!h->statusNote.empty()) out->status = h->statusNote.c_str();
    return 0;
}

int ipm_probe_cpu_info(ipm_cpu_info *out)
{
    if (!out) return -1;
    std::memset(out, 0, sizeof(ipm_cpu_info));
    // No MSR is read here: the sampler's identity probe is CPUID + sysctl, so a
    // synthetic access object is enough and nothing has to be opened.
    static std::string brand; // keeps the brand string alive after the sampler dies
    ipm::SampleSource *s = ipm::createMsrSource(ipm::createDemoAccess());
    if (!s) return -1;
    s->fillInfo(out);
    brand = out->brand ? out->brand : "";
    delete s;
    out->brand = brand.c_str();
    out->backend = "";
    out->status = "";
    return brand.empty() ? -1 : 0;
}

int ipm_read_sample(ipm_handle handle, ipm_sample *out)
{
    auto *h = static_cast<IpmHandle *>(handle);
    if (!h || !h->source) return -1;
    std::string err;
    if (!h->source->sample(out, &err)) {
        h->error = err;
        ipm::setErrorCode(IPM_ERR_SAMPLE_FAILED);
        return -1;
    }
    ipm::setErrorCode(IPM_ERR_NONE);
    return 0;
}

int ipm_set_interval_ms(ipm_handle handle, uint32_t ms)
{
    auto *h = static_cast<IpmHandle *>(handle);
    if (!h || !h->source || ms == 0) return -1;
    h->source->setInterval(ms);
    return 0;
}

const char *ipm_last_error(ipm_handle handle)
{
    auto *h = static_cast<IpmHandle *>(handle);
    if (!h) return gLastCreateError.c_str();
    return h->error.empty() ? "no error" : h->error.c_str();
}

int ipm_last_error_code(void)
{
    return ipm::lastErrorCode();
}

int ipm_active_backend(ipm_handle handle)
{
    auto *h = static_cast<IpmHandle *>(handle);
    return h ? h->kind : IPM_BACKEND_AUTO;
}

int ipm_allow_writes(ipm_handle handle, int allow)
{
    auto *h = static_cast<IpmHandle *>(handle);
    if (!h || !h->source) return -1;
    return h->source->allowWrites(allow != 0) ? 0 : -1;
}

int ipm_write_pl1(ipm_handle handle, double watts)
{
    auto *h = static_cast<IpmHandle *>(handle);
    if (!h || !h->source) return -1;
    std::string err;
    const bool ok = h->source->writePl1(watts, &err);
    if (!ok) noteWriteFailure(h, err);
    return ok ? 0 : -1;
}

int ipm_write_pl2(ipm_handle handle, double watts)
{
    auto *h = static_cast<IpmHandle *>(handle);
    if (!h || !h->source) return -1;
    std::string err;
    const bool ok = h->source->writePl2(watts, &err);
    if (!ok) noteWriteFailure(h, err);
    return ok ? 0 : -1;
}

int ipm_write_hwp_epp(ipm_handle handle, uint32_t epp)
{
    auto *h = static_cast<IpmHandle *>(handle);
    if (!h || !h->source) return -1;
    std::string err;
    const bool ok = h->source->writeHwpEpp(epp, &err);
    if (!ok) noteWriteFailure(h, err);
    return ok ? 0 : -1;
}

int ipm_selftest(void) { return ipm::runSelfTest(); }

const char *ipm_version(void) { return IPM_VERSION_STRING; }

const char *ipm_cpu_table_json(void)
{
    static std::string json;
    if (!json.empty()) return json.c_str();
    std::ostringstream os;
    os << "{\n  \"source\": \"Intel PCM 202604 / Intel public CPUID guidance\",\n"
       << "  \"version\": \"" << IPM_VERSION_STRING << "\",\n  \"cpus\": [\n";
    const ipm::CpuEntry *t = ipm::cpuTable();
    for (size_t i = 0; i < ipm::cpuTableSize(); ++i) {
        const auto &e = t[i];
        char model[16];
        std::snprintf(model, sizeof(model), "0x%02X", e.model);
        os << "    {\"family\": " << e.family << ", \"model\": \"" << model << "\","
           << " \"codename\": \"" << jsonEscape(e.codename) << "\","
           << " \"generation\": \"" << jsonEscape(e.generation) << "\","
           << " \"microarch\": \"" << jsonEscape(e.microarch) << "\","
           << " \"segment\": \"" << jsonEscape(e.segment) << "\","
           << " \"hybrid\": " << ((e.flags & ipm::CPU_FLAG_HYBRID) ? 1 : 0) << ","
           << " \"msr_rapl\": " << ((e.flags & ipm::CPU_FLAG_MSR_RAPL) ? 1 : 0) << ","
           << " \"domains\": " << e.domains << ","
           << " \"notes\": \"" << jsonEscape(e.notes) << "\","
           << " \"source\": \"" << jsonEscape(e.source) << "\"}"
           << (i + 1 < ipm::cpuTableSize() ? "," : "") << "\n";
    }
    os << "  ]\n}\n";
    json = os.str();
    return json.c_str();
}

} // extern "C"
