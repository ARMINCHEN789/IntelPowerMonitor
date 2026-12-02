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
                Banner(text: err, color: .red, icon: "exclamationmark.triangle.fill")
            }
            if let note = engine.notice {
                Banner(text: note, color: .orange, icon: "info.circle.fill")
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
        .onAppear { if !engine.running { engine.start() } }
        .sheet(isPresented: $showCpuTable) { CpuTableSheet() }
        .sheet(isPresented: $showAbout) { AboutSheet() }
    }

    // MARK: - top gauges

    private var overviewCards: some View {
        LazyVGrid(columns: overviewColumns, spacing: 12) {
            MetricCard(title: "封装功耗 (PKG)", value: has(Dom.package) ? fmt(r?.packageW) : "N/A",
                       unit: "W", subtitle: "RAPL PKG 域 · MSR 0x611", color: .orange)
            MetricCard(title: "平台总功耗 (SYS)", value: has(Dom.system) ? fmt(r?.systemW) : "N/A",
                       unit: "W", subtitle: "含内存 / 核显 / SoC · MSR 0x64D", color: .purple)
            MetricCard(title: "封装温度", value: has(Dom.temp) ? fmt(r?.pkgTempC) : "N/A",
                       unit: "°C", subtitle: has(Dom.temp) ? "TjMax \(fmt(r?.tjmaxC, 0)) °C" : "DTS 不可用",
                       color: .red)
            MetricCard(title: "有效频率", value: has(Dom.freq) ? fmt(r?.effGHz, 2) : "N/A",
                       unit: "GHz", subtitle: "APERF/MPERF · 瞬时 \(fmt(r?.freqGHz, 2)) GHz",
                       color: .blue)
        }
    }

    // MARK: - charts

    private var chartSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(text: "实时曲线", detail: "最近 \(engine.history.count) 个采样点 · 间隔 \(engine.intervalMs) ms")
            LazyVGrid(columns: chartColumns, spacing: 12) {
                ChartCard(title: "封装功耗", values: series(\.packageW),
                          current: has(Dom.package) ? fmt(r?.packageW) : "—", unit: "W",
                          color: .orange,
                          fixedMax: (r?.pl2W ?? 0) > 0 ? max(r!.pl2W * 1.15, 45) : nil,
                          footnote: "PL1 \(fmt(r?.pl1W)) W / PL2 \(fmt(r?.pl2W)) W")
                ChartCard(title: "频率", values: series(\.effGHz),
                          current: has(Dom.freq) ? fmt(r?.effGHz, 2) : "—", unit: "GHz",
                          color: .blue,
                          footnote: "P 核 \(fmt(r?.pGHz, 2)) GHz · E 核 \(fmt(r?.eGHz, 2)) GHz",
                          zeroBased: false)
                ChartCard(title: "温度", values: series(\.pkgTempC),
                          current: has(Dom.temp) ? fmt(r?.pkgTempC) : "—", unit: "°C",
                          color: .red, fixedMax: max(r?.tjmaxC ?? 100, 100),
                          footnote: "核心 \(fmt(r?.coreTempC)) °C · TjMax \(fmt(r?.tjmaxC, 0)) °C",
                          zeroBased: false)
                ChartCard(title: "封装 C6 驻留", values: series(\.pkgC6).map { $0 * 100 },
                          current: has(Dom.cstate) ? fmt((r?.pkgC6 ?? 0) * 100) : "—", unit: "%",
                          color: .teal, fixedMax: 100,
                          footnote: "C2 \(fmt((r?.pkgC2 ?? 0) * 100))% · C7 \(fmt((r?.pkgC7 ?? 0) * 100))%")
            }
        }
    }

    // MARK: - RAPL domains

    private var domainSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(text: "RAPL 能耗域", detail: "功率由 32 位回绕计数器差分得到，累计值为焦耳")
            LazyVGrid(columns: domainColumns, spacing: 12) {
                DomainCard(title: "PKG 封装", watts: r?.packageW, joules: r?.packageJ,
                           ok: has(Dom.package), color: .orange, msr: "0x611")
                DomainCard(title: "PP0 核心", watts: r?.coresW, joules: r?.coresJ,
                           ok: has(Dom.cores), color: .blue, msr: "0x639")
                DomainCard(title: "PP1 核显", watts: r?.graphicsW, joules: r?.graphicsJ,
                           ok: has(Dom.graphics), color: .green, msr: "0x641")
                DomainCard(title: "SYS 平台", watts: r?.systemW, joules: r?.systemJ,
                           ok: has(Dom.system), color: .purple, msr: "0x64D")
                DomainCard(title: "DRAM 内存", watts: r?.dramW, joules: r?.dramJ,
                           ok: has(Dom.dram), color: .gray, msr: "服务器平台专用")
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
        VStack(alignment: .leading, spacing: 4) {
            Text("IntelPowerMonitor \(engine.version) · 数据来源：Intel PCM 202604 源码 (cpucounters.h / cpucounters.cpp)、Intel SDM Vol.3C/4、Intel Power Gadget / RAPL 参考资料")
                .font(.caption2).foregroundColor(.secondary)
            Text("模拟后端仅用于验证解码链路；真实 MSR 读数需要 root + IntelPowerMSR.kext，或 Intel PCM 的 pcm-sensor-server。")
                .font(.caption2).foregroundColor(.secondary)
        }
        .padding(.bottom, 8)
    }
}

