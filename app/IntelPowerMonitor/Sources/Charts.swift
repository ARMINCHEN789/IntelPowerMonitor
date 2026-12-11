// SPDX-License-Identifier: BSD-3-Clause
// Lightweight SwiftUI drawing primitives (no Charts framework: macOS 12+ safe).
import SwiftUI
import AppKit

struct CardBackground: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(Color(NSColor.controlBackgroundColor))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.secondary.opacity(0.18), lineWidth: 0.5)
            )
    }
}

// MARK: - chart model

struct ChartSeries: Identifiable {
    let id: Int
    let values: [Double]
    let color: Color
}

struct LegendItem: Identifiable {
    let id: Int
    let label: String
    let color: Color
}

struct ChartRefLine {
    let value: Double
    let label: String
    let color: Color
}

private let kAxisLabelWidth: CGFloat = 34

private func chartPoints(_ values: [Double], w: CGFloat, h: CGFloat,
                         lo: Double, hi: Double) -> [CGPoint] {
    let n = values.count
    let span = max(hi - lo, 1e-9)
    return values.enumerated().map { i, v in
        let x = n > 1 ? w * CGFloat(i) / CGFloat(n - 1) : 0
        let norm = max(0.0, min(1.0, (v - lo) / span))
        return CGPoint(x: kAxisLabelWidth + x, y: h - h * CGFloat(norm))
    }
}

// MARK: - single-series chart (kept for narrow layouts and reuse)

struct LineChart: View {
    @EnvironmentObject private var l10n: Localization
    let values: [Double]
    var color: Color = .accentColor
    var fixedMax: Double? = nil
    var zeroBased = true

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width - kAxisLabelWidth
            let h = geo.size.height
            let peak = values.max() ?? 1.0
            let lo = zeroBased ? 0.0 : (values.min() ?? 0.0)
            let hi = max(fixedMax ?? peak * 1.18, peak * 1.05, lo + 1e-6)
            ZStack {
                Path { p in
                    for i in 0...3 {
                        let y = h * CGFloat(i) / 3
                        p.move(to: CGPoint(x: 0, y: y))
                        p.addLine(to: CGPoint(x: w + kAxisLabelWidth, y: y))
                    }
                }
                .stroke(Color.secondary.opacity(0.16), lineWidth: 0.5)

                if values.count >= 2 {
                    let pts = chartPoints(values, w: w, h: h, lo: lo, hi: hi)
                    Path { p in
                        p.move(to: CGPoint(x: pts[0].x, y: h))
                        for pt in pts { p.addLine(to: pt) }
                        p.addLine(to: CGPoint(x: pts[pts.count - 1].x, y: h))
                        p.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [color.opacity(0.30), color.opacity(0.02)],
                                         startPoint: .top, endPoint: .bottom))

                    Path { p in
                        p.move(to: pts[0])
                        for pt in pts.dropFirst() { p.addLine(to: pt) }
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))

                    if let last = pts.last {
                        Circle().fill(color).frame(width: 6, height: 6).position(last)
                    }
                } else {
                    Text(l10n.t(LK.chartWaiting))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }
}

// MARK: - multi-series chart with axis, reference line and legend

