// SPDX-License-Identifier: BSD-3-Clause
// Main dashboard: gauges, live charts, energy domains, limits, topology,
// C-states, throttling and the opt-in power-control plane.
import SwiftUI
import AppKit

private func fmt(_ v: Double?, _ digits: Int = 1) -> String {
    String(format: "%.\(digits)f", v ?? 0)
}

/// Package C-state footer text, built only from rows this CPU actually exposes.
private func cstateSummary(_ r: Reading?) -> String {
    guard let r = r else { return "—" }
    let states: [(String, UInt32, Double)] = [
        ("C2", CS.pkgC2, r.pkgC2), ("C3", CS.pkgC3, r.pkgC3),
        ("C6", CS.pkgC6, r.pkgC6), ("C7", CS.pkgC7, r.pkgC7),
        ("C8", CS.pkgC8, r.pkgC8), ("C9", CS.pkgC9, r.pkgC9),
        ("C10", CS.pkgC10, r.pkgC10),
    ]
    let parts = states.compactMap { label, bit, value -> String? in
        guard r.cstateValid & bit != 0 else { return nil }
        return "PKG \(label) \(fmt(value * 100, 0))%"
    }
    return parts.isEmpty ? "—" : parts.joined(separator: " / ")
}

// Reports the width available to the dashboard content so the grid can change
// its column count when the user drags the window smaller or larger.
private struct WidthPrefKey: PreferenceKey {
    static var defaultValue: CGFloat = 844
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

struct ContentView: View {
    @EnvironmentObject private var engine: MonitorEngine
    @EnvironmentObject private var l10n: Localization
    @State private var showCpuTable = false
    @State private var showAbout = false
    @State private var contentWidth: CGFloat = 844
    @State private var selectedTab: Int = {
        // Test hook: open a specific tab on launch for UI verification.
        // Normal launches always start on the overview tab.
        let raw = ProcessInfo.processInfo.environment["IPM_INITIAL_TAB"] ?? ""
        return (0...4).contains(Int(raw) ?? -1) ? Int(raw)! : 0
    }()
    @AppStorage("IPM.DashboardTheme") private var themeRaw = DashboardTheme.system.rawValue
    @StateObject private var appearance = SystemAppearance()

    private var theme: DashboardTheme {
        DashboardTheme(rawValue: themeRaw) ?? .system
    }

    private var r: Reading? { engine.latest }
    private var valid: UInt32 { r?.valid ?? 0 }
    private func has(_ bit: UInt32) -> Bool { valid & bit != 0 }

    private func series(_ key: KeyPath<Reading, Double>) -> [Double] {
        engine.history.map { $0[keyPath: key] }
    }

