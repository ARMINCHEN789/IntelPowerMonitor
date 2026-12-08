// SPDX-License-Identifier: BSD-3-Clause
// Main dashboard: gauges, live charts, energy domains, limits, topology,
// C-states, throttling and the opt-in power-control plane.
import SwiftUI
import AppKit

private func fmt(_ v: Double?, _ digits: Int = 1) -> String {
    String(format: "%.\(digits)f", v ?? 0)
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
            ToolbarView(showCpuTable: $showCpuTable, showAbout: $showAbout)
            Divider()

            if let err = engine.errorMessage {
                Banner(text: err, detail: engine.errorDetail,
                       color: .red, icon: "exclamationmark.triangle.fill")
            }
            if engine.needsElevation {
                ElevationBanner()
            }
            if let note = engine.notice {
                Banner(text: note, detail: nil, color: .orange, icon: "info.circle.fill")
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    CPUHeaderCard()
                    overviewCards
                    chartSection
                    domainSection
                    detailSection
                    controlSection
                    footerView
                }
                .padding(18)
            }
        }
        .background(Color(NSColor.windowBackgroundColor))
        .background(GeometryReader { geo in
            Color.clear.preference(key: WidthPrefKey.self, value: geo.size.width)
        })
        .onPreferenceChange(WidthPrefKey.self) { w in
            applyWidth(w)   // preference already reports the content width
        }
        // AppKit resize notifications are authoritative: SwiftUI preference
        // propagation does not reliably re-fire on a window frame change.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResizeNotification)) { note in
            guard let w = note.object as? NSWindow, w.isVisible else { return }
            // Ignore resize notifications from transient/hidden helper windows.
            let active = NSApp.keyWindow ?? NSApp.mainWindow
                ?? NSApp.windows.first(where: { $0.isVisible })
            guard w === active else { return }
            applyWidth(w.contentRect(forFrameRect: w.frame).width - 36)
        }
        .onAppear {
            if !engine.running { engine.start() }
            dumpResolvedTextIfRequested()
        }
        .sheet(isPresented: $showCpuTable) {
            CpuTableSheet(json: engine.cpuTableJSON,
                          currentModel: String(format: "0x%02X", engine.cpu.model))
        }
        .sheet(isPresented: $showAbout) { AboutSheet() }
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
        let idle = min(1.0, reading.pkgC2 + reading.pkgC3 + reading.pkgC6 + reading.pkgC7)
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
                       color: .orange, dot: .orange)

            MetricCard(title: l10n.t(LK.metricFreqTitle),
                       value: sampling && has(Dom.freq) ? fmt(r?.effGHz, 2) : "—",
                       unit: "GHz",
                       detail: sampling && has(Dom.freq)
                            ? l10n.t(LText(LK.metricFreqDetail, fmt(r?.pGHz, 2), fmt(r?.eGHz, 2)))
                            : l10n.t(LK.metricWaiting),
                       range: rangeText(\.effGHz, digits: 2, unit: "GHz"),
                       color: .blue, dot: .blue)

            MetricCard(title: l10n.t(LK.metricTempTitle),
                       value: sampling && has(Dom.temp) ? fmt(r?.pkgTempC, 0) : "—",
                       unit: "°C",
                       detail: sampling && has(Dom.temp)
                            ? l10n.t(LText(LK.metricTempDetail, fmt(r?.coreTempC, 0),
                                           fmt(max(0, (r?.tjmaxC ?? 100) - (r?.pkgTempC ?? 0)), 0)))
                            : l10n.t(LK.metricWaiting),
                       range: rangeText(\.pkgTempC, digits: 0, unit: "°C"),
                       color: .red, dot: .red)

            MetricCard(title: l10n.t(LK.metricUtilTitle),
                       value: sampling && has(Dom.cstate) ? fmt(activity(r!), 1) : "—",
                       unit: "%",
                       detail: sampling && has(Dom.cstate)
                            ? l10n.t(LK.metricUtilDetail) : l10n.t(LK.metricWaiting),
                       range: activityRange(),
                       color: .green, dot: .green)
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

    private var controlSection: some View {
        PowerControlCard()
    }

    private var footerView: some View {
        let rd = r
        let src = l10n.t(engine.backendDisplay)
        let energy = rd.map { String(format: "%.2f", $0.packageJ) } ?? "—"
        let dram = rd.map { fmt($0.dramW, 2) } ?? "—"
        let c2 = rd.map { fmt($0.pkgC2 * 100, 0) } ?? "—"
        let c3 = rd.map { fmt($0.pkgC3 * 100, 0) } ?? "—"
        let c6 = rd.map { fmt($0.pkgC6 * 100, 0) } ?? "—"
        let c7 = rd.map { fmt($0.pkgC7 * 100, 0) } ?? "—"
        let cpuid = String(format: "%d:%d (0x%02X)",
                           engine.cpu.family, engine.cpu.model, engine.cpu.model)
        let tmax = rd.map { fmt($0.tjmaxC, 0) } ?? "—"
        return VStack(alignment: .leading, spacing: 4) {
            Text(l10n.t(LText(LK.statusBar, src, energy, dram, c2, c3, c6, c7, cpuid, tmax)))
                .font(.caption2.monospacedDigit()).foregroundColor(.secondary)
                .lineLimit(2)
            Text(l10n.t(LText(LK.footerVersion, engine.version)))
                .font(.caption2).foregroundColor(.secondary)
            Text(l10n.t(LK.footerDemo))
                .font(.caption2).foregroundColor(.secondary)
        }
        .padding(.bottom, 8)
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

            if engine.backend == 2 {
                TextField(l10n.t(LK.backendEndpoint), text: $engine.pcmEndpoint)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 190)
                    .onSubmit { engine.start() }
            }

            Picker(l10n.t(LK.intervalLabel), selection: $engine.intervalMs) {
                Text("100 ms").tag(100)
                Text("250 ms").tag(250)
                Text("500 ms").tag(500)
                Text("1 s").tag(1000)
            }
            .labelsHidden()
            .frame(width: 92)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: l10n.t(LK.cstateTitle), detail: l10n.t(LK.cstateDetail))
            if ok, let r = r {
                BarRow(label: "PKG C2", value: r.pkgC2, color: .teal)
                BarRow(label: "PKG C3", value: r.pkgC3, color: .teal)
                BarRow(label: "PKG C6", value: r.pkgC6, color: .blue)
                BarRow(label: "PKG C7", value: r.pkgC7, color: .purple)
                Divider()
                BarRow(label: "CORE C3", value: r.coreC3, color: .orange)
                BarRow(label: "CORE C6", value: r.coreC6, color: .red)
                BarRow(label: "CORE C7", value: r.coreC7, color: .pink)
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

private struct PowerControlCard: View {
    @EnvironmentObject private var engine: MonitorEngine
    @EnvironmentObject private var l10n: Localization
    @State private var confirm = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: l10n.t(LK.controlTitle), detail: l10n.t(LK.controlDetail))
            if !PrivilegedLauncher.isRoot && engine.running {
                Text(l10n.t(LK.controlRootHint))
                    .font(.caption2).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 14) {
                Toggle(isOn: Binding(
                    get: { engine.writesEnabled },
                    set: { new in
                        if new { confirm = true } else { engine.setWritesEnabled(false) }
                    }
                )) { Text(l10n.t(LK.controlAllow)).font(.caption) }
                .toggleStyle(.switch)
                .confirmationDialog(l10n.t(LK.controlConfirmTitle), isPresented: $confirm) {
                    Button(l10n.t(LK.controlConfirmButton), role: .destructive) { engine.setWritesEnabled(true) }
                    Button(l10n.t(LK.controlCancel), role: .cancel) {}
                } message: {
                    Text(l10n.t(LK.controlConfirmMessage))
                }

                Divider().frame(height: 22)
                ControlField(label: "PL1 (W)", text: $engine.pl1Input, action: engine.applyPl1)
                ControlField(label: "PL2 (W)", text: $engine.pl2Input, action: engine.applyPl2)
                ControlField(label: "HWP EPP (0-255)", text: $engine.eppInput, action: engine.applyEpp)
                Spacer()
                Text(l10n.t(LK.controlHint))
                    .font(.caption2).foregroundColor(.secondary)
            }
        }
        .padding(14).background(CardBackground())
    }
}

private struct ControlField: View {
    @EnvironmentObject private var l10n: Localization
    let label: String
    @Binding var text: String
    let action: () -> Void
    var body: some View {
        HStack(spacing: 5) {
            Text(label).font(.caption2).foregroundColor(.secondary)
            TextField("", text: $text).textFieldStyle(.roundedBorder).frame(width: 78)
            Button(l10n.t(LK.buttonWrite)) { action() }.buttonStyle(.bordered).controlSize(.small)
        }
    }
}

// MARK: - sheets

private struct AboutSheet: View {
    @EnvironmentObject private var engine: MonitorEngine
    @EnvironmentObject private var l10n: Localization
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(l10n.t(LText(LK.aboutVersionTitle, engine.version))).font(.title2.bold())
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
