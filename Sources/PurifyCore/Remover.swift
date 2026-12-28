import Darwin
import Foundation

/// Paths that must never be removed, whatever a screen asks for.
public enum Guard {
    public static func isSystemOwned(_ name: String) -> Bool {
        let n = name.lowercased()
        return n.hasPrefix("com.apple.") || n.contains(".com.apple.") || n.hasPrefix("group.com.apple.") || systemFolders.contains(n)
            || ["cloudkit", "geoservices", "passkit", "familycircle", "diagnosticreports", "metadata", "askpermissiond", "gamekit"].contains(n)
    }

    /// Folders macOS keeps in Application Support without its own name on them. CloudDocs and FileProvider hold iCloud's record of your files.
    static let systemFolders: Set<String> = ["clouddocs", "fileprovider", "addressbook", "callhistorydb", "callhistorytransactions", "knowledge", "differentialprivacy", "animoji", "icloud", "icloudmailagent",
        "syncservices", "crashreporter", "dock", "icdd", "tcc", "networkserviceproxy", "locationaccessstored", "homeenergyd", "assistant", "contacts", "sirisuggestions", "stickersd", "controlcenter",
        "privatecloudcomputed", "tipsd", "transparencyd", "trustedpeershelper", "videosubscriptionsd", "accessibility", "default.store", "facetime", "app store", "iconservices", "identityservicesd"]

    /// nil when removal is allowed, otherwise the reason in plain words.
    public static func refusal(for path: String, home: String) -> String? {
        let p = (path as NSString).standardizingPath
        guard path.hasPrefix("/"), canonical(p) == canonical(path), !path.contains("/../") else { return "The path is not exact." }
        // A symlinked parent could send the removal somewhere else.
        let parent = (p as NSString).deletingLastPathComponent
        guard let real = realpath(parent, nil) else { return "The folder no longer exists." }
        let resolved = String(cString: real); free(real)
        guard canonical(resolved) == canonical(parent) else { return "It is behind a link to another folder." }

        let h = canonical(home), c = canonical(p)
        if c == h || h.hasPrefix(c + "/") { return "This contains your whole home folder." }
        guard c.hasPrefix(h + "/") else {
            // Outside home, only a whole app in Applications may go.
            let inApps = canonical(parent) == "/Applications" || canonical(parent) == "/Applications/Utilities"
            return inApps && c.hasSuffix(".app") ? nil : "It is outside your home folder."
        }
        let rel = String(c.dropFirst(h.count + 1))
        let parts = rel.split(separator: "/").map(String.init)
        let topLevel: Set<String> = ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public", "Library", "Applications",
                                     ".Trash", ".ssh", ".gnupg", ".config", ".cache", ".local", ".aws", ".claude", ".zshrc", ".zprofile", ".gitconfig"]
        if parts.count == 1, topLevel.contains(parts[0]) { return "macOS or your tools need this folder." }
        if parts.count == 1, parts[0].hasPrefix("."), Fingerprint(p)?.isFolder ?? true { return "It holds a tool's settings, and maybe sign-ins. Look inside instead." }
        if [".ssh", ".gnupg", ".aws", ".Trash"].contains(parts[0]) { return "This holds keys, or is already in the Trash." }
        if rel.lowercased().contains(".photoslibrary") { return "Photos manages this library. Remove photos in Photos." }
        if let why = AITools.refusal(parts) { return why }
        if AITools.isCurrentVersion(p, home: home) { return "This is the Claude Code version in use." }
        if parts[0] == "Library" {
            if parts.count == 2 { return "macOS needs this Library folder." }
            let sealed: Set<String> = ["Keychains", "Mail", "Messages", "Mobile Documents", "CloudStorage", "Accounts", "Calendars",
                                       "Safari", "Photos", "Cookies", "IdentityServices", "Passwords", "Biome", "Application Scripts"]
            if sealed.contains(parts[1]) { return "macOS manages this data." }
            if parts.count >= 3, isSystemOwned(parts[2]) { return "macOS manages this data." }
            if parts[1] == "Developer", parts.count == 3 { return "Xcode needs this folder." }
        }
        return nil
    }

    /// /var and /private/var are the same place.
    static func canonical(_ p: String) -> String {
        for r in ["/private/var", "/private/tmp", "/private/etc"] where p == r || p.hasPrefix(r + "/") { return String(p.dropFirst(8)) }
        return p
    }
}

/// What a file was when you looked at it, so a changed file is not removed by mistake.
public struct Fingerprint: Codable, Equatable, Sendable {
    public let inode: UInt64
    public let device: Int32
    public let size: Int64
    public let modified: Int
    public let isFolder: Bool

