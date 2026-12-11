// SPDX-License-Identifier: BSD-3-Clause
// Intel PCM integration backend.
//
// pcm-sensor-server (https://github.com/intel/pcm) exports metrics over HTTP
// in Prometheus text or JSON. Metric names vary between PCM releases, so this
// backend matches a built-in candidate list and can be overridden with the
// IPM_PCM_MAP environment variable:
//   IPM_PCM_MAP="package_watts=pcm_pkg_power,system_watts=pcm_sys_power"
// Unmatched fields stay N/A instead of being invented.
#include "backend.h"

#include <netdb.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <unistd.h>
#include <cerrno>
#include <cstdlib>
#include <cstring>
#include <cctype>
#include <chrono>
#include <cmath>
#include <map>
#include <sstream>

namespace ipm {

namespace {

struct FieldSpec {
    const char *field;
    const char *candidates; // comma separated, case-insensitive substring match
};

static const FieldSpec kFields[] = {
    {"package_watts",  "package_power,pkg_power,cpu_package_power,package_watt,pkg_watt,system_power_watt"},
    {"cores_watts",    "core_power,pp0_power,cores_power,cores_watt"},
    {"graphics_watts", "graphics_power,gt_power,pp1_power,gfx_power"},
    {"dram_watts",     "dram_power,memory_power,dram_watt"},
    {"system_watts",   "system_power,platform_power,sys_power,total_system_power"},
    {"package_temp_c", "package_temperature,pkg_temperature,pkg_temp,package_thermal"},
    {"core_temp_c",    "core_temperature,cpu_temperature,core_temp"},
    {"freq_ghz",       "core_frequency,cpu_frequency,frequency_ghz,average_frequency"},
    {"tdp_watts",      "thermal_spec_power,tdp,pkg_tdp"},
    {"pl1_watts",      "pl1_power,power_limit_1"},
    {"pl2_watts",      "pl2_power,power_limit_2"},
};

static std::string lower(std::string s)
{
    for (char &c : s) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
    return s;
}

static std::vector<std::string> split(const std::string &s, char sep)
{
    std::vector<std::string> out;
    std::string cur;
    std::istringstream is(s);
    while (std::getline(is, cur, sep)) out.push_back(cur);
    return out;
}

// Minimal HTTP/1.0 GET over a plain TCP socket. Enough for a localhost
// pcm-sensor-server; no TLS, no redirects (documented).
static bool httpGet(const std::string &url, std::string *body, std::string *err)
{
    std::string rest = url;
    const std::string scheme = "http://";
    if (rest.compare(0, scheme.size(), scheme) != 0) {
        if (err) *err = "only http:// endpoints are supported";
        return false;
    }
    rest.erase(0, scheme.size());
    const size_t slash = rest.find('/');
    std::string authority = rest.substr(0, slash);
    std::string path = (slash == std::string::npos) ? "/" : rest.substr(slash);
    std::string host = authority;
    std::string port = "9738";
    const size_t colon = authority.find(':');
    if (colon != std::string::npos) {
        host = authority.substr(0, colon);
        port = authority.substr(colon + 1);
    }

    struct addrinfo hints{};
    hints.ai_family = AF_UNSPEC;
    hints.ai_socktype = SOCK_STREAM;
    struct addrinfo *res = nullptr;
    const int gai = getaddrinfo(host.c_str(), port.c_str(), &hints, &res);
    if (gai != 0) {
        if (err) *err = std::string("getaddrinfo: ") + gai_strerror(gai);
        return false;
    }
    int fd = -1;
    for (struct addrinfo *p = res; p; p = p->ai_next) {
        fd = socket(p->ai_family, p->ai_socktype, p->ai_protocol);
        if (fd < 0) continue;
        struct timeval tv{2, 0};
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
        if (connect(fd, p->ai_addr, p->ai_addrlen) == 0) break;
        close(fd);
        fd = -1;
    }
    freeaddrinfo(res);
    if (fd < 0) {
        if (err) *err = "cannot connect to pcm-sensor-server (" + host + ":" + port + ")";
        return false;
    }

    std::string req = "GET " + path + " HTTP/1.0\r\nHost: " + host +
                      "\r\nUser-Agent: IntelPowerMonitor/0.2.0\r\nConnection: close\r\n\r\n";
    if (send(fd, req.data(), req.size(), 0) != static_cast<ssize_t>(req.size())) {
        if (err) *err = std::string("send failed: ") + strerror(errno);
        close(fd);
        return false;
    }
    char buf[8192];
    std::string raw;
    ssize_t n;
    while ((n = recv(fd, buf, sizeof(buf), 0)) > 0) raw.append(buf, size_t(n));
    close(fd);
    if (n < 0 && errno != EAGAIN && errno != EWOULDBLOCK) {
        if (err) *err = std::string("recv failed: ") + strerror(errno);
        return false;
    }
    const size_t sep = raw.find("\r\n\r\n");
    if (sep == std::string::npos) {
        if (err) *err = "malformed HTTP response";
        return false;
    }
    const std::string statusLine = raw.substr(0, raw.find("\r\n"));
    if (statusLine.find(" 200 ") == std::string::npos &&
        statusLine.find(" 200") == std::string::npos) {
        if (err) *err = "HTTP error: " + statusLine;
        return false;
    }
    *body = raw.substr(sep + 4);
    return true;
}

// Extract "name -> number" pairs from Prometheus text or flat JSON.
static std::map<std::string, double> parseMetrics(const std::string &body)
{
    std::map<std::string, double> out;
    std::istringstream is(body);
    std::string line;
    while (std::getline(is, line)) {
        if (line.empty() || line[0] == '#') continue;
        // Prometheus: metric{labels} value  /  metric value
        // The numeric value is always the last whitespace-separated token.
        std::string name;
        for (char c : line) {
            if (std::isalnum(static_cast<unsigned char>(c)) || c == '_' || c == ':') name += c;
            else break;
        }
        if (name.empty()) continue;
        const size_t valuePos = line.find_last_of(" \t");
        if (valuePos == std::string::npos) continue;
        char *end = nullptr;
        const double v = std::strtod(line.c_str() + valuePos + 1, &end);
        if (end == line.c_str() + valuePos + 1) continue;
        out[lower(name)] = v;
    }
    // Flat JSON: "key": number
    size_t pos = 0;
    while ((pos = body.find('"', pos)) != std::string::npos) {
        const size_t endQuote = body.find('"', pos + 1);
        if (endQuote == std::string::npos) break;
        const std::string key = lower(body.substr(pos + 1, endQuote - pos - 1));
        size_t colon = body.find(':', endQuote + 1);
        if (colon == std::string::npos) break;
        while (colon + 1 < body.size() && std::isspace(static_cast<unsigned char>(body[colon + 1]))) ++colon;
        char *end = nullptr;
        const double v = std::strtod(body.c_str() + colon + 1, &end);
        if (end != body.c_str() + colon + 1) out[key] = v;
        pos = endQuote + 1;
    }
    return out;
}

class PcmSource : public SampleSource {
public:
    explicit PcmSource(std::string endpoint) : endpoint_(std::move(endpoint)) {}

