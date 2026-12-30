import CBulk
import Foundation

/// A folder in the index. Sizes are bytes actually occupying the disk.
public final class DirNode {
    public let name: String
    public private(set) weak var parent: DirNode?
    public internal(set) var children: [DirNode] = []
    /// Files recorded individually (large ones, plus images for the photo scan).
    public internal(set) var files: [FileRecord] = []
    public internal(set) var ownBytes: Int64 = 0
    public internal(set) var bytes: Int64 = 0
    public internal(set) var fileCount: Int = 0
    public internal(set) var unreadable = false
    /// The latest sign of use of any file directly in here, and of anything below. Seconds since 1970, 0 when there are no files.
    var ownSeen: Int64 = 0, ownChanged: Int64 = 0, seen: Int64 = 0
    public var active: Date? { seen > 0 ? Date(timeIntervalSince1970: TimeInterval(seen)) : nil }
    /// When anything in here was last changed, leaving out hidden folders and the ones named.
    func changed(without skip: Set<String>) -> Date? {
        var latest: Int64 = 0, stack = [self]
        while let n = stack.popLast() { latest = max(latest, n.ownChanged); stack += n.children.filter { !$0.name.hasPrefix(".") && !skip.contains($0.name) } }
        return latest > 0 ? Date(timeIntervalSince1970: TimeInterval(latest)) : nil
    }

    init(name: String, parent: DirNode?) {
        self.name = name
        self.parent = parent
    }

    public var path: String {
        var parts: [String] = []
        var node: DirNode? = self
        while let n = node { parts.append(n.name); node = n.parent }
        if parts.count == 1 { return parts[0] }
        let root = parts.removeLast()
        return (root == "/" ? "" : root) + "/" + parts.reversed().joined(separator: "/")
    }
}

public struct FileRecord {
    public unowned let dir: DirNode
    public let name: String
    public let bytes: Int64       // on disk
    public let length: Int64      // logical
    public let modified: Date
    public let inode: UInt64
    public let links: UInt32
    public let cloudOnly: Bool
    public var path: String { dir.path + "/" + name }
    public var ext: String { (name as NSString).pathExtension.lowercased() }
}

public struct ScanProgress: Sendable {
    public var files = 0
    public var bytes: Int64 = 0
    public var current = ""
    public init() {}
}

public final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    public init() {}
    public func cancel() { lock.lock(); value = true; lock.unlock() }
    public var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

/// One read-only pass over a folder. Every screen reads from this, so the disk is walked once.
public final class DiskIndex {
    public let root: DirNode
    public let rootPath: String
    public private(set) var files: [FileRecord] = []
    public private(set) var unreadable: [String] = []
    /// Folders whose contents are only in iCloud. They take no space here and are not opened.
    public private(set) var cloudFolders = 0
    public private(set) var seconds: Double = 0

    public static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "webp", "dng", "cr2", "cr3", "nef", "arw", "raf"]
    static let recordAt: Int64 = 1_000_000
    static let imageAt: Int64 = 60_000

    init(rootPath: String) {
        self.rootPath = rootPath
        root = DirNode(name: rootPath, parent: nil)
    }

    public static func scan(_ rootPath: String, cancel: CancelFlag = CancelFlag(),
                            progress: ((ScanProgress) -> Void)? = nil) -> DiskIndex {
        let started = Date()
        _ = cb_never_download(); _ = cb_leave_dates_alone()
        let index = DiskIndex(rootPath: rootPath)
        let work = WorkStack(first: (index.root, rootPath)), fence = Fence.now
        let shared = NSLock()
        var hardLinks: [(DirNode, UInt64, Int64)] = []
        var tally = ScanProgress()
        let workers = max(4, min(12, ProcessInfo.processInfo.activeProcessorCount - 2))

        DispatchQueue.concurrentPerform(iterations: workers) { _ in
            let visitor = Visitor()
            var linked: [(DirNode, UInt64, Int64)] = []
            var found: [FileRecord] = []
            var denied: [String] = []
            var sinceReport = 0, cloud = 0
            while let (node, path) = work.pop() {
                if cancel.isCancelled { work.finish(adding: []); continue }
                if Fence.holds(path, fence) { node.unreadable = true; denied.append(path); work.finish(adding: []); continue }
                visitor.begin(node)
                let rc = cb_list(path, { entry, ctx in
                    Unmanaged<Visitor>.fromOpaque(ctx!).takeUnretainedValue().visit(entry!.pointee)
                }, Unmanaged.passUnretained(visitor).toOpaque())
                if rc != 0 { node.unreadable = true; denied.append(path) }
                // Exact copies. Handing over the visitor's own arrays would give every folder a buffer as big as the largest one seen.
                if !visitor.dirs.isEmpty { node.children = visitor.dirs.map { $0 } }
                if !visitor.files.isEmpty { node.files = visitor.files.map { $0 } }
                node.ownBytes = visitor.bytes
                node.fileCount = visitor.count
                node.ownSeen = visitor.seen; node.ownChanged = visitor.changed
                cloud += visitor.cloudDirs
                linked.append(contentsOf: visitor.linked)
                found.append(contentsOf: visitor.files)
                sinceReport += visitor.count
                let base = path == "/" ? "" : path
                work.finish(adding: visitor.dirs.map { ($0, base + "/" + $0.name) })
                if sinceReport > 4000 {
                    shared.lock()
                    tally.files += sinceReport
                    tally.current = path
                    let snapshot = tally
                    shared.unlock()
                    sinceReport = 0
                    progress?(snapshot)
                }
            }
            shared.lock()
            hardLinks += linked
            index.files += found
            index.unreadable += denied
            index.cloudFolders += cloud
            tally.files += sinceReport
            shared.unlock()
        }

        // A hard-linked file occupies the disk once, however many names it has.
        var seen = Set<UInt64>()
        for (dir, inode, bytes) in hardLinks where seen.insert(inode).inserted { dir.ownBytes += bytes }
        index.rollUp()
        index.seconds = Date().timeIntervalSince(started)
        progress?(tally)
        return index
    }

    /// Puts a saved scan back.
    func restore(files: [FileRecord], unreadable: [String], cloudFolders: Int) { self.files = files; self.unreadable = unreadable; self.cloudFolders = cloudFolders; rollUp() }
    /// Adds everything up again after folders or files were left out.
    func recount() {
        var order: [DirNode] = [root], i = 0
        while i < order.count { order += order[i].children; i += 1 }
        // Totals go back to each folder's own files first. A folder that lost children keeps their file count, which is only shown as progress.
        for n in order { n.fileCount = max(0, n.fileCount - n.children.reduce(0) { $0 + $1.fileCount }) }
        files = order.flatMap(\.files); rollUp()
    }

    private func rollUp() {
        var order: [DirNode] = [root]
        var i = 0
        while i < order.count { order.append(contentsOf: order[i].children); i += 1 }
        for node in order.reversed() {
            node.bytes = node.ownBytes
            node.seen = node.ownSeen
            for c in node.children { node.bytes += c.bytes; node.fileCount += c.fileCount; node.seen = max(node.seen, c.seen) }
            node.children.sort { $0.bytes > $1.bytes }
        }
    }

    public func node(at path: String) -> DirNode? {
        if path == rootPath { return root }
        let prefix = rootPath == "/" ? "/" : rootPath + "/"
        guard path.hasPrefix(prefix) else { return nil }
        var node = root
        for part in path.dropFirst(prefix.count).split(separator: "/") {
            guard let next = node.children.first(where: { $0.name == part }) else { return nil }
            node = next
        }
        return node
    }
}

