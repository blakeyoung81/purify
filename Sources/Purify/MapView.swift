import SwiftUI
import PurifyCore

struct MapTile: Identifiable { let id: String; let name: String; let bytes: Int64; let node: DirNode?; let path: String? }

/// Squarified treemap: keeps tiles close to square so areas are easy to compare.
func treemap(_ values: [Double], in rect: CGRect) -> [CGRect] {
    let total = values.reduce(0, +)
    guard total > 0, rect.width > 0, rect.height > 0 else { return values.map { _ in .zero } }
    let areas = values.map { $0 / total * rect.width * rect.height }
    var out: [CGRect] = [], left = rect, i = 0
    func worst(_ row: ArraySlice<Double>, _ side: Double) -> Double {
        let s = row.reduce(0, +); guard s > 0, let a = row.max(), let b = row.min(), b > 0 else { return .infinity }
        return max(side * side * a / (s * s), s * s / (side * side * b))
    }
    while i < areas.count {
        let side = min(left.width, left.height)
        var j = i + 1
        while j < areas.count, worst(areas[i...j], side) <= worst(areas[i..<j], side) { j += 1 }
        let sum = areas[i..<j].reduce(0, +), thick = side > 0 ? sum / side : 0
        var at = 0.0
        for a in areas[i..<j] {
            let len = thick > 0 ? a / thick : 0
            out.append(left.width >= left.height ? CGRect(x: left.minX, y: left.minY + at, width: thick, height: len) : CGRect(x: left.minX + at, y: left.minY, width: len, height: thick))
            at += len
        }
        left = left.width >= left.height ? CGRect(x: left.minX + thick, y: left.minY, width: max(0, left.width - thick), height: left.height)
            : CGRect(x: left.minX, y: left.minY + thick, width: left.width, height: max(0, left.height - thick))
        i = j
    }
    return out
}

struct MapView: View {
    @EnvironmentObject var m: Model
    @State private var hover: String?

    func tiles(_ n: DirNode) -> [MapTile] {
        var t = n.children.filter { $0.bytes > 0 }.map { MapTile(id: "d" + $0.name, name: $0.name, bytes: $0.bytes, node: $0, path: $0.path) }
        t += n.files.filter { $0.bytes >= 1_000_000 }.map { MapTile(id: "f" + $0.name, name: $0.name, bytes: $0.bytes, node: nil, path: $0.path) }
        t.sort { $0.bytes > $1.bytes }
        let shown = Array(t.prefix(36)), rest = n.bytes - shown.reduce(0) { $0 + $1.bytes }
        return rest > 0 ? shown + [MapTile(id: "rest", name: "Everything smaller", bytes: rest, node: nil, path: nil)] : shown
    }

