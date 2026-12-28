import AppKit
import SwiftUI
import TidemarkCore

enum Screen: String, CaseIterable, Identifiable {
    case overview = "Overview", junk = "Caches and junk", big = "Big files", duplicates = "Duplicates", photos = "Similar photos"
    case map = "Disk map", apps = "Apps", startup = "Startup items", history = "Cleanup history"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .overview: "water.waves"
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
    }

    // MARK: scanning

    func scan() async {
        cancel.cancel()
        let flag = CancelFlag(); cancel = flag
        phase = .working("Reading your disk"); progress = ScanProgress()
        picks = [:]; duplicates = nil; photos = nil; libraryPhotos = nil; apps = nil; duplicateProgress = nil; photoProgress = nil
        let home = home, folders = appFolders, sample = isSample
        let index = await Task.detached(priority: .userInitiated) {
            DiskIndex.scan(home, cancel: flag) { p in Task { @MainActor in if !flag.isCancelled { self.progress = p } } }
        }.value
        if flag.isCancelled { if self.index == nil { phase = .idle } else { phase = .ready }; return }
        phase = .working("Sorting what it found")
        let running = RunningApps.current()
        let r = await Task.detached(priority: .userInitiated) {
            let ids = Set(Apps.bundles(in: folders).map(\.id))
            return (JunkScanner(home: home, index: index, running: running, installedBundleIDs: ids).scan(),
                    BigFiles.find(index, home: home), Startup.scan(home: home, system: !sample), Health.scan())
        }.value
        guard !flag.isCancelled else { return }
        self.index = index; (junk, big, startup, health) = r
        space = DiskSpace.now(home); scannedAt = Date(); phase = .ready
        let found = await Task.detached { Apps.scan(folders: folders, home: home, index: index, running: running) }.value
        if !flag.isCancelled { apps = found }
    }
    func stop() { cancel.cancel(); phase = index == nil ? .idle : .ready; duplicateProgress = nil; photoProgress = nil }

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
            SimilarPhotos.find(index, home: home, cancel: flag) { p in Task { @MainActor in if self.photoProgress != nil { self.photoProgress = p } } }
        }.value
        photoProgress = nil
        if !flag.isCancelled { photos = d }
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

    func isPicked(_ path: String) -> Bool { picks[path] != nil }
    func set(_ path: String, _ on: Bool, title: String, bytes: Int64, source: String) {
        picks[path] = on ? Pick(path: path, title: title, bytes: bytes, source: source) : nil
    }
    func binding(_ path: String, title: String, bytes: Int64, source: String) -> Binding<Bool> {
        Binding { self.picks[path] != nil } set: { self.set(path, $0, title: title, bytes: bytes, source: source) }
    }
    func clearPicks() { picks = [:] }
    var chosen: [Pick] { Pick.withoutOverlap(Array(picks.values)).sorted { $0.bytes > $1.bytes } }
    var chosenBytes: Int64 { chosen.reduce(0) { $0 + $1.bytes } }

    var suggested: [JunkItem] { junk.flatMap(\.items).filter(\.suggested) }
    var suggestedBytes: Int64 { suggested.reduce(0) { $0 + $1.bytes } }
    func pickSuggested() { for i in suggested { set(i.path, true, title: i.title, bytes: i.bytes, source: Screen.junk.rawValue) } }

    /// At least one copy in every set must stay.
    func canPick(_ copy: DuplicateSet.Copy, in set: DuplicateSet) -> Bool {
        isPicked(copy.path) || set.copies.filter { !isPicked($0.path) }.count > 1
    }
    func canPick(_ shot: PhotoSet.Shot, in set: PhotoSet) -> Bool {
        isPicked(shot.path) || set.shots.filter { !isPicked($0.path) }.count > 1
    }

    // MARK: removing

    func moveChosenToTrash() {
        do {
            let running = RunningApps.current(), picked = Set(picks.keys)
            var setOf: [String: DuplicateSet] = [:]
            for s in duplicates ?? [] { for c in s.copies { setOf[c.path] = s } }
            remover.hold = { p in
                if let app = running.using(p.path) { return "\(app) is open. Quit it first." }
                if let s = setOf[p.path],
                   !s.copies.contains(where: { !picked.contains($0.path) && Fingerprint($0.path)?.size == s.length }) { return "The copy you meant to keep is gone or changed, so this one stays." }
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
        apps = apps?.filter { left($0.path) }
    }

    func bytes(for s: Screen) -> Int64? {
        switch s {
        case .junk: junk.isEmpty ? nil : junk.reduce(0) { $0 + $1.bytes }
        case .big: big.isEmpty ? nil : big.reduce(0) { $0 + $1.bytes }
        case .duplicates: duplicates?.reduce(0) { $0 + $1.frees }
        case .photos: photos?.reduce(0) { $0 + $1.extraBytes }
        case .history: history.isEmpty ? nil : history.reduce(0) { $0 + $1.bytesInTrash }
        default: nil
        }
    }
}

func size(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }
func plural(_ n: Int, _ one: String) -> String { "\(n.formatted()) \(one)\(n == 1 ? "" : "s")" }
func reveal(_ path: String) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
func shortPath(_ p: String, home: String) -> String { p.hasPrefix(home + "/") ? "~/" + p.dropFirst(home.count + 1) : p }