    public init?(_ path: String) {
        var s = stat()
        guard lstat(path, &s) == 0 else { return nil }
        inode = s.st_ino; device = s.st_dev; size = s.st_size; modified = s.st_mtimespec.tv_sec
        isFolder = s.st_mode & S_IFMT == S_IFDIR
    }
    /// Folders change their dates all the time; for them identity is enough.
    func stillMatches(_ now: Fingerprint) -> Bool {
        inode == now.inode && device == now.device && isFolder == now.isFolder && (isFolder || (size == now.size && modified == now.modified))
    }
}

public struct Pick: Identifiable, Hashable, Sendable {
    public var id: String { path }
    public let path: String
    public let title: String
    public let bytes: Int64
    public let source: String
    public let fingerprint: Fingerprint?
    public init(path: String, title: String, bytes: Int64, source: String) {
        self.path = path; self.title = title; self.bytes = bytes; self.source = source
        fingerprint = Fingerprint(path)
    }
    public static func == (a: Pick, b: Pick) -> Bool { a.path == b.path }
    public func hash(into h: inout Hasher) { h.combine(path) }

    /// Drops anything already inside another pick, so nothing is counted or removed twice.
    public static func withoutOverlap(_ picks: [Pick]) -> [Pick] {
        let paths = Set(picks.map(\.path))
        return picks.filter { p in
            var up = (p.path as NSString).deletingLastPathComponent
            while up.count > 1 { if paths.contains(up) { return false }; up = (up as NSString).deletingLastPathComponent }
            return true
        }
    }
}

public struct Receipt: Codable, Identifiable, Sendable {
    public enum State: String, Codable, Sendable { case inTrash, putBack, deleted, missing }
    public var id = UUID()
    public let title: String
    public let original: String
    public let trashed: String
    public let bytes: Int64
    public let fingerprint: Fingerprint
    public var state: State = .inTrash
}

public struct Cleanup: Codable, Identifiable, Sendable {
    public var id = UUID()
    public let date: Date
    public var receipts: [Receipt]
    public var bytesInTrash: Int64 { receipts.filter { $0.state == .inTrash }.reduce(0) { $0 + $1.bytes } }
}

public struct Refusal: Identifiable, Sendable {
    public var id: String { path }
    public let path: String
    public let reason: String
}

/// The only code in Purify that removes files. Everything goes to the Trash first, with a receipt. Burning goes one step further and deletes it from there.
public final class Remover {
    public typealias Trash = (URL) throws -> URL
    let home: String
    let historyFile: URL
    let trash: Trash
    /// Last check before each move: returns a reason to leave the item alone.
    public var hold: (Pick) -> String? = { _ in nil }
    public private(set) var history: [Cleanup] = []
    /// One change at a time, because updates and burning work in the background.
    private let turn = NSRecursiveLock()