    // Adaptive layout: compact by default, expands back to the full layout
    // when the window is dragged wider. Thresholds use the content width
    // (window width minus the 18 pt padding on each side).
    private var overviewColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12),
              count: contentWidth >= 720 ? 4 : 2)
    }
    private var chartColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12),
              count: contentWidth >= 720 ? 2 : 1)
    }
    private var domainColumns: [GridItem] {
        let n = contentWidth >= 1000 ? 5 : (contentWidth >= 700 ? 3 : 2)
        return Array(repeating: GridItem(.flexible(), spacing: 12), count: n)
    }
    private var twoColumnDetails: Bool { contentWidth >= 940 }

    private func applyWidth(_ w: CGFloat) {
        contentWidth = max(0, w)
        if ProcessInfo.processInfo.environment["IPM_DEBUG_LAYOUT"] != nil {
            let nOver  = contentWidth >= 720 ? 4 : 2
            let nChart = contentWidth >= 720 ? 2 : 1
            let nDom   = contentWidth >= 1000 ? 5 : (contentWidth >= 700 ? 3 : 2)
            let two    = contentWidth >= 940
            FileHandle.standardError.write(Data((
                "IPM_LAYOUT w=\(Int(contentWidth)) overview=\(nOver) charts=\(nChart) "
                + "domains=\(nDom) twoCol=\(two)\n").utf8))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            GadgetHeader(showCpuTable: $showCpuTable,
                         showAbout: $showAbout,
                         themeRaw: $themeRaw)
            Divider()
            GadgetTabs(selected: $selectedTab)

            if let err = engine.errorMessage {
                Banner(text: err, detail: engine.errorDetail,
                       color: .red, icon: "exclamationmark.triangle.fill")
                if engine.backend == 2 || engine.activeBackend == 2 {
                    PcmHelperBar()
                }
            }
            if engine.needsElevation {
                ElevationBanner()
            }
            if let note = engine.notice {
                Banner(text: note, detail: nil, color: .orange, icon: "info.circle.fill")
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if engine.errorMessage == nil && selectedTab == 0 {
                        GadgetAlertStrip()
                    }
                    tabContent
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            GadgetStatusBar()
        }
        .background(Color(NSColor.windowBackgroundColor))
        // Force a concrete scheme: with nil (system) SwiftUI can keep the
        // window's initial palette until relaunch on some macOS versions.
        // The observer flips this value when the OS appearance changes.
        .preferredColorScheme(theme.resolvedScheme(appearance.scheme))
        .background(GeometryReader { geo in
            Color.clear.preference(key: WidthPrefKey.self, value: geo.size.width)
        })
        .onPreferenceChange(WidthPrefKey.self) { w in
            applyWidth(w)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResizeNotification)) { note in
            guard let w = note.object as? NSWindow, w.isVisible else { return }
            let active = NSApp.keyWindow ?? NSApp.mainWindow
                ?? NSApp.windows.first(where: { $0.isVisible })
            guard w === active else { return }
            applyWidth(w.contentRect(forFrameRect: w.frame).width - 36)
        }
        .onAppear {
            if !engine.running { engine.start() }
            dumpResolvedTextIfRequested()
        }
        .onChange(of: appearance.scheme) { newScheme in
            if ProcessInfo.processInfo.environment["IPM_DEBUG_UI"] == "1" {
                FileHandle.standardError.write(Data(("IPM_APPEARANCE \(newScheme)\n").utf8))
            }
        }
        .onChange(of: engine.latest?.seq) { _ in
            // Re-emit once the first real sample has arrived.
            if ProcessInfo.processInfo.environment["IPM_DEBUG_UI"] == "1",
               let n = engine.latest?.cores.count, n > 0 {
                let pN = engine.latest?.cores.filter { $0.isP }.count ?? 0
                let eN = engine.latest?.cores.filter { $0.isE }.count ?? 0
                FileHandle.standardError.write(Data(("IPM_PERCORE count=\(n) P=\(pN) E=\(eN)\n").utf8))
            }
        }
        .sheet(isPresented: $showCpuTable) {
            CpuTableSheet(json: engine.cpuTableJSON,
                          currentModel: String(format: "0x%02X", engine.cpu.model))
        }
        .sheet(isPresented: $showAbout) { AboutSheet() }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch selectedTab {
        case 0:
            overviewCards
            chartSection
        case 1:
            perCoreSection
        case 2:
            domainSection
            PowerLimitsCard()
            TopologyCard()
        case 3:
            CStateCard()
            ThrottleCard()
        default:
            VStack(spacing: 14) {
                if engine.backend == 2 || engine.activeBackend == 2 {
                    PcmHelperBar()
                }
                GadgetBackendPicker()
                // Power-control (MSR writes) intentionally removed: this app
                // is read-only so a mis-click can never change CPU limits.
            }
        }
    }

    /// Per-core view: P-core and E-core card grids with real telemetry where
    /// the backend provides it. Fields the backend cannot measure (IPC)
    /// render as N/A rather than a fabricated value.
    private var perCoreSection: some View {
        let cores = engine.latest?.cores ?? []
        let pCores = cores.filter { $0.isP }
        let eCores = cores.filter { $0.isE }
        let tj = engine.latest?.tjmaxC ?? 100

        return VStack(alignment: .leading, spacing: 12) {
            if cores.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "cpu")
                        .font(.system(size: 28, weight: .medium))
                        .foregroundColor(.secondary.opacity(0.6))
                    Text(l10n.t(LK.perCoreEmpty))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, minHeight: 220)
                .background(Color.secondary.opacity(0.06))
                .cornerRadius(12)
            } else {
                Text(l10n.t(LK.perCoreHint))
                    .font(.caption2)
                    .foregroundColor(.secondary)
                if !pCores.isEmpty {
                    CoreGroupSection(title: l10n.t(LK.perCoreGroupP),
                                     accent: .orange, cores: pCores, tjMax: tj,
                                     l10n: l10n, isSimulated: engine.isSimulated)
                }
                if !eCores.isEmpty {
                    CoreGroupSection(title: l10n.t(LK.perCoreGroupE),
                                     accent: .blue, cores: eCores, tjMax: tj,
                                     l10n: l10n, isSimulated: engine.isSimulated)
                }
            }
        }
    }

    /// Opt-in (IPM_DEBUG_UI=1) dump of the strings the window is about to
    /// show, so banner/wording regressions can be checked without a GUI
    /// session or a screenshot.
    private func dumpResolvedTextIfRequested() {
        guard ProcessInfo.processInfo.environment["IPM_DEBUG_UI"] == "1" else { return }
        let fields: [(String, String)] = [
            ("language", l10n.language.rawValue),
            ("backend_pick", l10n.t(engine.backend == 0 ? LK.backendAuto
                                    : engine.backend == 1 ? LK.backendKext
                                    : engine.backend == 2 ? LK.backendPCM : LK.backendDemo)),
            ("backend_display", l10n.t(engine.backendDisplay)),
            ("status", l10n.t(engine.status)),
            ("error", engine.errorMessage.map { l10n.t($0) } ?? "-"),
            ("detail", engine.errorDetail ?? "-"),
            ("elevation_offered", engine.needsElevation ? "yes" : "no"),
            ("auto_elevating", engine.autoElevating ? "yes" : "no"),
            ("elevation_title", l10n.t(LK.elevationTitle)),
            ("cpu", engine.cpu.brand.isEmpty ? "-" : engine.cpu.brand),
            ("cpu_ids", String(format: "family 0x%X model 0x%02X step %d · %uC/%uT",
                               engine.cpu.family, engine.cpu.model,
                               engine.cpu.stepping, engine.cpu.cores, engine.cpu.threads)),
            ("percore", "\(engine.latest?.cores.count ?? 0) cores"),
        ]
        let line = fields.map { "\($0.0)=\($0.1)" }.joined(separator: " | ")
        FileHandle.standardError.write(Data(("IPM_UI " + line + "\n").utf8))
    }

    // MARK: - top gauges

    // MARK: - helpers for the reference-style dashboard

    private func stats(_ key: KeyPath<Reading, Double>, digits: Int = 1) -> (String, String, String) {
        let vals = series(key)
        guard !vals.isEmpty else { return (fmt(0, digits), fmt(0, digits), fmt(0, digits)) }
        let mn = vals.min() ?? 0
        let mx = vals.max() ?? 0
        let avg = vals.reduce(0, +) / Double(vals.count)
        return (fmt(mn, digits), fmt(avg, digits), fmt(mx, digits))
    }

    private func rangeText(_ key: KeyPath<Reading, Double>, digits: Int = 1, unit: String) -> String {
        let v = stats(key, digits: digits)
        return l10n.t(LText(LK.metricRange, v.0, v.1, v.2, unit))
    }

    /// C0 activity is not a hardware counter on this platform. Derive it from
    /// the package C-state residency counters (which ARE real MSR reads) and
    /// say so in the UI instead of inventing an IPC / memory-bandwidth value.
    private func activity(_ reading: Reading) -> Double {
        let idle = min(1.0, reading.pkgC2 + reading.pkgC3 + reading.pkgC6 + reading.pkgC7
                            + reading.pkgC8 + reading.pkgC9 + reading.pkgC10)
        return max(0, min(100, (1.0 - idle) * 100))
    }
    private var activitySeries: [Double] { engine.history.map { activity($0) } }
    private func activityRange() -> String {
        let vals = activitySeries
        guard !vals.isEmpty else {
            return l10n.t(LText(LK.metricRange, "0.0", "0.0", "0.0", "%"))
        }
        let mn = vals.min() ?? 0, mx = vals.max() ?? 0
        let avg = vals.reduce(0, +) / Double(vals.count)
        return l10n.t(LText(LK.metricRange, fmt(mn), fmt(avg), fmt(mx), "%"))
    }

    // MARK: - top gauges (reference layout)

    private var overviewCards: some View {
        let sampling = engine.running && r != nil
        return LazyVGrid(columns: overviewColumns, spacing: 12) {
            MetricCard(title: l10n.t(LK.metricPackageTitle),
                       value: sampling && has(Dom.package) ? fmt(r?.packageW) : "—",
                       unit: "W",
                       detail: sampling && has(Dom.package)
                            ? l10n.t(LText(LK.metricPackageDetail, fmt(r?.coresW), fmt(r?.graphicsW)))
                            : l10n.t(LK.metricWaiting),
                       range: rangeText(\.packageW, digits: 1, unit: "W"),
                       color: .orange, dot: .orange,
                       sparkline: Array(series(\.packageW).suffix(60)))

            MetricCard(title: l10n.t(LK.metricFreqTitle),
                       value: sampling && has(Dom.freq) ? fmt(r?.effGHz, 2) : "—",
                       unit: "GHz",
                       detail: sampling && has(Dom.freq)
                            ? l10n.t(LText(LK.metricFreqDetail, fmt(r?.pGHz, 2), fmt(r?.eGHz, 2)))
                            : l10n.t(LK.metricWaiting),
                       range: rangeText(\.effGHz, digits: 2, unit: "GHz"),
                       color: .blue, dot: .blue,
                       sparkline: Array(series(\.effGHz).suffix(60)))

            MetricCard(title: l10n.t(LK.metricTempTitle),
                       value: sampling && has(Dom.temp) ? fmt(r?.pkgTempC, 0) : "—",
                       unit: "°C",
                       detail: sampling && has(Dom.temp)
                            ? l10n.t(LText(LK.metricTempDetail, fmt(r?.coreTempC, 0),
                                           fmt(max(0, (r?.tjmaxC ?? 100) - (r?.pkgTempC ?? 0)), 0)))
                            : l10n.t(LK.metricWaiting),
                       range: rangeText(\.pkgTempC, digits: 0, unit: "°C"),
                       color: .red, dot: .red,
                       sparkline: Array(series(\.pkgTempC).suffix(60)))

            MetricCard(title: l10n.t(LK.metricUtilTitle),
                       value: sampling && has(Dom.cstate) ? fmt(activity(r!), 1) : "—",
                       unit: "%",
                       detail: sampling && has(Dom.cstate)
                            ? l10n.t(LK.metricUtilDetail) : l10n.t(LK.metricWaiting),
                       range: activityRange(),
                       color: .green, dot: .green,
                       sparkline: Array(activitySeries.suffix(60)))
        }
    }

    // MARK: - charts (reference layout: subtitle + multi-series + legend)

    private var chartSection: some View {
        let pl1 = r?.pl1W ?? 0
        let pl2 = r?.pl2W ?? 0
        let tjmax = max(r?.tjmaxC ?? 100, 100)
        return VStack(alignment: .leading, spacing: 12) {
            SectionTitle(text: l10n.t(LK.chartSection),
                         detail: l10n.t(LText(LK.chartDetail, String(engine.history.count), String(engine.intervalMs))))
            LazyVGrid(columns: chartColumns, spacing: 12) {
                ChartCard(title: l10n.t(LK.chartPackageTitle),
                          subtitle: l10n.t(LK.chartPackageSubtitle),
                          current: has(Dom.package) ? fmt(r?.packageW) : "—", unit: "W",
                          tint: .orange,
                          series: [
                            ChartSeries(id: 0, values: series(\.packageW), color: .orange),
                            ChartSeries(id: 1, values: series(\.coresW), color: .blue),
                            ChartSeries(id: 2, values: series(\.graphicsW), color: .purple),
                            ChartSeries(id: 3, values: series(\.dramW), color: .green)
                          ],
                          fixedMax: pl2 > 0 ? max(pl2 * 1.15, 45) : nil,
                          refLine: pl1 > 0 ? ChartRefLine(value: pl1,
                                                          label: l10n.t(LText(LK.chartRefPL1, fmt(pl1, 0))),
                                                          color: .orange) : nil,
                          axisDigits: 0, axisSuffix: "W",
                          legend: [
                            LegendItem(id: 0, label: l10n.t(LK.legendPackage), color: .orange),
                            LegendItem(id: 1, label: l10n.t(LK.legendCores), color: .blue),
                            LegendItem(id: 2, label: l10n.t(LK.legendGraphics), color: .purple),
                            LegendItem(id: 3, label: l10n.t(LK.legendDRAM), color: .green)
                          ])

                ChartCard(title: l10n.t(LK.chartFreqTitle),
                          subtitle: l10n.t(LK.chartFreqSubtitle),
                          current: has(Dom.freq) ? fmt(r?.effGHz, 2) : "—", unit: "GHz",
                          tint: .blue,
                          series: [
                            ChartSeries(id: 0, values: series(\.pGHz), color: .blue),
                            ChartSeries(id: 1, values: series(\.eGHz), color: .teal),
                            ChartSeries(id: 2, values: series(\.effGHz), color: .cyan),
                            ChartSeries(id: 3, values: series(\.freqGHz), color: .orange)
                          ],
                          zeroBased: false, axisDigits: 1,
                          legend: [
                            LegendItem(id: 0, label: l10n.t(LK.legendP), color: .blue),
                            LegendItem(id: 1, label: l10n.t(LK.legendE), color: .teal),
                            LegendItem(id: 2, label: l10n.t(LK.legendAll), color: .cyan),
                            LegendItem(id: 3, label: l10n.t(LK.legendPeak), color: .orange)
                          ])

                ChartCard(title: l10n.t(LK.chartTempTitle),
                          subtitle: l10n.t(LText(LK.chartTempSubtitle, fmt(tjmax, 0))),
                          current: has(Dom.temp) ? fmt(r?.pkgTempC, 0) : "—", unit: "°C",
                          tint: .red,
                          series: [
                            ChartSeries(id: 0, values: series(\.pkgTempC), color: .red),
                            ChartSeries(id: 1, values: series(\.coreTempC), color: .pink)
                          ],
                          fixedMax: tjmax, zeroBased: true,
                          refLine: ChartRefLine(value: tjmax,
                                                label: l10n.t(LText(LK.chartRefMaxTemp, fmt(tjmax, 0))),
                                                color: .red),
                          axisDigits: 0, axisSuffix: "°",
                          legend: [
                            LegendItem(id: 0, label: l10n.t(LK.legendPkgTemp), color: .red),
                            LegendItem(id: 1, label: l10n.t(LK.legendCoreTemp), color: .pink)
                          ])

                ChartCard(title: l10n.t(LK.chartUtilTitle),
                          subtitle: l10n.t(LK.chartUtilSubtitle),
                          current: has(Dom.cstate) && r != nil ? fmt(activity(r!), 1) : "—", unit: "%",
                          tint: .green,
                          series: [ChartSeries(id: 0, values: activitySeries, color: .green)],
                          fixedMax: 100, axisDigits: 0, axisSuffix: "%",
                          legend: [LegendItem(id: 0, label: l10n.t(LK.legendUtil), color: .green)])
            }
        }
    }

    // MARK: - RAPL domains

    private var domainSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(text: l10n.t(LK.domainSection), detail: l10n.t(LK.domainDetail))
            LazyVGrid(columns: domainColumns, spacing: 12) {
                DomainCard(title: l10n.t(LK.domainPackage), watts: r?.packageW, joules: r?.packageJ,
                           ok: has(Dom.package), color: .orange, msr: "0x611")
                DomainCard(title: l10n.t(LK.domainCores), watts: r?.coresW, joules: r?.coresJ,
                           ok: has(Dom.cores), color: .blue, msr: "0x639")
                DomainCard(title: l10n.t(LK.domainGraphics), watts: r?.graphicsW, joules: r?.graphicsJ,
                           ok: has(Dom.graphics), color: .green, msr: "0x641")
                DomainCard(title: l10n.t(LK.domainSystem), watts: r?.systemW, joules: r?.systemJ,
                           ok: has(Dom.system), color: .purple, msr: "0x64D")
                DomainCard(title: l10n.t(LK.domainDRAM), watts: r?.dramW, joules: r?.dramJ,
                           ok: has(Dom.dram), color: .gray, msr: l10n.t(LK.domainServerOnly))
            }
        }
    }

    // MARK: - limits / topology / c-states / throttling

    private var detailSection: some View {
        Group {
            if twoColumnDetails {
                HStack(alignment: .top, spacing: 12) {
                    detailLeft
                    detailRight
                }
            } else {
                VStack(spacing: 12) {
                    detailLeft
                    detailRight
                }
            }
        }
    }

    private var detailLeft: some View {
        VStack(spacing: 12) {
            PowerLimitsCard()
            TopologyCard()
        }
        .frame(maxWidth: .infinity)
    }

    private var detailRight: some View {
        VStack(spacing: 12) {
            CStateCard()
            ThrottleCard()
        }
        .frame(maxWidth: .infinity)
    }

    private var footerView: some View {
        let rd = r
        let src = l10n.t(engine.backendDisplay)
        let energy = rd.map { String(format: "%.2f", $0.packageJ) } ?? "—"
        let dram = rd.map { fmt($0.dramW, 2) } ?? "—"
        let cstates = cstateSummary(rd)
        let cpuid = String(format: "%d:%d (0x%02X)",
                           engine.cpu.family, engine.cpu.model, engine.cpu.model)
        let tmax = rd.map { fmt($0.tjmaxC, 0) } ?? "—"
        return VStack(alignment: .leading, spacing: 4) {
            Text(l10n.t(LText(LK.statusBar, src, energy, dram, cstates, cpuid, tmax)))
                .font(.caption2.monospacedDigit()).foregroundColor(.secondary)
                .lineLimit(2)
            Text(l10n.t(LText(LK.footerVersion, AppInfo.versionLine)))
                .font(.caption2).foregroundColor(.secondary)
            Text(l10n.t(LK.footerDemo))
                .font(.caption2).foregroundColor(.secondary)
        }
        .padding(.bottom, 8)
    }
}

