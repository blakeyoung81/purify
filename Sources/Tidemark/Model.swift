import AppKit
import SwiftUI
import TidemarkCore

enum Screen: String, CaseIterable, Identifiable {
    case overview = "Overview", smart = "Smart Scan", junk = "Caches and junk", big = "Big files", duplicates = "Duplicates", photos = "Photos and videos"
    case map = "Disk map", apps = "Apps", startup = "Startup items", history = "Cleanup history"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .overview: "water.waves"
        case .smart: "wand.and.stars"
        case .junk: "sparkles"
        case .big: "doc.fill"
        case .duplicates: "square.on.square"
        case .photos: "photo.on.rectangle.angled"
        case .map: "square.grid.3x3.square"
        case .apps: "app.badge.checkmark"
        case .startup: "power"
        case .history: "clock.arrow.circlepath"
        }
    }
}

enum Phase: Equatable { case idle, working(String), ready }

@MainActor final class Model: ObservableObject {
    @Published var screen: Screen = .overview
    @Published var phase: Phase = .idle
    @Published var progress = ScanProgress()
    @Published var space = DiskSpace.now()
    @Published var index: DiskIndex?
    @Published var junk: [JunkGroup] = []
    @Published var big: [FileRecord] = []
    @Published var apps: [AppInfo]?
    @Published var startup: [StartupItem] = []
    @Published var health: [HealthCheck] = []
    @Published var duplicates: [DuplicateSet]?
    @Published var duplicateProgress: Double?
    @Published var photos: [PhotoSet]?
    @Published var photoProgress: Double?
    @Published var libraryPhotos: [PhotoSet]?
    @Published var videos: [PhotoSet]?
    @Published var smartRan = false
    @Published var running = RunningApps.current()
    /// The app shown opened up on the Apps screen.
    /// The folders opened on the disk map.
    @Published var trail: [DirNode] = []
    @Published var openApp: String?
    private var anchor: String?
    private var watchers: [NSObjectProtocol] = []
    @Published var scannedAt: Date?
    @Published private(set) var picks: [String: Pick] = [:]
    @Published var history: [Cleanup] = []
    @Published var reviewing = false
    @Published var lastResult: (done: Cleanup, refused: [Refusal])?
    @Published var notice: String?

    let home: String
    let appFolders: [String]
    let isSample: Bool
    private let remover: Remover
    private var cancel = CancelFlag()