    bool open(std::string *err) override
    {
        host_ = probeHost();
        if (endpoint_.empty()) endpoint_ = "http://127.0.0.1:9738";
        loadOverrides();

        std::string body, e;
        if (httpGet(endpoint_ + "/metrics", &body, &e) && !body.empty()) {
            path_ = "/metrics";
        } else if (httpGet(endpoint_, &body, &e) && !body.empty()) {
            path_ = "";
        } else {
            setErrorCode(IPM_ERR_PCM_UNREACHABLE);
            if (err) *err = "cannot reach Intel PCM sensor server at " + endpoint_ +
                            ". Start `sudo pcm-sensor-server` (see docs/PCM-INTEGRATION.md), "
                            "or use the kext / demo backend. Detail: " + e;
            status_ = *err;
            return false;
        }
        if (matchedFields(body).empty()) {
            setErrorCode(IPM_ERR_PCM_NO_METRICS);
            if (err) *err = "Intel PCM sensor server answered at " + endpoint_ +
                            " but no known power metric was found; map the field names "
                            "with IPM_PCM_MAP.";
            status_ = *err;
            return false;
        }
        status_ = "Intel PCM " + endpoint_ + (path_.empty() ? "" : path_) +
                  " | field mapping: " + std::to_string(matchedFields(body).size()) + " matched";
        setErrorCode(IPM_ERR_NONE);
        return true;
    }

