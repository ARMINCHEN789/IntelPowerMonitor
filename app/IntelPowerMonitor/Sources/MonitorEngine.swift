// SPDX-License-Identifier: BSD-3-Clause
// Bridge between the C core library and the SwiftUI UI.
import Foundation
import AppKit
import IPMCore

// Domain validity bits (mirror include/ipm.h).
enum Dom {
    static let package: UInt32  = 1 << 0
    static let cores: UInt32    = 1 << 1
    static let graphics: UInt32 = 1 << 2
    static let dram: UInt32     = 1 << 3
    static let system: UInt32   = 1 << 4
    static let limits: UInt32   = 1 << 5
    static let temp: UInt32     = 1 << 6
    static let freq: UInt32     = 1 << 7
    static let cstate: UInt32   = 1 << 8
    static let throttle: UInt32 = 1 << 9
    static let topology: UInt32 = 1 << 10
}

private func cstr(_ p: UnsafePointer<CChar>?) -> String {
    guard let p = p else { return "" }
    return String(cString: p)
}

struct CpuMeta {
    var brand = "检测中…"
    var codename = "—"
    var generation = "—"
    var microarch = "—"
    var backend = "—"
    var status = "未启动"
    var family: UInt32 = 0
    var model: UInt32 = 0
    var stepping: UInt32 = 0
    var cores: UInt32 = 0
    var threads: UInt32 = 0
    var hybrid = false
    var tableKnown = false
    var supportedDomains: UInt32 = 0
    var nominalMHz: Double = 0

    init() {}

    init(_ i: ipm_cpu_info) {
        brand = cstr(i.brand)
        codename = cstr(i.codename)
        generation = cstr(i.generation)
        microarch = cstr(i.microarch)
        backend = cstr(i.backend)
        status = cstr(i.status)
        family = i.family
        model = i.model
        stepping = i.stepping
        cores = i.cores
        threads = i.threads
        hybrid = i.hybrid != 0
        tableKnown = i.table_known != 0
        supportedDomains = i.supported_domains
        nominalMHz = i.nominal_mhz
    }
}

struct Reading: Identifiable {
    let id = UUID()
    let t: Double
    let seq: UInt32
    let packageW, coresW, graphicsW, dramW, systemW: Double
    let packageJ, coresJ, graphicsJ, dramJ, systemJ: Double
    let pl1W, pl2W, tdpW, minW, maxW: Double
    let pl1Enabled, pl2Enabled: Bool
    let pkgTempC, coreTempC, tjmaxC: Double
    let freqGHz, effGHz, voltV, pGHz, eGHz: Double
    let pkgC2, pkgC3, pkgC6, pkgC7, coreC3, coreC6, coreC7: Double
    let throttleBits, throttleLogBits: UInt32
    let pCores, eCores, lpECores, threads: UInt32
    let valid: UInt32

    init(_ s: ipm_sample) {
        t = s.timestamp
        seq = s.sequence
        packageW = s.package_watts; coresW = s.cores_watts
        graphicsW = s.graphics_watts; dramW = s.dram_watts; systemW = s.system_watts
        packageJ = s.package_joules; coresJ = s.cores_joules
        graphicsJ = s.graphics_joules; dramJ = s.dram_joules; systemJ = s.system_joules
        pl1W = s.pl1_watts; pl2W = s.pl2_watts; tdpW = s.tdp_watts
        minW = s.min_power_watts; maxW = s.max_power_watts
        pl1Enabled = s.pl1_enabled != 0; pl2Enabled = s.pl2_enabled != 0
        pkgTempC = s.package_temp_c; coreTempC = s.core_temp_c; tjmaxC = s.tjmax_c
        freqGHz = s.freq_ghz; effGHz = s.effective_freq_ghz; voltV = s.voltage_v
        pGHz = s.pcore_freq_ghz; eGHz = s.ecore_freq_ghz
        pkgC2 = s.pkg_c2; pkgC3 = s.pkg_c3; pkgC6 = s.pkg_c6; pkgC7 = s.pkg_c7
        coreC3 = s.core_c3; coreC6 = s.core_c6; coreC7 = s.core_c7
        throttleBits = s.throttle_bits; throttleLogBits = s.throttle_log_bits
        pCores = s.p_cores; eCores = s.e_cores; lpECores = s.lp_e_cores
        threads = s.threads; valid = s.valid
    }
}