    var body: some View {
        if let root = m.index?.root {
            let node = m.trail.last ?? root, all = tiles(node)
            let items = all.compactMap { t in t.path.map { Model.Item(path: $0, title: t.name, detail: "", bytes: t.bytes, source: "Disk map") } }
            VStack(spacing: 0) {
                PageHeader(title: "Disk map", detail: "Bigger tile, more space. Click to look inside. Tick a tile to choose it for removal, or shift-click to choose several.")
                HStack(spacing: 6) {
                    crumb("Home", last: m.trail.isEmpty) { m.trail = [] }
                    ForEach(Array(m.trail.enumerated()), id: \.offset) { i, n in
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Color.quiet.opacity(0.6))
                        crumb(n.name, last: i == m.trail.count - 1) { m.trail = Array(m.trail.prefix(i + 1)) }
                    }
                    Spacer(); Text("\(size(node.bytes)) in \(node.fileCount.formatted()) files").foregroundStyle(Color.quiet).monospacedDigit()
                    if !m.trail.isEmpty { SelectAll(items: items) { m.allowed($0.path) }.padding(.leading, 8) }
                }.font(.system(size: 13)).padding(.horizontal, Metric.gutter).padding(.bottom, 14)
                GeometryReader { g in
                    let rects = treemap(all.map { Double($0.bytes) }, in: CGRect(origin: .zero, size: g.size))
                    ZStack(alignment: .topLeading) {
                        ForEach(Array(zip(all, rects).enumerated()), id: \.element.0.id) { i, pair in tile(pair.0, pair.1, node.bytes, items) }
                    }
                }.padding(.horizontal, Metric.gutter).padding(.bottom, m.chosen.isEmpty ? 32 : 92)
            }
        }
    }

    @ViewBuilder func icon(_ t: MapTile) -> some View {
        if t.node != nil || t.path == nil { Picture(name: t.name, size: 28) } else { Image(nsImage: NSWorkspace.shared.icon(forFile: t.path!)).resizable().frame(width: 28, height: 28) }
    }
    func crumb(_ name: String, last: Bool, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Text(name).fontWeight(last ? .semibold : .regular).foregroundStyle(last ? Color.ink : .deep).lineLimit(1) }.buttonStyle(.plain).disabled(last)
    }

    func tile(_ t: MapTile, _ r: CGRect, _ total: Int64, _ items: [Model.Item]) -> some View {
        let share = Double(t.bytes) / Double(max(1, total)), picked = t.path.map(m.isPicked) ?? false
        let item = items.first { $0.path == t.path }, why = t.path.flatMap { m.refusal($0) }, room = r.width > 76 && r.height > 54
        // Tints of one colour, stronger for bigger shares, so the names stay the most readable thing here.
        let fill = picked ? Color(0xFF8A4D).opacity(0.55) : t.node == nil ? Color.white.opacity(0.09) : Color.white.opacity(0.13 + min(0.2, share * 0.4))
        return Button { if NSEvent.modifierFlags.contains(.shift), let item { m.tap(item, among: items) } else if let n = t.node { m.trail.append(n) } else if let p = t.path { reveal(p) } } label: {
            RoundedRectangle(cornerRadius: min(10, min(r.width, r.height) / 5)).fill(fill)
                .overlay(RoundedRectangle(cornerRadius: min(10, min(r.width, r.height) / 5)).strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom)))
                .overlay { if hover == t.id { RoundedRectangle(cornerRadius: min(10, min(r.width, r.height) / 5)).strokeBorder(Color.deep, lineWidth: 1.5) } }
                .overlay(alignment: .topLeading) {
                    if room {
                        VStack(alignment: .leading, spacing: 2) {
                            if r.height > 84 { icon(t).padding(.bottom, 3) }
                            Text(t.name).font(.system(size: 13, weight: .semibold)).padding(.trailing, r.height > 84 ? 0 : 22).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.tail)
                            Bytes(value: t.bytes).font(.system(size: 12)).foregroundStyle(Color.ink.opacity(0.7))
                        }.padding(11)
                    }
                }.contentShape(Rectangle())
        }
        .overlay(alignment: .topTrailing) {
            if let item, room, why == nil || picked || hover == t.id {
                if why == nil || picked { Toggle("Remove \(t.name)", isOn: m.binding(item, among: items)).toggleStyle(.tick).labelsHidden().padding(10).opacity(picked || hover == t.id ? 1 : 0.55) }
                else { Image(systemName: "lock.fill").font(.system(size: 12)).foregroundStyle(Color.quiet).padding(11).help(why ?? "") }
            }
        }
        .buttonStyle(.plain).frame(width: max(0, r.width - 5), height: max(0, r.height - 5)).offset(x: r.minX, y: r.minY)
        .onHover { hover = $0 ? t.id : nil }.help(why.map { "\(t.name), \(size(t.bytes))\nCan't be removed whole. \($0)" } ?? "\(t.name), \(size(t.bytes))").accessibilityLabel("\(t.name), \(size(t.bytes))")
        .contextMenu {
            if let p = t.path {
                Button("Show in Finder") { reveal(p) }
                if let why { Text("Can't be removed. \(why)") }
                else { Button(picked ? "Don't remove" : "Choose for removal") { if let item { m.set(item, !picked) } } }
            }
        }
    }
}