// MARK: - toolbar

private struct ToolbarView: View {
    @EnvironmentObject private var engine: MonitorEngine
    @Binding var showCpuTable: Bool
    @Binding var showAbout: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("IntelPowerMonitor").font(.headline)
                Text("Intel 12 代 → Panther Lake 电源精细监控").font(.caption2).foregroundColor(.secondary)
            }

            Spacer(minLength: 8)

            Picker("后端", selection: $engine.backend) {
                Text("自动").tag(0)
                Text("内核驱动").tag(1)
                Text("Intel PCM").tag(2)
                Text("模拟数据").tag(3)
            }
            .labelsHidden()
            .frame(width: 132)
            .onChange(of: engine.backend) { _ in engine.restart() }

            if engine.backend == 2 {
                TextField("PCM endpoint", text: $engine.pcmEndpoint)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 190)
                    .onSubmit { engine.restart() }
            }

            Picker("间隔", selection: $engine.intervalMs) {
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
                Label(engine.running ? "暂停" : "开始", systemImage: engine.running ? "pause.fill" : "play.fill")
            }
            .buttonStyle(.borderedProminent)

            Button("导出 CSV") { engine.requestExport() }
                .buttonStyle(.bordered)
            Button("CPU 支持表") { showCpuTable = true }
                .buttonStyle(.bordered)
            Button("关于") { showAbout = true }
                .buttonStyle(.borderless)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }
}

private struct Banner: View {
    let text: String
    let color: Color
    let icon: String
    @EnvironmentObject private var engine: MonitorEngine

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundColor(color)
            Text(text).font(.caption).lineLimit(2)
            Spacer()
            Button("关闭") { engine.errorMessage = nil; engine.notice = nil }
                .buttonStyle(.borderless)
        }
        .padding(.horizontal, 18).padding(.vertical, 7)
        .background(color.opacity(0.10))
    }
}

// MARK: - cards

private struct CPUHeaderCard: View {
    @EnvironmentObject private var engine: MonitorEngine
    private var c: CpuMeta { engine.cpu }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(c.brand).font(.title2.bold()).lineLimit(1)
                    if !c.tableKnown {
                        Tag(text: "CPUID 未收录", color: .orange)
                    }
                    if c.hybrid { Tag(text: "混合架构 P/E", color: .blue) }
                    if c.backend.contains("SIMULATED") {
                        Tag(text: "模拟数据", color: .red)
                    }
                }
                Text("\(c.codename) · \(c.generation) · \(c.microarch)")
                    .font(.subheadline).foregroundColor(.secondary)
                Text(engine.status).font(.caption).foregroundColor(.secondary).lineLimit(2)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text("Family \(c.family) Model 0x\(String(format: "%02X", c.model)) Step \(c.stepping)")
                    .font(.caption.monospacedDigit())
                Text("macOS 报告 \(c.cores) 物理核 / \(c.threads) 线程 · 基频 \(fmt(c.nominalMHz, 0)) MHz")
                    .font(.caption.monospacedDigit())
                Text("后端：\(c.backend)").font(.caption2).foregroundColor(.secondary).lineLimit(1)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundColor(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(ok ? fmt(watts ?? 0, 2) : "N/A")
                    .font(.system(size: 21, weight: .semibold, design: .rounded))
                    .monospacedDigit().foregroundColor(ok ? color : .secondary)
                if ok { Text("W").font(.caption2).foregroundColor(.secondary) }
            }
            Text(ok ? "\(fmt(joules ?? 0, 2)) J 累计" : "此平台不可用")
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
    private var r: Reading? { engine.latest }
    private var ok: Bool { (r?.valid ?? 0) & Dom.limits != 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "功率限制 / PL1 · PL2", detail: "MSR 0x610 / 0x614")
            HStack(spacing: 18) {
                LimitValue(name: "PL1", watts: r?.pl1W, enabled: r?.pl1Enabled, ok: ok, color: .orange)
                LimitValue(name: "PL2", watts: r?.pl2W, enabled: r?.pl2Enabled, ok: ok, color: .red)
                LimitValue(name: "TDP", watts: r?.tdpW, enabled: nil, ok: ok, color: .blue)
                LimitValue(name: "Max", watts: r?.maxW, enabled: nil, ok: ok, color: .purple)
            }
            if ok, let r = r, r.maxW > 0 {
                BarRow(label: "PL1 / Max", value: r.pl1W / r.maxW, color: .orange)
                BarRow(label: "PL2 / Max", value: r.pl2W / r.maxW, color: .red)
                BarRow(label: "当前 / PL2", value: r.packageW / max(r.pl2W, 1), color: .blue)
            }
            Text("PL1/PL2 的使能位来自 MSR 0x610；锁定位 (bit 63) 置位后写入被忽略。")
                .font(.caption2).foregroundColor(.secondary)
        }
        .padding(14).background(CardBackground())
    }
}

