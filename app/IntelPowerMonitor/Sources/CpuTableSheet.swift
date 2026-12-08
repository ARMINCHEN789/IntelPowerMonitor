// SPDX-License-Identifier: BSD-3-Clause
// CPU support matrix, rendered as a real table instead of a raw JSON dump.
//
// The C++ side exposes the matrix as JSON (`ipm_cpu_table_json`). This file
// decodes it and lays it out as a fixed-column grid: stable column widths,
// zebra rows, the machine's own CPU highlighted, search, and a detail pane for
// the long per-model notes.
import SwiftUI
import AppKit

// MARK: - decoded model

struct CpuTableEntry: Decodable, Identifiable {
    let family: Int
    let model: String
    let codename: String
    let generation: String
    let microarch: String
    let segment: String
    let hybrid: Int
    let msr_rapl: Int
    let domains: UInt32
    let notes: String
    let source: String

    var id: String { model }
    var isHybrid: Bool { hybrid != 0 }
}

struct CpuTableDocument: Decodable {
    let source: String
    let version: String
    let cpus: [CpuTableEntry]

    static func parse(_ json: String) -> CpuTableDocument? {
        guard let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(CpuTableDocument.self, from: data)
    }
}

// MARK: - layout constants

/// One place for the column widths: the header, the rows and the empty state all
/// read from here, so they cannot drift apart.
private enum CpuCol {
    static let model: CGFloat = 96
    static let codename: CGFloat = 158
    static let generation: CGFloat = 140
    static let microarch: CGFloat = 150
    static let segment: CGFloat = 96
    static let hybrid: CGFloat = 40
    static let domains: CGFloat = 112
    static let gap: CGFloat = 9
    static let pad: CGFloat = 16

    static let total = model + codename + generation + microarch + segment
        + hybrid + domains + gap * 6
}

// MARK: - sheet

struct CpuTableSheet: View {
    @EnvironmentObject private var l10n: Localization
    @Environment(\.dismiss) private var dismiss

    private let json: String
    private let currentModel: String
    private let document: CpuTableDocument?

    @State private var query = ""
    @State private var selected: String?

    init(json: String, currentModel: String) {
        self.json = json
        self.currentModel = currentModel
        let doc = CpuTableDocument.parse(json)
        self.document = doc
        _selected = State(initialValue: doc?.cpus
            .first { $0.model.caseInsensitiveCompare(currentModel) == .orderedSame }?
            .id)
    }

    // MARK: data