private final class Visitor {
    var node: DirNode!
    var dirs: [DirNode] = []
    var files: [FileRecord] = []
    var linked: [(DirNode, UInt64, Int64)] = []
    var bytes: Int64 = 0
    var count = 0
    var cloudDirs = 0
    var seen: Int64 = 0, changed: Int64 = 0
    /// Files dated in the future say nothing about use.
    let limit = Int64(Date().timeIntervalSince1970) + 3600

    func begin(_ node: DirNode) {
        self.node = node
        dirs.removeAll(keepingCapacity: true); files.removeAll(keepingCapacity: true)
        linked.removeAll(keepingCapacity: true)
        bytes = 0; count = 0; cloudDirs = 0; seen = 0; changed = 0
    }

    func visit(_ e: cb_entry) {
        if e.objtype == 2 {
            // Other volumes (a connected iPhone, disk images, network drives) are not this disk.
            if e.mountpoint != 0 { return }
            if e.flags & 0x4000_0000 != 0 { cloudDirs += 1; return }
            if e.seen > seen, e.seen < limit { seen = e.seen }
            dirs.append(DirNode(name: String(cString: e.name), parent: node))
            return
        }
        count += 1
        guard e.objtype == 1 else { return }
        if e.seen > seen || e.mtime > changed, strcmp(e.name, ".DS_Store") != 0 {   // Finder writes that one just by looking
            if e.seen < limit { seen = max(seen, e.seen) }; if e.mtime < limit { changed = max(changed, e.mtime) }
        }
        if e.linkcount > 1 { linked.append((node, e.fileid, e.allocsize)) } else { bytes += e.allocsize }
        let big = max(e.allocsize, e.datalength)
        guard big >= DiskIndex.imageAt else { return }
        let name = String(cString: e.name)
        if big < DiskIndex.recordAt {
            guard DiskIndex.imageExtensions.contains((name as NSString).pathExtension.lowercased()) else { return }
        }
        files.append(FileRecord(dir: node, name: name, bytes: e.allocsize, length: e.datalength,
                                modified: Date(timeIntervalSince1970: TimeInterval(e.mtime)),
                                inode: e.fileid, links: e.linkcount,
                                cloudOnly: e.flags & 0x4000_0000 != 0))
    }
}

private final class WorkStack {
    private let cond = NSCondition()
    private var items: [(DirNode, String)]
    private var busy = 0
    init(first: (DirNode, String)) { items = [first] }

    func pop() -> (DirNode, String)? {
        cond.lock(); defer { cond.unlock() }
        while items.isEmpty {
            if busy == 0 { cond.broadcast(); return nil }
            cond.wait()
        }
        busy += 1
        return items.removeLast()
    }

    func finish(adding new: [(DirNode, String)]) {
        cond.lock()
        items.append(contentsOf: new)
        busy -= 1
        if new.count > 1 || (busy == 0 && items.isEmpty) { cond.broadcast() } else if new.count == 1 { cond.signal() }
        cond.unlock()
    }
}

public enum FileSpace {
    /// Bytes that deleting this one file would free right now. APFS copies share storage, so this can be near zero.
    public static func freedByDeleting(_ path: String) -> Int64? {
        let v = cb_private_size(path)
        return v < 0 ? nil : v
    }
    public static func cloneID(_ path: String) -> UInt64 { cb_clone_id(path) }
}