private struct LimitValue: View {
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
                Text(e ? "已启用" : "未启用").font(.caption2).foregroundColor(e ? .green : .secondary)
            } else {
                Text("W").font(.caption2).foregroundColor(.secondary)
            }
        }
    }
}

private struct TopologyCard: View {
    @EnvironmentObject private var engine: MonitorEngine
    private var r: Reading? { engine.latest }
    private var c: CpuMeta { engine.cpu }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "混合架构拓扑", detail: "CPUID.1AH 核心类型 / CPUID.07H Hybrid")
            HStack(spacing: 16) {
                CoreCount(name: "P 线程 (0x40)", n: r?.pCores, color: .orange)
                CoreCount(name: "E 线程 (0x20)", n: r?.eCores, color: .blue)
                CoreCount(name: "LP-E 线程 (0x10)", n: r?.lpECores, color: .teal)
                CoreCount(name: "逻辑线程", n: r?.threads, color: .purple)
            }
            if let r = r, r.pGHz > 0 || r.eGHz > 0 {
                Divider()
                HStack(spacing: 16) {
                    Text("P 核均频 \(fmt(r.pGHz, 2)) GHz").font(.caption)
                    Text("E 核均频 \(fmt(r.eGHz, 2)) GHz").font(.caption)
                    Text("VID 电压 \(fmt(r.voltV, 4)) V").font(.caption)
                }.foregroundColor(.secondary)
            }
            Text("核心类型按 CPUID.1AH 逐个逻辑 CPU 统计，因此上面的数字是线程数；"
                 + "macOS 在混合架构 Intel 平台上报告的 hw.physicalcpu 可能只覆盖 P 核。")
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
    private var r: Reading? { engine.latest }
    private var ok: Bool { (r?.valid ?? 0) & Dom.cstate != 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "C-state 驻留率", detail: "Δ驻留计数 / ΔMPERF")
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
                Text("C-state 计数器不可用（N/A）。").font(.caption).foregroundColor(.secondary)
            }
        }
        .padding(14).background(CardBackground())
    }
}

private struct ThrottleCard: View {
    @EnvironmentObject private var engine: MonitorEngine
    private var r: Reading? { engine.latest }
    private var ok: Bool { (r?.valid ?? 0) & Dom.throttle != 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "限频原因", detail: "MSR 0x64F CORE_PERF_LIMIT_REASONS")
            if ok, let r = r {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("实时状态位").font(.caption.bold())
                        let live = throttleLabels(r.throttleBits)
                        if live.isEmpty {
                            Text("无限频").font(.caption).foregroundColor(.green)
                        } else {
                            ForEach(live, id: \.self) { Text("• \($0)").font(.caption).foregroundColor(.red) }
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("粘性日志位 (sticky)").font(.caption.bold())
                        let logged = throttleLabels(r.throttleLogBits)
                        if logged.isEmpty {
                            Text("无历史记录").font(.caption).foregroundColor(.secondary)
                        } else {
                            ForEach(logged, id: \.self) { Text("• \($0)").font(.caption).foregroundColor(.orange) }
                        }
                    }
                }
                Text("原始值：live 0x\(String(format: "%04X", r.throttleBits)) · log 0x\(String(format: "%04X", r.throttleLogBits))")
                    .font(.caption2.monospacedDigit()).foregroundColor(.secondary)
            } else {
                Text("限频寄存器不可用（N/A）。").font(.caption).foregroundColor(.secondary)
            }
        }
        .padding(14).background(CardBackground())
    }
}