    init() {
        let sample = ProcessInfo.processInfo.environment["TIDEMARK_HOME"]
        isSample = sample != nil
        home = sample ?? NSHomeDirectory()
        appFolders = sample.map { [$0 + "/Applications"] } ?? ["/Applications", NSHomeDirectory() + "/Applications"]
        let support = sample.map { $0 + "/.tidemark" } ?? NSHomeDirectory() + "/Library/Application Support/Tidemark"
        // With a sample home, its own Trash is used, so practice runs never reach the real one.
        let sampleTrash: Remover.Trash? = sample.map { s in { url in
            let dir = s + "/.Trash"
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let to = URL(fileURLWithPath: dir + "/" + UUID().uuidString.prefix(6) + " " + url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: to); return to
        } }
        remover = Remover(home: home, historyFile: URL(fileURLWithPath: support + "/history.json"), trash: sampleTrash)
        history = remover.history
        // Opening or quitting an app changes what is safe to clear, so keep up with it.
        for n in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            watchers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.running = .current() } })
        }
    }

    // MARK: scanning

    func scan() async {
        cancel.cancel()
        let flag = CancelFlag(); cancel = flag
        phase = .working("Reading your disk"); progress = ScanProgress()
        picks = [:]; duplicates = nil; photos = nil; videos = nil; libraryPhotos = nil; apps = nil; smartRan = false; anchor = nil; trail = []; duplicateProgress = nil; photoProgress = nil
        let home = home, folders = appFolders, sample = isSample
        let index = await Task.detached(priority: .userInitiated) {
            DiskIndex.scan(home, cancel: flag) { p in Task { @MainActor in if !flag.isCancelled { self.progress = p } } }
        }.value
        if flag.isCancelled { if self.index == nil { phase = .idle } else { phase = .ready }; return }
        phase = .working("Sorting what it found")
        let running = RunningApps.current(); self.running = running
        let r = await Task.detached(priority: .userInitiated) {
            let bundles = Apps.bundles(in: folders), ids = Set(bundles.map(\.id))
            await Pictures.shared.setApps(bundles)
            return (JunkScanner(home: home, index: index, running: running, installedBundleIDs: ids).scan(),
                    BigFiles.find(index, home: home), Startup.scan(home: home, system: !sample, apps: bundles), Health.scan())
        }.value
        guard !flag.isCancelled else { return }
        self.index = index; (junk, big, startup, health) = r
        space = DiskSpace.now(home); scannedAt = Date(); phase = .ready
        let found = await Task.detached { Apps.scan(folders: folders, home: home, index: index, running: running) }.value
        if !flag.isCancelled { apps = found }
    }
    func stop() { cancel.cancel(); cancel = CancelFlag();   // a fresh flag, so the next search is not stopped too
        phase = index == nil ? .idle : .ready; duplicateProgress = nil; photoProgress = nil }

    func findDuplicates() async {
        guard let index, duplicateProgress == nil else { return }
        duplicateProgress = 0
        let flag = cancel, home = home
        let d = await Task.detached(priority: .utility) {
            Duplicates.find(index, home: home, cancel: flag) { p in Task { @MainActor in if self.duplicateProgress != nil { self.duplicateProgress = p } } }
        }.value
        duplicateProgress = nil
        if !flag.isCancelled { duplicates = d }
    }
    func findPhotos() async {
        guard let index, photoProgress == nil else { return }
        photoProgress = 0
        let flag = cancel, home = home
        let d = await Task.detached(priority: .utility) {
            let p = SimilarPhotos.find(index, home: home, cancel: flag) { p in Task { @MainActor in if self.photoProgress != nil { self.photoProgress = p * 0.5 } } }
            let v = SimilarVideos.find(index, home: home, cancel: flag) { p in Task { @MainActor in if self.photoProgress != nil { self.photoProgress = 0.5 + p * 0.5 } } }
            return (p, v)
        }.value
        photoProgress = nil
        if !flag.isCancelled { (photos, videos) = d }
    }
    func findLibraryPhotos() async {
        guard photoProgress == nil else { return }
        guard await PhotosLibrary.requestAccess() else { notice = "Tidemark can't see your Photos library. You can allow it in System Settings, under Privacy & Security, Photos."; return }
        photoProgress = 0
        let flag = cancel
        let d = await Task.detached(priority: .utility) {
            PhotosLibrary.find(cancel: flag) { p in Task { @MainActor in if self.photoProgress != nil { self.photoProgress = p } } }
        }.value
        photoProgress = nil
        if !flag.isCancelled { libraryPhotos = d }
    }

    // MARK: choosing

    struct Item: Identifiable {
        var id: String { path }
        let path: String, title: String, detail: String, bytes: Int64, source: String
        var safety: Safety?
        /// More folders of the same kind in the same app, ticked together.
        var also: [AppPart] = []
        var total: Int64 { bytes + also.reduce(0) { $0 + $1.bytes } }
    }
    /// The chosen path that includes this one: itself, or a folder around it.
    private func cover(_ path: String) -> String? {
        if picks.isEmpty { return nil }
        var p = path
        while p.count > 1 { if picks[p] != nil { return p }; p = (p as NSString).deletingLastPathComponent }
        return nil
    }
    func isPicked(_ path: String) -> Bool { cover(path) != nil }
    func set(_ path: String, _ on: Bool, title: String, bytes: Int64, source: String) {
        if on { picks[path] = Pick(path: path, title: title, bytes: bytes, source: source) }
        // Keeping one thing inside a chosen folder means the folder can't go either.
        else { while let c = cover(path) { picks[c] = nil } }
    }
    func set(_ i: Item, _ on: Bool) {
        set(i.path, on, title: i.title, bytes: i.bytes, source: i.source)
        for p in i.also { set(p.path, on, title: i.title, bytes: p.bytes, source: i.source) }
    }

    /// One click ticks a row. Shift-click gives every row since the last click the same tick.
    func tap(_ i: Item, among list: [Item], can: (Item) -> Bool = { _ in true }) {
        if NSEvent.modifierFlags.contains(.shift), let a = anchor, a != i.path, let from = list.firstIndex(where: { $0.path == a }), let to = list.firstIndex(where: { $0.path == i.path }) {
            let on = isPicked(a)
            for x in list[min(from, to)...max(from, to)] where isPicked(x.path) != on && (!on || (can(x) && allowed(x.path))) { set(x, on) }
        } else if isPicked(i.path) || (can(i) && allowed(i.path)) { set(i, !isPicked(i.path)) }
        anchor = i.path
    }
    func binding(_ i: Item, among list: [Item], can: @escaping (Item) -> Bool = { _ in true }) -> Binding<Bool> {
        Binding { self.isPicked(i.path) } set: { _ in self.tap(i, among: list, can: can) }
    }
    func allowed(_ path: String) -> Bool { refusal(path) == nil }
    /// Why something can't be chosen right now, in plain words.
    func refusal(_ path: String) -> String? { Guard.refusal(for: path, home: home) ?? running.using(path).map { "\($0) is open. Quit it first." } }
    func clearPicks() { picks = [:] }

    /// Ticks the extras of every set by one rule. The rule leaves one copy in each.
    func selectExtras(_ rule: KeepRule) {
        for s in duplicates ?? [] where !s.sharesStorage {
            for c in s.copies where isPicked(c.path) { set(c.path, false, title: "", bytes: 0, source: "") }
            for c in s.extras(rule) where canPick(c, in: s) && allowed(c.path) { set(c.path, true, title: s.name, bytes: c.frees, source: "Duplicates") }
        }
    }
    func selectSimilar(_ rule: KeepRule) {
        for s in allSets ?? [] {
            for c in s.shots where isPicked(c.path) { set(c.path, false, title: "", bytes: 0, source: "") }
            for c in s.extras(rule) where canPick(c, in: s) && allowed(c.path) { set(c.path, true, title: (c.path as NSString).lastPathComponent, bytes: c.bytes, source: Screen.photos.rawValue) }
        }
    }
    func unpick(_ paths: [String]) { for p in paths where picks[p] != nil { picks[p] = nil } }
    var allSets: [PhotoSet]? { photos == nil && videos == nil ? nil : (photos ?? []) + (videos ?? []) }

    // MARK: smart scan

    func smartScan(again: Bool = false) async {
        if again || phase != .ready { await scan() }
        guard phase == .ready else { return }
        let flag = cancel
        while apps == nil, !flag.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
        smartRan = true
        for i in safeItems { set(i, true) }
        if duplicates == nil { await findDuplicates() }
        if photos == nil, !flag.isCancelled { await findPhotos() }
    }
    func item(_ i: JunkItem) -> Item { Item(path: i.path, title: i.title, detail: i.why, bytes: i.bytes, source: Screen.junk.rawValue, safety: i.safety) }
    func item(_ p: AppPart, of a: AppInfo) -> Item { Item(path: p.path, title: "\(a.name): \(p.title.prefix(1).lowercased() + p.title.dropFirst())", detail: p.why, bytes: p.bytes, source: Screen.apps.rawValue, safety: p.safety) }
    /// One entry per kind. An app can keep a dozen small caches of the same sort.
    func items(_ parts: [AppPart], of a: AppInfo) -> [Item] {
        var out: [Item] = []
        for p in parts {
            if p.safety != .review, let n = out.firstIndex(where: { $0.safety == p.safety && $0.title == item(p, of: a).title }) { out[n].also.append(p) } else { out.append(item(p, of: a)) }
        }
        return out.sorted { ($0.safety ?? .review, -$0.total) < ($1.safety ?? .review, -$1.total) }
    }
    private func recreated(_ s: Safety) -> [(item: Item, app: String?, blocker: String?)] {
        let j = junk.flatMap(\.items).filter { $0.safety == s }
        let seen = Set(j.map(\.path))
        let parts = (apps ?? []).flatMap { a in items(a.cleanable.filter { $0.safety == s && !seen.contains($0.path) }, of: a).filter { $0.total >= 1_000_000 }.map { ($0, Optional(a.path), isOpen(a) ? a.name : nil) } }
        return (j.map { (item($0), nil, blocker($0)) } + parts).sorted { $0.0.total > $1.0.total }
    }
    var safeItems: [Item] { recreated(.rebuilds).filter { $0.blocker == nil && Guard.refusal(for: $0.item.path, home: home) == nil }.map(\.item) }
    var comesBack: [Item] { recreated(.downloads).filter { $0.blocker == nil && Guard.refusal(for: $0.item.path, home: home) == nil }.map(\.item) }
    var waitingOnApps: [(name: String, path: String?, bytes: Int64)] {
        var by: [String: (String?, Int64)] = [:]
        for r in recreated(.rebuilds) { if let b = r.blocker { by[b] = (by[b]?.0 ?? r.app, (by[b]?.1 ?? 0) + r.item.total) } }
        return by.map { ($0.key, $0.value.0, $0.value.1) }.sorted { $0.2 > $1.2 }
    }
    var untouched: [Item] {
        let year = Date().addingTimeInterval(-365 * 86400), installers = Set(junk.first { $0.id == "installers" }?.items.map(\.path) ?? [])
        return big.filter { $0.modified < year && !installers.contains($0.path) }.prefix(12).map { item($0) }
    }
    func item(_ f: FileRecord) -> Item { Item(path: f.path, title: f.name, detail: "\(shortPath(f.dir.path, home: home)), last changed \(f.modified.formatted(.dateTime.year().month()))", bytes: f.bytes, source: Screen.big.rawValue) }
    var unusedApps: [AppInfo] { (apps ?? []).filter { a in a.lastUsed.map { $0 < Date().addingTimeInterval(-182 * 86400) } ?? false }.prefix(8).map { $0 } }
    func isOpen(_ a: AppInfo) -> Bool { running.ids[a.bundleID.lowercased()] != nil }
    /// The open app that is using a cache. Follows apps as they open and quit.
    func blocker(_ i: JunkItem) -> String? {
        if let was = i.runningApp, running.ids.values.contains(was) { return was }
        return running.using(i.path)
    }
    var chosen: [Pick] { Pick.withoutOverlap(Array(picks.values)).sorted { $0.bytes > $1.bytes } }
    var chosenBytes: Int64 { chosen.reduce(0) { $0 + $1.bytes } }

    var suggested: [JunkItem] { junk.flatMap(\.items).filter { $0.safety == .rebuilds && blocker($0) == nil } }
    var suggestedBytes: Int64 { suggested.reduce(0) { $0 + $1.bytes } }
    func pickSuggested() { for i in suggested { set(i.path, true, title: i.title, bytes: i.bytes, source: Screen.junk.rawValue) } }

    /// At least one copy in every set must stay.
    func canPick(_ copy: DuplicateSet.Copy, in set: DuplicateSet) -> Bool {
        set.copies.filter { !isPicked($0.path) }.count > 1
    }
    func canPick(_ shot: PhotoSet.Shot, in set: PhotoSet) -> Bool {
        set.shots.filter { !isPicked($0.path) }.count > 1
    }

    // MARK: removing

    func moveChosenToTrash() {
        do {
            let running = RunningApps.current(), covered = Set(chosen.map(\.path))
            func goes(_ path: String) -> Bool { covered.contains(path) || covered.contains { path.hasPrefix($0 + "/") } }
            var setOf: [String: DuplicateSet] = [:]
            for s in duplicates ?? [] { for c in s.copies { setOf[c.path] = s } }
            remover.hold = { p in
                if let app = running.using(p.path) { return "\(app) is open. Quit it first." }
                if let s = setOf[p.path],
                   !s.copies.contains(where: { !goes($0.path) && Fingerprint($0.path)?.size == s.length }) { return "The copy you meant to keep is gone or changed, so this one stays." }
                return nil
            }
            let r = try remover.moveToTrash(chosen)
            lastResult = r
            let gone = Set(r.done.receipts.map(\.original))
            forget(gone)
        } catch { notice = "Nothing was moved. Tidemark could not save its record of the cleanup first, which usually means the disk is completely full. Empty the Trash in Finder, then try again." }
        refresh()
    }
    func putBack(_ c: Cleanup) { report(remover.putBack(c.id), "put back") }
    func deleteForGood(_ c: Cleanup) { report(remover.deleteForGood(c.id), "deleted") }
    private func report(_ r: [Refusal], _ verb: String) {
        if let f = r.first { notice = "\(r.count) \(r.count == 1 ? "item was" : "items were") not \(verb). \((f.path as NSString).lastPathComponent): \(f.reason)" }
        refresh()
        if let l = lastResult, let now = history.first(where: { $0.id == l.done.id }) { lastResult = (now, l.refused) }
    }
    private func refresh() { history = remover.history; space = DiskSpace.now(home) }

    private func forget(_ gone: Set<String>) {
        picks = picks.filter { p in !gone.contains(p.key) && !gone.contains { p.key.hasPrefix($0 + "/") } }
        func left(_ p: String) -> Bool { !gone.contains(p) && !gone.contains { p.hasPrefix($0 + "/") } }
        junk = junk.map { JunkGroup(id: $0.id, title: $0.title, symbol: $0.symbol, detail: $0.detail, items: $0.items.filter { left($0.path) }) }.filter { !$0.items.isEmpty }
        big = big.filter { left($0.path) }
        duplicates = duplicates?.compactMap { s in
            let c = s.copies.filter { left($0.path) }
            return c.count > 1 ? DuplicateSet(id: s.id, name: s.name, length: s.length, copies: c, keepReason: s.keepReason) : nil
        }
        photos = photos?.compactMap { s in let c = s.shots.filter { left($0.path) }; return c.count > 1 ? PhotoSet(shots: c) : nil }
        videos = videos?.compactMap { s in let c = s.shots.filter { left($0.path) }; return c.count > 1 ? PhotoSet(shots: c) : nil }
        startup = startup.filter { left($0.file) }
        apps = apps?.filter { left($0.path) }.map { a in
            let related = a.related.filter { left($0.path) }, parts = a.parts.filter { left($0.path) }
            return AppInfo(path: a.path, name: a.name, bundleID: a.bundleID, version: a.version, bytes: a.bytes, lastUsed: a.lastUsed, fromAppStore: a.fromAppStore, isRunning: a.isRunning,
                           related: related, parts: parts)
        }
    }

    func bytes(for s: Screen) -> Int64? {
        switch s {
        case .junk: junk.isEmpty ? nil : junk.reduce(0) { $0 + $1.bytes }
        case .big: big.isEmpty ? nil : big.reduce(0) { $0 + $1.bytes }
        case .duplicates: duplicates?.reduce(0) { $0 + $1.frees }
        case .photos: allSets?.reduce(0) { $0 + $1.extraBytes }
        case .history: history.isEmpty ? nil : history.reduce(0) { $0 + $1.bytesInTrash }
        default: nil
        }
    }
}

func size(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }
func plural(_ n: Int, _ one: String) -> String { "\(n.formatted()) \(one)\(n == 1 ? "" : "s")" }
func reveal(_ path: String) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
func shortPath(_ p: String, home: String) -> String { p.hasPrefix(home + "/") ? "~/" + p.dropFirst(home.count + 1) : p }
