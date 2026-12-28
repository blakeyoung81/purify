import SwiftUI
import PurifyCore

struct OverviewView: View {
    @EnvironmentObject var m: Model
    struct Part: Identifiable { let id: String; let bytes: Int64 }

    var parts: [Part] {
        guard let root = m.index?.root else { return [] }
        let names = ["Library": "App data", ".Trash": "Trash"]
        let top = root.children.prefix(4).map { Part(id: names[$0.name] ?? $0.name, bytes: $0.bytes) }
        return top + [.init(id: "Rest of home", bytes: root.bytes - top.reduce(0) { $0 + $1.bytes })] + (m.space.used > root.bytes ? [.init(id: "macOS and apps", bytes: m.space.used - root.bytes)] : [])
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "What fills your disk", detail: "The disk as a tray of papers. The tray is the whole disk, the pile is what you use, and each colour is a part of it. The loose sheets on top are safe to clear.")
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 30) {
                        Papers(space: m.space, recover: m.suggestedBytes, parts: parts.enumerated().map { (Double($1.bytes), Color.shades[min($0, 5)]) }.reversed()).frame(width: 236, height: 256)
                        VStack(alignment: .leading, spacing: 18) {
                            HStack(alignment: .firstTextBaseline, spacing: 9) {
                                Text(size(m.space.free)).font(.system(size: 46, weight: .light)).tracking(-1).monospacedDigit().foregroundStyle(Color.ink)
                                Text("free of \(size(m.space.total))").font(.system(size: 15)).foregroundStyle(Color.quiet)
                            }
                            breakdown
                        }
                    }.padding(22).pane()
                    growth; notes
                }.padding(.horizontal, Metric.gutter - 10).padding(.top, 4).padding(.bottom, m.chosen.isEmpty ? 40 : 104)
            }
        }
    }

    var breakdown: some View {
        let p = parts, total = CGFloat(max(1, m.space.total))
        return VStack(alignment: .leading, spacing: 16) {
            GeometryReader { g in
                HStack(spacing: 2) {
                    ForEach(Array(p.enumerated()), id: \.element.id) { i, x in Rectangle().fill(Color.shades[min(i, 5)]).frame(width: max(3, (g.size.width - 14) * CGFloat(x.bytes) / total)).help("\(x.id), \(size(x.bytes))") }
                    Rectangle().fill(Color.soft)
                }.clipShape(RoundedRectangle(cornerRadius: 7))
            }.frame(height: 14).accessibilityHidden(true)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 2), alignment: .leading, spacing: 12) {
                ForEach(Array(p.enumerated()), id: \.element.id) { i, x in
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 3).fill(Color.shades[min(i, 5)]).frame(width: 10, height: 10); Picture(name: x.id, size: 20)
                        Text(x.id).foregroundStyle(Color.ink).lineLimit(1); Bytes(value: x.bytes).foregroundStyle(Color.quiet)
                    }.font(.system(size: 13)).accessibilityElement(children: .combine)
                }
            }
        }
    }

    @ViewBuilder var growth: some View {
        if let g = m.grew, !g.grew.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("What grew since \(g.since.formatted(.relative(presentation: .named)))").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.ink)
                VStack(spacing: 0) {
                    ForEach(g.grew.prefix(5)) { x in
                        Row(path: x.path, tap: { m.showOnMap(x.path) }) {
                            Picture(name: (x.path as NSString).lastPathComponent, size: 28); TwoLines(title: (x.path as NSString).lastPathComponent, detail: shortPath((x.path as NSString).deletingLastPathComponent, home: m.home), full: x.path)
                            Spacer(minLength: 8); Text("+\(size(x.by))").font(.system(size: 13.5, weight: .medium)).monospacedDigit().foregroundStyle(Color.buoy)
                        }
                    }
                }.padding(.horizontal, -Metric.row)
            }.padding(18).pane()
        }
    }

    @ViewBuilder var notes: some View {
            let notes = [m.space.reclaimable > 0 ? "macOS can clear another \(size(m.space.reclaimable)) by itself when it needs to." : nil,
                         m.snapshots > 0 ? "Time Machine is keeping \(plural(m.snapshots, "snapshot")) on this disk, so deleted files can take up to a day to free their space." : nil,
                         (m.index?.unreadable.isEmpty ?? true) ? nil : "\(plural(m.index!.unreadable.count, "folder")) could not be read, so totals may be a little low."].compactMap { $0 }
            if !notes.isEmpty { Text(notes.joined(separator: " ")).font(.system(size: 12)).foregroundStyle(Color.quiet).lineLimit(4) }
    }
}

/// macOS's own protections, as small lights.
struct HealthStrip: View {
    @EnvironmentObject var m: Model
    var body: some View {
        HStack(spacing: 22) {
            ForEach(m.health) { c in
                Button { URL(string: c.settings).map { _ = NSWorkspace.shared.open($0) } } label: {
                    HStack(spacing: 7) {
                        Image(systemName: c.ok == true ? "checkmark.circle.fill" : c.ok == false ? "exclamationmark.circle.fill" : "questionmark.circle").foregroundStyle(c.ok == true ? Safety.rebuilds.color : c.ok == false ? Color.buoy : .quiet)
                        Text(c.ok == false ? "\(c.title) is off" : c.title).foregroundStyle(c.ok == false ? Color.ink : .quiet).fixedSize()
                    }.font(.system(size: 13)).contentShape(Rectangle())
                }.buttonStyle(.plain).help("\(c.detail). Click to open System Settings.")
            }
        }
    }
}
