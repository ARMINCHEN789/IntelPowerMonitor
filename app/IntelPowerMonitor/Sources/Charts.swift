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

private func chartPoints(_ values: [Double], w: CGFloat, h: CGFloat,
                         lo: Double, hi: Double) -> [CGPoint] {
    let n = values.count
    let span = max(hi - lo, 1e-9)
    return values.enumerated().map { i, v in
        let x = n > 1 ? w * CGFloat(i) / CGFloat(n - 1) : 0
        let norm = max(0.0, min(1.0, (v - lo) / span))
        return CGPoint(x: x, y: h - h * CGFloat(norm))
    }
}

struct LineChart: View {
    let values: [Double]
    var color: Color = .accentColor
    var fixedMax: Double? = nil
    var zeroBased = true

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let peak = values.max() ?? 1.0
            let lo = zeroBased ? 0.0 : (values.min() ?? 0.0)
            let hi = max(fixedMax ?? peak * 1.18, peak * 1.05, lo + 1e-6)
            ZStack {
                Path { p in
                    for i in 0...3 {
                        let y = h * CGFloat(i) / 3
                        p.move(to: CGPoint(x: 0, y: y))
                        p.addLine(to: CGPoint(x: w, y: y))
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
                    Text("等待采样数据…")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }
}

struct ChartCard: View {
    let title: String
    let values: [Double]
    let current: String
    let unit: String
    var color: Color = .accentColor
    var fixedMax: Double? = nil
    var footnote: String = ""
    var zeroBased = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(title).font(.headline)
                Spacer(minLength: 8)
                Text(current)
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(unit).font(.caption).foregroundColor(.secondary)
            }
            LineChart(values: values, color: color, fixedMax: fixedMax, zeroBased: zeroBased)
                .frame(height: 112)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.05)))
            if !footnote.isEmpty {
                Text(footnote).font(.caption2).foregroundColor(.secondary)
            }
        }
        .padding(14)
        .background(CardBackground())
    }
}

struct MetricCard: View {
    let title: String
    let value: String
    let unit: String
    let subtitle: String
    var color: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundColor(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(unit).font(.caption).foregroundColor(.secondary)
            }
            Text(subtitle).font(.caption2).foregroundColor(.secondary).lineLimit(2)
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
