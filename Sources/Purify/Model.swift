import AppKit
import SwiftUI
import PurifyCore

enum Screen: String, CaseIterable, Identifiable {
    case overview = "What fills your disk", smart = "Smart Scan", junk = "Caches and junk", ai = "AI tools", downloads = "Downloads", big = "Big files", duplicates = "Duplicates", photos = "Photos and videos", cloud = "Cloud"
    case map = "Disk map", apps = "Apps", startup = "Startup items", speed = "Right now", permissions = "Permissions", history = "Cleanup history"
    case malware = "Malware", privacy = "Browser traces", updates = "App updates", upkeep = "Repairs"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .overview: "tray.full.fill"
        case .smart: "wand.and.stars"
        case .junk: "sparkles"
        case .ai: "bubble.left.and.text.bubble.right.fill"
        case .downloads: "arrow.down.circle.fill"
        case .big: "doc.fill"
        case .duplicates: "square.on.square"
        case .photos: "photo.on.rectangle.angled"
        case .cloud: "icloud.fill"
        case .map: "square.grid.3x3.square"
        case .apps: "app.badge.checkmark"
        case .startup: "power"
        case .speed: "gauge.with.dots.needle.67percent"
        case .permissions: "hand.raised.fill"
        case .history: "clock.arrow.circlepath"
        case .malware: "shield.lefthalf.filled"
        case .privacy: "eye.slash.fill"
        case .updates: "arrow.triangle.2.circlepath"
        case .upkeep: "wrench.adjustable.fill"
        }
    }
    /// Pages that work without a disk scan.
    var needsScan: Bool { ![.history, .speed, .permissions, .malware, .privacy, .updates, .upkeep].contains(self) }
}

enum Phase: Equatable { case idle, working(String), ready }

@MainActor final class Model: ObservableObject {
    /// The page shown. Setting it opens the page itself, not its section.
    @Published var screen: Screen = .smart { didSet { inside = true } }
    @Published var inside = false
    @Published var malware: Malware.Report?
    @Published var malwareProgress: Malware.Progress?
    @Published var malwareSource: (version: String, count: Int, updated: Date?)?
    @Published var malwareEverything = false
    /// Threats noticed as they arrived.
    @Published var caught: [Finding] = []
    @Published var watching = UserDefaults.standard.object(forKey: Watch.key) as? Bool ?? !Edition.store { didSet { UserDefaults.standard.set(watching, forKey: Watch.key); if watching { watch.start() } else { watch.stop() } } }
    lazy var watch = Watch(home: home) { [weak self] f in guard let self else { return }; let have = Set(self.findings.map(\.file)); self.caught += f.filter { !have.contains($0.file) && !self.isKept($0.remove) } }
    var findings: [Finding] { let known = Set(malware?.findings.map(\.file) ?? []); return caught.filter { !known.contains($0.file) } + (malware?.findings ?? []) }
    @Published var traces: [Trace] = []
    @Published var updates: Updates.Answer?
    @Published var checkingUpdates = false
    @Published var installing: [String: Updates.Step] = [:]
    @Published var updateTrouble: [String: String] = [:]
    private var updateQueue: [AppUpdate] = [], updateNow: (app: String, task: Task<Void, Never>)?
    private(set) var updateWorker: Task<Void, Never>?
    @Published var updated: Set<String> = []
    @Published var chores: [String: ChoreState] = [:]
    @Published var net: NetworkSpeed?
    @Published var testingNet = false
    @Published var clouds: [CloudService] = []
    /// The service shown on the Cloud page. Empty for iCloud.
    @Published var cloudTab = ""
    @Published var cloudAsk: Double?
    @Published var trash: (count: Int, bytes: Int64)?
    @Published var emptying = false
    enum ChoreState: Equatable { case running, ended(Upkeep.Outcome) }
    private var malwareCancel = CancelFlag()
    @Published var phase: Phase = .idle
    @Published var progress = ScanProgress()
    @Published var space = DiskSpace.now()
    @Published var index: DiskIndex?
    @Published var junk: [JunkGroup] = []
    @Published var big: [FileRecord] = []
    private var opened: [String: Date] = [:]
    @Published var apps: [AppInfo]?
    @Published var startup: [StartupItem] = []
    @Published var health: [HealthCheck] = []
    @Published var duplicates: [DuplicateSet]?
    @Published var duplicateProgress: Double?
    @Published var photos: [PhotoSet]?
    @Published var photoProgress: Double?
    /// Photos are compared again while the last sets stay on screen.
    private(set) var photosAgain = false
    @Published var libraryPhotos: [PhotoSet]?
    @Published var videos: [PhotoSet]?
    @Published var smartRan = false
    @Published var running = RunningApps.current()
    /// The app shown opened up on the Apps screen.
    /// The folders opened on the disk map.
    @Published var trail: [DirNode] = []
    @Published var openApp: String?
    @Published var ai: [AITool] = []
    @Published var downloads: [Download] = []
    @Published var cloud: [CloudCopy] = []
    @Published var cloudUnsure: (count: Int, bytes: Int64) = (0, 0)
    @Published var cloudBusy = false
    @Published var permissions: [Permission]?
    @Published var permissionsRead = false
    @Published var grew: (since: Date, grew: [Growth])?
    @Published var snapshots = 0
    @Published private(set) var kept: Set<String> = []
    private var anchor: String?
    private var watchers: [NSObjectProtocol] = []
    @Published var scannedAt: Date?
    @Published private(set) var picks: [String: Pick] = [:]
    @Published var history: [Cleanup] = []
    /// Chosen things that can't be made or downloaded again.
    private(set) var careful: Set<String> = []
    @Published var reviewing = false { didSet { if !reviewing { lastResult = nil } } }
    @Published var lastResult: (done: Cleanup, refused: [Refusal])?
    @Published var notice: String?
    /// Files are being deleted for good right now.
    @Published private(set) var burning = false