// MARK: - Power Gadget style shell

private struct GadgetHeader: View {
    @EnvironmentObject private var engine: MonitorEngine
    @EnvironmentObject private var l10n: Localization
    @Binding var showCpuTable: Bool
    @Binding var showAbout: Bool
    @Binding var themeRaw: String

    private var theme: DashboardTheme {
        DashboardTheme(rawValue: themeRaw) ?? .system
    }

    private var brandText: String {
        engine.cpu.brand.isEmpty
            ? l10n.t(engine.errorMessage == nil ? LK.cpuDetecting : LK.cpuUnavailable)
            : engine.cpu.brand
    }

    private var statusColor: Color {
        if engine.errorMessage != nil { return .red }
        if engine.needsElevation { return .orange }
        if engine.running && !engine.isSimulated { return .green }
        return .secondary
    }

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(LinearGradient(colors: [.orange, .yellow],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "bolt.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
            }
            .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(brandText)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Circle().fill(statusColor).frame(width: 6, height: 6)
                    if engine.cpu.hybrid { Tag(text: l10n.t(LK.cpuHybrid), color: .blue) }
                    if engine.isSimulated { Tag(text: l10n.t(LK.cpuSimulated), color: .red) }
                }
                Text("\(engine.cpu.codename) · \(engine.cpu.generation) · \(l10n.t(engine.status))")
                    .font(.caption2).foregroundColor(.secondary).lineLimit(1)
            }

            Spacer(minLength: 8)

            Menu {
                ForEach(DashboardTheme.allCases) { item in
                    Button {
                        themeRaw = item.rawValue
                    } label: {
                        Label(l10n.t(item.localizationKey), systemImage: item.symbol)
                    }
                }
            } label: {
                Label(l10n.t(theme.localizationKey), systemImage: theme.symbol)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Menu {
                ForEach(AppLanguage.allCases) { lang in
                    Button { l10n.language = lang } label: {
                        if lang == l10n.language {
                            Label(lang.nativeName, systemImage: "checkmark")
                        } else {
                            Text(lang.nativeName)
                        }
                    }
                }
            } label: {
                Label(l10n.language.nativeName, systemImage: "globe")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Menu {
                ForEach([1000, 2000, 5000], id: \.self) { ms in
                    Button { engine.setInterval(ms) } label: {
                        HStack {
                            Text("\(ms / 1000) s")
                            if engine.intervalMs == ms {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Text("\(engine.intervalMs / 1000) s").monospacedDigit()
            }
            .menuStyle(.borderlessButton)
            .frame(width: 54)

            Button {
                engine.running ? engine.stop() : engine.start()
            } label: {
                Label(engine.running ? l10n.t(LK.menuPauseSampling) : l10n.t(LK.menuStartSampling),
                      systemImage: engine.running ? "pause.fill" : "play.fill")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                engine.requestExport(title: l10n.t(LK.engineExportTitle))
            } label: {
                Label(l10n.t(LK.buttonExportCSV), systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button { showCpuTable = true } label: {
                Image(systemName: "tablecells")
            }
            .buttonStyle(.borderless)
            .help(l10n.t(LK.buttonCPUSupport))

            Button { showAbout = true } label: {
                Image(systemName: "questionmark.circle")
            }
            .buttonStyle(.borderless)
            .help(l10n.t(LK.buttonAbout))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

private struct GadgetTabs: View {
    @EnvironmentObject private var l10n: Localization
    @Binding var selected: Int

    private let keys: [String] = [
        LK.tabOverview, LK.tabPerCore, LK.tabDomains, LK.tabHardware, LK.tabControl
    ]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<keys.count, id: \.self) { i in
                Button {
                    selected = i
                } label: {
                    Text(l10n.t(keys[i]))
                        .font(.caption.bold())
                        .padding(.horizontal, 11)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(selected == i
                            ? Color.accentColor.opacity(0.18)
                            : Color.secondary.opacity(0.08)))
                        .foregroundColor(selected == i ? .primary : .secondary)
                }
                .buttonStyle(.borderless)
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
    }
}

private struct AlertChip: Identifiable {
    let id = UUID()
    let text: String
    let color: Color
}

private struct GadgetAlertStrip: View {
    @EnvironmentObject private var engine: MonitorEngine
    @EnvironmentObject private var l10n: Localization

    private var bits: UInt32 { engine.latest?.throttleBits ?? 0 }

    private var chips: [AlertChip] {
        var out: [AlertChip] = []
        if engine.errorMessage != nil {
            out.append(AlertChip(text: l10n.t(LK.chipBackendFailed), color: .red))
        } else if engine.running && !engine.isSimulated {
            out.append(AlertChip(text: l10n.t(LK.chipLive), color: .green))
        }
        if engine.isSimulated {
            out.append(AlertChip(text: l10n.t(LK.cpuSimulated), color: .orange))
        }
        if bits & (1 << 0) != 0 {
            out.append(AlertChip(text: l10n.t(LK.chipThrottle), color: .red))
        }
        if bits & (1 << 1) != 0 {
            out.append(AlertChip(text: l10n.t(LK.chipThermal), color: .red))
        }
        if bits & ((1 << 10) | (1 << 11)) != 0 {
            out.append(AlertChip(text: l10n.t(LK.chipPowerLimit), color: .orange))
        }
        if bits & (1 << 8) != 0 {
            out.append(AlertChip(text: l10n.t(LK.chipCurrentLimit), color: .orange))
        }
        if bits & (1 << 6) != 0 {
            out.append(AlertChip(text: l10n.t(LK.chipVRThermal), color: .orange))
        }
        return out
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(chips) { chip in
                    GadgetChip(text: chip.text, color: chip.color)
                }
            }
        }
    }
}

private struct GadgetChip: View {
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text(text).font(.system(size: 10, weight: .medium))
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Capsule().fill(color.opacity(0.10)))
        .foregroundColor(color)
    }
}

private struct GadgetStatusBar: View {
    @EnvironmentObject private var engine: MonitorEngine
    @EnvironmentObject private var l10n: Localization

    var body: some View {
        let rd = engine.latest
        let src = l10n.t(engine.backendDisplay)
        let energy = rd.map { String(format: "%.2f", $0.packageJ) } ?? "—"
        let dram = rd.map { fmt($0.dramW, 2) } ?? "—"
        let cstates = cstateSummary(rd)
        let cpuid = String(format: "%d:%d (0x%02X)",
                           engine.cpu.family, engine.cpu.model, engine.cpu.model)
        let tmax = rd.map { fmt($0.tjmaxC, 0) } ?? "—"
        return Text(l10n.t(LText(LK.statusBar, src, energy, dram, cstates, cpuid, tmax)))
            .font(.caption2.monospacedDigit())
            .foregroundColor(.secondary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, 6)
            .background(Color(NSColor.windowBackgroundColor))
    }
}

private struct GadgetBackendPicker: View {
    @EnvironmentObject private var engine: MonitorEngine
    @EnvironmentObject private var l10n: Localization

    private var selected: String {
        switch engine.backend {
        case 1: return l10n.t(LK.backendKext)
        case 2: return l10n.t(LK.backendPCM)
        case 3: return l10n.t(LK.backendDemo)
        default: return l10n.t(LK.backendAuto)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: l10n.t(LK.backendPickerTitle), detail: "")
            Menu {
                Button { engine.backend = 0 } label: { Text(l10n.t(LK.backendAuto)) }
                Button { engine.backend = 1 } label: { Text(l10n.t(LK.backendKext)) }
                Button { engine.backend = 2 } label: { Text(l10n.t(LK.backendPCM)) }
                if engine.demoForced {
                    Button { engine.backend = 3 } label: { Text(l10n.t(LK.backendDemo)) }
                }
            } label: {
                HStack {
                    Text(selected).font(.caption)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2)
                }
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(Capsule().fill(Color.secondary.opacity(0.10)))
            }
            .menuStyle(.borderlessButton)
            .onChange(of: engine.backend) { _ in engine.start() }
        }
        .padding(12)
        .background(CardBackground())
    }
}

