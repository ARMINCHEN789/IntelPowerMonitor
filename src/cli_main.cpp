// SPDX-License-Identifier: BSD-3-Clause
// ipm-cli - real-time Intel CPU power telemetry (text / CSV / NDJSON).
#include "ipm.h"

#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <string>
#include <thread>

namespace {

enum Output { kText, kCsv, kJson };

void usage(const char *prog)
{
    std::printf(
        "IntelPowerMonitor %s - Intel 12th Gen -> Panther Lake CPU power monitor\n"
        "Usage: %s [options]\n\n"
        "Backend\n"
        "  -b, --backend <auto|kext|pcm|demo>   data source (default: auto)\n"
        "      --pcm-url <url>                  pcm-sensor-server endpoint\n"
        "                                      (default http://127.0.0.1:9738)\n"
        "  -i, --interval <ms>                  sampling interval (default 250)\n"
        "  -n, --count <n>                     stop after n samples (0 = forever)\n"
        "  -t, --duration <sec>                stop after n seconds\n"
        "Output\n"
        "      --json                           newline-delimited JSON\n"
        "      --csv                            CSV with header (great for logs)\n"
        "      --list-cpus                      print the built-in CPU table as JSON\n"
        "      --info                           print detected CPU + backend status\n"
        "      --selftest                       run unit/pipeline self test and exit\n"
        "      --version                        print version\n"
        "Control plane (writes to MSRs - USE WITH CARE)\n"
        "      --allow-writes                   required before any --set-* option\n"
        "      --set-pl1 <watts>                set package PL1 (MSR 0x610)\n"
        "      --set-pl2 <watts>                set package PL2 (MSR 0x610)\n"
        "      --set-epp <0..255>               set HWP energy performance preference\n"
        "  -h, --help                           this help\n\n"
        "Examples\n"
        "  sudo %s -b kext -i 100 --csv > power.csv\n"
        "  %s -b demo -i 200 --json\n"
        "  %s --list-cpus | python3 -m json.tool\n",
        IPM_VERSION_STRING, prog, prog, prog, prog);
}

// CSV / JSON contain the FULL sample, not just a dashboard subset: these are
// the log formats used for post-hoc analysis of the fine-grained telemetry.
void printCsvHeader()
{
    std::printf("timestamp,sequence,interval_ms,"
                "package_w,cores_w,graphics_w,dram_w,system_w,"
                "package_j,cores_j,graphics_j,dram_j,system_j,"
                "pl1_w,pl2_w,tdp_w,min_w,max_w,pl1_enabled,pl2_enabled,"
                "pkg_temp_c,core_temp_c,tjmax_c,"
                "freq_ghz,eff_ghz,volt_v,pcore_ghz,ecore_ghz,"
                "pkg_c2,pkg_c3,pkg_c6,pkg_c7,pkg_c8,pkg_c9,pkg_c10,"
                "core_c3,core_c6,core_c7,cstate_valid,"
                "throttle_bits,throttle_log_bits,"
                "p_cores,e_cores,lp_e_cores,threads,valid\n");
}

void printCsv(const ipm_sample &s)
{
    std::printf("%.3f,%u,%u,"
                "%.3f,%.3f,%.3f,%.3f,%.3f,"
                "%.6f,%.6f,%.6f,%.6f,%.6f,"
                "%.2f,%.2f,%.2f,%.2f,%.2f,%.0f,%.0f,"
                "%.1f,%.1f,%.1f,"
                "%.3f,%.3f,%.4f,%.3f,%.3f,"
                "%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,"
                "%.4f,%.4f,%.4f,%u,"
                "%u,%u,"
                "%u,%u,%u,%u,%u\n",
                s.timestamp, s.sequence, s.interval_ms,
                s.package_watts, s.cores_watts, s.graphics_watts, s.dram_watts, s.system_watts,
                s.package_joules, s.cores_joules, s.graphics_joules, s.dram_joules, s.system_joules,
                s.pl1_watts, s.pl2_watts, s.tdp_watts, s.min_power_watts, s.max_power_watts,
                s.pl1_enabled, s.pl2_enabled,
                s.package_temp_c, s.core_temp_c, s.tjmax_c,
                s.freq_ghz, s.effective_freq_ghz, s.voltage_v, s.pcore_freq_ghz, s.ecore_freq_ghz,
                s.pkg_c2, s.pkg_c3, s.pkg_c6, s.pkg_c7,
                s.pkg_c8, s.pkg_c9, s.pkg_c10,
                s.core_c3, s.core_c6, s.core_c7, s.cstate_valid,
                s.throttle_bits, s.throttle_log_bits,
                s.p_cores, s.e_cores, s.lp_e_cores, s.threads, s.valid);
}

void printJson(const ipm_sample &s)
{
    std::printf("{\"ts\":%.3f,\"seq\":%u,\"interval_ms\":%u,"
                "\"package_w\":%.3f,\"cores_w\":%.3f,\"graphics_w\":%.3f,"
                "\"dram_w\":%.3f,\"system_w\":%.3f,"
                "\"package_j\":%.6f,\"cores_j\":%.6f,\"graphics_j\":%.6f,"
                "\"dram_j\":%.6f,\"system_j\":%.6f,"
                "\"pl1_w\":%.2f,\"pl2_w\":%.2f,\"tdp_w\":%.2f,"
                "\"min_w\":%.2f,\"max_w\":%.2f,"
                "\"pl1_enabled\":%.0f,\"pl2_enabled\":%.0f,"
                "\"pkg_temp_c\":%.1f,\"core_temp_c\":%.1f,\"tjmax_c\":%.1f,"
                "\"freq_ghz\":%.3f,\"eff_ghz\":%.3f,\"volt_v\":%.4f,"
                "\"pcore_ghz\":%.3f,\"ecore_ghz\":%.3f,"
                "\"pkg_c2\":%.4f,\"pkg_c3\":%.4f,\"pkg_c6\":%.4f,\"pkg_c7\":%.4f,"
                "\"pkg_c8\":%.4f,\"pkg_c9\":%.4f,\"pkg_c10\":%.4f,"
                "\"core_c3\":%.4f,\"core_c6\":%.4f,\"core_c7\":%.4f,"
                "\"cstate_valid\":%u,\"throttle\":%u,\"log\":%u,"
                "\"p_cores\":%u,\"e_cores\":%u,\"lp_e_cores\":%u,\"threads\":%u,"
                "\"valid\":%u}\n",
                s.timestamp, s.sequence, s.interval_ms,
                s.package_watts, s.cores_watts, s.graphics_watts, s.dram_watts, s.system_watts,
                s.package_joules, s.cores_joules, s.graphics_joules, s.dram_joules, s.system_joules,
                s.pl1_watts, s.pl2_watts, s.tdp_watts, s.min_power_watts, s.max_power_watts,
                s.pl1_enabled, s.pl2_enabled,
                s.package_temp_c, s.core_temp_c, s.tjmax_c,
                s.freq_ghz, s.effective_freq_ghz, s.voltage_v, s.pcore_freq_ghz, s.ecore_freq_ghz,
                s.pkg_c2, s.pkg_c3, s.pkg_c6, s.pkg_c7,
                s.pkg_c8, s.pkg_c9, s.pkg_c10,
                s.core_c3, s.core_c6, s.core_c7, s.cstate_valid,
                s.throttle_bits, s.throttle_log_bits,
                s.p_cores, s.e_cores, s.lp_e_cores, s.threads, s.valid);
}

const char *throttleText(uint32_t bits)
{
    if (bits == 0) return "none";
    static char buf[128];
    buf[0] = '\0';
    auto add = [&](const char *s) {
        if (buf[0]) std::strcat(buf, ",");
        std::strcat(buf, s);
    };
    if (bits & (1u << 0))  add("PROCHOT");
    if (bits & (1u << 1))  add("Thermal");
    if (bits & (1u << 9))  add("CorePL");
    if (bits & (1u << 10)) add("PL1");
    if (bits & (1u << 11)) add("PL2");
    if (bits & (1u << 12)) add("TurboMax");
    if (bits & (1u << 13)) add("TurboAtten");
    return buf;
}

void printText(const ipm_sample &s, bool header)
{
    if (header) {
        std::printf("%-10s %9s %9s %9s %9s %8s %8s %8s %8s %8s  %s\n",
                    "time", "PKG(W)", "CORE(W)", "GT(W)", "SYS(W)",
                    "Tpkg(C)", "f(GHz)", "eff(GHz)", "V(V)", "C6(%)", "throttle");
        std::printf("%-10s %9s %9s %9s %9s %8s %8s %8s %8s %8s  %s\n",
                    "----------", "---------", "---------", "---------", "---------",
                    "--------", "--------", "--------", "--------", "--------",
                    "--------------------");
    }
    char clock[16];
    const time_t t = static_cast<time_t>(s.timestamp);
    std::strftime(clock, sizeof(clock), "%H:%M:%S", std::localtime(&t));
    std::printf("%-10s %9.2f %9.2f %9.2f %9.2f %8.1f %8.2f %8.2f %8.3f %8.1f  %s\n",
                clock, s.package_watts, s.cores_watts, s.graphics_watts, s.system_watts,
                s.package_temp_c, s.freq_ghz, s.effective_freq_ghz, s.voltage_v,
                s.pkg_c6 * 100.0, throttleText(s.throttle_bits));
}

} // namespace