struct MultiLineChart: View {
    @EnvironmentObject private var l10n: Localization
    let series: [ChartSeries]
    var fixedMax: Double? = nil
    var zeroBased = true
    var refLine: ChartRefLine? = nil
    var axisDigits: Int = 0
    var axisSuffix: String = ""

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width - kAxisLabelWidth)
            let h = geo.size.height
            let all = series.flatMap { $0.values }
            let peak = all.max() ?? 1.0
            let lo = zeroBased ? 0.0 : (all.min() ?? 0.0)
            let hi = max(fixedMax ?? peak * 1.18, peak * 1.05, lo + 1e-6)
            let span = max(hi - lo, 1e-9)

            ZStack(alignment: .topLeading) {
                // Horizontal grid + left-hand axis labels.
                ForEach(0..<5, id: \.self) { i in
                    let y = h * CGFloat(i) / 4
                    let v = hi - span * Double(i) / 4
                    Path { p in
                        p.move(to: CGPoint(x: kAxisLabelWidth, y: y))
                        p.addLine(to: CGPoint(x: kAxisLabelWidth + w, y: y))
                    }
                    .stroke(Color.secondary.opacity(0.14), lineWidth: 0.5)
                    Text(String(format: "%.\(axisDigits)f%@", v, axisSuffix))
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(.secondary.opacity(0.75))
                        .frame(width: kAxisLabelWidth - 4, alignment: .trailing)
                        .position(x: (kAxisLabelWidth - 4) / 2, y: min(max(y, 7), h - 7))
                }

                // Optional reference line (PL1, max temperature…), dashed.
                if let ref = refLine, ref.value >= lo && ref.value <= hi {
                    let y = h - h * CGFloat((ref.value - lo) / span)
                    Path { p in
                        p.move(to: CGPoint(x: kAxisLabelWidth, y: y))
                        p.addLine(to: CGPoint(x: kAxisLabelWidth + w, y: y))
                    }
                    .stroke(ref.color.opacity(0.8),
                            style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    Text(ref.label)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(ref.color)
                        .position(x: kAxisLabelWidth + w - 38, y: max(8, y - 8))
                }

                if all.count >= 2 {
                    // A faint fill under the first series, like the reference UI.
                    if let first = series.first, first.values.count >= 2 {
                        let pts = chartPoints(first.values, w: w, h: h, lo: lo, hi: hi)
                        Path { p in
                            p.move(to: CGPoint(x: pts[0].x, y: h))
                            for pt in pts { p.addLine(to: pt) }
                            p.addLine(to: CGPoint(x: pts[pts.count - 1].x, y: h))
                            p.closeSubpath()
                        }
                        .fill(LinearGradient(colors: [first.color.opacity(0.16), first.color.opacity(0.01)],
                                             startPoint: .top, endPoint: .bottom))
                    }
                    ForEach(series) { s in
                        if s.values.count >= 2 {
                            let pts = chartPoints(s.values, w: w, h: h, lo: lo, hi: hi)
                            Path { p in
                                p.move(to: pts[0])
                                for pt in pts.dropFirst() { p.addLine(to: pt) }
                            }
                            .stroke(s.color, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                        }
                    }
                } else {
                    Text(l10n.t(LK.chartWaiting))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }
}

// MARK: - cards

struct ChartCard: View {
    let title: String
    let subtitle: String
    let current: String
    let unit: String
    var tint: Color = .orange
    let series: [ChartSeries]
    var fixedMax: Double? = nil
    var zeroBased = true
    var refLine: ChartRefLine? = nil
    var axisDigits: Int = 0
    var axisSuffix: String = ""
    var legend: [LegendItem] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(subtitle).font(.caption2).foregroundColor(.secondary)
                }
                Spacer(minLength: 8)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(current)
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text(unit).font(.caption2)
                }
                .foregroundColor(tint)
                .padding(.horizontal, 9).padding(.vertical, 3)
                .background(Capsule().fill(tint.opacity(0.13)))
            }

            MultiLineChart(series: series, fixedMax: fixedMax, zeroBased: zeroBased,
                           refLine: refLine, axisDigits: axisDigits, axisSuffix: axisSuffix)
                .frame(height: 132)

            if !legend.isEmpty {
                HStack(spacing: 10) {
                    ForEach(legend) { item in
                        HStack(spacing: 3) {
                            Circle().fill(item.color).frame(width: 6, height: 6)
                            Text(item.label).font(.system(size: 9))
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .lineLimit(1)
            }
        }
        .padding(14)
        .background(CardBackground())
    }
}

struct Sparkline: View {
    let values: [Double]
    var color: Color = .accentColor

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let h = max(1, geo.size.height)
            if values.count >= 2 {
                let lo = (values.min() ?? 0) * 0.98
                let hi = max((values.max() ?? 1) * 1.02, lo + 1e-6)
                let span = max(hi - lo, 1e-9)
                let pts = values.enumerated().map { i, v -> CGPoint in
                    CGPoint(x: w * CGFloat(i) / CGFloat(values.count - 1),
                            y: h - h * CGFloat(max(0, min(1, (v - lo) / span))))
                }
                ZStack {
                    Path { p in
                        p.move(to: CGPoint(x: pts[0].x, y: h))
                        for pt in pts { p.addLine(to: pt) }
                        p.addLine(to: CGPoint(x: pts[pts.count - 1].x, y: h))
                        p.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [color.opacity(0.28), color.opacity(0.01)],
                                         startPoint: .top, endPoint: .bottom))
                    Path { p in
                        p.move(to: pts[0])
                        for pt in pts.dropFirst() { p.addLine(to: pt) }
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
                }
            } else {
                RoundedRectangle(cornerRadius: 2)
                    .fill(color.opacity(0.18))
            }
        }
    }
}

struct MetricCard: View {
    let title: String
    let value: String
    let unit: String
    let detail: String
    let range: String
    var color: Color = .primary
    var dot: Color = .orange
    var sparkline: [Double]? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(title).font(.caption).foregroundColor(.secondary)
                Spacer(minLength: 4)
                if let sparkline = sparkline {
                    Sparkline(values: sparkline, color: dot)
                        .frame(width: 52, height: 18)
                }
                Circle().fill(dot).frame(width: 6, height: 6)
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(unit).font(.caption).foregroundColor(.secondary)
            }
            Text(detail).font(.caption2).foregroundColor(.secondary).lineLimit(1)
            Text(range).font(.caption2).foregroundColor(.secondary.opacity(0.8)).lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CardBackground())
    }
}

struct BarRow: View {
    let label: String
    let value: Double // 0..1
    var color: Color = .accentColor

    var body: some View {
        HStack(spacing: 8) {
            Text(label).font(.caption).frame(width: 68, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.12))
                    Capsule().fill(color)
                        .frame(width: max(0, min(1, value)) * g.size.width)
                }
            }
            .frame(height: 8)
            Text(String(format: "%.1f%%", value * 100))
                .font(.caption.monospacedDigit())
                .frame(width: 52, alignment: .trailing)
        }
    }
}

struct SectionTitle: View {
    let text: String
    let detail: String
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text).font(.title3.bold())
            Text(detail).font(.caption).foregroundColor(.secondary)
            Spacer()
        }
    }
}
