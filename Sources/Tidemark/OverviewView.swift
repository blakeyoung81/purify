import SwiftUI
import TidemarkCore

struct Wave: Shape {
    var height: CGFloat = 5
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: 0, y: height))
            var x: CGFloat = 0
            while x <= r.width { p.addLine(to: CGPoint(x: x, y: height + sin(x / r.width * .pi * 5) * height)); x += 2 }
            p.addLine(to: CGPoint(x: r.width, y: r.height)); p.addLine(to: CGPoint(x: 0, y: r.height)); p.closeSubpath()
        }
    }
}

/// The disk drawn as a tank. The surface is how full it is; the dashed line is where it could drop to.
struct Tank: View {
    struct Layer: Identifiable { let id: String; let bytes: Int64 }
    let space: DiskSpace, layers: [Layer], recover: Int64

    var body: some View {
        GeometryReader { g in
            let h = g.size.height, used = CGFloat(space.used) / CGFloat(max(1, space.total))
            // Keep a little air visible even when the disk is full, so the label has somewhere to sit.
            let water = min(h - 44, h * used)
            let total = CGFloat(max(1, layers.reduce(0) { $0 + $1.bytes }))
            // Thin layers get enough height for their label; the rest share what is left in proportion.
            let floor: CGFloat = 26, crest: CGFloat = 26, spare = max(0, water - crest - floor * CGFloat(layers.count))
            ZStack(alignment: .bottom) {
                Color.card
                VStack(spacing: 0) {
                    ForEach(Array(layers.enumerated()), id: \.element.id) { i, l in
                        HStack { Text(l.id).lineLimit(1); Spacer(); Bytes(value: l.bytes) }
                            .font(.callout.weight(.medium)).foregroundStyle(.white).shadow(color: .black.opacity(0.35), radius: 1)
                            .padding(.horizontal, 14).padding(.bottom, i == 0 ? 5 : 0).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: i == 0 ? .bottom : .center)
                            .frame(height: floor + (i == 0 ? crest : 0) + spare * CGFloat(l.bytes) / total)
                            .background(Color.strata[min(i, Color.strata.count - 1)])
                    }
                }.frame(height: water).clipShape(Wave())
                if recover > 0 {
                    let drop = max(16, h * CGFloat(recover) / CGFloat(max(1, space.total)))
                    Rectangle().fill(.clear).frame(height: 1).overlay {
                        Line().stroke(Color.buoy, style: .init(lineWidth: 2, dash: [7, 5]))
                    }.offset(y: -(water - drop))
                }
                VStack { HStack { Text("\(size(space.free)) free").font(.headline).foregroundStyle(space.free < space.total / 20 ? Color.buoy : .primary); Spacer(); Text("of \(size(space.total))").foregroundStyle(.secondary) }.padding(14); Spacer() }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18)).overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.line))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(size(space.free)) free of \(size(space.total)). " + layers.map { "\($0.id) \(size($0.bytes))" }.joined(separator: ", "))
    }
}
private struct Line: Shape { func path(in r: CGRect) -> Path { Path { $0.move(to: CGPoint(x: 0, y: r.midY)); $0.addLine(to: CGPoint(x: r.maxX, y: r.midY)) } } }

struct OverviewView: View {
    @EnvironmentObject var m: Model