    bool sample(ipm_sample *out, std::string *err) override
    {
        if (!out) { if (err) *err = "null output"; return false; }
        std::string body, e;
        const std::string url = endpoint_ + path_;
        if (!httpGet(url, &body, &e)) {
            if (err) *err = "PCM poll failed: " + e;
            return false;
        }
        const auto metrics = parseMetrics(body);
        std::memset(out, 0, sizeof(ipm_sample));
        out->timestamp = std::chrono::duration<double>(
            std::chrono::system_clock::now().time_since_epoch()).count();
        out->sequence = ++sequence_;
        out->interval_ms = intervalMs_;
        out->threads = host_.logicalCpus;
        out->p_cores = host_.pCores;
        out->e_cores = host_.eCores;
        out->tjmax_c = msr::DEFAULT_TJMAX_C;
        out->valid |= IPM_DOMAIN_TOPOLOGY;

        const auto assign = [&](const char *field, double *dst, uint32_t bit) {
            const double v = lookup(metrics, field);
            if (!std::isnan(v)) { *dst = v; out->valid |= bit; }
        };
        assign("package_watts",  &out->package_watts,  IPM_DOMAIN_PACKAGE);
        assign("cores_watts",    &out->cores_watts,    IPM_DOMAIN_CORES);
        assign("graphics_watts", &out->graphics_watts, IPM_DOMAIN_GRAPHICS);
        assign("dram_watts",     &out->dram_watts,     IPM_DOMAIN_DRAM);
        assign("system_watts",   &out->system_watts,   IPM_DOMAIN_SYSTEM);
        assign("tdp_watts",      &out->tdp_watts,      IPM_DOMAIN_LIMITS);
        assign("pl1_watts",      &out->pl1_watts,      IPM_DOMAIN_LIMITS);
        assign("pl2_watts",      &out->pl2_watts,      IPM_DOMAIN_LIMITS);
        assign("package_temp_c", &out->package_temp_c, IPM_DOMAIN_TEMP);
        assign("core_temp_c",    &out->core_temp_c,    IPM_DOMAIN_TEMP);
        assign("freq_ghz",       &out->freq_ghz,       IPM_DOMAIN_FREQ);
        out->effective_freq_ghz = out->freq_ghz;

        // Cumulative energy: prefer an explicit counter, otherwise integrate
        // power (clearly an estimate, documented in the UI).
        const double wall = std::chrono::duration<double>(
            std::chrono::steady_clock::now().time_since_epoch()).count();
        const double dt = prevWall_ > 0 ? std::max(0.0, wall - prevWall_) : 0.0;
        joules_[0] += out->package_watts  * dt;
        joules_[1] += out->cores_watts    * dt;
        joules_[2] += out->graphics_watts * dt;
        joules_[3] += out->dram_watts     * dt;
        joules_[4] += out->system_watts   * dt;
        prevWall_ = wall;
        out->package_joules = joules_[0];
        out->cores_joules = joules_[1];
        out->graphics_joules = joules_[2];
        out->dram_joules = joules_[3];
        out->system_joules = joules_[4];
        return true;
    }

    void fillInfo(ipm_cpu_info *info) override
    {
        if (!info) return;
        const CpuEntry *e = host_.entry ? host_.entry : genericCpu();
        info->brand = host_.brand.c_str();
        info->codename = e->codename;
        info->generation = e->generation;
        info->microarch = e->microarch;
        info->backend = name();
        info->status = status_.c_str();
        info->family = host_.family;
        info->model = host_.model;
        info->stepping = host_.stepping;
        info->cores = host_.physicalCores;
        info->threads = host_.logicalCpus;
        info->hybrid = host_.hybrid ? 1u : 0u;
        info->table_known = host_.tableKnown ? 1u : 0u;
        info->supported_domains = e->domains;
        info->nominal_mhz = double(host_.nominalMHz);
    }

    const char *name() const override { return "Intel PCM (pcm-sensor-server)"; }
    void setInterval(uint32_t ms) override { intervalMs_ = ms; }

private:
    std::vector<std::string> matchedFields(const std::string &body) const
    {
        const auto m = parseMetrics(body);
        std::vector<std::string> found;
        for (const auto &f : kFields) {
            if (!std::isnan(lookup(m, f.field))) found.push_back(f.field);
        }
        return found;
    }

    double lookup(const std::map<std::string, double> &metrics, const std::string &field) const
    {
        const auto it = overrides_.find(field);
        if (it != overrides_.end()) {
            const auto m = metrics.find(lower(it->second));
            return m == metrics.end() ? std::nan("") : m->second;
        }
        for (const auto &f : kFields) {
            if (field != f.field) continue;
            for (const auto &cand : split(f.candidates, ',')) {
                const std::string c = lower(cand);
                for (const auto &kv : metrics) {
                    if (kv.first.find(c) != std::string::npos) return kv.second;
                }
            }
        }
        return std::nan("");
    }

    void loadOverrides()
    {
        const char *env = std::getenv("IPM_PCM_MAP");
        if (!env) return;
        for (const auto &pair : split(env, ',')) {
            const size_t eq = pair.find('=');
            if (eq == std::string::npos) continue;
            overrides_[pair.substr(0, eq)] = pair.substr(eq + 1);
        }
    }

    std::string endpoint_;
    std::string path_;
    std::string status_ = "not connected";
    HostInfo host_;
    std::map<std::string, std::string> overrides_;
    uint32_t sequence_ = 0;
    uint32_t intervalMs_ = 250;
    double prevWall_ = 0.0;
    double joules_[5] = {0, 0, 0, 0, 0};
};
} // namespace

SampleSource *createPcmSource(const std::string &endpoint) { return new PcmSource(endpoint); }

} // namespace ipm
