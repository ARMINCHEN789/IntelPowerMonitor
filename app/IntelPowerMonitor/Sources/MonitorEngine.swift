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
    static let percore: UInt32  = 1 << 11
}

// Per-field C-state validity (mirror include/ipm.h). The UI uses this to
// add/remove rows instead of showing a fake 0% for a state the CPU lacks.
enum CS {
    static let pkgC2: UInt32  = 1 << 0
    static let pkgC3: UInt32  = 1 << 1
    static let pkgC6: UInt32  = 1 << 2
    static let pkgC7: UInt32  = 1 << 3
    static let coreC3: UInt32 = 1 << 4
    static let coreC6: UInt32 = 1 << 5
    static let coreC7: UInt32 = 1 << 6
    static let pkgC8: UInt32  = 1 << 7
    static let pkgC9: UInt32  = 1 << 8
    static let pkgC10: UInt32 = 1 << 9
}

struct CoreReading: Identifiable {
    let id: UInt32
    let type: UInt32
    let freqGHz, tempC, utilPct, ipc, l2HitPct: Double

    var isP: Bool { type == 0x40 }
    var isE: Bool { type == 0x20 || type == 0x10 }

    init(_ c: ipm_core_sample) {
        id = c.id
        type = c.type
        freqGHz = c.freq_ghz
        tempC = c.temp_c
        utilPct = c.util_pct
        ipc = c.ipc
        l2HitPct = c.l2_hit_pct
    }
}

private func cstr(_ p: UnsafePointer<CChar>?) -> String {
    guard let p = p else { return "" }
    return String(cString: p)
}

struct CpuMeta {
    var brand = ""
    var codename = "—"
    var generation = "—"
    var microarch = "—"
    var backend = "—"
    var status = ""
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
    let pkgC2, pkgC3, pkgC6, pkgC7, pkgC8, pkgC9, pkgC10: Double
    let coreC3, coreC6, coreC7: Double
    let cstateValid: UInt32
    let throttleBits, throttleLogBits: UInt32
    let pCores, eCores, lpECores, threads: UInt32
    let cores: [CoreReading]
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
        pkgC8 = s.pkg_c8; pkgC9 = s.pkg_c9; pkgC10 = s.pkg_c10
        coreC3 = s.core_c3; coreC6 = s.core_c6; coreC7 = s.core_c7
        cstateValid = s.cstate_valid
        throttleBits = s.throttle_bits; throttleLogBits = s.throttle_log_bits
        pCores = s.p_cores; eCores = s.e_cores; lpECores = s.lp_e_cores
        threads = s.threads; valid = s.valid
        // C fixed arrays import into Swift as tuples, so read them through a
        // pointer rather than by subscripting the tuple.
        var list: [CoreReading] = []
        let n = min(Int(s.percore_count), Int(IPM_MAX_CORES))
        withUnsafePointer(to: s.percore) { base in
            let ptr = UnsafeRawPointer(base).assumingMemoryBound(to: ipm_core_sample.self)
            for i in 0..<n {
                list.append(CoreReading(ptr[i]))
            }
        }
        cores = list
    }
}

// MSR 0x64F CORE_PERF_LIMIT_REASONS, Skylake+ client bit layout.
// The labels themselves live in the two language packs.
let throttleReasonKeys: [(bit: UInt32, key: String)] = [
    (0, LK.reasonProchot), (1, LK.reasonThermal), (4, LK.reasonResidency),
    (5, LK.reasonRATL), (6, LK.reasonVRThermal), (7, LK.reasonVRTDC),
    (8, LK.reasonEDP), (9, LK.reasonCorePower), (10, LK.reasonPackagePL1),
    (11, LK.reasonPackagePL2), (12, LK.reasonMaxTurbo), (13, LK.reasonTurboTransition)
]

func throttleReasonKeys(_ bits: UInt32) -> [String] {
    throttleReasonKeys.filter { bits & (1 << $0.bit) != 0 }.map { $0.key }
}

