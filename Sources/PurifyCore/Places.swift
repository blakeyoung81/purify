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
    /// Asks macOS's own record about files it stayed silent on. That takes a second or so for each file, so only the largest are asked about, and only on request.
    public static func ask(home: String, index: DiskIndex, known: [CloudCopy], most: Int = 40, cancel: CancelFlag = CancelFlag(), progress: @escaping (Double) -> Void = { _ in }) -> [CloudCopy] {
        let have = Set(known.map(\.path)), list = Array(index.files.filter { $0.bytes >= 20_000_000 && !$0.cloudOnly && $0.path.hasPrefix(home + "/Library/Mobile Documents/") && !have.contains($0.path) }.sorted { $0.bytes > $1.bytes }.prefix(most))
        let lock = NSLock(); var out: [CloudCopy] = [], done = 0
        DispatchQueue.concurrentPerform(iterations: list.count) { i in
            guard !cancel.isCancelled else { return }
            let f = list[i], yes = Clouds.uploaded(f.path)
            lock.lock(); if yes { out.append(CloudCopy(path: f.path, name: f.name, bytes: f.bytes, modified: f.modified)) }; done += 1; progress(Double(done) / Double(list.count)); lock.unlock()
        }
        return (known + out).sorted { $0.bytes > $1.bytes }
    }
    /// True when iCloud has the current version, so the copy on this Mac can go without losing anything.
    static func onlyHereToo(_ path: String) -> Bool {
        guard let v = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemIsUploadedKey, .ubiquitousItemIsUploadingKey, .ubiquitousItemDownloadingStatusKey, .ubiquitousItemHasUnresolvedConflictsKey]) else { return false }
        return v.isUbiquitousItem == true && v.ubiquitousItemIsUploaded == true && v.ubiquitousItemIsUploading != true && v.ubiquitousItemHasUnresolvedConflicts != true && v.ubiquitousItemDownloadingStatus == .current
    }
    /// The same question, with a second source: macOS's own record for the file, which also knows when the first one stays silent.
    static func confirmed(_ path: String) -> Bool { onlyHereToo(path) || Clouds.uploaded(path) }
    /// Asks macOS to drop the copy on this Mac. The file stays in iCloud and in its folder, and opens again with a download.
    public static func removeDownload(_ path: String) -> String? {
        guard confirmed(path) else { return "iCloud doesn't have the latest version yet." }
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

/// Google Drive, Dropbox, OneDrive and other services that keep their files in Finder. Read from this Mac, so no sign-in is needed.
public struct CloudService: Identifiable, Sendable {
    public struct File: Identifiable, Sendable { public var id: String { path }; public let path: String, name: String, length: Int64, here: Int64, modified: Date }
    public var id: String { path }
    public let path: String, name: String, account: String
    /// The largest files, whether they are only online or also here.
    public let files: [File]
    public let online: Int64, here: Int64
}
public enum Clouds {
    static let names: [(prefix: String, name: String)] = [("GoogleDrive", "Google Drive"), ("Dropbox", "Dropbox"), ("OneDrive", "OneDrive"), ("Box", "Box"), ("ProtonDrive", "Proton Drive"), ("Nextcloud", "Nextcloud"), ("pCloud", "pCloud"), ("Egnyte", "Egnyte")]

    public static func scan(home: String, index: DiskIndex, atLeast: Int64 = 5_000_000) -> [CloudService] {
        let root = home + "/Library/CloudStorage"
        var places = (Fence.holds(root, Fence.now) ? [] : (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).filter { !$0.hasPrefix(".") }.map { n -> (String, String, String) in
            let known = names.first { n.hasPrefix($0.prefix) }, account = n.split(separator: "-", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
            return (root + "/" + n, known?.name ?? String(n.split(separator: "-").first ?? "Cloud"), account)
        }
        // Where older versions kept their files.
        for (f, n) in [("Dropbox", "Dropbox"), ("OneDrive", "OneDrive"), ("Google Drive", "Google Drive"), ("MEGA", "MEGA")] where (Fingerprint(home + "/" + f)?.isFolder ?? false) { places.append((home + "/" + f, n, "")) }
        return places.map { p in
            let mine = index.files.filter { $0.path.hasPrefix(p.0 + "/") && !$0.path.contains("/.Trash") && !$0.path.contains("/.shortcut-targets") }
            let list = mine.filter { max($0.length, $0.bytes) >= atLeast }.sorted { $0.length > $1.length }.prefix(300).map { CloudService.File(path: $0.path, name: $0.name, length: $0.length, here: $0.cloudOnly ? 0 : $0.bytes, modified: $0.modified) }
            return CloudService(path: p.0, name: p.1, account: p.2, files: list, online: mine.reduce(0) { $0 + $1.length }, here: index.node(at: p.0)?.bytes ?? 0)
        }.sorted { ($0.here, $0.online) > ($1.here, $1.online) }
    }
    /// Whether macOS's record says the service has the current version of this file.
    static func uploaded(_ path: String) -> Bool {
        uploaded(record: Health.run("/usr/bin/fileproviderctl", ["evaluate", path]))
    }
    static func uploaded(record t: String) -> Bool {
        func says(_ k: String, _ v: String) -> Bool { t.range(of: "\\b\(k)\\s*=\\s*\(v)", options: .regularExpression) != nil }
        return says("isuploaded", "1") && !says("isuploading", "1") && !says("hasunresolvedconflicts", "1") && !t.contains("uploadingerror = \"")
    }
    /// Drops the copy on this Mac, if the service supports it, and looks whether it really went.
    public static func removeDownload(_ path: String) -> String? {
        guard uploaded(path) else { return "The service hasn't confirmed that it has the latest version." }
        let before = Fingerprint(path)
        do { try FileManager.default.evictUbiquitousItem(at: URL(fileURLWithPath: path)) } catch { return "This service only does it in Finder. Right-click the file there and choose Remove Download." }
        for _ in 0..<20 { var s = stat(); if lstat(path, &s) == 0, s.st_flags & 0x4000_0000 != 0 || s.st_blocks == 0 { return nil }; usleep(150_000) }
        return before == nil ? "It is no longer there." : "This service only does it in Finder. Right-click the file there and choose Remove Download."
    }
}