// MARK: - per-core cards

private struct CoreGroupSection: View {
    let title: String
    let accent: Color
    let cores: [CoreReading]
    let tjMax: Double
    let l10n: Localization
    let isSimulated: Bool

    private let columns = [GridItem(.adaptive(minimum: 168, maximum: 240), spacing: 10)]

    private var avgFreq: Double {
        guard !cores.isEmpty else { return 0 }
        return cores.map { $0.freqGHz }.reduce(0, +) / Double(cores.count)
    }
    private var peakFreq: Double { cores.map { $0.freqGHz }.max() ?? 0 }
    private var maxTemp: Double { cores.map { $0.tempC }.max() ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(accent)
                        .frame(width: 4, height: 14)
                    Text(title)
                        .font(.caption.bold())
                        .foregroundColor(accent)
                }
                Spacer()
                Text(String(format: l10n.t(LK.perCoreSummary), avgFreq, peakFreq, maxTemp))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color.secondary.opacity(0.08)))
            }
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(cores) { core in
                    CoreCard(core: core, accent: accent, tjMax: tjMax,
                             l10n: l10n, isSimulated: isSimulated)
                }
            }
        }
    }
}

private struct CoreCard: View {
    let core: CoreReading
    let accent: Color
    let tjMax: Double
    let l10n: Localization
    let isSimulated: Bool

