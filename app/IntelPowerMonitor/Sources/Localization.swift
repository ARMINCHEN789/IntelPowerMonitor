// SPDX-License-Identifier: BSD-3-Clause
// UI language selection. Chinese and English live in two separate files and
// are never merged: the selected pack supplies every string on its own.
import SwiftUI
import Foundation

enum AppLanguage: String, CaseIterable, Identifiable {
    case chinese = "zh-Hans"
    case english = "en"

    var id: String { rawValue }

    /// Language names are intentionally shown in their own language.
    var nativeName: String {
        switch self {
        case .chinese: return "简体中文"
        case .english: return "English"
        }
    }

    static func systemDefault() -> AppLanguage {
        let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
        return preferred.hasPrefix("zh") ? .chinese : .english
    }
}

/// Every visible string key. Keeping keys here prevents a typo in one view
/// from silently producing a missing translation.
enum LK {
    static let appTagline = "app.tagline"
    static let languageMenu = "language.menu"
    static let themeLabel = "theme.label"
    static let themeSystem = "theme.system"
    static let themeDark = "theme.dark"
    static let themeLight = "theme.light"
    static let tabOverview = "tab.overview"
    static let tabDomains = "tab.domains"
    static let tabHardware = "tab.hardware"
    static let tabControl = "tab.control"
    static let tabPerCore = "tab.percore"
    static let perCoreHint = "percore.hint"
    static let perCoreGroupP = "percore.groupP"
    static let perCoreGroupE = "percore.groupE"
    static let perCoreGroupLogical = "percore.groupLogical"
    static let perCoreSummary = "percore.summary"
    static let perCoreCoreLabel = "percore.coreLabel"
    static let perCoreEmpty = "percore.empty"
    static let perCoreIPC = "percore.ipc"
    static let perCoreNA = "percore.na"
    static let perCorePmcHelp = "percore.pmcHelp"
    static let chipLive = "chip.live"
    static let chipBackendFailed = "chip.backendFailed"
    static let chipThrottle = "chip.throttle"
    static let chipThermal = "chip.thermal"
    static let chipPowerLimit = "chip.powerLimit"
    static let chipCurrentLimit = "chip.currentLimit"
    static let chipVRThermal = "chip.vrThermal"
    static let backendPickerTitle = "backend.pickerTitle"

    static let menuMonitor = "menu.monitor"
    static let menuStartSampling = "menu.startSampling"
    static let menuPauseSampling = "menu.pauseSampling"
    static let menuExportCSV = "menu.exportCSV"

    static let backendLabel = "backend.label"
    static let backendAuto = "backend.auto"
    static let backendKext = "backend.kext"
    static let backendPCM = "backend.pcm"
    static let backendDemo = "backend.demo"
    static let backendEndpoint = "backend.endpoint"
    // Names of the backend that actually serves samples (AUTO resolves to one
    // of these), shown in the CPU header instead of the raw English string.
    static let backendNameKext = "backend.name.kext"
    static let backendNamePCM = "backend.name.pcm"
    static let backendNameDemo = "backend.name.demo"
    static let backendNameUnknown = "backend.name.unknown"
    static let intervalLabel = "interval.label"
    static let buttonStart = "button.start"
    static let buttonPause = "button.pause"
    static let buttonExportCSV = "button.exportCSV"
    static let buttonCPUSupport = "button.cpuSupport"
    static let buttonAbout = "button.about"
    static let buttonClose = "button.close"
    static let buttonRetry = "button.retry"
    static let buttonWrite = "button.write"

    static let metricPackageTitle = "metric.package.title"
    static let metricPackageSubtitle = "metric.package.subtitle"
    static let metricSystemTitle = "metric.system.title"
    static let metricSystemSubtitle = "metric.system.subtitle"
    static let metricTempTitle = "metric.temp.title"
    static let metricTempSubtitle = "metric.temp.subtitle"
    static let metricTempUnavailable = "metric.temp.unavailable"
    static let metricFreqTitle = "metric.freq.title"
    static let metricFreqSubtitle = "metric.freq.subtitle"

