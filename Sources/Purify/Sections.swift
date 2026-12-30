import SwiftUI
import PurifyCore

/// The icons on the left. Each opens on one picture, a few words and one button. The lists are one click further in.
enum Section: String, CaseIterable, Identifiable {
    case smart = "Smart Scan", cleanup = "Cleanup", protection = "Protection", speed = "Speed", apps = "Apps", clutter = "Clutter", map = "Disk", cloud = "Cloud", history = "Cleanup history"
    var id: String { rawValue }
    static let allCases: [Section] = Edition.store ? [.smart, .cleanup, .clutter, .map, .history] : [.smart, .cleanup, .protection, .speed, .apps, .clutter, .map, .cloud, .history]
    var pages: [Screen] {
        switch self {
        case .smart: [.smart]
        case .cleanup: [.junk, .ai]
        case .protection: [.malware, .privacy, .permissions]
        case .speed: [.speed, .startup, .upkeep]
        case .apps: [.apps, .updates]
        case .clutter: [.downloads, .big, .duplicates, .photos]
        case .map: [.map, .overview]
        case .cloud: [.cloud]
        case .history: [.history]
        }
    }
    static func of(_ s: Screen) -> Section { allCases.first { $0.pages.contains(s) } ?? .smart }
    var needsScan: Bool { [.smart, .cleanup, .clutter, .map, .cloud, .apps].contains(self) }
}

extension Model {
    /// A first comparison is running, so there are no earlier results to show.
    var comparing: Bool { duplicateProgress != nil && duplicates == nil || photoProgress != nil && !photosAgain }
    var section: Section { .of(screen) }
    func go(_ s: Section) { screen = s.pages[0]; inside = s == .history }
    /// How far a section's work is. -1 while there is nothing to count.
    func work(_ s: Section) -> Double? {
        if s == .protection { return malwareProgress?.part }
        if s == .speed { return testingNet ? -1 : nil }
        if s == .apps, checkingUpdates || !installing.isEmpty { return -1 }
        if s.needsScan, case .working = phase { return scanPart ?? -1 }
        if s == .smart, refreshing { return scanPart ?? -1 }
        if s == .clutter || s == .smart, let p = duplicateProgress ?? photoProgress { return p }
        if s == .smart { return malwareProgress?.part }
        return nil
    }
}

struct Rail: View {
    @EnvironmentObject var m: Model
    var body: some View {
        VStack(spacing: 6) {
            ForEach(Section.allCases.dropLast()) { icon($0) }
            Spacer(minLength: 8)
            icon(.history)
        }
        .padding(.top, 52).padding(.bottom, 16).frame(width: 84).frame(maxHeight: .infinity).background(Color.white.opacity(0.05))
        .overlay(alignment: .trailing) { LinearGradient(colors: [.white.opacity(0.24), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom).frame(width: 1) }
    }
    func icon(_ s: Section) -> some View { RailIcon(section: s, on: m.section == s, work: m.work(s), alert: s == .protection && !m.threats.isEmpty ? m.threats.count : s == .apps ? m.newVersions.count : 0) { m.go(s) } }
}
private struct RailIcon: View {
    let section: Section, on: Bool, work: Double?, alert: Int
    let action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            Badge(screen: section.pages[0], size: 38).saturation(on || over ? 1 : 0.55).opacity(on || over ? 1 : 0.78)
                .frame(width: 54, height: 54)
                .background { if on { RoundedRectangle(cornerRadius: 17, style: .continuous).fill(.white.opacity(0.16)).overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(.white.opacity(0.24))) } }
                .overlay(alignment: .bottomTrailing) { if let work { Ring(value: work, width: 2.5).frame(width: 15, height: 15).padding(3).background(.black.opacity(0.45), in: Circle()).offset(x: -1, y: -1) } }
                .overlay(alignment: .topTrailing) { if alert > 0 { Text("\(alert)").font(.system(size: 10.5, weight: .bold)).monospacedDigit().foregroundStyle(Color.onDeep).padding(.horizontal, 5).frame(minWidth: 17, minHeight: 17).background(section == .protection ? Color.buoy : .white, in: Capsule()) } }
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }
            .overlay(alignment: .leading) { if over { Text(section.rawValue).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Color.ink).fixedSize().padding(.horizontal, 11).frame(height: 28).background(Color.black.opacity(0.72), in: Capsule()).offset(x: 62).allowsHitTesting(false) } }
            .zIndex(over ? 1 : 0).accessibilityLabel(section.rawValue).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A ring that fills. Below zero it turns, because there is nothing to count.
