import SwiftUI
import PurifyCore

struct Wave: Shape {
    var height: CGFloat = 5, waves: CGFloat = 1, shift: CGFloat = 0
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: 0, y: height + sin(shift) * height))
            var x: CGFloat = 0
            while x <= r.width { p.addLine(to: CGPoint(x: x, y: height + sin(x / r.width * .pi * 2 * waves + shift) * height)); x += 1 }
            p.addLine(to: CGPoint(x: r.width, y: r.height)); p.addLine(to: CGPoint(x: 0, y: r.height)); p.closeSubpath()
        }
    }
}

/// The disk as a glass of water. The surface is how full it is; the short mark is where it could drop to.
struct Glass: View {
    let space: DiskSpace, recover: Int64
    var body: some View {
        GeometryReader { g in
            let h = g.size.height, used = CGFloat(space.used) / CGFloat(max(1, space.total)), water = min(h - 18, h * used)
            ZStack(alignment: .bottom) {
                Color.white.opacity(0.1)
                Wave(height: 5, waves: 1, shift: 2.4).fill(Color(0x7CF0EA).opacity(0.4)).frame(height: water + 5)
                Wave(height: 5, waves: 1).fill(LinearGradient(colors: [Color(0x5FE3E0), Color(0x1C7FC4)], startPoint: .top, endPoint: .bottom)).frame(height: water)
                if recover > 0 {
                    Capsule().fill(.white.opacity(0.95)).shadow(color: .black.opacity(0.4), radius: 2).frame(width: 22, height: 3).frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 12)
                        .offset(y: -(water - max(24, h * CGFloat(recover) / CGFloat(max(1, space.total)))))
                }
            }.clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .overlay(alignment: .leading) { Capsule().fill(.white.opacity(0.35)).frame(width: 6, height: h * 0.55).blur(radius: 1.5).padding(.leading, 13) }
                .pane(28, film: 0.05).shadow(color: Color(0x2BC4C9).opacity(0.45), radius: 24, y: 8)
        }.accessibilityHidden(true)
    }
}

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
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .center, spacing: 36) {
                    Glass(space: m.space, recover: m.suggestedBytes).frame(width: 132, height: 212)
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(size(m.space.free)).font(.system(size: 60, weight: .semibold)).tracking(-2).monospacedDigit().foregroundStyle(Color.ink)
                            Text("free").font(.system(size: 24, weight: .medium)).foregroundStyle(Color.quiet)
                        }
                        Text("of \(size(m.space.total))" + (m.space.free < m.space.total / 20 ? ". Your disk is nearly full." : "")).font(.system(size: 14)).foregroundStyle(Color.quiet).padding(.top, 2)
                        action.padding(.top, 24)
                    }
                    Spacer(minLength: 0)
                }.padding(.bottom, 10)
                if m.phase == .ready { breakdown.padding(18).pane(); places; growth; protection.padding(18).frame(maxWidth: .infinity, alignment: .leading).pane() }
                else if case .idle = m.phase { places }
            }.padding(.horizontal, Metric.gutter).padding(.top, Metric.top + 8).padding(.bottom, m.chosen.isEmpty ? 40 : 104)
        }
    }

    @ViewBuilder var action: some View {
        switch m.phase {
        case .idle:
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Button("Smart Scan") { m.screen = .smart; Task { await m.smartScan() } }.buttonStyle(.primaryLarge).keyboardShortcut(.defaultAction)
                    Button("Just look around") { Task { await m.scan() } }.buttonStyle(.quiet)
                }
                Text("The scan only reads. Nothing is chosen or removed until you say so.").font(.system(size: 13)).foregroundStyle(Color.quiet)
                Button("For a complete scan, turn on Full Disk Access") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")!) }
                    .buttonStyle(.plain).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.deep)
            }
        case .working(let what):
            VStack(alignment: .leading, spacing: 10) {
                Text("\(what), \(m.progress.files.formatted()) files so far").font(.system(size: 13)).monospacedDigit().foregroundStyle(Color.ink)
                ProgressBar().frame(maxWidth: 340)
                Text(shortPath(m.progress.current, home: m.home)).font(.system(size: 12)).foregroundStyle(Color.quiet).lineLimit(1).truncationMode(.middle).frame(maxWidth: 340, alignment: .leading)
                Button("Stop") { m.stop() }.buttonStyle(.quiet)
            }
        case .ready:
            if !m.smartRan {
                VStack(alignment: .leading, spacing: 12) {
                    Button("Smart Scan") { m.screen = .smart; Task { await m.smartScan() } }.buttonStyle(.primaryLarge)
                    Text(m.suggestedBytes > 0 ? "At least \(size(m.suggestedBytes)) is safe to clear." : "Gathers what is safe to clear in one place.").font(.system(size: 13)).foregroundStyle(Color.quiet)
                }
            } else if m.safeItems.isEmpty {
                Text("Nothing rebuilds itself right now. Quit your open apps and scan again to see more, or look through the lists below.").font(.system(size: 13)).foregroundStyle(Color.quiet).frame(maxWidth: 400, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Button("Review \(size(m.safeItems.reduce(0) { $0 + $1.total })) that is safe to clear") { for i in m.safeItems { m.set(i, true) }; m.reviewing = true }.buttonStyle(.primaryLarge)
                    Text("Closed apps make these files again by themselves.").font(.system(size: 13)).foregroundStyle(Color.quiet)
                }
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
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3), alignment: .leading, spacing: 12) {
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

    var places: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 4), spacing: 14) {
            card(.junk, m.bytes(for: .junk).map { size($0) }, "Caches, build files, logs and installers")
            card(.ai, m.bytes(for: .ai).map { size($0) }, "Conversations, models and old versions")
            card(.downloads, m.bytes(for: .downloads).map { size($0) }, m.phase == .ready ? plural(m.downloads.count, "item") : "By the app they came from")
            card(.big, m.bytes(for: .big).map { size($0) }, m.phase == .ready ? "\(plural(m.big.count, "file")) over 100 MB" : "Your own files over 100 MB")
            card(.duplicates, m.duplicates.map { size($0.reduce(0) { $0 + $1.frees }) }, m.duplicates.map { "\(plural($0.count, "set")) of exact copies" } ?? "Compares file contents")
            card(.photos, m.allSets.map { size($0.reduce(0) { $0 + $1.extraBytes }) }, m.allSets.map { "\(plural($0.count, "set")) that look alike" } ?? "Bursts, retakes and edited copies")
            card(.apps, m.apps.map { plural($0.count, "app") }, "With the files each one keeps")
            card(.startup, m.phase == .ready ? plural(m.startup.count, "item") : nil, "Programs that run in the background")
        }
    }
    func card(_ s: Screen, _ value: String?, _ detail: String) -> some View { ScreenCard(screen: s, value: value ?? (m.phase == .ready ? "Not checked" : "Not scanned"), detail: detail) { m.screen = s } }

    @ViewBuilder var protection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !m.health.isEmpty {
                Text("Mac protection").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.ink)
                HStack(spacing: 24) {
                    ForEach(m.health) { c in
                        Button { URL(string: c.settings).map { _ = NSWorkspace.shared.open($0) } } label: {
                            HStack(spacing: 7) {
                                Image(systemName: c.ok == true ? "checkmark.circle.fill" : c.ok == false ? "exclamationmark.circle.fill" : "questionmark.circle").foregroundStyle(c.ok == true ? Color.deep : c.ok == false ? Color.buoy : .quiet)
                                Text("\(c.title) \(c.ok == true ? "on" : c.ok == false ? "off" : "unknown")").foregroundStyle(Color.ink).fixedSize()
                            }.font(.system(size: 13)).contentShape(Rectangle())
                        }.buttonStyle(.plain).help("\(c.detail). Click to open System Settings.")
                    }
                }
            }
            let notes = [m.space.reclaimable > 0 ? "macOS can clear another \(size(m.space.reclaimable)) by itself when it needs to." : nil,
                         m.snapshots > 0 ? "Time Machine is keeping \(plural(m.snapshots, "snapshot")) on this disk, so deleted files can take up to a day to free their space." : nil,
                         (m.index?.unreadable.isEmpty ?? true) ? nil : "\(plural(m.index!.unreadable.count, "folder")) could not be read, so totals may be a little low."].compactMap { $0 }
            if !notes.isEmpty { Text(notes.joined(separator: " ")).font(.system(size: 12)).foregroundStyle(Color.quiet).lineLimit(4) }
        }
    }
}