    private var coreIndex: UInt32 { core.id }
    private var label: String { "\(core.isP ? "P" : "E")\(coreIndex)" }

    private var tempColor: Color {
        if core.tempC >= tjMax - 10 { return .red }
        if core.tempC >= tjMax - 22 { return .orange }
        return .secondary
    }

    private func valid(_ v: Double) -> Bool { v >= 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 5).fill(accent.opacity(0.16)))
                    .foregroundColor(accent)
                Text(String(format: l10n.t(LK.perCoreCoreLabel), coreIndex))
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                Spacer()
                Text(valid(core.tempC) ? String(format: "%.0f°C", core.tempC) : l10n.t(LK.perCoreNA))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(tempColor)
            }

            HStack(alignment: .firstTextBaseline) {
                Text(valid(core.freqGHz) ? String(format: "%.2f GHz", core.freqGHz) : "—")
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                Spacer()
                if valid(core.utilPct) {
                    Text(String(format: "%.0f%%", core.utilPct))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.secondary)
                }
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.12))
                    if valid(core.utilPct) {
                        Capsule().fill(accent)
                            .frame(width: max(2, geo.size.width * CGFloat(min(1, max(0, core.utilPct / 100)))))
                    }
                }
            }
            .frame(height: 5)

            HStack {
                if valid(core.ipc) {
                    Text(String(format: l10n.t(LK.perCoreIPC), core.ipc))
                } else {
                    Text("IPC \(l10n.t(LK.perCoreNA))")
                        .help(l10n.t(LK.perCorePmcHelp))
                }
            }
            .font(.system(size: 10, design: .monospaced))
            .foregroundColor(.secondary)
        }
        .padding(11)
        .background(CardBackground())
    }
}