struct Ring: View {
    let value: Double
    var width: CGFloat = 4
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.18), lineWidth: width)
            if value >= 0 { Circle().trim(from: 0, to: max(0.02, min(1, value))).stroke(.white, style: .init(lineWidth: width, lineCap: .round)).rotationEffect(.degrees(-90)).animation(.easeOut(duration: 0.3), value: value) }
            else if still { Circle().trim(from: 0, to: 0.3).stroke(.white, style: .init(lineWidth: width, lineCap: .round)).rotationEffect(.degrees(-90)) }
            else { TimelineView(.animation) { t in Circle().trim(from: 0, to: 0.3).stroke(.white, style: .init(lineWidth: width, lineCap: .round)).rotationEffect(.degrees(t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) * 300)) } }
        }.accessibilityElement().accessibilityLabel("Progress").accessibilityValue(value >= 0 ? "\(Int(value * 100)) percent" : "Working")
    }
}

/// The one button of a section.
struct RoundButton: View {
    let title: String
    var work: Double?
    var tint: Color
    let action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.ink).frame(width: 92, height: 92)
                .background {
                    ZStack {
                        Circle().fill(tint.opacity(0.75)).blur(radius: over ? 30 : 22).opacity(0.8)
                        Circle().fill(LinearGradient(colors: [tint.opacity(0.95), tint.opacity(0.5)], startPoint: .top, endPoint: .bottom))
                        Circle().fill(Color.black.opacity(0.2))   // keeps the white word readable on bright colours
                        Circle().fill(RadialGradient(colors: [.white.opacity(0.5), .clear], center: UnitPoint(x: 0.35, y: 0.05), startRadius: 0, endRadius: 58))
                        Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.85), .white.opacity(0.15), .white.opacity(0.4)], startPoint: .top, endPoint: .bottom), lineWidth: 1.2)
                    }
                }
                .overlay { if let work { Ring(value: work, width: 4).padding(-9) } }.scaleEffect(over ? 1.04 : 1).animation(.spring(duration: 0.3), value: over).contentShape(Circle())
        }.buttonStyle(.plain).onHover { over = $0 }
    }
}

/// The big picture of a section: its gem, floating, with papers going around it while there is work.
struct Gem: View {
    let screen: Screen, size: CGFloat
    var busy = false, drip = false
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.controlActiveState) private var window
    private var still: Bool { calm || (!busy && Motion.rests(window)) }
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { t in
            let s = t.date.timeIntervalSinceReferenceDate
            ZStack {
                Ellipse().fill(.black.opacity(0.4)).frame(width: size * 0.62, height: size * 0.1).blur(radius: size * 0.05).offset(y: size * 0.56)
                if busy { ForEach(0..<8, id: \.self) { i in sheet(i, still ? 0 : s, front: false) } }
                ZStack { Badge(screen: screen, size: size, bare: drip); if drip { Drip(size: size * 0.56) } }
                    .rotationEffect(.degrees(still ? 0 : sin(s * 1.1) * (busy ? 3 : 1.6))).offset(y: still ? 0 : sin(s * 1.6) * size * 0.02)
                if busy { ForEach(0..<8, id: \.self) { i in sheet(i, still ? 0 : s, front: true) } }
            }.frame(width: size * 1.5, height: size * 1.12)
        }.accessibilityHidden(true)
    }
    func sheet(_ i: Int, _ s: Double, front: Bool) -> some View {
        let a = Double(i) / 8 * .pi * 2 + s * 0.9, near = sin(a), color = Color(screen.hues.glow)
        return RoundedRectangle(cornerRadius: 2).fill(LinearGradient(colors: [.white, .white.opacity(0.82)], startPoint: .top, endPoint: .bottom)).overlay { RoundedRectangle(cornerRadius: 2).fill(color.opacity(0.22)) }
            .overlay { VStack(alignment: .leading, spacing: size * 0.016) { ForEach(0..<4, id: \.self) { k in color.frame(width: size * (k == 0 ? 0.05 : 0.1), height: k == 0 ? 2.5 : 1.5) } } }
            .frame(width: size * 0.15, height: size * 0.2).scaleEffect(x: 0.3 + 0.7 * abs(cos(s * 1.3 + Double(i)))).rotationEffect(.degrees(sin(s + Double(i) * 2) * 24))
            .scaleEffect(0.85 + 0.25 * near).offset(x: cos(a) * size * 0.64, y: near * size * 0.16 + sin(s * 1.7 + Double(i) * 1.9) * size * 0.05).opacity((near >= 0) == front ? 0.75 + 0.25 * near : 0)
    }
}