private struct PowerControlCard: View {
    @EnvironmentObject private var engine: MonitorEngine
    @State private var confirm = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "电源控制（默认关闭）", detail: "仅写入 MSR 0x610 PL1/PL2 与 0x774 HWP_EPP")
            HStack(spacing: 14) {
                Toggle(isOn: Binding(
                    get: { engine.writesEnabled },
                    set: { new in
                        if new { confirm = true } else { engine.setWritesEnabled(false) }
                    }
                )) { Text("允许写入 MSR").font(.caption) }
                .toggleStyle(.switch)
                .confirmationDialog("确认启用写入？", isPresented: $confirm) {
                    Button("启用（风险自负）", role: .destructive) { engine.setWritesEnabled(true) }
                    Button("取消", role: .cancel) {}
                } message: {
                    Text("写入 PL1/PL2/EPP 会直接改 MSR，可能导致不稳定、过热或固件拒绝。默认关闭，重启 App 后自动恢复关闭。")
                }

                Divider().frame(height: 22)
                ControlField(label: "PL1 (W)", text: $engine.pl1Input, action: engine.applyPl1)
                ControlField(label: "PL2 (W)", text: $engine.pl2Input, action: engine.applyPl2)
                ControlField(label: "HWP EPP (0-255)", text: $engine.eppInput, action: engine.applyEpp)
                Spacer()
                Text("提示：先用 ipm-cli -b kext 观察，再决定是否写入。")
                    .font(.caption2).foregroundColor(.secondary)
            }
        }
        .padding(14).background(CardBackground())
    }
}

private struct ControlField: View {
    let label: String
    @Binding var text: String
    let action: () -> Void
    var body: some View {
        HStack(spacing: 5) {
            Text(label).font(.caption2).foregroundColor(.secondary)
            TextField("", text: $text).textFieldStyle(.roundedBorder).frame(width: 78)
            Button("写入") { action() }.buttonStyle(.bordered).controlSize(.small)
        }
    }
}

// MARK: - sheets

private struct CpuTableSheet: View {
    @EnvironmentObject private var engine: MonitorEngine
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("内置 CPU 支持矩阵（12 代 → Panther Lake / Wildcat Lake）").font(.headline)
                Spacer()
                Button("复制 JSON") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(engine.cpuTableJSON, forType: .string)
                }
                Button("关闭") { dismiss() }.buttonStyle(.borderedProminent)
            }
            ScrollView {
                Text(engine.cpuTableJSON)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(NSColor.textBackgroundColor)))
        }
        .padding(16)
        .frame(minWidth: 520, idealWidth: 760, minHeight: 380, idealHeight: 560)
    }
}

private struct AboutSheet: View {
    @EnvironmentObject private var engine: MonitorEngine
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("IntelPowerMonitor \(engine.version)").font(.title2.bold())
            Text("精细监控 Intel 12 代至最新一代客户端 CPU 的电源、能耗、温度、频率、C-state 与限频原因。")
                .font(.body)
            Divider()
            Group {
                Text("架构")
                    .font(.headline)
                Text("• IntelPowerMSR.kext：IOKit 内核驱动 + IOUserClient，root 校验 + MSR 白名单，防止读不存在的寄存器导致 #GP 崩溃。\n"
                     + "• libipmcore：CPUID 代际表、MSR 位域解码、RAPL 单位换算、32 位计数器回绕、能耗/功率差分。\n"
                     + "• 三后端：kext（真实 MSR）/ Intel PCM pcm-sensor-server（HTTP）/ demo（模拟 MSR，复用同一解码链路）。\n"
                     + "• ipm-cli：命令行采样、JSON/CSV 输出、自检。\n"
                     + "• IntelPowerMonitor.app：SwiftUI 实时监控界面。")
                    .font(.caption)
                Text("数据来源")
                    .font(.headline)
                Text("Intel PCM 官方仓库 github.com/intel/pcm（release 202604，commit 8574a1f）的 cpucounters.h / cpucounters.cpp / types.h；"
                     + "Intel® 64 and IA-32 Architectures SDM Vol. 3C/4；Intel Power Gadget / RAPL 参考资料（wenku.csdn.net/doc/rqperz6s60）。")
                    .font(.caption)
                Text("重要说明")
                    .font(.headline)
                Text("客户端平台的 DRAM RAPL 域不可用（Intel PCM dramEnergyMetricsAvailable 仅列服务器/HEDT 型号）；"
                     + "TPMI RAPL 同样只在服务器启用（PCM initRAPLTPMI 的 isServerCPU 判断），因此本项目客户端一律走 MSR RAPL。"
                     + "模拟后端不读取任何真实寄存器，仅用于验证解码与界面。")
                    .font(.caption)
            }
            Spacer()
            HStack {
                Spacer()
                Button("关闭") { dismiss() }.buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(minWidth: 460, idealWidth: 620, minHeight: 400, idealHeight: 500)
    }
}