    private var rows: [CpuTableEntry] {
        guard let doc = document else { return [] }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return doc.cpus }
        return doc.cpus.filter { e in
            [e.model, e.codename, e.generation, e.microarch, e.segment, e.notes, e.source]
                .joined(separator: " ")
                .lowercased()
                .contains(q)
        }
    }

    private var selectedEntry: CpuTableEntry? {
        guard let id = selected else { return nil }
        return document?.cpus.first { $0.id == id }
    }

    private func isCurrentMachine(_ e: CpuTableEntry) -> Bool {
        !currentModel.isEmpty && e.model.caseInsensitiveCompare(currentModel) == .orderedSame
    }

    // MARK: body

    var body: some View {
        VStack(spacing: 0) {
            header
            divider
            tableHeader
            divider
            tableBody
            divider
            detailPane
        }
        // maxWidth/maxHeight must be explicit: with only min/ideal the frame
        // keeps its fitting size and the list stops short of the window bottom.
        .frame(minWidth: CpuCol.total + CpuCol.pad * 2,
               idealWidth: CpuCol.total + CpuCol.pad * 2 + 24,
               maxWidth: .infinity,
               minHeight: 470, idealHeight: 620, maxHeight: .infinity)
    }

    private var divider: some View {
        Divider().opacity(0.5)
    }

    // MARK: title bar

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(l10n.t(LK.tableTitle))
                    .font(.system(size: 15, weight: .semibold))
                if let doc = document {
                    Text(l10n.t(LText(LK.tableSummary, String(doc.cpus.count))))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button(l10n.t(LK.tableCopyCSV)) { copyCSV() }
                    .controlSize(.small)
                Button(l10n.t(LK.tableCopy)) { copyJSON() }
                    .controlSize(.small)
                Button(l10n.t(LK.buttonClose)) { dismiss() }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
            }
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                    TextField(l10n.t(LK.tableSearch), text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11))
                        .frame(width: 210)
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
                Spacer()
                Text(l10n.t(LK.tableHint))
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, CpuCol.pad)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    // MARK: column header

    private var tableHeader: some View {
        HStack(spacing: CpuCol.gap) {
            headCell(LK.tableColModel, CpuCol.model)
            headCell(LK.tableColCodename, CpuCol.codename)
            headCell(LK.tableColGeneration, CpuCol.generation)
            headCell(LK.tableColMicroarch, CpuCol.microarch)
            headCell(LK.tableColSegment, CpuCol.segment)
            headCell(LK.tableColHybrid, CpuCol.hybrid)
            headCell(LK.tableColDomains, CpuCol.domains)
        }
        .padding(.horizontal, CpuCol.pad)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.045))
    }

    private func headCell(_ key: String, _ width: CGFloat) -> some View {
        Text(l10n.t(key))
            .font(.system(size: 10, weight: .semibold))
            .foregroundColor(.secondary)
            .lineLimit(1)
            .frame(width: width, alignment: .leading)
    }

    // MARK: rows

    @ViewBuilder
    private var tableBody: some View {
        if rows.isEmpty {
            VStack {
                Spacer()
                Text(l10n.t(LK.tableEmpty))
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, entry in
                        row(entry, zebra: index % 2 == 1)
                        Divider().opacity(0.3)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func row(_ e: CpuTableEntry, zebra: Bool) -> some View {
        let current = isCurrentMachine(e)
        let chosen = e.id == selected
        let bg: Color = chosen ? Color.accentColor.opacity(0.14)
                               : (zebra ? Color.primary.opacity(0.028) : .clear)
        return HStack(spacing: CpuCol.gap) {
            HStack(spacing: 5) {
                Text(e.model)
                    .font(.system(size: 11, weight: current ? .bold : .regular, design: .monospaced))
                    .foregroundColor(current ? .accentColor : .primary)
                if current {
                    TableTag(text: l10n.t(LK.tableThisMachine), color: .accentColor)
                }
            }
            .frame(width: CpuCol.model, alignment: .leading)

            cell(e.codename, CpuCol.codename, bold: current)
            cell(e.generation, CpuCol.generation)
            cell(e.microarch, CpuCol.microarch)
            cell(e.segment, CpuCol.segment)

            Group {
                if e.isHybrid {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.secondary)
                } else {
                    Text("—").font(.system(size: 10)).foregroundColor(.secondary.opacity(0.6))
                }
            }
            .frame(width: CpuCol.hybrid, alignment: .leading)

            DomainChips(domains: e.domains)
                .frame(width: CpuCol.domains, alignment: .leading)
        }
        .padding(.horizontal, CpuCol.pad)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(bg)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(current ? Color.accentColor : .clear)
                .frame(width: 2.5)
        }
        .contentShape(Rectangle())
        .onTapGesture { selected = e.id }
        .help("\(e.codename) · \(e.microarch) · \(e.segment)")
    }

    private func cell(_ text: String, _ width: CGFloat, bold: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 11, weight: bold ? .semibold : .regular))
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(width: width, alignment: .leading)
    }

    // MARK: detail

    private var detailPane: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let e = selectedEntry {
                HStack(spacing: 8) {
                    Text("\(e.codename) · \(e.model)")
                        .font(.system(size: 11, weight: .semibold))
                    Text("\(e.generation) · \(e.microarch)")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                    Spacer()
                    DomainLegend(domains: e.domains)
                }
                Text(e.notes)
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Text("\(l10n.t(LK.tableSource))：\(e.source)")
                    .font(.system(size: 9.5))
                    .foregroundColor(.secondary.opacity(0.75))
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                Text(l10n.t(LK.tableHint))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, CpuCol.pad)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: 108, alignment: .topLeading)
        .background(Color.primary.opacity(0.03))
    }

    // MARK: copy

    private func copyJSON() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(json, forType: .string)
    }

    private func copyCSV() {
        var lines = ["family,model,codename,generation,microarch,segment,hybrid,msr_rapl,domains,notes,source"]
        for e in rows {
            let fields = [String(e.family), e.model, e.codename, e.generation, e.microarch,
                          e.segment, String(e.hybrid), String(e.msr_rapl), String(e.domains),
                          e.notes, e.source]
            lines.append(fields.map(csvEscape).joined(separator: ","))
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }

    private func csvEscape(_ value: String) -> String {
        guard value.contains(",") || value.contains("\"") || value.contains("\n") else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

// MARK: - small views

private struct TableTag: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 8.5, weight: .bold))
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(Capsule().fill(color.opacity(0.16)))
            .foregroundColor(color)
            .lineLimit(1)
    }
}

/// RAPL domain bits, shown as four compact chips so a row reads at a glance
/// instead of printing the raw mask (2039 says nothing to a human).
private struct DomainChips: View {
    let domains: UInt32

    private static let names: [(UInt32, String)] = [
        (1 << 0, "PKG"), (1 << 1, "CORE"), (1 << 2, "GT"), (1 << 4, "SYS"),
    ]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(Self.names.enumerated()), id: \.offset) { _, item in
                let on = domains & item.0 != 0
                Text(item.1)
                    .font(.system(size: 8, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 3)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(on ? Color.accentColor.opacity(0.14)
                                                  : Color.primary.opacity(0.05)))
                    .foregroundColor(on ? .primary : .secondary.opacity(0.55))
            }
        }
    }
}

private struct DomainLegend: View {
    let domains: UInt32

    var body: some View {
        HStack(spacing: 6) {
            DomainChips(domains: domains)
            Text(String(format: "0x%04X", domains))
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.secondary.opacity(0.7))
        }
    }
}