/// A section before you go into it.
struct Landing: View {
    @EnvironmentObject var m: Model
    let section: Section
    @State private var emptyTrash = false
    @State private var tall = false
    /// This disk as papers. The loose sheets on top are what can go.
    func pile(_ busy: Bool) -> some View { Papers(space: m.space, recover: m.phase == .ready ? m.suggestedBytes : 0, parts: Papers.plain, busy: busy || work != nil, margin: 150) }
    struct Card: Identifiable { var id: String { name }; let screen: Screen, name: String, value: String; var hint = "", symbol: String?; let action: () -> Void }

    var work: Double? { m.work(section) }
    var ready: Bool { !section.needsScan || m.phase == .ready }
    var body: some View {
        let list = ready ? cards : [], busy = work != nil && (list.isEmpty || !ready)
        VStack(spacing: 0) {
            Text(section.rawValue).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.quiet).padding(.top, 20)
            Spacer(minLength: 10)
            if section == .smart, list.isEmpty || tall { pile(busy).frame(width: list.isEmpty ? 262 : 126, height: list.isEmpty ? 262 : 130).padding(.top, 16).padding(.bottom, list.isEmpty ? 30 : 16) }
            else if list.isEmpty { Gem(screen: section.pages[0], size: 250, busy: busy).padding(.bottom, 26) }
            Text(title).font(.system(size: list.isEmpty ? 38 : 42, weight: .light)).tracking(-0.8).foregroundStyle(Color.ink).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.7).contentTransition(.numericText())
            Text(line).font(.system(size: 14)).foregroundStyle(Color.quiet).lineLimit(1).truncationMode(.middle).frame(maxWidth: 460).padding(.top, 8).monospacedDigit()
            if !list.isEmpty {
                HStack(spacing: 16) { ForEach(Array(list.enumerated()), id: \.element.id) { n, c in LandingCard(card: c, place: n) } }.frame(maxWidth: 1000).padding(.horizontal, 36).padding(.top, tall && section == .smart ? 22 : 34)
                if section == .protection, !m.health.isEmpty { HealthStrip().padding(.top, 26) }
            }
            Spacer(minLength: 10)
            if let b = button { RoundButton(title: b.title, work: work, tint: section.pages[0].tint, action: b.run).keyboardShortcut(b.title == "Stop" ? nil : .defaultAction).padding(.bottom, 34) } else { Color.clear.frame(height: 92 + 34) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { GeometryReader { g in Color.clear.onAppear { tall = g.size.height > 730 }.onChange(of: g.size.height) { tall = $1 > 730 } } }
        .overlay(alignment: .bottomTrailing) { if section == .smart, m.phase == .ready, work == nil { Button { Task { await m.smartScan(again: true) } } label: { Image(systemName: "arrow.clockwise").font(.system(size: 13, weight: .semibold)) }.buttonStyle(.quiet).help("Scan again").accessibilityLabel("Scan again").padding(26) } }
        .task { if section == .protection, m.traces.isEmpty { m.readTraces() }; if section == .protection, m.permissions == nil { await m.readPermissions() } }
        .confirmationDialog("Empty the Trash?", isPresented: $emptyTrash) { Button("Empty Trash", role: .destructive) { Task { await m.emptyTrash() } } } message: { Text("\(plural(m.trash?.count ?? 0, "item")), \(size(m.trash?.bytes ?? 0)), will be deleted for good. This also covers things you put there yourself, and it can't be undone.") }
    }