// MSR 0x64F CORE_PERF_LIMIT_REASONS, Skylake+ client bit layout.
let throttleReasons: [(bit: UInt32, label: String)] = [
    (0, "PROCHOT#"), (1, "Thermal"), (4, " residency / 显卡驱动限频"),
    (5, "自主利用率 / RATL"), (6, "VR 过热告警"), (7, "VR TDC 电流"),
    (8, "EDP / 其他"), (9, "核心功耗限制"), (10, "封装 PL1 限频"),
    (11, "封装 PL2 限频"), (12, "最大睿频上限"), (13, "睿频过渡衰减")
]

func throttleLabels(_ bits: UInt32) -> [String] {
    throttleReasons.filter { bits & (1 << $0.bit) != 0 }.map { $0.label }
}

final class MonitorEngine: ObservableObject {
    @Published var latest: Reading?
    @Published var history: [Reading] = []
    @Published var cpu = CpuMeta()
    @Published var status = "未启动"
    @Published var running = false
    @Published var backend = 0            // IPM_BACKEND_AUTO
    @Published var pcmEndpoint = "http://127.0.0.1:9738"
    @Published var intervalMs = 250
    @Published var writesEnabled = false
    @Published var pl1Input = ""
    @Published var pl2Input = ""
    @Published var eppInput = "128"
    @Published var errorMessage: String?
    @Published var notice: String?

    private var handle: UnsafeMutableRawPointer?
    private var timerSource: DispatchSourceTimer?
    private let sampleQueue = DispatchQueue(label: "cn.aming.ipm.sampler", qos: .userInitiated)
    private let maxHistory = 360

    var version: String { String(cString: ipm_version()) }
    var cpuTableJSON: String { String(cString: ipm_cpu_table_json()) }

    // MARK: - lifecycle

    func start() {
        stop()
        errorMessage = nil
        notice = nil

        let h: UnsafeMutableRawPointer?
        if backend == 2 { // PCM sensor server
            h = pcmEndpoint.withCString { ipm_create(Int32(backend), $0) }
        } else {
            h = ipm_create(Int32(backend), nil)
        }
        guard let opened = h else {
            errorMessage = String(cString: ipm_last_error(nil))
            status = "后端启动失败"
            running = false
            return
        }
        handle = opened

        var info = ipm_cpu_info()
        if ipm_get_cpu_info(opened, &info) == 0 { cpu = CpuMeta(info) }
        _ = ipm_set_interval_ms(opened, UInt32(intervalMs))
        _ = ipm_allow_writes(opened, writesEnabled ? 1 : 0)

        status = cpu.status.isEmpty ? "采样中" : cpu.status
        running = true
        history.removeAll()
        latest = nil
        scheduleTimer()
    }

    func stop() {
        timerSource?.cancel()
        timerSource = nil
        if let h = handle { ipm_destroy(h) }
        handle = nil
        running = false
        status = "已暂停"
    }

    func restart() { if running { start() } }

    func setInterval(_ ms: Int) {
        intervalMs = ms
        if let h = handle { _ = ipm_set_interval_ms(h, UInt32(ms)) }
        if running { restart() }
    }

    func setWritesEnabled(_ on: Bool) {
        writesEnabled = on
        if let h = handle { _ = ipm_allow_writes(h, on ? 1 : 0) }
        notice = on ? "已启用写入：PL1/PL2/EPP 修改会直接写 MSR，请谨慎。" : "写入已关闭。"
    }

    private func scheduleTimer() {
        let t = DispatchSource.makeTimerSource(queue: sampleQueue)
        t.schedule(deadline: .now(), repeating: .milliseconds(max(50, intervalMs)))
        t.setEventHandler { [weak self] in self?.readOne() }
        t.resume()
        timerSource = t
    }