int main(int argc, char **argv)
{
    int backend = IPM_BACKEND_AUTO;
    std::string pcmUrl;
    uint32_t intervalMs = 250;
    uint32_t count = 0;
    double duration = 0;
    Output output = kText;
    bool listCpus = false, info = false, selftest = false, version = false;
    bool allowWrites = false;
    double setPl1 = -1, setPl2 = -1;
    int setEpp = -1;

    for (int i = 1; i < argc; ++i) {
        const char *a = argv[i];
        auto next = [&]() -> const char * {
            if (i + 1 >= argc) { std::fprintf(stderr, "missing value for %s\n", a); std::exit(2); }
            return argv[++i];
        };
        if (!std::strcmp(a, "-h") || !std::strcmp(a, "--help")) { usage(argv[0]); return 0; }
        else if (!std::strcmp(a, "-b") || !std::strcmp(a, "--backend")) {
            const char *v = next();
            backend = !std::strcmp(v, "kext") ? IPM_BACKEND_KEXT
                    : !std::strcmp(v, "pcm")  ? IPM_BACKEND_PCM
                    : !std::strcmp(v, "demo") ? IPM_BACKEND_DEMO
                    : IPM_BACKEND_AUTO;
        }
        else if (!std::strcmp(a, "--pcm-url")) pcmUrl = next();
        else if (!std::strcmp(a, "-i") || !std::strcmp(a, "--interval")) intervalMs = std::atoi(next());
        else if (!std::strcmp(a, "-n") || !std::strcmp(a, "--count")) count = std::atoi(next());
        else if (!std::strcmp(a, "-t") || !std::strcmp(a, "--duration")) duration = std::atof(next());
        else if (!std::strcmp(a, "--json")) output = kJson;
        else if (!std::strcmp(a, "--csv")) output = kCsv;
        else if (!std::strcmp(a, "--list-cpus")) listCpus = true;
        else if (!std::strcmp(a, "--info")) info = true;
        else if (!std::strcmp(a, "--selftest")) selftest = true;
        else if (!std::strcmp(a, "--version")) version = true;
        else if (!std::strcmp(a, "--allow-writes")) allowWrites = true;
        else if (!std::strcmp(a, "--set-pl1")) setPl1 = std::atof(next());
        else if (!std::strcmp(a, "--set-pl2")) setPl2 = std::atof(next());
        else if (!std::strcmp(a, "--set-epp")) setEpp = std::atoi(next());
        else { std::fprintf(stderr, "unknown option: %s\n", a); usage(argv[0]); return 2; }
    }

    if (version) { std::printf("IntelPowerMonitor %s\n", ipm_version()); return 0; }
    if (listCpus) { std::printf("%s", ipm_cpu_table_json()); return 0; }
    if (selftest) return ipm_selftest();
    if (intervalMs == 0 || intervalMs > 60000) {
        std::fprintf(stderr, "interval must be 1..60000 ms\n");
        return 2;
    }

    ipm_handle h = ipm_create(backend, pcmUrl.empty() ? nullptr : pcmUrl.c_str());
    if (!h) {
        std::fprintf(stderr, "cannot open data source: %s\n", ipm_last_error(nullptr));
        return 1;
    }
    ipm_set_interval_ms(h, intervalMs);
    ipm_cpu_info ci{};
    ipm_get_cpu_info(h, &ci);

    const char *backendName = ci.backend ? ci.backend : "unknown";
    std::fprintf(stderr,
        "IntelPowerMonitor %s | %s\n"
        "CPU: %s | family 0x%X model 0x%X stepping %u | %s | macOS reports %u physical / %u logical%s\n"
        "Backend: %s\nStatus: %s\nInterval: %u ms\n\n",
        ipm_version(), ci.generation ? ci.generation : "",
        ci.brand ? ci.brand : "?", ci.family, ci.model, ci.stepping,
        ci.codename ? ci.codename : "?", ci.cores, ci.threads,
        ci.hybrid ? " (hybrid)" : "", backendName,
        ci.status ? ci.status : "?", intervalMs);
    if (std::strstr(backendName, "SIMULATED") || (ci.status && std::strstr(ci.status, "SIMULATED"))) {
        std::fprintf(stderr, "*** SIMULATED DATA - no real MSR access. Install IntelPowerMSR.kext\n"
                            "*** or run pcm-sensor-server for real telemetry.\n\n");
    }

    if (info) { ipm_destroy(h); return 0; }

    if (allowWrites && (setPl1 > 0 || setPl2 > 0 || setEpp >= 0)) {
        if (ipm_allow_writes(h, 1) != 0) { std::fprintf(stderr, "cannot enable writes\n"); ipm_destroy(h); return 1; }
        if (setPl1 > 0 && ipm_write_pl1(h, setPl1) != 0) {
            std::fprintf(stderr, "PL1 write failed: %s\n", ipm_last_error(h)); ipm_destroy(h); return 1;
        }
        if (setPl2 > 0 && ipm_write_pl2(h, setPl2) != 0) {
            std::fprintf(stderr, "PL2 write failed: %s\n", ipm_last_error(h)); ipm_destroy(h); return 1;
        }
        if (setEpp >= 0 && ipm_write_hwp_epp(h, static_cast<uint32_t>(setEpp)) != 0) {
            std::fprintf(stderr, "HWP EPP write failed: %s\n", ipm_last_error(h)); ipm_destroy(h); return 1;
        }
        std::fprintf(stderr, "control-plane writes applied.\n");
    } else if (setPl1 > 0 || setPl2 > 0 || setEpp >= 0) {
        std::fprintf(stderr, "--set-* requires --allow-writes (refusing to touch hardware).\n");
        ipm_destroy(h);
        return 2;
    }

    if (output == kCsv) printCsvHeader();
    const auto start = std::chrono::steady_clock::now();
    uint32_t n = 0;
    bool headerPrinted = false;
    while (true) {
        ipm_sample s{};
        if (ipm_read_sample(h, &s) != 0) {
            std::fprintf(stderr, "sample failed: %s\n", ipm_last_error(h));
            break;
        }
        switch (output) {
            case kCsv:  printCsv(s); break;
            case kJson: printJson(s); break;
            case kText: printText(s, n % 20 == 0 || !headerPrinted); headerPrinted = true; break;
        }
        std::fflush(stdout);
        ++n;
        if (count && n >= count) break;
        if (duration > 0 && std::chrono::duration<double>(
                std::chrono::steady_clock::now() - start).count() >= duration) break;
        std::this_thread::sleep_for(std::chrono::milliseconds(intervalMs));
    }
    ipm_destroy(h);
    return 0;
}