    var title: String {
        if section.needsScan, case .working = m.phase { return "Having a look…" }
        guard ready else { return section == .smart ? "\(size(m.space.free)) free" : section.rawValue }
        switch section {
        case .smart: let b = m.safeItems.reduce(0) { $0 + $1.total }; return !m.threats.isEmpty ? "\(plural(m.threats.count, "threat")) found" : b > 0 ? "\(size(b)) safe to clear" : "All clean"
        case .cleanup: let b = safeHere.reduce(0) { $0 + $1.total }; return b > 0 ? "\(size(b)) safe to clear" : "Nothing left to clear"
        case .protection: return m.malwareProgress != nil ? "Looking for malware…" : m.malware == nil ? "Protection" : m.threats.isEmpty ? "No known malware" : "\(plural(m.threats.count, "threat")) found"
        case .speed: return m.testingNet ? "Timing your internet…" : m.net.map { "\(Int($0.down)) Mb/s" } ?? "Speed"
        case .apps: return m.checkingUpdates ? "Checking for updates…" : m.updates == nil ? plural(m.apps?.count ?? 0, "app") : m.newVersions.isEmpty ? "Everything is up to date" : plural(m.newVersions.count, "update")
        case .clutter: return m.comparing ? m.duplicateProgress != nil ? "Comparing files…" : "Comparing photos…" : "\(size([Screen.downloads, .big, .duplicates, .photos].compactMap { m.bytes(for: $0) }.reduce(0, +))) worth a look"
        case .map: return "\(size(m.space.free)) free"
        case .cloud: return m.clouds.isEmpty ? "Cloud" : "\(size(m.clouds.reduce(0) { $0 + $1.online })) in the cloud"
        case .history: return ""
        }
    }
    var line: String {
        if section.needsScan, case .working(let what) = m.phase { return m.progress.current.isEmpty ? what : shortPath(m.progress.current, home: m.home) }
        guard ready else { return section == .smart ? "of \(size(m.space.total))" : "One scan fills in everything" }
        switch section {
        case .smart: return m.malwareProgress != nil ? "Still looking for malware" : m.duplicateProgress != nil || m.photoProgress != nil ? "Still comparing files" : "\(size(m.space.free)) free now" + (m.scannedAt.map { -$0.timeIntervalSinceNow > 3600 ? ", scanned \($0.formatted(.relative(presentation: .named)))" : "" } ?? "")
        case .cleanup: return "Apps make these files again when they need them"
        case .protection: return m.malwareProgress.map { shortPath($0.path, home: m.home) } ?? m.malware.map { "\($0.checked.formatted()) files checked" } ?? "Compares your programs with Apple's malware rules"
        case .speed: return m.testingNet ? "About 20 seconds" : m.net.map { "down, \(Int($0.up)) up" } ?? "What slows this Mac down, and what helps"
        case .apps: return m.checkingUpdates ? "Asking the makers" : m.updates == nil ? "\(size(m.apps?.reduce(0) { $0 + $1.total } ?? 0)) with everything they keep" : m.updates!.failed ? "Part of the list could not be reached" : "\(plural(m.updates!.checked, "app")) checked"
        case .clutter: return "Your own files, so nothing is chosen for you"
        case .map: return "of \(size(m.space.total))"
        case .cloud: return m.clouds.isEmpty ? "Files that are here and online" : "\(size(m.clouds.reduce(0) { $0 + $1.here })) of it is also on this Mac"
        case .history: return ""
        }
    }
    var safeHere: [Model.Item] { m.safeItems.filter { $0.source != Screen.apps.rawValue } }
    struct Act { let title: String; let run: () -> Void }
    var button: Act? {
        if section == .protection { return m.malwareProgress != nil ? stopShield : Act(title: "Scan") { Task { await m.scanMalware() } } }
        if section.needsScan, case .working = m.phase { return stopAll }
        guard ready else { return Act(title: "Scan") { Task { if section == .smart { await m.smartScan() } else { await m.scan() } } } }
        switch section {
        case .smart:
            if !m.smartRan { return Act(title: "Scan") { Task { await m.smartScan() } } }
            if !m.threats.isEmpty { return Act(title: "Remove") { m.screen = .malware } }
            if m.safeItems.isEmpty { return nil }
            return Act(title: "Clean") { clean(m.safeItems) }
        case .cleanup:
            if safeHere.isEmpty { return nil }
            return Act(title: "Clean") { clean(safeHere) }
        case .speed:
            if m.testingNet { return nil }
            return Act(title: "Test") { Task { await m.testNet() } }
        case .apps:
            if m.checkingUpdates { return nil }
            return Act(title: "Check") { Task { await m.checkUpdates() } }
        case .clutter:
            if m.duplicateProgress != nil || m.photoProgress != nil { return stopAll }
            if m.duplicates != nil, m.photos != nil { return nil }
            return Act(title: "Compare") { Task { if m.duplicates == nil { await m.findDuplicates() }; if m.photos == nil { await m.findPhotos() } } }
        case .map: return Act(title: "Open") { m.screen = .map }
        default: return nil
        }
    }
    var stopShield: Act { Act(title: "Stop") { if m.settled { m.stopMalware() } } }
    var stopAll: Act { Act(title: "Stop") { if m.settled { m.stop() } } }
    func clean(_ items: [Model.Item]) { m.clearPicks(); for i in items { m.set(i, true) }; m.reviewing = true }

