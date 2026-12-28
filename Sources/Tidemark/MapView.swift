import SwiftUI
import TidemarkCore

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
    @State private var trail: [DirNode] = []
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
            let node = trail.last ?? root, all = tiles(node)
            VStack(spacing: 0) {
                PageHeader(title: "Disk map", detail: "Bigger tile, more space. Click a folder to go in, or right-click to reveal or choose it.")
                HStack(spacing: 4) {
                    Button("Home") { trail = [] }.buttonStyle(.link)
                    ForEach(Array(trail.enumerated()), id: \.offset) { i, n in
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                        Button(n.name) { trail = Array(trail.prefix(i + 1)) }.buttonStyle(.link).lineLimit(1)
                    }
                    Spacer(); Text("\(size(node.bytes)) in \(node.fileCount.formatted()) files").foregroundStyle(.secondary).monospacedDigit()
                }.padding(.horizontal, 28).padding(.bottom, 10)
                GeometryReader { g in
                    let rects = treemap(all.map { Double($0.bytes) }, in: CGRect(origin: .zero, size: g.size))
                    ZStack(alignment: .topLeading) {
                        ForEach(Array(zip(all, rects).enumerated()), id: \.element.0.id) { i, pair in tile(pair.0, pair.1, i, node.bytes) }
                    }
                }.padding(.horizontal, 28).padding(.bottom, 24)
            }.onChange(of: m.scannedAt) { trail = [] }
        }
    }

    func tile(_ t: MapTile, _ r: CGRect, _ i: Int, _ total: Int64) -> some View {
        let share = Double(t.bytes) / Double(max(1, total)), picked = t.path.map(m.isPicked) ?? false
        let fill = t.node == nil ? Color(light: 0x7C8F92, dark: 0x4A5B5E) : Color.strata[min(5, max(0, 5 - Int(share * 14)))]
        return Button { if let n = t.node { trail.append(n) } else if let p = t.path { reveal(p) } } label: {
            RoundedRectangle(cornerRadius: 6).fill(picked ? Color.buoy : fill).brightness(hover == t.id ? 0.08 : 0)
                .overlay(alignment: .topLeading) {
                    if r.width > 70 && r.height > 36 {
                        VStack(alignment: .leading, spacing: 1) { Text(t.name).fontWeight(.medium).lineLimit(1).truncationMode(.tail); Bytes(value: t.bytes).font(.callout) }
                            .foregroundStyle(.white).shadow(color: .black.opacity(0.4), radius: 1).padding(8)
                    }
                }
        }
        .buttonStyle(.plain).frame(width: max(0, r.width - 3), height: max(0, r.height - 3)).offset(x: r.minX, y: r.minY)
        .onHover { hover = $0 ? t.id : nil }.help("\(t.name), \(size(t.bytes))").accessibilityLabel("\(t.name), \(size(t.bytes))")
        .contextMenu {
            if let p = t.path {
                Button("Show in Finder") { reveal(p) }
                if let why = Guard.refusal(for: p, home: m.home) { Text("Can't be removed. \(why)") }
                else { Button(picked ? "Don't remove" : "Choose for removal") { m.set(p, !picked, title: t.name, bytes: t.bytes, source: "Disk map") } }
            }
        }
    }
}