    var layers: [Tank.Layer] {
        guard let root = m.index?.root else { return [.init(id: "Used", bytes: m.space.used)] }
        let names = ["Library": "Library (app data)", ".Trash": "Trash"]
        let top = root.children.prefix(4).map { Tank.Layer(id: names[$0.name] ?? $0.name, bytes: $0.bytes) }
        let rest = root.bytes - top.reduce(0) { $0 + $1.bytes }
        return top + [.init(id: "Rest of your home folder", bytes: rest)] + (m.space.used > root.bytes ? [.init(id: "macOS, apps and other", bytes: m.space.used - root.bytes)] : [])
    }

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 10) {
                    Tank(space: m.space, layers: layers, recover: m.suggestedBytes).frame(minWidth: 260, maxWidth: 340).frame(height: 460)
                    if m.suggestedBytes > 0 { Label("Level after clearing what rebuilds itself", systemImage: "water.waves.and.arrow.down").font(.caption).foregroundStyle(Color.buoy) }
                    if m.space.reclaimable > 0 { Text("macOS can clear another \(size(m.space.reclaimable)) by itself when it needs to.").font(.caption).foregroundStyle(.secondary).frame(maxWidth: 340, alignment: .leading) }
                }
                right.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(28)
        }
    }

    @ViewBuilder var right: some View {
        switch m.phase {
        case .idle:
            VStack(alignment: .leading, spacing: 14) {
                Text("See what is filling your Mac").font(.system(size: 30, weight: .semibold))
                Text("One read-only scan feeds every screen. Nothing is chosen or removed until you say so.").font(.title3).foregroundStyle(.secondary)
                Button("Scan this Mac") { Task { await m.scan() } }.buttonStyle(.borderedProminent).controlSize(.extraLarge).keyboardShortcut(.defaultAction)
                Text("macOS may ask to let Tidemark see your folders. For a complete scan, turn on Full Disk Access in System Settings.").font(.callout).foregroundStyle(.secondary)
                Button("Open Full Disk Access settings") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")!) }.buttonStyle(.link)
            }.padding(.top, 40)
        case .working(let what):
            VStack(alignment: .leading, spacing: 14) {
                Text(what).font(.system(size: 30, weight: .semibold))
                ProgressView().progressViewStyle(.linear).frame(maxWidth: 360)
                Text("\(m.progress.files.formatted()) files read").monospacedDigit()
                Text(shortPath(m.progress.current, home: m.home)).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Button("Stop") { m.stop() }
            }.padding(.top, 40)
        case .ready: findings
        }
    }

    var findings: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 10) {
                (Text(size(m.suggestedBytes)).foregroundStyle(Color.deep) + Text(" is safe to clear now")).font(.system(size: 30, weight: .semibold))
                Text("Only files that apps make again by themselves, from apps that are closed. Everything else is listed for you to decide.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Choose these \(m.suggested.count) items") { m.pickSuggested(); m.reviewing = true }.buttonStyle(.borderedProminent).controlSize(.large).disabled(m.suggested.isEmpty)
            }
            VStack(spacing: 0) {
                row(.junk, m.bytes(for: .junk).map { size($0) }, "Caches, build files, logs, installers and leftovers")
                Divider(); row(.big, m.bytes(for: .big).map { size($0) }, "\(plural(m.big.count, "file")) over 100 MB outside apps and tools")
                Divider(); row(.duplicates, m.duplicates.map { size($0.reduce(0) { $0 + $1.frees }) }, m.duplicates.map { "\(plural($0.count, "set")), counting only space you would really get back" } ?? "Compares file contents, so it runs separately")
                Divider(); row(.photos, m.photos.map { size($0.reduce(0) { $0 + $1.extraBytes }) }, m.photos.map { "\(plural($0.count, "set")) of near-identical shots" } ?? "Bursts, retakes and edited copies")
                Divider(); row(.apps, m.apps.map { plural($0.count, "app") }, "With the files each one keeps")
            }.background(Color.card, in: RoundedRectangle(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.line))
            if !m.health.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Mac protection").font(.headline)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), alignment: .leading)], alignment: .leading, spacing: 10) {
                        ForEach(m.health) { c in
                            Button { URL(string: c.settings).map { _ = NSWorkspace.shared.open($0) } } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: c.ok == true ? "checkmark.circle.fill" : c.ok == false ? "exclamationmark.circle.fill" : "questionmark.circle").foregroundStyle(c.ok == true ? Color.deep : c.ok == false ? Color.buoy : .secondary)
                                    VStack(alignment: .leading) { Text("\(c.title) \(c.ok == true ? "on" : c.ok == false ? "off" : "unknown")"); Text(c.detail).font(.caption).foregroundStyle(.secondary) }
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).help("Open System Settings")
                        }
                    }
                }
            }
            if let i = m.index, !i.unreadable.isEmpty { Text("\(plural(i.unreadable.count, "folder")) could not be read, so totals may be a little low.").font(.caption).foregroundStyle(.secondary) }
        }
    }

    func row(_ s: Screen, _ value: String?, _ detail: String) -> some View {
        Button { m.screen = s } label: {
            HStack(spacing: 12) {
                Image(systemName: s.symbol).foregroundStyle(Color.deep).frame(width: 24)
                VStack(alignment: .leading, spacing: 2) { Text(s.rawValue).fontWeight(.medium); Text(detail).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading) }
                Spacer()
                Text(value ?? "Not scanned").monospacedDigit().foregroundStyle(value == nil ? .secondary : .primary)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }.padding(.horizontal, 14).padding(.vertical, 11).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