// MARK: - toolbar

private struct ToolbarView: View {
    @EnvironmentObject private var engine: MonitorEngine
    @EnvironmentObject private var l10n: Localization
    @Binding var showCpuTable: Bool
    @Binding var showAbout: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("IntelPowerMonitor").font(.headline)
                Text(l10n.t(LK.appTagline)).font(.caption2).foregroundColor(.secondary)
            }

            Spacer(minLength: 8)

            Menu {
                ForEach(AppLanguage.allCases) { lang in
                    Button {
                        l10n.language = lang
                    } label: {
                        if lang == l10n.language {
                            Label(lang.nativeName, systemImage: "checkmark")
                        } else {
                            Text(lang.nativeName)
                        }
                    }
                }
            } label: {
                Label(l10n.language.nativeName, systemImage: "globe")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Picker(l10n.t(LK.backendLabel), selection: $engine.backend) {
                Text(l10n.t(LK.backendAuto)).tag(0)
                Text(l10n.t(LK.backendKext)).tag(1)
                Text(l10n.t(LK.backendPCM)).tag(2)
                // The simulated backend only appears when a test run forced it,
                // so a normal launch offers live sources only.
                if engine.demoForced {
                    Text(l10n.t(LK.backendDemo)).tag(3)
                }
            }
            .labelsHidden()
            .frame(width: 168)
            .onChange(of: engine.backend) { _ in engine.start() }

            Picker(l10n.t(LK.intervalLabel), selection: $engine.intervalMs) {
                Text("1 s").tag(1000)
                Text("2 s").tag(2000)
                Text("5 s").tag(5000)
            }
            .labelsHidden()
            .frame(width: 72)
            .onChange(of: engine.intervalMs) { engine.setInterval($0) }

            Button {
                engine.running ? engine.stop() : engine.start()
            } label: {
                Label(engine.running ? l10n.t(LK.buttonPause) : l10n.t(LK.buttonStart),
                      systemImage: engine.running ? "pause.fill" : "play.fill")
            }
            .buttonStyle(.borderedProminent)

            Button(l10n.t(LK.buttonExportCSV)) {
                engine.requestExport(title: l10n.t(LK.engineExportTitle))
            }
            .buttonStyle(.bordered)
            Button(l10n.t(LK.buttonCPUSupport)) { showCpuTable = true }
                .buttonStyle(.bordered)
            Button(l10n.t(LK.buttonAbout)) { showAbout = true }
                .buttonStyle(.borderless)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }
}

private struct Banner: View {
    let text: LText
    /// Raw backend text, shown small and grey underneath when it adds
    /// information the localized sentence cannot carry (which endpoints failed).
    let detail: String?
    let color: Color
    let icon: String
    @EnvironmentObject private var engine: MonitorEngine
    @EnvironmentObject private var l10n: Localization

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundColor(color)
            VStack(alignment: .leading, spacing: 2) {
                Text(l10n.t(text)).font(.caption).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = detail, !detail.isEmpty {
                    Text(l10n.t(LText(LK.errorDetail, detail)))
                        .font(.caption2.monospaced())
                        .foregroundColor(.secondary)
                        .lineLimit(4)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            Button(l10n.t(LK.bannerClose)) {
                engine.errorMessage = nil
                engine.errorDetail = nil
                engine.notice = nil
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 18).padding(.vertical, 7)
        .background(color.opacity(0.10))
    }
}

private struct PcmHelperBar: View {
    @EnvironmentObject private var engine: MonitorEngine
    @EnvironmentObject private var l10n: Localization
    @State private var showAdvanced = false
    @State private var endpointDraft = "http://127.0.0.1:9738"
    @State private var serverRunning = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "bolt.fill").foregroundColor(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.t(LK.pcmHelperTitle)).font(.caption.bold())
                    Text(l10n.t(LK.pcmHelperMessage))
                        .font(.caption2).foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button {
                    startServerAndConnect()
                } label: {
                    Label(
                        serverRunning ? l10n.t(LK.pcmServerRunning) : l10n.t(LK.pcmStartServer),
                        systemImage: "play.circle.fill"
                    )
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            // A plain Button + conditional content is used instead of
            // DisclosureGroup. SwiftUI 7.6 on macOS 26 crashed while laying
            // out a DisclosureGroup nested in this dynamic banner.
            Button {
                showAdvanced.toggle()
            } label: {
                Label(l10n.t(LK.pcmAdvanced),
                      systemImage: showAdvanced ? "chevron.down" : "chevron.right")
                    .font(.caption2)
            }
            .buttonStyle(.borderless)

            if showAdvanced {
                Toggle(isOn: $engine.autoStartPcmService) {
                    Text(l10n.t(LK.pcmAutoStart)).font(.caption2)
                }
                .toggleStyle(.switch)
                .controlSize(.small)

                HStack(spacing: 8) {
                    TextField(l10n.t(LK.backendEndpoint), text: $endpointDraft)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 320)
                        .onSubmit { applyEndpoint() }
                    Button(l10n.t(LK.pcmEndpointReset)) {
                        endpointDraft = "http://127.0.0.1:9738"
                        applyEndpoint()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Button(l10n.t(LK.buttonRetry)) { applyEndpoint() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
        .background(Color.orange.opacity(0.07))
        .onAppear {
            endpointDraft = engine.pcmEndpoint
            serverRunning = PrivilegedLauncher.pcmSensorServerRunning()
        }
    }

    private func applyEndpoint() {
        engine.pcmEndpoint = endpointDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        engine.start()
    }

    private func startServerAndConnect() {
        if let failure = PrivilegedLauncher.startPcmSensorServer() {
            if failure != "headless test" {
                engine.errorMessage = failure == PrivilegedLauncher.pcmBinaryMissing
                    ? LText(LK.pcmBinaryMissing)
                    : LText(LK.pcmStartFailed, failure)
                engine.errorDetail = nil
            }
            return
        }
        serverRunning = true
        engine.notice = LText(LK.pcmStarted)
        engine.start()
    }
}

private struct ElevationBanner: View {
    @EnvironmentObject private var engine: MonitorEngine
    @EnvironmentObject private var l10n: Localization

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock.shield.fill").foregroundColor(.orange)
            VStack(alignment: .leading, spacing: 6) {
                Text(l10n.t(LK.elevationTitle)).font(.caption.bold())
                Text(l10n.t(LK.elevationMessage)).font(.caption2).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    if engine.autoElevating {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(l10n.t(LK.elevationAuto)).font(.caption2)
                        }
                    } else {
                        Button(l10n.t(LK.elevationRestart)) {
                            engine.relaunchWithAdministrator(language: l10n.language)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        Button(l10n.t(LK.elevationCancel)) { engine.needsElevation = false }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                    }
                }
            }
            Spacer()
        }
        .padding(.horizontal, 18).padding(.vertical, 9)
        .background(Color.orange.opacity(0.10))
    }
}

