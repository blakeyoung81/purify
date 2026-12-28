import Foundation

/// Something at the top of the Downloads folder, with where it came from.
public struct Download: Identifiable {
    public var id: String { path }
    public let path: String, name: String, bytes: Int64, added: Date
    /// The app that saved it, and the website if the app noted one.
    public let from: String, site: String?
}

public enum Downloads {
    public static func scan(home: String, index: DiskIndex) -> [Download] {
        let dir = home + "/Downloads", known = Dictionary((index.node(at: dir)?.files ?? []).map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { !$0.hasPrefix(".") }.compactMap { n in
            let p = dir + "/" + n
            guard known[n]?.cloudOnly != true, let f = Fingerprint(p) else { return nil }
            var s = stat(); lstat(p, &s)
            let bytes = index.node(at: p)?.bytes ?? known[n]?.bytes ?? Int64(s.st_blocks) * 512
            let when = (try? URL(fileURLWithPath: p).resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate ?? Date(timeIntervalSince1970: TimeInterval(f.modified))
            return Download(path: p, name: n, bytes: bytes, added: when, from: agent(p) ?? "Other", site: site(p))
        }.filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
    }
    static func attribute(_ path: String, _ name: String) -> Data? {
        let n = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard n > 0 else { return nil }
        var d = Data(count: n)
        return d.withUnsafeMutableBytes({ getxattr(path, name, $0.baseAddress, n, 0, XATTR_NOFOLLOW) }) == n ? d : nil
    }
    /// macOS marks a downloaded file with the app that saved it: flags;time;app;id
    static func agent(_ path: String) -> String? {
        guard let d = attribute(path, "com.apple.quarantine") else { return nil }
        let bits = String(decoding: d, as: UTF8.self).components(separatedBy: ";")
        guard bits.count > 2, !bits[2].isEmpty else { return nil }
        return bits[2] == "sharingd" ? "AirDrop" : bits[2]
    }
    static func site(_ path: String) -> String? {
        guard let d = attribute(path, "com.apple.metadata:kMDItemWhereFroms"), let a = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String] else { return nil }
        let host = a.reversed().compactMap { URL(string: $0)?.host }.first
        return host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
    }
}

/// A file that is safely in iCloud and also takes up space here.
public struct CloudCopy: Identifiable {
    public var id: String { path }
    public let path: String, name: String, bytes: Int64, modified: Date
}

public enum CloudCopies {
    public static func scan(home: String, index: DiskIndex, atLeast: Int64 = 20_000_000) -> [CloudCopy] {
        let places = ["/Library/Mobile Documents/", "/Desktop/", "/Documents/"].map { home + $0 }
        return index.files.filter { $0.bytes >= atLeast && !$0.cloudOnly }.compactMap { f in
            let p = f.path
            return places.contains(where: p.hasPrefix) && onlyHereToo(p) ? CloudCopy(path: p, name: f.name, bytes: f.bytes, modified: f.modified) : nil
        }.sorted { $0.bytes > $1.bytes }
    }
    /// Files in iCloud Drive's own folder that macOS would not confirm, so they are not offered.
    public static func unconfirmed(home: String, index: DiskIndex, known: [CloudCopy], atLeast: Int64 = 20_000_000) -> (count: Int, bytes: Int64) {
        let have = Set(known.map(\.path)), rest = index.files.filter { $0.bytes >= atLeast && !$0.cloudOnly && $0.path.hasPrefix(home + "/Library/Mobile Documents/") && !have.contains($0.path) }
        return (rest.count, rest.reduce(0) { $0 + $1.bytes })
    }
    /// True when iCloud has the current version, so the copy on this Mac can go without losing anything.
    static func onlyHereToo(_ path: String) -> Bool {
        guard let v = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemIsUploadedKey, .ubiquitousItemIsUploadingKey, .ubiquitousItemDownloadingStatusKey, .ubiquitousItemHasUnresolvedConflictsKey]) else { return false }
        return v.isUbiquitousItem == true && v.ubiquitousItemIsUploaded == true && v.ubiquitousItemIsUploading != true && v.ubiquitousItemHasUnresolvedConflicts != true && v.ubiquitousItemDownloadingStatus == .current
    }
    /// Asks macOS to drop the copy on this Mac. The file stays in iCloud and in its folder, and opens again with a download.
    public static func removeDownload(_ path: String) -> String? {
        guard onlyHereToo(path) else { return "iCloud doesn't have the latest version yet." }
        do { try FileManager.default.evictUbiquitousItem(at: URL(fileURLWithPath: path)); return nil } catch { return error.localizedDescription }
    }
}

/// What got bigger since an earlier scan. The sizes are kept in one small file on this Mac.
public struct Growth: Identifiable, Sendable {
    public var id: String { path }
    public let path: String, by: Int64
}
public enum Growths {
    struct Saved: Codable { var date: Date, sizes: [String: Int64] }
    static let smallest: Int64 = 20_000_000

    static func sizes(_ index: DiskIndex) -> [String: Int64] {
        var out: [String: Int64] = [:]
        func walk(_ n: DirNode, _ path: String, _ depth: Int) {
            out[path] = n.bytes
            if depth < 5 { for c in n.children where c.bytes >= smallest { walk(c, path + "/" + c.name, depth + 1) } }
        }
        walk(index.root, index.rootPath, 0)
        return out
    }
    /// The folders that explain the growth, as deep as one folder still accounts for most of it.
    static func compare(_ old: [String: Int64], _ index: DiskIndex, atLeast: Int64 = 100_000_000) -> [Growth] {
        var out: [Growth] = []
        func walk(_ n: DirNode, _ path: String, _ depth: Int) {
            let by = n.bytes - (old[path] ?? 0)
            guard by >= atLeast else { return }
            // The start of the path must have been measured before, or its size says nothing about change.
            let kids = depth < 5 ? n.children.filter { $0.bytes - (old[path + "/" + $0.name] ?? 0) >= atLeast } : []
            let before = out.count
            if old[path] != nil { for k in kids { walk(k, path + "/" + k.name, depth + 1) } }
            let told = out[before...].reduce(0) { $0 + $1.by }
            if by - told >= atLeast, depth > 0 || out.count == before { out.append(Growth(path: path, by: by - told)) }
        }
        walk(index.root, index.rootPath, 0)
        return out.sorted { $0.by > $1.by }
    }
    /// Compares with the last kept scan, then keeps this one if that was most of a day ago.
    public static func update(_ index: DiskIndex, file: String, now: Date = Date()) -> (since: Date, grew: [Growth])? {
        let old = FileManager.default.contents(atPath: file).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        if old == nil || now.timeIntervalSince(old!.date) > 20 * 3600, let d = try? JSONEncoder().encode(Saved(date: now, sizes: sizes(index))) {
            try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try? d.write(to: URL(fileURLWithPath: file), options: .atomic)
        }
        return old.map { ($0.date, compare($0.sizes, index)) }
    }
}

public enum LocalSnapshots {
    /// Time Machine snapshots on this disk. While they exist, deleted files can keep taking up space for up to a day.
    public static func timeMachine() -> Int {
        Health.run("/usr/bin/tmutil", ["listlocalsnapshots", "/"]).split(separator: "\n").filter { $0.contains("com.apple.timemachine") }.count
    }
}