final class MonitorEngine: ObservableObject {
    @Published var latest: Reading?
    @Published var history: [Reading] = []
    @Published var cpu = CpuMeta()
    @Published var status = LText(LK.statusNotStarted)
    @Published var running = false
    @Published var backend = MonitorEngine.initialBackend() {
        didSet { UserDefaults.standard.set(backend, forKey: "IPM.Backend") }
    }
    @Published var pcmEndpoint = UserDefaults.standard.string(forKey: "IPM.PCMEndpoint") ?? "http://127.0.0.1:9738" {
        didSet { UserDefaults.standard.set(pcmEndpoint, forKey: "IPM.PCMEndpoint") }
    }
    /// When the PCM backend is selected, start the local sensor service on
    /// launch if it is not already listening. One attempt per process avoids
    /// repeating the administrator prompt after a cancel or a failure.
    @Published var autoStartPcmService = UserDefaults.standard.object(forKey: "IPM.AutoStartPCM") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoStartPcmService, forKey: "IPM.AutoStartPCM") }
    }
    @Published var intervalMs = 2000
    @Published var writesEnabled = false
    @Published var pl1Input = ""
    @Published var pl2Input = ""
    @Published var eppInput = "128"
    @Published var errorMessage: LText?
    @Published var errorDetail: String?
    @Published var notice: LText?
    @Published var needsElevation = false
    /// Backend that actually serves samples (AUTO resolves to one of these).
    @Published var activeBackend = 0
    @Published var autoElevating = false

    private var handle: UnsafeMutableRawPointer?
    private var timerSource: DispatchSourceTimer?
    private let sampleQueue = DispatchQueue(label: "cn.aming.ipm.sampler", qos: .userInitiated)
    private let maxHistory = 360
    private var autoElevationStarted = false
    private var pcmAutoStartAttempted = false

    var version: String { String(cString: ipm_version()) }
    var cpuTableJSON: String { String(cString: ipm_cpu_table_json()) }

    /// The simulated backend is hidden from the picker: it must never look
    /// like a normal choice next to the live sources. Tests can still force it
    /// through the environment, and then the picker shows it as such.
    var demoForced: Bool {
        ProcessInfo.processInfo.environment["IPM_FORCE_BACKEND"]?.lowercased() == "demo"
    }

    var isSimulated: Bool { activeBackend == 3 }

    var backendDisplay: LText {
        switch activeBackend {
        case 1: return LText(LK.backendNameKext)
        case 2: return LText(LK.backendNamePCM)
        case 3: return LText(LK.backendNameDemo)
        default: return LText(LK.backendNameUnknown)
        }
    }

    /// Verification and UI smoke tests can force an explicit backend without
    /// ever enabling a silent simulated fallback in normal use.
    private static func initialBackend() -> Int {
        switch ProcessInfo.processInfo.environment["IPM_FORCE_BACKEND"]?.lowercased() {
        case "kext": return 1
        case "pcm": return 2
        case "demo": return 3
        case "auto": return 0
        default:
            let saved = UserDefaults.standard.integer(forKey: "IPM.Backend")
            return (0...3).contains(saved) ? saved : 0
        }
    }

    // MARK: - lifecycle

    func start() {
        stop()
        errorMessage = nil
        errorDetail = nil
        notice = nil
        needsElevation = false

        // Explicit PCM backend + opt-in preference: ask once at launch to
        // start the local sensor service before trying to connect to it.
        if backend == 2 && autoStartPcmService && !pcmAutoStartAttempted {
            pcmAutoStartAttempted = true
            if !PrivilegedLauncher.pcmSensorServerRunning() {
                if let failure = PrivilegedLauncher.startPcmSensorServer(),
                   failure != "headless test" {
                    status = LText(LK.statusBackendFailed)
                    errorMessage = failure == PrivilegedLauncher.pcmBinaryMissing
                        ? LText(LK.pcmBinaryMissing)
                        : LText(LK.pcmStartFailed, failure)
                    errorDetail = nil
                    return
                }
            }
        }

        let h: UnsafeMutableRawPointer?
        if backend == 2 { // PCM sensor server
            h = pcmEndpoint.withCString { ipm_create(Int32(backend), $0) }
        } else {
            h = ipm_create(Int32(backend), nil)
        }
        guard let opened = h else {
            running = false
            activeBackend = 0
            // Identify the CPU anyway. CPUID + sysctl need no privileges, and a
            // header stuck on "detecting…" reads as a crash rather than as the
            // permission problem it actually is.
            var probe = ipm_cpu_info()
            if ipm_probe_cpu_info(&probe) == 0 {
                var meta = CpuMeta(probe)
                meta.backend = ""   // nothing is serving samples yet
                cpu = meta
            }
            status = LText(LK.statusBackendFailed)
            applyFailure(code: ipm_last_error_code(), raw: String(cString: ipm_last_error(nil)))
            if needsElevation { autoElevate() }
            return
        }
        handle = opened
        activeBackend = Int(ipm_active_backend(opened))

        var info = ipm_cpu_info()
        if ipm_get_cpu_info(opened, &info) == 0 { cpu = CpuMeta(info) }
        _ = ipm_set_interval_ms(opened, UInt32(intervalMs))
        _ = ipm_allow_writes(opened, writesEnabled ? 1 : 0)

        status = LText(LK.statusSampling)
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
        status = LText(LK.statusPaused)
    }

    func restart() { if running { start() } }

    // MARK: - real hardware permission

    /// Turns an enum ipm_error_code into a localized banner. The English text
    /// from the C layer is kept only as a technical detail, and only for the
    /// aggregated failures where it adds information (which endpoints failed).
    private func applyFailure(code: Int32, raw: String) {
        var detail: String? = nil
        switch code {
        case 1:  errorMessage = LText(LK.errKextNotLoaded)
        case 2:  errorMessage = LText(LK.errKextPermission)
        case 3:  errorMessage = LText(LK.errKextProbe)
        case 4:  errorMessage = LText(LK.errKextABI)
        case 5:  errorMessage = LText(LK.errPCMUnreachable);  detail = raw
        case 6:  errorMessage = LText(LK.errPCMNoMetrics);    detail = raw
        case 7:  errorMessage = LText(LK.errNoRealSource);    detail = raw
        case 8:  errorMessage = LText(LK.errSampleFailed)
        default: errorMessage = LText(LK.errorBackend, raw)
        }
        errorDetail = detail
        // A relaunch that came back without root (LaunchServices re-launched it
        // as the console user, AppleScript was sandboxed, ...) must say so
        // instead of re-offering the same password box in a loop.
        if code == 2 && PrivilegedLauncher.elevationAttempted && !PrivilegedLauncher.isRoot {
            errorMessage = LText(LK.errorElevationNoRoot)
            errorDetail = raw
            needsElevation = true   // manual retry stays available
            return
        }
        // Only "driver present but not root" is fixed by relaunching elevated.
        // A missing or mismatched driver needs a reinstall, not a password.
        needsElevation = (code == 2) && elevationPossible
    }

    private var elevationPossible: Bool {
        !PrivilegedLauncher.isRoot
            && !PrivilegedLauncher.isHeadlessTest
            && !PrivilegedLauncher.elevationAttempted
    }

    /// Live data is the point of this app, so a permission failure asks for
    /// the password by itself instead of waiting for the user to find a button.
    /// Set IPM_NO_AUTO_ELEVATION=1 to keep the prompt manual.
    private func autoElevate() {
        guard !autoElevationStarted else { return }
        guard ProcessInfo.processInfo.environment["IPM_NO_AUTO_ELEVATION"] == nil else { return }
        autoElevationStarted = true
        autoElevating = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self = self else { return }
            self.relaunchWithAdministrator(language: Localization.persistedLanguage)
        }
    }

    func relaunchWithAdministrator(language: AppLanguage) {
        if let failure = PrivilegedLauncher.relaunchAsAdministrator(language: language) {
            autoElevating = false
            if failure == "headless test" { return }
            // Cancelling the system dialog is not an error state: keep the
            // banner (so the user can retry) and say what happened.
            errorMessage = nil
            errorDetail = nil
            notice = LText(LK.elevationCanceled)
            needsElevation = true
            status = LText(LK.statusBackendFailed)
            return
        }
        status = LText(LK.statusWaitingPermission)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            NSApp.terminate(nil)
        }
    }

    func setInterval(_ ms: Int) {
        intervalMs = ms
        if let h = handle { _ = ipm_set_interval_ms(h, UInt32(ms)) }
        if running { restart() }
    }

    func setWritesEnabled(_ on: Bool) {
        writesEnabled = on
        if let h = handle { _ = ipm_allow_writes(h, on ? 1 : 0) }
        notice = on ? LText(LK.engineWritesOn) : LText(LK.engineWritesOff)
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
                self.errorDetail = nil
            } else {
                self.applyFailure(code: ipm_last_error_code(),
                                  raw: String(cString: ipm_last_error(h)))
            }
        }
    }

    // MARK: - control plane (explicitly opt-in)

    private func writeCheck() -> (UnsafeMutableRawPointer, Double)? {
        guard writesEnabled else {
            errorMessage = LText(LK.engineEnableWritesFirst)
            return nil
        }
        guard let h = handle else { errorMessage = LText(LK.engineNotSampling); return nil }
        return (h, 0)
    }

    func applyPl1() {
        guard let (h, _) = writeCheck() else { return }
        guard let v = Double(pl1Input), v > 0 else { errorMessage = LText(LK.engineInvalidPL1); return }
        if ipm_write_pl1(h, v) != 0 { applyFailure(code: ipm_last_error_code(), raw: String(cString: ipm_last_error(h))) }
        else { notice = LText(LK.enginePL1Written, String(format: "%.1f", v)) }
    }

    func applyPl2() {
        guard let (h, _) = writeCheck() else { return }
        guard let v = Double(pl2Input), v > 0 else { errorMessage = LText(LK.engineInvalidPL2); return }
        if ipm_write_pl2(h, v) != 0 { applyFailure(code: ipm_last_error_code(), raw: String(cString: ipm_last_error(h))) }
        else { notice = LText(LK.enginePL2Written, String(format: "%.1f", v)) }
    }

    func applyEpp() {
        guard let (h, _) = writeCheck() else { return }
        guard let v = UInt32(eppInput), v <= 255 else { errorMessage = LText(LK.engineInvalidEPP); return }
        if ipm_write_hwp_epp(h, v) != 0 { applyFailure(code: ipm_last_error_code(), raw: String(cString: ipm_last_error(h))) }
        else { notice = LText(LK.engineEPPWritten, String(v)) }
    }

    // MARK: - CSV export

    func requestExport(title: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let panel = NSSavePanel()
            panel.title = title
            panel.nameFieldStringValue = self.defaultCsvName()
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do {
                try self.exportCsv(to: url)
                self.notice = LText(LK.engineExported, String(self.history.count), url.lastPathComponent)
            } catch {
                self.errorMessage = LText(LK.engineExportFailed, error.localizedDescription)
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
        out += "pkg_c2,pkg_c3,pkg_c6,pkg_c7,pkg_c8,pkg_c9,pkg_c10,"
        out += "core_c3,core_c6,core_c7,cstate_valid,"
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
                f4(r.pkgC8), f4(r.pkgC9), f4(r.pkgC10),
                f4(r.coreC3), f4(r.coreC6), f4(r.coreC7), String(r.cstateValid),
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