    private func readOne() {
        guard let h = handle else { return }
        var s = ipm_sample()
        let rc = ipm_read_sample(h, &s)
        // Headless smoke-test hook: IPM_DEBUG_DUMP=1 prints one line per sample
        // so the App's sampling loop can be verified without a GUI session.
        if rc == 0, ProcessInfo.processInfo.environment["IPM_DEBUG_DUMP"] == "1" {
            let line = String(format: "sample #%u pkg=%.2fW temp=%.1fC freq=%.2fGHz valid=0x%X",
                              s.sequence, s.package_watts, s.package_temp_c,
                              s.effective_freq_ghz, s.valid)
            FileHandle.standardOutput.write(Data((line + "\n").utf8))
        }
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if rc == 0 {
                let r = Reading(s)
                self.latest = r
                self.history.append(r)
                if self.history.count > self.maxHistory {
                    self.history.removeFirst(self.history.count - self.maxHistory)
                }
                self.errorMessage = nil
            } else {
                self.errorMessage = String(cString: ipm_last_error(h))
            }
        }
    }

    // MARK: - control plane (explicitly opt-in)

    private func writeCheck() -> (UnsafeMutableRawPointer, Double)? {
        guard writesEnabled else {
            errorMessage = "请先在「电源控制」中启用写入（默认关闭）。"
            return nil
        }
        guard let h = handle else { errorMessage = "采样未运行。"; return nil }
        return (h, 0)
    }

    func applyPl1() {
        guard let (h, _) = writeCheck() else { return }
        guard let v = Double(pl1Input), v > 0 else { errorMessage = "PL1 必须是正数（W）。"; return }
        if ipm_write_pl1(h, v) != 0 { errorMessage = String(cString: ipm_last_error(h)) }
        else { notice = "PL1 已写入 \(String(format: "%.1f", v)) W（重启/固件可能复位）。" }
    }

    func applyPl2() {
        guard let (h, _) = writeCheck() else { return }
        guard let v = Double(pl2Input), v > 0 else { errorMessage = "PL2 必须是正数（W）。"; return }
        if ipm_write_pl2(h, v) != 0 { errorMessage = String(cString: ipm_last_error(h)) }
        else { notice = "PL2 已写入 \(String(format: "%.1f", v)) W。" }
    }

    func applyEpp() {
        guard let (h, _) = writeCheck() else { return }
        guard let v = UInt32(eppInput), v <= 255 else { errorMessage = "EPP 需要 0..255 的整数。"; return }
        if ipm_write_hwp_epp(h, v) != 0 { errorMessage = String(cString: ipm_last_error(h)) }
        else { notice = "HWP EPP 已写入 \(v)（0=性能, 255=节能）。" }
    }

    // MARK: - CSV export

    func requestExport() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let panel = NSSavePanel()
            panel.title = "导出实时采样数据"
            panel.nameFieldStringValue = self.defaultCsvName()
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do {
                try self.exportCsv(to: url)
                self.notice = "已导出 \(self.history.count) 条采样到 \(url.lastPathComponent)"
            } catch {
                self.errorMessage = "导出失败：\(error.localizedDescription)"
            }
        }
    }

    private func defaultCsvName() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        return "IntelPowerMonitor-\(f.string(from: Date())).csv"
    }

    func csvText() -> String {
        var out = "timestamp,sequence,interval_ms,package_w,cores_w,graphics_w,dram_w,system_w,"
        out += "package_j,cores_j,graphics_j,dram_j,system_j,pl1_w,pl2_w,tdp_w,min_w,max_w,"
        out += "pkg_temp_c,core_temp_c,tjmax_c,freq_ghz,eff_ghz,volt_v,pcore_ghz,ecore_ghz,"
        out += "pkg_c2,pkg_c3,pkg_c6,pkg_c7,core_c3,core_c6,core_c7,"
        out += "throttle_bits,throttle_log_bits,p_cores,e_cores,lp_e_cores,threads,valid\n"
        let iso = ISO8601DateFormatter()
        for r in history {
            let d = iso.string(from: Date(timeIntervalSince1970: r.t))
            let fields: [String] = [
                d, String(r.seq), String(intervalMs),
                f2(r.packageW), f2(r.coresW), f2(r.graphicsW), f2(r.dramW), f2(r.systemW),
                f4(r.packageJ), f4(r.coresJ), f4(r.graphicsJ), f4(r.dramJ), f4(r.systemJ),
                f2(r.pl1W), f2(r.pl2W), f2(r.tdpW), f2(r.minW), f2(r.maxW),
                f2(r.pkgTempC), f2(r.coreTempC), f2(r.tjmaxC),
                f3(r.freqGHz), f3(r.effGHz), f4(r.voltV), f3(r.pGHz), f3(r.eGHz),
                f4(r.pkgC2), f4(r.pkgC3), f4(r.pkgC6), f4(r.pkgC7),
                f4(r.coreC3), f4(r.coreC6), f4(r.coreC7),
                String(r.throttleBits), String(r.throttleLogBits),
                String(r.pCores), String(r.eCores), String(r.lpECores),
                String(r.threads), String(r.valid)
            ]
            out += fields.joined(separator: ",") + "\n"
        }
        return out
    }

    private func f2(_ v: Double) -> String { String(format: "%.2f", v) }
    private func f3(_ v: Double) -> String { String(format: "%.3f", v) }
    private func f4(_ v: Double) -> String { String(format: "%.4f", v) }

    private func exportCsv(to url: URL) throws {
        try csvText().write(to: url, atomically: true, encoding: .utf8)
    }
}