    // Dashboard cards follow the reference layout: title / big value /
    // one line of live detail / one "min · avg · max" line.
    static let metricUtilTitle = "metric.util.title"
    static let metricWaiting = "metric.waiting"
    static let metricRange = "metric.range"
    static let metricPackageDetail = "metric.package.detail"
    static let metricFreqDetail = "metric.freq.detail"
    static let metricTempDetail = "metric.temp.detail"
    static let metricUtilDetail = "metric.util.detail"

    static let chartSection = "chart.section"
    static let chartDetail = "chart.detail"
    static let chartPackageTitle = "chart.package.title"
    static let chartPackageFootnote = "chart.package.footnote"
    static let chartFreqTitle = "chart.freq.title"
    static let chartFreqFootnote = "chart.freq.footnote"
    static let chartTempTitle = "chart.temp.title"
    static let chartTempFootnote = "chart.temp.footnote"
    static let chartC6Title = "chart.c6.title"
    static let chartC6Footnote = "chart.c6.footnote"
    static let chartWaiting = "chart.waiting"

    static let chartPackageSubtitle = "chart.package.subtitle"
    static let chartFreqSubtitle = "chart.freq.subtitle"
    static let chartTempSubtitle = "chart.temp.subtitle"
    static let chartUtilTitle = "chart.util.title"
    static let chartUtilSubtitle = "chart.util.subtitle"
    static let chartRefPL1 = "chart.ref.pl1"
    static let chartRefMaxTemp = "chart.ref.maxTemp"
    static let legendPackage = "legend.package"
    static let legendCores = "legend.cores"
    static let legendGraphics = "legend.graphics"
    static let legendDRAM = "legend.dram"
    static let legendP = "legend.p"
    static let legendE = "legend.e"
    static let legendAll = "legend.all"
    static let legendPeak = "legend.peak"
    static let legendPkgTemp = "legend.pkgtemp"
    static let legendCoreTemp = "legend.coreTemp"
    static let legendUtil = "legend.util"
    static let statusBar = "status.bar"

    static let domainSection = "domain.section"
    static let domainDetail = "domain.detail"
    static let domainPackage = "domain.pkg"
    static let domainCores = "domain.cores"
    static let domainGraphics = "domain.graphics"
    static let domainSystem = "domain.system"
    static let domainDRAM = "domain.dram"
    static let domainServerOnly = "domain.serverOnly"
    static let domainJoules = "domain.joules"
    static let domainUnavailable = "domain.unavailable"

    static let cpuDetecting = "cpu.detecting"
    static let cpuUnavailable = "cpu.unavailable"
    static let cpuTableUnknown = "cpu.tableUnknown"
    static let cpuHybrid = "cpu.hybrid"
    static let cpuSimulated = "cpu.simulated"
    static let cpuFamily = "cpu.family"
    static let cpuReport = "cpu.report"
    static let cpuReportUnavailable = "cpu.reportUnavailable"
    static let cpuBackend = "cpu.backend"

    static let limitsTitle = "limits.title"
    static let limitsDetail = "limits.detail"
    static let limitPL1 = "limit.pl1"
    static let limitPL2 = "limit.pl2"
    static let limitTDP = "limit.tdp"
    static let limitMax = "limit.max"
    static let limitEnabled = "limit.enabled"
    static let limitDisabled = "limit.disabled"
    static let limitBarPL1Max = "limit.bar.pl1max"
    static let limitBarPL2Max = "limit.bar.pl2max"
    static let limitBarCurrentPL2 = "limit.bar.currentpl2"
    static let limitsNote = "limits.note"

    static let topologyTitle = "topology.title"
    static let topologyDetail = "topology.detail"
    static let topologyPThreads = "topology.pThreads"
    static let topologyEThreads = "topology.eThreads"
    static let topologyLPThreads = "topology.lpThreads"
    static let topologyLogicalThreads = "topology.logicalThreads"
    static let topologyPAverage = "topology.pAverage"
    static let topologyEAverage = "topology.eAverage"
    static let topologyVID = "topology.vid"
    static let topologyNote = "topology.note"

    static let cstateTitle = "cstate.title"
    static let cstateDetail = "cstate.detail"
    static let cstateUnavailable = "cstate.unavailable"