// MARK: - cards

private struct CPUHeaderCard: View {
    @EnvironmentObject private var engine: MonitorEngine
    @EnvironmentObject private var l10n: Localization
    private var c: CpuMeta { engine.cpu }

    private var brandText: String {
        if !c.brand.isEmpty { return c.brand }
        // "Detecting…" would be a lie once the data source has already failed.
        return l10n.t(engine.errorMessage == nil ? LK.cpuDetecting : LK.cpuUnavailable)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(brandText)
                        .font(.title2.bold()).lineLimit(1)
                    if !c.tableKnown && !c.brand.isEmpty {
                        Tag(text: l10n.t(LK.cpuTableUnknown), color: .orange)
                    }
                    if c.hybrid { Tag(text: l10n.t(LK.cpuHybrid), color: .blue) }
                    if engine.isSimulated {
                        Tag(text: l10n.t(LK.cpuSimulated), color: .red)
                    }
                }
                Text("\(c.codename) · \(c.generation) · \(c.microarch)")
                    .font(.subheadline).foregroundColor(.secondary)
                Text(l10n.t(engine.status)).font(.caption).foregroundColor(.secondary).lineLimit(2)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text(l10n.t(LText(LK.cpuFamily, String(c.family),
                                  String(format: "%02X", c.model), String(c.stepping))))
                    .font(.caption.monospacedDigit())
                if c.cores > 0 {
                    Text(l10n.t(LText(LK.cpuReport, String(c.cores), String(c.threads),
                                      fmt(c.nominalMHz, 0))))
                        .font(.caption.monospacedDigit())
                } else {
                    Text(l10n.t(LK.cpuReportUnavailable))
                        .font(.caption.monospacedDigit()).foregroundColor(.secondary)
                }
                Text(l10n.t(engine.backendDisplay))
                    .font(.caption2).foregroundColor(.secondary).lineLimit(1)
            }
        }
        .padding(14)
        .background(CardBackground())
    }
}

private struct Tag: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text).font(.caption2.bold())
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.16)))
            .foregroundColor(color)
    }
}

private struct DomainCard: View {
    let title: String
    let watts: Double?
    let joules: Double?
    let ok: Bool
    let color: Color
    let msr: String
    @EnvironmentObject private var l10n: Localization

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundColor(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(ok ? fmt(watts ?? 0, 2) : "N/A")
                    .font(.system(size: 21, weight: .semibold, design: .rounded))
                    .monospacedDigit().foregroundColor(ok ? color : .secondary)
                if ok { Text("W").font(.caption2).foregroundColor(.secondary) }
            }
            Text(ok ? l10n.t(LText(LK.domainJoules, fmt(joules ?? 0, 2)))
                    : l10n.t(LK.domainUnavailable))
                .font(.caption2).foregroundColor(.secondary)
            Text(msr).font(.caption2).foregroundColor(.secondary.opacity(0.7))
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CardBackground())
        .opacity(ok ? 1 : 0.62)
    }
}

private struct PowerLimitsCard: View {
    @EnvironmentObject private var engine: MonitorEngine
    @EnvironmentObject private var l10n: Localization
    private var r: Reading? { engine.latest }
    private var ok: Bool { (r?.valid ?? 0) & Dom.limits != 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: l10n.t(LK.limitsTitle), detail: l10n.t(LK.limitsDetail))
            HStack(spacing: 18) {
                LimitValue(name: l10n.t(LK.limitPL1), watts: r?.pl1W, enabled: r?.pl1Enabled, ok: ok, color: .orange)
                LimitValue(name: l10n.t(LK.limitPL2), watts: r?.pl2W, enabled: r?.pl2Enabled, ok: ok, color: .red)
                LimitValue(name: l10n.t(LK.limitTDP), watts: r?.tdpW, enabled: nil, ok: ok, color: .blue)
                LimitValue(name: l10n.t(LK.limitMax), watts: r?.maxW, enabled: nil, ok: ok, color: .purple)
            }
            if ok, let r = r, r.maxW > 0 {
                BarRow(label: l10n.t(LK.limitBarPL1Max), value: r.pl1W / r.maxW, color: .orange)
                BarRow(label: l10n.t(LK.limitBarPL2Max), value: r.pl2W / r.maxW, color: .red)
                BarRow(label: l10n.t(LK.limitBarCurrentPL2), value: r.packageW / max(r.pl2W, 1), color: .blue)
            }
            Text(l10n.t(LK.limitsNote))
                .font(.caption2).foregroundColor(.secondary)
        }
        .padding(14).background(CardBackground())
    }
}

private struct LimitValue: View {
    @EnvironmentObject private var l10n: Localization
    let name: String
    let watts: Double?
    let enabled: Bool?
    let ok: Bool
    let color: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.caption2).foregroundColor(.secondary)
            Text(ok ? fmt(watts ?? 0, 0) : "—")
                .font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundColor(color)
            if let e = enabled {
                Text(e ? l10n.t(LK.limitEnabled) : l10n.t(LK.limitDisabled))
                    .font(.caption2).foregroundColor(e ? .green : .secondary)
            } else {
                Text("W").font(.caption2).foregroundColor(.secondary)
            }
        }
    }
}

private struct TopologyCard: View {
    @EnvironmentObject private var engine: MonitorEngine
    @EnvironmentObject private var l10n: Localization
    private var r: Reading? { engine.latest }
    private var c: CpuMeta { engine.cpu }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: l10n.t(LK.topologyTitle), detail: l10n.t(LK.topologyDetail))
            HStack(spacing: 16) {
                CoreCount(name: l10n.t(LK.topologyPThreads), n: r?.pCores, color: .orange)
                CoreCount(name: l10n.t(LK.topologyEThreads), n: r?.eCores, color: .blue)
                CoreCount(name: l10n.t(LK.topologyLPThreads), n: r?.lpECores, color: .teal)
                CoreCount(name: l10n.t(LK.topologyLogicalThreads), n: r?.threads, color: .purple)
            }
            if let r = r, r.pGHz > 0 || r.eGHz > 0 {
                Divider()
                HStack(spacing: 16) {
                    Text(l10n.t(LText(LK.topologyPAverage, fmt(r.pGHz, 2)))).font(.caption)
                    Text(l10n.t(LText(LK.topologyEAverage, fmt(r.eGHz, 2)))).font(.caption)
                    Text(l10n.t(LText(LK.topologyVID, fmt(r.voltV, 4)))).font(.caption)
                }.foregroundColor(.secondary)
            }
            Text(l10n.t(LK.topologyNote))
                .font(.caption2).foregroundColor(.secondary)
        }
        .padding(14).background(CardBackground())
    }
}