    public init(home: String, historyFile: URL, trash: Trash? = nil) {
        self.home = home; self.historyFile = historyFile
        self.trash = trash ?? { url in
            var out: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &out)
            guard let result = out as URL? else { throw CocoaError(.fileWriteUnknown) }
            return result
        }
        if let d = try? Data(contentsOf: historyFile), let h = try? JSONDecoder().decode([Cleanup].self, from: d) { history = h }
    }

    public func moveToTrash(_ picks: [Pick]) throws -> (done: Cleanup, refused: [Refusal]) {
        turn.lock(); defer { turn.unlock() }
        let hold = hold
        var refused: [Refusal] = []
        var cleanup = Cleanup(date: Date(), receipts: [])
        // Prove the receipt can be written before touching anything. A full disk fails here, harmlessly.
        try save()
        history.insert(cleanup, at: 0)
        for p in Pick.withoutOverlap(picks) {
            if let why = Guard.refusal(for: p.path, home: home) { refused.append(.init(path: p.path, reason: why)); continue }
            if let why = hold(p) { refused.append(.init(path: p.path, reason: why)); continue }
            guard let now = Fingerprint(p.path) else { refused.append(.init(path: p.path, reason: "It is no longer there.")); continue }
            guard let then = p.fingerprint, then.stillMatches(now) else {
                refused.append(.init(path: p.path, reason: "It changed after the scan. Scan again first.")); continue
            }
            do {
                let landed = try trash(URL(fileURLWithPath: p.path, isDirectory: now.isFolder))
                cleanup.receipts.append(Receipt(title: p.title, original: p.path, trashed: landed.path, bytes: p.bytes, fingerprint: now))
                history[0] = cleanup
                try save()
            } catch { refused.append(.init(path: p.path, reason: error.localizedDescription)) }
        }
        if cleanup.receipts.isEmpty { history.removeFirst(); try save() }
        return (cleanup, refused)
    }

    /// Permanent. Moves the items to the Trash with every check above, then deletes exactly those from it. Nothing else in the Trash is touched.
    /// What can't be deleted stays in the Trash, where it can still be put back.
    public func burn(_ picks: [Pick]) throws -> (done: Cleanup, refused: [Refusal]) {
        turn.lock(); defer { turn.unlock() }
        let moved = try moveToTrash(picks)
        guard !moved.done.receipts.isEmpty else { return moved }
        let stuck = deleteForGood(moved.done.id).map { Refusal(path: $0.path, reason: "It is in the Trash, but could not be deleted from there. " + $0.reason) }
        return (history.first { $0.id == moved.done.id } ?? moved.done, moved.refused + stuck)
    }

    public func putBack(_ cleanupID: UUID, only receiptID: UUID? = nil) -> [Refusal] {
        update(cleanupID, receiptID) { r in
            guard let now = Fingerprint(r.trashed), now.inode == r.fingerprint.inode, now.device == r.fingerprint.device else { r.state = .missing; return "It is no longer in the Trash." }
            guard Fingerprint(r.original) == nil else { return "Something new is already in its old place." }
            do {
                let parent = (r.original as NSString).deletingLastPathComponent
                try FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)
                try FileManager.default.moveItem(atPath: r.trashed, toPath: r.original)
                r.state = .putBack
                return nil
            } catch { return error.localizedDescription }
        }
    }

    /// Permanent. Only ever deletes the exact items this app put in the Trash.
    public func deleteForGood(_ cleanupID: UUID) -> [Refusal] {
        update(cleanupID, nil) { r in
            guard r.trashed.split(separator: "/").dropLast().contains(where: { $0 == ".Trash" || $0 == ".Trashes" }) else { return "It is not in the Trash." }
            guard let now = Fingerprint(r.trashed), now.inode == r.fingerprint.inode, now.device == r.fingerprint.device else { r.state = .missing; return "It is no longer in the Trash." }
            do { try FileManager.default.removeItem(atPath: r.trashed); r.state = .deleted; return nil } catch { return error.localizedDescription }
        }
    }

    /// Notices items that left the Trash some other way.
    public func recheck() {
        turn.lock(); defer { turn.unlock() }
        for c in history.indices { for i in history[c].receipts.indices where history[c].receipts[i].state == .inTrash {
            let r = history[c].receipts[i], now = Fingerprint(r.trashed)
            if now?.inode != r.fingerprint.inode, FileManager.default.isReadableFile(atPath: (r.trashed as NSString).deletingLastPathComponent) { history[c].receipts[i].state = .missing }
        } }
        try? save()
    }

    /// Everything in the Trash of this home folder. nil when macOS doesn't let Purify look.
    public static func trash(_ home: String) -> (count: Int, bytes: Int64)? {
        guard let all = try? FileManager.default.contentsOfDirectory(atPath: home + "/.Trash") else { return nil }
        let real = all.filter { $0 != ".DS_Store" }
        return (real.count, real.isEmpty ? 0 : DiskIndex.scan(home + "/.Trash").root.bytes)
    }
    /// Permanent, like Finder's Empty Trash. Returns how many items macOS refused to delete.
    public func emptyTrash() -> Int {
        let dir = home + "/.Trash"
        guard Fingerprint(dir)?.isFolder == true, let all = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return -1 }
        let left = all.filter { n in (try? FileManager.default.removeItem(atPath: dir + "/" + n)) == nil }.count
        recheck()
        return left
    }

    private func update(_ id: UUID, _ only: UUID?, _ act: (inout Receipt) -> String?) -> [Refusal] {
        turn.lock(); defer { turn.unlock() }
        guard let c = history.firstIndex(where: { $0.id == id }) else { return [] }
        var out: [Refusal] = []
        for i in history[c].receipts.indices where history[c].receipts[i].state == .inTrash && (only == nil || history[c].receipts[i].id == only) {
            if let why = act(&history[c].receipts[i]) { out.append(.init(path: history[c].receipts[i].original, reason: why)) }
        }
        try? save()
        return out
    }

    private func save() throws {
        try FileManager.default.createDirectory(at: historyFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(history).write(to: historyFile, options: .atomic)
    }
}
