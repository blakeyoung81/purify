import Foundation

/// Keeps the last scan in a file, so opening Purify again shows it at once. It never leaves this Mac.
extension DiskIndex {
    private static let mark: UInt64 = 0x5075_7269_6679_0001

    /// Written next to the old file and then swapped in, so a full disk or a sudden quit leaves the last good one.
    @discardableResult public func save(to file: String, date: Date = Date()) -> Bool {
        var w = Writer(); w.out.reserveCapacity(32_000_000)
        w.put(Self.mark); w.put(date.timeIntervalSince1970.bitPattern); w.put(rootPath); w.put(UInt64(cloudFolders))
        w.put(UInt32(unreadable.count)); for u in unreadable { w.put(u) }
        var stack = [root]
        while let n = stack.popLast() {
            w.put(n.name); w.put(n.ownBytes); w.put(Int64(n.fileCount - n.children.reduce(0) { $0 + $1.fileCount })); w.put(n.ownSeen); w.put(n.ownChanged)
            w.put(UInt8(n.unreadable ? 1 : 0)); w.put(UInt32(n.children.count)); w.put(UInt32(n.files.count))
            for f in n.files {
                w.put(f.name); w.put(f.bytes); w.put(f.length); w.put(f.modified.timeIntervalSince1970.bitPattern); w.put(f.inode); w.put(f.links); w.put(UInt8(f.cloudOnly ? 1 : 0))
            }
            stack += n.children.reversed()
        }
        let dir = (file as NSString).deletingLastPathComponent
        guard let small = try? (Data(w.out) as NSData).compressed(using: .lz4) as Data else { return false }
        do {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try small.write(to: URL(fileURLWithPath: file), options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file); return true
        } catch { return false }
    }

    /// Nil when there is no file, it is damaged, or it is about another folder. What has gone since then is left out.
    public static func load(_ file: String, rootPath: String) -> (index: DiskIndex, date: Date)? {
        guard let small = FileManager.default.contents(atPath: file), let raw = try? (small as NSData).decompressed(using: .lz4) as Data else { return nil }
        return [UInt8](raw).withUnsafeBytes { b -> (index: DiskIndex, date: Date)? in
            var r = Reader(b)
            guard r.take(UInt64.self) == mark, let when = r.take(UInt64.self), let path = r.text(), path == rootPath, let cloud = r.take(UInt64.self), let shut = r.take(UInt32.self) else { return nil }
            var denied: [String] = []
            for _ in 0..<shut { guard let p = r.text() else { return nil }; denied.append(p) }
            let index = DiskIndex(rootPath: rootPath); var files: [FileRecord] = []
            func fill(_ n: DirNode) -> UInt32? {
                guard let own = r.take(Int64.self), let count = r.take(Int64.self), let seen = r.take(Int64.self), let changed = r.take(Int64.self), let shut = r.take(UInt8.self), let kids = r.take(UInt32.self), let many = r.take(UInt32.self) else { return nil }
                n.ownBytes = own; n.fileCount = Int(count); n.ownSeen = seen; n.ownChanged = changed; n.unreadable = shut == 1
                for _ in 0..<many {
                    guard let name = r.text(), let bytes = r.take(Int64.self), let length = r.take(Int64.self), let date = r.take(UInt64.self), let inode = r.take(UInt64.self), let links = r.take(UInt32.self), let c = r.take(UInt8.self) else { return nil }
                    n.files.append(FileRecord(dir: n, name: name, bytes: bytes, length: length, modified: Date(timeIntervalSince1970: Double(bitPattern: date)), inode: inode, links: links, cloudOnly: c == 1))
                }
                files += n.files; return kids
            }
            guard r.text() != nil, let first = fill(index.root) else { return nil }
            var open: [(DirNode, UInt32)] = [(index.root, first)]
            while let (n, left) = open.last {
                if left == 0 { open.removeLast(); continue }
                open[open.count - 1].1 = left - 1
                guard let name = r.text() else { return nil }
                let c = DirNode(name: name, parent: n); n.children.append(c)
                guard let kids = fill(c) else { return nil }
                open.append((c, kids))
            }
            index.restore(files: files, unreadable: denied, cloudFolders: Int(cloud)); index.dropMissing()
            return (index, Date(timeIntervalSince1970: Double(bitPattern: when)))
        }
    }

    /// Leaves out large folders and files that are no longer there.
    func dropMissing(atLeast: Int64 = 5_000_000) {
        func gone(_ p: String) -> Bool { var s = stat(); return lstat(p, &s) != 0 && errno == ENOENT }
        var lost = false, stack = [(root, rootPath == "/" ? "" : rootPath)]
        while let (n, path) = stack.popLast() {
            let kids = n.children.filter { $0.bytes < atLeast || !gone(path + "/" + $0.name) }
            if kids.count != n.children.count { n.children = kids; lost = true }
            let left = n.files.filter { $0.bytes < atLeast || !gone(path + "/" + $0.name) }
            if left.count != n.files.count { n.ownBytes = max(0, n.ownBytes - n.files.reduce(0) { $0 + $1.bytes } + left.reduce(0) { $0 + $1.bytes }); n.files = left; lost = true }
            stack += kids.filter { $0.bytes >= atLeast }.map { ($0, path + "/" + $0.name) }
        }
        if lost { recount() }
    }
}

private struct Writer {
    var out: [UInt8] = []
    mutating func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) } }
    mutating func put(_ s: String) { let u = Array(s.utf8); put(UInt32(u.count)); out += u }
}
private struct Reader {
    let b: UnsafeRawBufferPointer; var at = 0
    init(_ b: UnsafeRawBufferPointer) { self.b = b }
    mutating func take<T: FixedWidthInteger>(_ t: T.Type) -> T? {
        let n = MemoryLayout<T>.size; guard at + n <= b.count else { return nil }
        defer { at += n }; return T(littleEndian: b.loadUnaligned(fromByteOffset: at, as: T.self))
    }
    mutating func text() -> String? {
        guard let n = take(UInt32.self), at + Int(n) <= b.count else { return nil }
        defer { at += Int(n) }; return String(decoding: UnsafeRawBufferPointer(rebasing: b[at..<at + Int(n)]), as: UTF8.self)
    }
}

/// The comparisons that take longer than the scan, kept with it.
public struct SavedFinds: Codable {
    public var smart: Bool, duplicates: [DuplicateSet]?, photos: [PhotoSet]?, videos: [PhotoSet]?
    public init(smart: Bool, duplicates: [DuplicateSet]?, photos: [PhotoSet]?, videos: [PhotoSet]?) { self.smart = smart; self.duplicates = duplicates; self.photos = photos; self.videos = videos }
    public func save(to file: String) {
        guard let d = try? JSONEncoder().encode(self) else { return }
        try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? d.write(to: URL(fileURLWithPath: file), options: .atomic); try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file)
    }
    public static func load(_ file: String) -> SavedFinds? { FileManager.default.contents(atPath: file).flatMap { try? JSONDecoder().decode(SavedFinds.self, from: $0) } }
}