    let home: String
    let appFolders: [String]
    let isSample: Bool
    private let support: String
    private let remover: Remover
    private var cancel = CancelFlag()

    init() {
        let sample = ProcessInfo.processInfo.environment["PURIFY_HOME"]
        isSample = sample != nil
        home = sample ?? Edition.home
        appFolders = sample.map { [$0 + "/Applications"] } ?? ["/Applications", Edition.home + "/Applications"]
        support = sample.map { $0 + "/.purify" } ?? NSHomeDirectory() + "/Library/Application Support/Purify"
        // The app was called Tidemark until version 3. Its history comes along, so earlier cleanups can still be put back.
        let old = NSHomeDirectory() + "/Library/Application Support/Tidemark"
        if sample == nil, !FileManager.default.fileExists(atPath: support), FileManager.default.fileExists(atPath: old) { try? FileManager.default.moveItem(atPath: old, toPath: support) }
        // With a sample home, its own Trash is used, so practice runs never reach the real one.
        let sampleTrash: Remover.Trash? = sample.map { s in { url in
            let dir = s + "/.Trash"
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let to = URL(fileURLWithPath: dir + "/" + UUID().uuidString.prefix(6) + " " + url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: to); return to
        } }
        remover = Remover(home: home, historyFile: URL(fileURLWithPath: support + "/history.json"), trash: sampleTrash)
        history = remover.history
        if let d = FileManager.default.contents(atPath: support + "/kept.json"), let k = try? JSONDecoder().decode(Set<String>.self, from: d) { kept = k }
        // The free space shown in the menu bar.
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in Task { @MainActor in if let m = self { let now = DiskSpace.now(m.home); if size(now.free) != size(m.space.free) { m.space = now } } } }
        // Opening or quitting an app changes what is safe to clear, so keep up with it.
        for n in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            watchers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.running = .current() } })
        }
    }

    // MARK: scanning

    /// Reads the disk. The last results stay on screen until the new ones are there, and a scan that was replaced or stopped changes nothing.
    @discardableResult func scan(smart: Bool = false) async -> Bool {
        guard isSample || Access.shared.enter() else { return false }
        cancel.cancel(); Access.shared.check(home)
        let flag = CancelFlag(); cancel = flag; began = Date()
        UserDefaults.standard.set(smart ? "smart" : "scan", forKey: openKey)
        duplicateProgress = nil; photoProgress = nil; progress = ScanProgress()
        if index == nil { phase = .working("Reading your disk") } else { refreshing = true }
        let home = home
        let index = await Task.detached(priority: .userInitiated) {
            // Keeps macOS from slowing the scan down when the window is out of sight. The Mac can still go to sleep.
            let busy = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Reading the disk"); defer { ProcessInfo.processInfo.endActivity(busy) }
            return DiskIndex.scan(home, cancel: flag) { p in Task { @MainActor in if !flag.isCancelled { self.progress = p } } }
        }.value
        guard !flag.isCancelled else { return false }
        if self.index == nil { phase = .working("Sorting what it found") }
        let now = Date()
        guard await fill(index, flag, date: now) else { return false }
        refreshing = false
        if !smart { UserDefaults.standard.removeObject(forKey: openKey) }
        let file = support + "/lastscan"; Task.detached(priority: .utility) { index.save(to: file, date: now) }
        saveFinds(); return true
    }
    /// Works out every page from one reading of the disk, new or saved, and shows them together.
    private func fill(_ index: DiskIndex, _ flag: CancelFlag, date: Date) async -> Bool {
        let home = home, folders = appFolders, sample = isSample, sizes = support + "/sizes.json", running = RunningApps.current()
        let r = await Task.detached(priority: .userInitiated) {
            let bundles = Apps.bundles(in: folders), ids = Set(bundles.map(\.id))
            await Pictures.shared.setApps(bundles)
            return (JunkScanner(home: home, index: index, running: running, installedBundleIDs: ids).scan(),
                    BigFiles.find(index, home: home), Startup.scan(home: home, system: !sample, apps: bundles), Health.scan())
        }.value
        let more = await Task.detached(priority: .userInitiated) {
            (AITools(home: home, index: index).scan(), Downloads.scan(home: home, index: index), CloudCopies.scan(home: home, index: index), Growths.update(index, file: sizes, now: date), sample ? 0 : LocalSnapshots.timeMachine())
        }.value
        guard !flag.isCancelled else { return false }
        let large = r.1.prefix(600).map(\.path)
        let last = await Task.detached { (Clouds.scan(home: home, index: index), Remover.trash(home), Dictionary(large.compactMap { p in Use.opened(p).map { (p, $0) } }, uniquingKeysWith: { a, _ in a }), Apps.scan(folders: folders, home: home, index: index, running: running)) }.value
        guard !flag.isCancelled else { return false }
        // Rows on screen may still point into the old reading, so it is let go a little later.
        if let old = self.index { Task { try? await Task.sleep(for: .seconds(10)); _ = old.root } }
        let opened = trail.map(\.path)
        self.running = running; (clouds, trash, self.opened, apps) = last
        self.index = index; (junk, big, startup, health) = r; (ai, downloads, cloud, grew, snapshots) = more
        trail = opened.compactMap { index.node(at: $0) }
        cloudUnsure = CloudCopies.unconfirmed(home: home, index: index, known: cloud)
        UserDefaults.standard.set(index.root.fileCount, forKey: "files" + (sample ? "Sample" : ""))
        space = DiskSpace.now(home); scannedAt = date
        // Things removed since the disk was read, here or elsewhere.
        let shown = junk.flatMap(\.items).map(\.path) + big.map(\.path) + downloads.map(\.path) + ai.flatMap(\.items).map(\.path) + (duplicates ?? []).flatMap { $0.copies.map(\.path) } + (allSets ?? []).flatMap { $0.shots.map(\.path) } + Array(picks.keys)
        let gone = Set(shown.filter { var s = stat(); return lstat($0, &s) != 0 && errno == ENOENT }); if !gone.isEmpty { forget(gone) }
        phase = .ready; return true
    }

    // MARK: carrying on by itself

    /// A newer scan is running while the last results stay on screen.
    @Published private(set) var refreshing = false
    private var began = Date.distantPast, opening = false
    private var openKey: String { "unfinishedScan" + (isSample ? "Sample" : "") }
    /// The button that starts a search turns into Stop under the pointer, so the second half of a double-click must not stop it.
    var settled: Bool { Date().timeIntervalSince(began) > 1.2 }
    /// When the window opens: brings back the last results, finishes a scan that was cut off, and looks again when they are older than half a day.
    func resume() async {
        guard !opening, isSample || Access.shared.step == nil && Access.shared.on || !Edition.store && Access.shared.step == nil else { return }
        opening = true; defer { opening = false }
        let cut = UserDefaults.standard.string(forKey: openKey)
        if index == nil, phase == .idle {
            let flag = CancelFlag(); cancel = flag; began = Date()
            let file = support + "/lastscan", other = support + "/finds.json", home = home
            if FileManager.default.fileExists(atPath: file) {
                phase = .working("Opening your last scan"); progress = ScanProgress()
                Access.shared.check(home)
                let (saved, finds) = await Task.detached(priority: .userInitiated) { (DiskIndex.load(file, rootPath: home), SavedFinds.load(other)) }.value
                guard !flag.isCancelled else { return }
                if let saved {
                    if let finds { smartRan = finds.smart; duplicates = finds.duplicates; photos = finds.photos; videos = finds.videos }
                    guard await fill(saved.index, flag, date: saved.date) else { return }
                } else { phase = .idle }
            }
        }
        guard !refreshing, phase == .ready || phase == .idle else { return }
        if cut == "smart" { await smartScan(again: true) }
        else if cut != nil || scannedAt.map({ Date().timeIntervalSince($0) > 12 * 3600 }) ?? false { await scan() }
    }
    func carryOn() { Task { await resume() } }   // not tied to the window, so closing it doesn't stop anything
    private func saveFinds() {
        let s = SavedFinds(smart: smartRan, duplicates: duplicates, photos: photos, videos: videos), file = support + "/finds.json"
        Task.detached(priority: .utility) { s.save(to: file) }
    }
    /// How far the disk scan is, judged by how many files there were last time.
    var scanPart: Double? { let was = UserDefaults.standard.integer(forKey: "files" + (isSample ? "Sample" : "")); return was > 0 ? min(0.96, Double(progress.files) / Double(was)) : nil }
    func stop() { cancel.cancel(); malwareCancel.cancel(); malwareProgress = nil; cancel = CancelFlag();   // a fresh flag, so the next search is not stopped too
        refreshing = false; UserDefaults.standard.removeObject(forKey: openKey)
        phase = index == nil ? .idle : .ready; duplicateProgress = nil; photoProgress = nil }

    func findDuplicates() async {
        guard let index, duplicateProgress == nil else { return }
        duplicateProgress = 0; began = Date()
        let flag = cancel, home = home
        let d = await Task.detached(priority: .utility) {
            Duplicates.find(index, home: home, cancel: flag) { p in Task { @MainActor in if self.duplicateProgress != nil { self.duplicateProgress = p } } }
        }.value
        guard !flag.isCancelled else { return }
        duplicateProgress = nil; duplicates = d; saveFinds()
    }
    func findPhotos() async {
        guard let index, photoProgress == nil else { return }
        photosAgain = allSets != nil; photoProgress = 0; began = Date()
        let flag = cancel, home = home
        let d = await Task.detached(priority: .utility) {
            let p = SimilarPhotos.find(index, home: home, cancel: flag) { p in Task { @MainActor in if self.photoProgress != nil { self.photoProgress = p * 0.5 } } }
            let v = SimilarVideos.find(index, home: home, cancel: flag) { p in Task { @MainActor in if self.photoProgress != nil { self.photoProgress = 0.5 + p * 0.5 } } }
            return (p, v)
        }.value
        guard !flag.isCancelled else { return }
        photoProgress = nil; (photos, videos) = d; saveFinds()
    }
    func findLibraryPhotos() async {
        guard photoProgress == nil else { return }
        guard await PhotosLibrary.requestAccess() else { notice = "Purify can't see your Photos library. You can allow it in System Settings, under Privacy & Security, Photos."; return }
        photosAgain = false; photoProgress = 0; began = Date()
        let flag = cancel
        let d = await Task.detached(priority: .utility) {
            PhotosLibrary.find(cancel: flag) { p in Task { @MainActor in if self.photoProgress != nil { self.photoProgress = p } } }
        }.value
        guard !flag.isCancelled else { return }
        photoProgress = nil; libraryPhotos = d
    }

    func readPermissions() async {
        let home = home, folders = appFolders, sample = isSample
        permissions = await Task.detached { let b = Apps.bundles(in: folders); await Pictures.shared.setApps(b); return Permissions.scan(home: home, system: !sample, apps: b) }.value
        permissionsRead = true
    }
    /// Drops the copies on this Mac. The files stay in iCloud, so this is not a removal and needs no Trash.
    func removeDownloads(_ paths: Set<String>, service: Bool = false) async {
        cloudBusy = true; defer { cloudBusy = false }
        let r = await Task.detached { Dictionary(uniqueKeysWithValues: paths.map { ($0, service ? Clouds.removeDownload($0) : CloudCopies.removeDownload($0)) }) }.value
        let failed = r.compactMap { k, v in v.map { (k, $0) } }
        cloud.removeAll { c in r[c.path] != nil && !failed.contains { $0.0 == c.path } }
        if let f = failed.first { notice = "\(plural(failed.count, "file")) stayed on this Mac. \((f.0 as NSString).lastPathComponent): \(f.1)" }
        space = DiskSpace.now(home)
    }

    // MARK: protection, updates and repairs

    func scanMalware() async {
        guard malwareProgress == nil else { return }
        Access.shared.check(home)
        malwareProgress = .init(); malwareCancel = CancelFlag(); began = Date()
        let flag = malwareCancel, home = home, folders = appFolders, sample = isSample, all = malwareEverything, file = support + "/checked.plist"
        let r = await Task.detached(priority: all ? .utility : .userInitiated) { () -> (Malware.Report, (String, Int, Date?))? in
            guard let s = Malware.source() else { return nil }
            // Keeps macOS from slowing the scan down when the window is out of sight. The Mac can still go to sleep.
            let busy = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Checking for malware"); defer { ProcessInfo.processInfo.endActivity(busy) }
            let apps = Apps.bundles(in: folders), startup = Startup.scan(home: home, system: !sample, apps: apps)
            let r = Malware.scan(home: home, everything: all, apps: apps.map(\.path), startup: startup, source: s, sample: sample, memory: .load(file), cancel: flag) { p in Task { @MainActor in if self.malwareProgress != nil, !flag.isCancelled { self.malwareProgress = p } } }
            try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true); r.memory.save(file)
            return (r, (s.version, s.rules.count, s.updated))
        }.value
        if flag.isCancelled { return }
        malwareProgress = nil
        guard let r else { notice = "The malware rules on this Mac can't be read, so nothing was checked."; return }
        UserDefaults.standard.set(true, forKey: "scannedMalware"); if watching { watch.start() }
        caught = []; malwareSource = r.1; malware = r.0; malware?.findings.removeAll { isKept($0.remove) }
        readTraces()
    }
    func stopMalware() { malwareCancel.cancel(); malwareProgress = nil }
    func item(_ f: Finding) -> Item { Item(path: f.remove, title: f.title, detail: f.why, bytes: f.bytes, source: Screen.malware.rawValue, safety: .review) }
    var threats: [Finding] { findings.filter { $0.level == .threat } }

    func readTraces() {
        let home = home, folders = appFolders
        Task { traces = await Task.detached { Traces.scan(home: home, apps: Apps.bundles(in: folders)) }.value }
    }
    func item(_ t: Trace) -> Item { Item(path: t.path, title: t.kind.rawValue, detail: t.why, bytes: t.bytes - t.also.reduce(0) { $0 + $1.bytes }, source: Screen.privacy.rawValue, safety: .review, also: t.also) }

    func checkUpdates() async {
        guard !checkingUpdates, installing.isEmpty else { return }
        checkingUpdates = true; updateTrouble = [:]; updated = []; defer { checkingUpdates = false }
        let folders = appFolders, list = home + "/.purify/cask.json", sample = isSample
        updates = await Task.detached { let a = Updates.installed(Apps.bundles(in: folders)); await Pictures.shared.setApps(a.map { ($0.path, $0.id) }); return sample ? await Updates.find(a, casks: URL(fileURLWithPath: list)) : await Updates.find(a) }.value
    }
    /// Updates run one after another. Open apps are only passed in once the person agreed that they may be closed.
    func install(_ list: [AppUpdate]) {
        for u in list where installing[u.app] == nil && !updated.contains(u.app) && u.download != nil { updateTrouble[u.app] = nil; installing[u.app] = .waiting; updateQueue.append(u) }
        guard updateWorker == nil else { return }
        updateWorker = Task {
            while !updateQueue.isEmpty {
                let u = updateQueue.removeFirst(), t = Task { await one(u) }
                updateNow = (u.app, t); await t.value; updateNow = nil; installing[u.app] = nil
            }
            updateWorker = nil; refresh()
        }
    }
    func stopInstall(_ u: AppUpdate) {
        if updateNow?.app == u.app { updateNow?.task.cancel() } else { updateQueue.removeAll { $0.app == u.app }; installing[u.app] = nil }
    }
    func isOpen(_ u: AppUpdate) -> Bool { running.ids[u.bundleID.lowercased()] != nil }
    private func one(_ u: AppUpdate) async {
        let awake = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Updating an app"); defer { ProcessInfo.processInfo.endActivity(awake) }
        remover.hold = { p in RunningApps.current().using(p.path).map { "\($0) is open. Quit it first." } }
        let key = Bundle(path: u.app)?.infoDictionary?["SUPublicEDKey"] as? String, remover = remover
        var closed = false
        do {
            try await Updates.install(u, key: key, remover: remover, close: {
                guard Updates.isOpen(u.bundleID) else { return nil }
                closed = true
                return await Updates.close(u.bundleID, within: 60) ? nil : "\(u.name) is still open. It may be asking you to save something. Quit it, then try again."
            }) { s in Task { @MainActor in if self.installing[u.app] != nil { self.installing[u.app] = s } } }
            updated.insert(u.app)
        } catch is CancellationError {} catch { updateTrouble[u.app] = (error as? Updates.Trouble)?.why ?? error.localizedDescription }
        if closed, !Updates.isOpen(u.bundleID) { await Updates.reopen(u.app) }
    }
    var newVersions: [AppUpdate] { updates?.updates.filter { !updated.contains($0.app) } ?? [] }

    func run(_ c: Chore) async {
        guard chores[c.id] != .running else { return }
        chores[c.id] = .running
        let r = await Task.detached { Upkeep.run(c) }.value
        chores[c.id] = r == .stopped ? nil : .ended(r); space = DiskSpace.now(home)
    }
    func testNet() async {
        guard !testingNet else { return }
        testingNet = true; net = await Task.detached { NetworkSpeed.measure() }.value; testingNet = false
        if net == nil { notice = "The speed could not be measured. Check that the Mac is online." }
    }
    func askCloud() async {
        guard let index, cloudAsk == nil else { return }
        cloudAsk = 0
        let home = home, known = cloud, flag = cancel
        cloud = await Task.detached { CloudCopies.ask(home: home, index: index, known: known, cancel: flag) { p in Task { @MainActor in if self.cloudAsk != nil { self.cloudAsk = p } } } }.value
        cloudUnsure = CloudCopies.unconfirmed(home: home, index: index, known: cloud); cloudAsk = nil
        if cloud.count == known.count { notice = "iCloud didn't confirm any of the largest files, so they all stay." }
    }
    /// Permanent. Only called after the person confirmed it.
    func emptyTrash() async {
        emptying = true; defer { emptying = false }
        let remover = remover, left = await Task.detached { remover.emptyTrash() }.value
        if left < 0 { NSWorkspace.shared.open(URL(fileURLWithPath: home + "/.Trash")); notice = "macOS keeps the Trash private. Empty it in Finder" + (Edition.store ? "." : ", or turn on Full Disk Access for Purify.") }
        else if left > 0 { notice = "\(plural(left, "item")) could not be deleted, usually because an app is still using \(left == 1 ? "it" : "them")." }
        refresh()
    }

    // MARK: things to leave alone

    func isKept(_ path: String) -> Bool { kept.contains { path == $0 || path.hasPrefix($0 + "/") } }
    func keep(_ path: String, _ on: Bool) {
        if on { kept.insert(path); for p in Array(picks.keys) where p == path || p.hasPrefix(path + "/") || path.hasPrefix(p + "/") { picks[p] = nil } } else { kept.remove(path) }
        try? FileManager.default.createDirectory(atPath: support, withIntermediateDirectories: true)
        try? JSONEncoder().encode(kept).write(to: URL(fileURLWithPath: support + "/kept.json"), options: .atomic)
    }
    private func keptReason(_ path: String) -> String? {
        isKept(path) ? "You asked Purify to leave this alone." : kept.contains { $0.hasPrefix(path + "/") } ? "Something inside is on your list to leave alone." : nil
    }
    /// Opens the disk map at a folder.
    func showOnMap(_ path: String) {
        guard let index, path.hasPrefix(home + "/") else { return }
        var at = home; trail = []
        for part in path.dropFirst(home.count + 1).split(separator: "/") { at += "/" + part; if let n = index.node(at: at) { trail.append(n) } }
        screen = .map
    }

    // MARK: choosing

    struct Item: Identifiable {
        var id: String { path }
        let path: String, title: String, detail: String, bytes: Int64, source: String
        var safety: Safety?
        /// More folders of the same kind in the same app, ticked together.
        var also: [AppPart] = []
        /// Why it can't be chosen now, when that is about the item and not its path.
        var busy: String?
        /// The last sign of use, and whether the thing gets safer the longer there is none.
        var active: Date?, ages = false
        var advice: Advice? { safety.map { .of($0, ages: ages, active: active) } }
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
        if i.safety == nil || i.safety == .review { careful.insert(i.path) }
        set(i.path, on, title: i.title, bytes: i.bytes, source: i.source)
        for p in i.also { set(p.path, on, title: i.title, bytes: p.bytes, source: i.source) }
    }

    /// One click ticks a row. Shift-click gives every row since the last click the same tick.
    func tap(_ i: Item, among list: [Item], can: (Item) -> Bool = { _ in true }) {
        if NSEvent.modifierFlags.contains(.shift), let a = anchor, a != i.path, let from = list.firstIndex(where: { $0.path == a }), let to = list.firstIndex(where: { $0.path == i.path }) {
            let on = isPicked(a)
            for x in list[min(from, to)...max(from, to)] where isPicked(x.path) != on && (!on || (can(x) && x.busy == nil && allowed(x.path))) { set(x, on) }
        } else if isPicked(i.path) || (can(i) && i.busy == nil && allowed(i.path)) { set(i, !isPicked(i.path)) }
        anchor = i.path
    }
    func binding(_ i: Item, among list: [Item], can: @escaping (Item) -> Bool = { _ in true }) -> Binding<Bool> {
        Binding { self.isPicked(i.path) } set: { _ in self.tap(i, among: list, can: can) }
    }
    func allowed(_ path: String) -> Bool { refusal(path) == nil }
    /// Why something can't be chosen right now, in plain words.
    func refusal(_ path: String) -> String? { keptReason(path) ?? Guard.refusal(for: path, home: home) ?? running.using(path).map { "\($0) is open. Quit it first." } }
    func clearPicks() { picks = [:]; careful = [] }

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
        // A scan that is already running is followed, not started over.
        if refreshing || phase != .ready && phase != .idle {
            UserDefaults.standard.set("smart", forKey: openKey); let flag = cancel
            while !flag.isCancelled, refreshing || phase != .ready { try? await Task.sleep(for: .milliseconds(200)) }
            if flag.isCancelled { return }
        } else if again || phase != .ready { guard await scan(smart: true) else { return } }
        let flag = cancel
        smartRan = true
        let look = !Edition.store && (malware == nil || again)
        async let shield: Void = look ? scanMalware() : ()
        for i in safeItems { set(i, true) }
        if again || duplicates == nil { await findDuplicates() }
        if again || photos == nil, !flag.isCancelled { await findPhotos() }
        if !flag.isCancelled { UserDefaults.standard.removeObject(forKey: openKey); saveFinds() }
        await shield
    }
    func item(_ i: JunkItem) -> Item { Item(path: i.path, title: i.title, detail: i.why, bytes: i.bytes, source: Screen.junk.rawValue, safety: i.safety, active: i.active, ages: i.ages) }
    func item(_ p: AppPart, of a: AppInfo) -> Item { Item(path: p.path, title: "\(a.name): \(p.title.prefix(1).lowercased() + p.title.dropFirst())", detail: p.why, bytes: p.bytes, source: Screen.apps.rawValue, safety: p.safety) }
    /// One entry per kind. An app can keep a dozen small caches of the same sort.
    func items(_ parts: [AppPart], of a: AppInfo) -> [Item] {
        var out: [Item] = []
        for p in parts {
            if p.safety != .review, let n = out.firstIndex(where: { $0.safety == p.safety && $0.title == item(p, of: a).title }) { out[n].also.append(p) } else { out.append(item(p, of: a)) }
        }
        return out.sorted { ($0.safety ?? .review, -$0.total) < ($1.safety ?? .review, -$1.total) }
    }
    func item(_ i: AIItem, of t: AITool) -> Item {
        Item(path: i.path, title: i.kind == .conversation ? i.title : "\(t.name): \(i.kind == .model ? i.title : i.title.prefix(1).lowercased() + i.title.dropFirst())", detail: i.why, bytes: i.bytes, source: Screen.ai.rawValue, safety: i.safety, also: i.also, busy: i.busy, active: i.kind == .conversation ? i.modified : used(i.path))
    }
    /// The last sign of use of a file or folder.
    func used(_ path: String) -> Date? { index?.node(at: path)?.active ?? Use.of(path) }
    func item(_ d: Download) -> Item { Item(path: d.path, title: d.name, detail: "", bytes: d.bytes, source: Screen.downloads.rawValue, safety: .review, active: d.added) }
    func oldTalks(_ days: Double) -> [Item] {
        let limit = Date().addingTimeInterval(-days * 86400)
        return ai.flatMap { t in t.items.filter { $0.kind == .conversation && $0.busy == nil && ($0.modified ?? .distantFuture) < limit }.map { item($0, of: t) } }
    }
    func oldDownloads(_ days: Double) -> [Item] { let limit = Date().addingTimeInterval(-days * 86400); return downloads.filter { $0.added < limit }.map { item($0) } }
    private func recreated(_ s: Safety) -> [(item: Item, app: String?, blocker: String?)] {
        let j = junk.flatMap { g in g.items.filter { $0.safety == s && (g.id != "projects" || $0.advice.level == .safe) } }   // packages of projects in use are left out
        let seen = Set(j.map(\.path))
        let parts = (apps ?? []).flatMap { a in items(a.cleanable.filter { $0.safety == s && !seen.contains($0.path) }, of: a).filter { $0.total >= 1_000_000 }.map { ($0, Optional(a.path), isOpen(a) ? a.name : nil) } }
        let tools = ai.flatMap { t in t.items.filter { $0.safety == s && $0.total >= 1_000_000 }.map { (item($0, of: t), String?.none, running.using($0.path)) } }
        return (j.map { (item($0), nil, blocker($0)) } + parts + tools).sorted { $0.0.total > $1.0.total }
    }
    var safeItems: [Item] { recreated(.rebuilds).filter { $0.blocker == nil && allowed($0.item.path) }.map(\.item) }
    var comesBack: [Item] { recreated(.downloads).filter { $0.blocker == nil && allowed($0.item.path) }.map(\.item) }
    var waitingOnApps: [(name: String, path: String?, bytes: Int64)] {
        var by: [String: (String?, Int64)] = [:]
        for r in recreated(.rebuilds) { if let b = r.blocker { by[b] = (by[b]?.0 ?? r.app, (by[b]?.1 ?? 0) + r.item.total) } }
        return by.map { ($0.key, $0.value.0, $0.value.1) }.sorted { $0.2 > $1.2 }
    }
    var untouched: [Item] {
        let year = Date().addingTimeInterval(-365 * 86400), installers = Set(junk.first { $0.id == "installers" }?.items.map(\.path) ?? [])
        return big.filter { lastUse($0) < year && !installers.contains($0.path) && !isKept($0.path) }.prefix(12).map { item($0) }
    }
    func item(_ f: FileRecord) -> Item { Item(path: f.path, title: f.name, detail: "\(shortPath(f.dir.path, home: home)), last used \(lastUse(f).formatted(.dateTime.year().month()))", bytes: f.bytes, source: Screen.big.rawValue, active: lastUse(f)) }
    /// When a big file was last opened or changed, whichever is later.
    func lastUse(_ f: FileRecord) -> Date { max(f.modified, opened[f.path] ?? .distantPast) }
    var unusedApps: [AppInfo] { (apps ?? []).filter { a in a.lastUsed.map { $0 < Date().addingTimeInterval(-182 * 86400) } ?? false }.prefix(8).map { $0 } }
    func isOpen(_ a: AppInfo) -> Bool { running.ids[a.bundleID.lowercased()] != nil }
    /// The open app that is using a cache. Follows apps as they open and quit.
    func blocker(_ i: JunkItem) -> String? {
        if let was = i.runningApp, running.ids.values.contains(was) { return was }
        return running.using(i.path)
    }
    var chosen: [Pick] { Pick.withoutOverlap(Array(picks.values)).sorted { $0.bytes > $1.bytes } }
    var chosenBytes: Int64 { chosen.reduce(0) { $0 + $1.bytes } }

    /// What the lists call safe: it rebuilds itself, or it downloads again and nothing has used it for months.
    var suggested: [JunkItem] { junk.flatMap(\.items).filter { $0.advice.level == .safe && blocker($0) == nil && allowed($0.path) } }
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
        guard !burning else { return }
        guardRemovals()
        do {
            let r = try remover.moveToTrash(chosen)
            lastResult = r; forget(Set(r.done.receipts.map(\.original)))
        } catch { notice = Self.noRecord }
        refresh()
    }
    /// Permanent. Only called after the person confirmed it. Says whether anything went.
    func burnChosen() async -> Bool {
        guard !burning else { return false }
        burning = true; defer { burning = false }
        guardRemovals()
        let remover = remover, list = chosen
        do {
            let r = try await Task.detached { try remover.burn(list) }.value
            lastResult = r; forget(Set(r.done.receipts.map(\.original))); refresh()
            return r.done.receipts.contains { $0.state == .deleted }
        } catch { notice = Self.noRecord; refresh(); return false }
    }
    private static let noRecord = "Nothing was removed. Purify could not save its record of the cleanup first, which usually means the disk is completely full. Empty the Trash in Finder, then try again."
    /// The last checks before each item goes.
    private func guardRemovals() {
        let running = RunningApps.current(), kept = kept, covered = Set(chosen.map(\.path))
        func goes(_ path: String) -> Bool { covered.contains(path) || covered.contains { path.hasPrefix($0 + "/") } }
        var setOf: [String: DuplicateSet] = [:]
        for s in duplicates ?? [] { for c in s.copies { setOf[c.path] = s } }
        remover.hold = { p in
            if kept.contains(where: { p.path == $0 || p.path.hasPrefix($0 + "/") || $0.hasPrefix(p.path + "/") }) { return "You asked Purify to leave this alone." }
            if let app = running.using(p.path) { return "\(app) is open. Quit it first." }
            if let s = setOf[p.path],
               !s.copies.contains(where: { !goes($0.path) && Fingerprint($0.path)?.size == s.length }) { return "The copy you meant to keep is gone or changed, so this one stays." }
            return nil
        }
    }
    func putBack(_ c: Cleanup) { report(remover.putBack(c.id), "put back") }
    /// Permanent. Deletes what an earlier cleanup put in the Trash, and nothing else in there.
    func burn(_ c: Cleanup) async -> Bool {
        guard !burning else { return false }
        burning = true; defer { burning = false }
        let remover = remover; report(await Task.detached { remover.deleteForGood(c.id) }.value, "deleted")
        return history.first { $0.id == c.id }?.receipts.contains { $0.state == .deleted } ?? false
    }
    private func report(_ r: [Refusal], _ verb: String) {
        if let f = r.first { notice = "\(r.count) \(r.count == 1 ? "item was" : "items were") not \(verb). \((f.path as NSString).lastPathComponent): \(f.reason)" }
        refresh()
        if let l = lastResult, let now = history.first(where: { $0.id == l.done.id }) { lastResult = (now, l.refused) }
    }
    private func refresh() { let home = home; Task { trash = await Task.detached { Remover.trash(home) }.value }; history = remover.history; space = DiskSpace.now(home) }

    private func forget(_ gone: Set<String>) {
        picks = picks.filter { p in !gone.contains(p.key) && !gone.contains { p.key.hasPrefix($0 + "/") } }
        func left(_ p: String) -> Bool { !gone.contains(p) && !gone.contains { p.hasPrefix($0 + "/") } }
        junk = junk.map { JunkGroup(id: $0.id, title: $0.title, symbol: $0.symbol, detail: $0.detail, items: $0.items.filter { left($0.path) }) }.filter { !$0.items.isEmpty }
        big = big.filter { left($0.path) }; downloads = downloads.filter { left($0.path) }; cloud = cloud.filter { left($0.path) }
        ai = ai.map { t in let i = t.items.filter { left($0.path) }; return AITool(name: t.name, items: i, bytes: t.bytes - t.items.filter { !left($0.path) }.reduce(0) { $0 + $1.total }, small: t.small) }
        duplicates = duplicates?.compactMap { s in
            let c = s.copies.filter { left($0.path) }
            return c.count > 1 ? DuplicateSet(id: s.id, name: s.name, length: s.length, copies: c, keepReason: s.keepReason) : nil
        }
        photos = photos?.compactMap { s in let c = s.shots.filter { left($0.path) }; return c.count > 1 ? PhotoSet(shots: c) : nil }
        videos = videos?.compactMap { s in let c = s.shots.filter { left($0.path) }; return c.count > 1 ? PhotoSet(shots: c) : nil }
        startup = startup.filter { left($0.file) }; traces = traces.filter { left($0.path) }; malware?.findings.removeAll { !left($0.remove) }; caught.removeAll { !left($0.remove) }
        apps = apps?.filter { left($0.path) }.map { a in
            let related = a.related.filter { left($0.path) }, parts = a.parts.filter { left($0.path) }
            return AppInfo(path: a.path, name: a.name, bundleID: a.bundleID, version: a.version, bytes: a.bytes, lastUsed: a.lastUsed, fromAppStore: a.fromAppStore, isRunning: a.isRunning,
                           related: related, parts: parts)
        }
    }

    /// Space that is really back: items deleted for good, here or by emptying the Trash.
    var freedSoFar: Int64 { history.flatMap(\.receipts).filter { $0.state == .deleted || $0.state == .missing }.reduce(0) { $0 + $1.bytes } }
    func bytes(for s: Screen) -> Int64? {
        switch s {
        case .junk: junk.isEmpty ? nil : junk.reduce(0) { $0 + $1.bytes }
        case .ai: ai.isEmpty ? nil : ai.reduce(0) { $0 + $1.bytes }
        case .downloads: downloads.isEmpty ? nil : downloads.reduce(0) { $0 + $1.bytes }
        case .cloud: cloud.isEmpty ? nil : cloud.reduce(0) { $0 + $1.bytes }
        case .big: big.isEmpty ? nil : big.reduce(0) { $0 + $1.bytes }
        case .duplicates: duplicates?.reduce(0) { $0 + $1.frees }
        case .photos: allSets?.reduce(0) { $0 + $1.extraBytes }
        case .privacy: traces.isEmpty ? nil : traces.reduce(0) { $0 + $1.bytes }
        case .history: history.isEmpty ? nil : history.reduce(0) { $0 + $1.bytesInTrash }
        default: nil
        }
    }
}

func size(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }
func plural(_ n: Int, _ one: String) -> String { "\(n.formatted()) \(one)\(n == 1 ? "" : "s")" }
func reveal(_ path: String) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
func shortPath(_ p: String, home: String) -> String { p.hasPrefix(home + "/") ? "~/" + p.dropFirst(home.count + 1) : p }