private struct CoreCount: View {
    let name: String
    let n: UInt32?
    let color: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.caption2).foregroundColor(.secondary)
            Text(n.map(String.init) ?? "—")
                .font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundColor(color)
        }
    }
}

private struct CStateCard: View {
    @EnvironmentObject private var engine: MonitorEngine
    @EnvironmentObject private var l10n: Localization
    private var r: Reading? { engine.latest }
    private var ok: Bool { (r?.valid ?? 0) & Dom.cstate != 0 }

    private struct StateRow: Identifiable {
        let label: String
        let bit: UInt32
        let color: Color
        let read: (Reading) -> Double
        var id: String { label }
    }

    private let packageStates: [StateRow] = [
        StateRow(label: "PKG C2",  bit: CS.pkgC2,  color: .teal)   { $0.pkgC2 },
        StateRow(label: "PKG C3",  bit: CS.pkgC3,  color: .teal)   { $0.pkgC3 },
        StateRow(label: "PKG C6",  bit: CS.pkgC6,  color: .blue)   { $0.pkgC6 },
        StateRow(label: "PKG C7",  bit: CS.pkgC7,  color: .purple) { $0.pkgC7 },
        StateRow(label: "PKG C8",  bit: CS.pkgC8,  color: .cyan)   { $0.pkgC8 },
        StateRow(label: "PKG C9",  bit: CS.pkgC9,  color: .cyan)   { $0.pkgC9 },
        StateRow(label: "PKG C10", bit: CS.pkgC10, color: .cyan)   { $0.pkgC10 },
    ]
    private let coreStates: [StateRow] = [
        StateRow(label: "CORE C3", bit: CS.coreC3, color: .orange) { $0.coreC3 },
        StateRow(label: "CORE C6", bit: CS.coreC6, color: .red)    { $0.coreC6 },
        StateRow(label: "CORE C7", bit: CS.coreC7, color: .pink)   { $0.coreC7 },
    ]

    private func visible(_ rows: [StateRow]) -> [StateRow] {
        guard let r = r else { return [] }
        return rows.filter { r.cstateValid & $0.bit != 0 }
    }
    private var pkgRows: [StateRow] { visible(packageStates) }
    private var coreRows: [StateRow] { visible(coreStates) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: l10n.t(LK.cstateTitle), detail: l10n.t(LK.cstateDetail))
            if ok, let r = r {
                if pkgRows.isEmpty && coreRows.isEmpty {
                    Text(l10n.t(LK.cstateUnavailable))
                        .font(.caption).foregroundColor(.secondary)
                } else {
                    ForEach(pkgRows) { row in
                        BarRow(label: row.label, value: row.read(r), color: row.color)
                    }
                    if !pkgRows.isEmpty && !coreRows.isEmpty { Divider() }
                    ForEach(coreRows) { row in
                        BarRow(label: row.label, value: row.read(r), color: row.color)
                    }
                }
            } else {
                Text(l10n.t(LK.cstateUnavailable)).font(.caption).foregroundColor(.secondary)
            }
        }
        .padding(14).background(CardBackground())
    }
}

private struct ThrottleCard: View {
    @EnvironmentObject private var engine: MonitorEngine
    @EnvironmentObject private var l10n: Localization
    private var r: Reading? { engine.latest }
    private var ok: Bool { (r?.valid ?? 0) & Dom.throttle != 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: l10n.t(LK.throttleTitle), detail: l10n.t(LK.throttleDetail))
            if ok, let r = r {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(l10n.t(LK.throttleLive)).font(.caption.bold())
                        let live = throttleReasonKeys(r.throttleBits)
                        if live.isEmpty {
                            Text(l10n.t(LK.throttleNone)).font(.caption).foregroundColor(.green)
                        } else {
                            ForEach(live, id: \.self) { Text("• \(l10n.t($0))").font(.caption).foregroundColor(.red) }
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(l10n.t(LK.throttleSticky)).font(.caption.bold())
                        let logged = throttleReasonKeys(r.throttleLogBits)
                        if logged.isEmpty {
                            Text(l10n.t(LK.throttleNoHistory)).font(.caption).foregroundColor(.secondary)
                        } else {
                            ForEach(logged, id: \.self) { Text("• \(l10n.t($0))").font(.caption).foregroundColor(.orange) }
                        }
                    }
                }
                Text(l10n.t(LText(LK.throttleRaw,
                                  String(format: "%04X", r.throttleBits),
                                  String(format: "%04X", r.throttleLogBits))))
                    .font(.caption2.monospacedDigit()).foregroundColor(.secondary)
            } else {
                Text(l10n.t(LK.throttleUnavailable)).font(.caption).foregroundColor(.secondary)
            }
        }
        .padding(14).background(CardBackground())
    }
}

// MARK: - sheets

private struct AboutSheet: View {
    @EnvironmentObject private var engine: MonitorEngine
    @EnvironmentObject private var l10n: Localization
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(l10n.t(LText(LK.aboutVersionTitle, AppInfo.version))).font(.title2.bold())
            Text(l10n.t(LText(LK.aboutBuild, AppInfo.build)))
                .font(.caption.monospacedDigit()).foregroundColor(.secondary)
            Text(l10n.t(LK.aboutSummary)).font(.body)
            Divider()
            Group {
                Text(l10n.t(LK.aboutArchitecture)).font(.headline)
                Text(l10n.t(LK.aboutArchitectureBody)).font(.caption)
                Text(l10n.t(LK.aboutSources)).font(.headline)
                Text(l10n.t(LK.aboutSourcesBody)).font(.caption)
                Text(l10n.t(LK.aboutNotes)).font(.headline)
                Text(l10n.t(LK.aboutNotesBody)).font(.caption)
            }
            Spacer()
            HStack {
                Spacer()
                Button(l10n.t(LK.buttonClose)) { dismiss() }.buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(minWidth: 460, idealWidth: 620, minHeight: 400, idealHeight: 500)
    }
}