    static let throttleTitle = "throttle.title"
    static let throttleDetail = "throttle.detail"
    static let throttleLive = "throttle.live"
    static let throttleNone = "throttle.none"
    static let throttleSticky = "throttle.sticky"
    static let throttleNoHistory = "throttle.noHistory"
    static let throttleRaw = "throttle.raw"
    static let throttleUnavailable = "throttle.unavailable"

    static let controlTitle = "control.title"
    static let controlDetail = "control.detail"
    static let controlAllow = "control.allow"
    static let controlRootHint = "control.rootHint"
    static let controlConfirmTitle = "control.confirmTitle"
    static let controlConfirmButton = "control.confirmButton"
    static let controlCancel = "control.cancel"
    static let controlConfirmMessage = "control.confirmMessage"
    static let controlHint = "control.hint"

    static let tableTitle = "table.title"
    static let tableCopy = "table.copy"
    static let tableSearch = "table.search"
    static let tableSummary = "table.summary"
    static let tableColModel = "table.col.model"
    static let tableColCodename = "table.col.codename"
    static let tableColGeneration = "table.col.generation"
    static let tableColMicroarch = "table.col.microarch"
    static let tableColSegment = "table.col.segment"
    static let tableColHybrid = "table.col.hybrid"
    static let tableColDomains = "table.col.domains"
    static let tableThisMachine = "table.thisMachine"
    static let tableDetail = "table.detail"
    static let tableSource = "table.source"
    static let tableCopyCSV = "table.copyCSV"
    static let tableEmpty = "table.empty"
    static let tableHint = "table.hint"

    static let aboutVersionTitle = "about.versionTitle"
    static let aboutBuild = "about.build"
    static let aboutSummary = "about.summary"
    static let aboutArchitecture = "about.architecture"
    static let aboutArchitectureBody = "about.architectureBody"
    static let aboutSources = "about.sources"
    static let aboutSourcesBody = "about.sourcesBody"
    static let aboutNotes = "about.notes"
    static let aboutNotesBody = "about.notesBody"

    static let footerVersion = "footer.version"
    static let footerDemo = "footer.demo"
    static let bannerClose = "banner.close"
    static let pcmHelperTitle = "pcm.helper.title"
    static let pcmHelperMessage = "pcm.helper.message"
    static let pcmStartServer = "pcm.startServer"
    static let pcmServerRunning = "pcm.serverRunning"
    static let pcmAdvanced = "pcm.advanced"
    static let pcmEndpointReset = "pcm.endpointReset"
    static let pcmStarted = "pcm.started"
    static let pcmStartFailed = "pcm.startFailed"
    static let pcmBinaryMissing = "pcm.binaryMissing"
    static let pcmAutoStart = "pcm.autoStart"
    static let menuShowWindow = "menu.showWindow"
    static let menuHideWindow = "menu.hideWindow"
    static let menuQuit = "menu.quit"
    static let menuLivePower = "menu.livePower"
    static let menuWaiting = "menu.waiting"

    static let statusNotStarted = "status.notStarted"
    static let statusSampling = "status.sampling"
    static let statusPaused = "status.paused"
    static let statusBackendFailed = "status.backendFailed"
    static let statusWaitingPermission = "status.waitingPermission"

    static let errorBackend = "error.backend"
    static let errorDetail = "error.detail"
    // One entry per enum ipm_error_code value, so the banner explains the
    // failure in the user's language instead of echoing the C++ message.
    static let errKextNotLoaded = "error.kextNotLoaded"
    static let errKextPermission = "error.kextPermission"
    static let errKextProbe = "error.kextProbe"
    static let errKextABI = "error.kextABI"
    static let errPCMUnreachable = "error.pcmUnreachable"
    static let errPCMNoMetrics = "error.pcmNoMetrics"
    static let errNoRealSource = "error.noRealSource"
    static let errSampleFailed = "error.sampleFailed"
    static let errorElevationFailed = "error.elevationFailed"
    static let errorElevationNoRoot = "error.elevationNoRoot"
    static let elevationTitle = "elevation.title"
    static let elevationMessage = "elevation.message"
    static let elevationRestart = "elevation.restart"
    static let elevationCancel = "elevation.cancel"
    static let elevationCanceled = "elevation.canceled"
    static let elevationNotice = "elevation.notice"
    static let elevationAuto = "elevation.auto"