    var cards: [Card] {
        func page(_ s: Screen, _ value: String?, _ hint: String = "") -> Card { Card(screen: s, name: s.rawValue, value: value ?? "–", hint: hint) { m.screen = s } }
        func part(_ s: Section, _ value: String, _ screen: Screen? = nil) -> Card { Card(screen: screen ?? s.pages[0], name: s.rawValue, value: value) { m.go(s) } }
        switch section {
        case .smart:
            guard m.smartRan else { return [] }
            if Edition.store {
                return [Card(screen: .junk, name: "Safe to clear", value: size(m.safeItems.reduce(0) { $0 + $1.total }), hint: "See the list") { m.screen = .smart }]
                    + [Screen.downloads, .big, .duplicates, .photos].map { s in page(s, m.bytes(for: s).map { size($0) } ?? "None") }
            }
            return [Card(screen: .junk, name: "Safe to clear", value: size(m.safeItems.reduce(0) { $0 + $1.total }), hint: "See the list") { m.screen = .smart },
                    part(.protection, m.malwareProgress != nil ? "…" : m.malware == nil ? "Not checked" : m.threats.isEmpty ? "Clear" : "\(m.threats.count)"),
                    part(.speed, "\(m.startup.filter { $0.runsAtLogin }.count) at login"), part(.clutter, size([Screen.downloads, .big, .duplicates, .photos].compactMap { m.bytes(for: $0) }.reduce(0, +))),
                    part(.apps, m.updates == nil ? plural(m.apps?.count ?? 0, "app") : plural(m.newVersions.count, "update"))]
        case .cleanup:
            var c = [page(.junk, m.bytes(for: .junk).map { size($0) }, "Caches, logs, build files and installers"), page(.ai, m.bytes(for: .ai).map { size($0) }, "Conversations, models and old versions")]
            if let t = m.trash { c.append(Card(screen: .history, name: "Trash", value: m.emptying ? "…" : t.count == 0 ? "Empty" : size(t.bytes), hint: t.count == 0 ? "" : "Empty the Trash", symbol: "trash.fill") { if t.count > 0, !m.emptying { emptyTrash = true } }) }
            return c
        case .protection:
            guard m.malwareProgress == nil else { return [] }
            let apps = Set((m.permissions ?? []).flatMap { $0.holders.map(\.client) }).count, look = m.malware?.findings.filter { $0.level == .caution }.count ?? 0
            return [page(.malware, m.malware == nil ? "Not checked" : !m.threats.isEmpty ? "\(m.threats.count)" : look > 0 ? "\(look) to look at" : "Clear"), page(.privacy, m.bytes(for: .privacy).map { size($0) } ?? "None"), page(.permissions, apps > 0 ? plural(apps, "app") : m.permissionsRead ? "Locked" : "–")]
        case .speed: return m.testingNet ? [] : [page(.speed, m.space.free < m.space.total / 20 ? "Disk nearly full" : "Live"), page(.startup, m.startup.isEmpty ? "–" : "\(m.startup.count)"), page(.upkeep, "\(Upkeep.chores.count)")]
        case .apps: return m.checkingUpdates ? [] : [page(.apps, m.apps.map { size($0.reduce(0) { $0 + $1.total }) }), page(.updates, m.updates == nil ? "Not checked" : m.newVersions.isEmpty ? "None" : "\(m.newVersions.count)")]
        case .clutter: return m.comparing ? [] : section.pages.map { s in page(s, m.bytes(for: s).map { size($0) } ?? (s == .duplicates || s == .photos ? "Not compared" : "None")) }
        case .map: return [page(.map, size(m.space.used)), page(.overview, m.grew.map { $0.grew.isEmpty ? "Steady" : "+\(size($0.grew.reduce(0) { $0 + $1.by }))" } ?? "By folder")]
        case .cloud:
            let here = m.cloud.reduce(0) { $0 + $1.bytes }
            return [Card(screen: .cloud, name: "iCloud", value: here > 0 ? size(here) : m.cloudUnsure.count > 0 ? "Maybe \(size(m.cloudUnsure.bytes))" : "Nothing to free") { m.cloudTab = ""; m.screen = .cloud }] + m.clouds.prefix(3).map { s in Card(screen: .downloads, name: s.name, value: size(s.online), hint: s.account, symbol: "externaldrive.fill.badge.icloud") { m.cloudTab = s.path; m.screen = .cloud } }
        case .history: return []
        }
    }
}
private struct LandingCard: View {
    let card: Landing.Card
    var place = 0
    @State private var over = false
    @State private var here = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        let h = card.screen.hues
        Button(action: card.action) {
            VStack(spacing: 0) {
                Badge(screen: card.screen, size: 104, symbol: card.symbol).scaleEffect(over ? 1.07 : 1).offset(y: over ? -3 : 0).animation(.spring(duration: 0.4), value: over).phaseAnimator([0.0, -5.0]) { v, y in v.offset(y: still ? 0 : y) } animation: { _ in .easeInOut(duration: 1.7 + Double(place) * 0.13) }.padding(.top, 26).padding(.bottom, 20)
                Text(card.value).font(.system(size: 23, weight: .semibold)).tracking(-0.4).monospacedDigit().foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.6)
                Text(card.name).font(.system(size: 13)).foregroundStyle(Color.quiet).lineLimit(1).minimumScaleFactor(0.8).padding(.top, 4).padding(.bottom, 24)
            }.padding(.horizontal, 12).frame(maxWidth: 230)
                .background(LinearGradient(colors: [Color(h.glow).opacity(over ? 0.3 : 0.16), Color(h.mid).opacity(0.28)], startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                .pane(26, film: 0.06).contentShape(Rectangle())
        }.buttonStyle(.plain).opacity(here || still ? 1 : 0).offset(y: here || still ? 0 : 36).scaleEffect(here || still ? 1 : 0.94)
            .onAppear { withAnimation(.spring(duration: 0.6, bounce: 0.3).delay(0.12 + Double(place) * 0.08)) { here = true } }.onHover { over = $0 }.help(card.hint).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
}