    static let engineEnableWritesFirst = "engine.enableWritesFirst"
    static let engineNotSampling = "engine.notSampling"
    static let engineInvalidPL1 = "engine.invalidPL1"
    static let engineInvalidPL2 = "engine.invalidPL2"
    static let engineInvalidEPP = "engine.invalidEPP"
    static let enginePL1Written = "engine.pl1Written"
    static let enginePL2Written = "engine.pl2Written"
    static let engineEPPWritten = "engine.eppWritten"
    static let engineWritesOn = "engine.writesOn"
    static let engineWritesOff = "engine.writesOff"
    static let engineExportTitle = "engine.exportTitle"
    static let engineExported = "engine.exported"
    static let engineExportFailed = "engine.exportFailed"

    static let reasonProchot = "reason.prochot"
    static let reasonThermal = "reason.thermal"
    static let reasonResidency = "reason.residency"
    static let reasonRATL = "reason.ratl"
    static let reasonVRThermal = "reason.vrThermal"
    static let reasonVRTDC = "reason.vrTdc"
    static let reasonEDP = "reason.edp"
    static let reasonCorePower = "reason.corePower"
    static let reasonPackagePL1 = "reason.pkgPl1"
    static let reasonPackagePL2 = "reason.pkgPl2"
    static let reasonMaxTurbo = "reason.maxTurbo"
    static let reasonTurboTransition = "reason.turboTransition"
}

struct LanguagePack {
    let language: AppLanguage
    let table: [String: String]

    func text(_ key: String) -> String {
        table[key] ?? key
    }
}

/// A localizable string captured at message-creation time. The visible text is
/// resolved when the view draws, so switching language also re-renders status
/// and error banners instead of leaving the previous language behind.
struct LText {
    let key: String
    var args: [String]

    init(_ key: String, _ args: String...) {
        self.key = key
        self.args = args
    }
}

final class Localization: ObservableObject {
    @Published var language: AppLanguage {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: Self.defaultsKey)
        }
    }

    private static let defaultsKey = "IPM.AppLanguage"

    /// The language the app should come back with after a privileged relaunch.
    /// The engine has no Localization reference, so it reads the same store.
    static var persistedLanguage: AppLanguage {
        if let override = CommandLine.arguments
            .first(where: { $0.hasPrefix("--language=") })?
            .dropFirst("--language=".count),
           let lang = AppLanguage(rawValue: String(override)) {
            return lang
        }
        if let saved = UserDefaults.standard.string(forKey: defaultsKey),
           let lang = AppLanguage(rawValue: saved) {
            return lang
        }
        return AppLanguage.systemDefault()
    }

    private let chinesePack = LanguagePack(language: .chinese, table: ChineseLanguagePack.table)
    private let englishPack = LanguagePack(language: .english, table: EnglishLanguagePack.table)

    init() {
        // The two packs must cover exactly the same keys. This is deliberately
        // a hard check: a half-translated build is not allowed to ship.
        precondition(
            Set(ChineseLanguagePack.table.keys) == Set(EnglishLanguagePack.table.keys),
            "Chinese and English language packs must contain the same keys"
        )
        if let override = CommandLine.arguments
            .first(where: { $0.hasPrefix("--language=") })?
            .dropFirst("--language=".count),
           let lang = AppLanguage(rawValue: String(override)) {
            language = lang
        } else if let saved = UserDefaults.standard.string(forKey: Self.defaultsKey),
                  let lang = AppLanguage(rawValue: saved) {
            language = lang
        } else {
            language = AppLanguage.systemDefault()
        }
    }

    private var currentPack: LanguagePack {
        language == .chinese ? chinesePack : englishPack
    }

    func t(_ key: String) -> String { currentPack.text(key) }

    func t(_ text: LText) -> String {
        guard !text.args.isEmpty else { return t(text.key) }
        return String(format: t(text.key), arguments: text.args)
    }
}
