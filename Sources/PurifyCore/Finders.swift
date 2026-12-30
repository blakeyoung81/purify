import AVFoundation
import CryptoKit
import Foundation
import ImageIO

public enum Kind: String, CaseIterable, Identifiable, Sendable {
    case video = "Video", image = "Images", audio = "Audio", archive = "Archives", document = "Documents", other = "Other"
    public var id: String { rawValue }
    public static func of(_ ext: String) -> Kind {
        switch ext {
        case "mp4", "mov", "m4v", "mkv", "avi", "webm", "prores", "mxf": .video
        case "wav", "mp3", "m4a", "aif", "aiff", "flac", "aac", "caf": .audio
        case "zip", "gz", "tar", "tgz", "7z", "rar", "xz", "zst", "dmg", "pkg", "iso", "ipa", "apk", "aab", "xip", "bz2": .archive
        case "pdf", "doc", "docx", "ppt", "pptx", "xls", "xlsx", "key", "pages", "numbers", "csv", "txt", "epub": .document
        case "psd", "gif", "exr", "svg": .image
        default: DiskIndex.imageExtensions.contains(ext) ? .image : .other
        }
    }
}

public enum Places {
    /// Folders whose contents belong to a tool or an app. Removing single files from inside them breaks things.
    static let managed: Set<String> = ["node_modules", ".git", ".venv", "venv", "site-packages", "__pycache__", "Pods", "DerivedData", ".build",
                                       ".next", ".gradle", ".cargo", ".rustup", ".npm", ".pnpm-store", ".hg", ".svn", "PackageCache", ".Trash"]
    static let packages = [".app", ".framework", ".bundle", ".photoslibrary", ".xcodeproj", ".xcarchive", ".fcpbundle", ".logicx", ".band",
                           ".tvlibrary", ".musiclibrary", ".lproj", ".xcframework", ".appex", ".plugin", ".dSYM", ".sparsebundle", ".pvm", ".utm"]

    /// Walks up once per folder and remembers the answer, because millions of files share few folders.
    public final class ManagedCache {
        private var memo: [ObjectIdentifier: Bool] = [:]
        private let home: String
        public init(home: String) { self.home = home }
        public func isManaged(_ dir: DirNode) -> Bool {
            if let m = memo[ObjectIdentifier(dir)] { return m }
            let own = Places.managed.contains(dir.name) || Places.packages.contains { dir.name.hasSuffix($0) }
                || (dir.name == "Library" && dir.parent?.parent == nil)
                || (dir.name.hasPrefix(".") && dir.parent?.parent == nil && dir.parent != nil)
            let result = own || (dir.parent.map(isManaged) ?? false)
            memo[ObjectIdentifier(dir)] = result
            return result
        }
    }

    /// Finds the code project a folder belongs to, by the files that every such project has at its top.
    /// A copy inside a project is often there because the project loads it from that exact place.
    public final class ProjectCache {
        static let markers = [".git", "package.json", "Package.swift", "Cargo.toml", "go.mod", "pyproject.toml", "requirements.txt", "build.gradle",
                              "build.gradle.kts", "settings.gradle", "Podfile", "pubspec.yaml", "ProjectSettings", "manifest.json", "CMakeLists.txt", "Makefile"]
        private var memo: [String: String?] = [:]
        private let home: String
        public init(home: String) { self.home = home }
        public func project(of dir: String) -> String? {
            guard dir.hasPrefix(home + "/") else { return nil }
            if let m = memo[dir] { return m }
            let found = Self.markers.contains { FileManager.default.fileExists(atPath: dir + "/" + $0) }
            let result = found ? (dir as NSString).lastPathComponent : project(of: (dir as NSString).deletingLastPathComponent)
            memo[dir] = .some(result)
            return result
        }
    }

    public static func inICloud(_ path: String) -> Bool {
        if path.contains("/Library/Mobile Documents/") { return true }
        return (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem ?? false
    }
}

public enum BigFiles {
    public static func find(_ index: DiskIndex, home: String, atLeast: Int64 = 100_000_000) -> [FileRecord] {
        let cache = Places.ManagedCache(home: home)
        return index.files.filter { $0.bytes >= atLeast && !$0.cloudOnly && !cache.isManaged($0.dir) }.sorted { $0.bytes > $1.bytes }
    }
}

/// Which one stays when extras are selected automatically.
public enum KeepRule: Sendable { case newest, best }

public struct DuplicateSet: Identifiable, Codable {
    public struct Copy: Identifiable, Codable {
        public var id: String { path }
        public let path: String
        public let modified: Date
        /// Freed if only this copy goes. Near zero when macOS already shares the storage between copies.
        public let frees: Int64
        /// The code project this copy sits in, which may load it from here.
        public let project: String?
    }
    public let id: String
    public let name: String
    public let length: Int64
    /// First is the one Purify suggests keeping.
    public let copies: [Copy]
    public let keepReason: String
    public var frees: Int64 { copies.dropFirst().reduce(0) { $0 + $1.frees } }
    /// Extra copies that are safe to tick in one go: not inside a code project.
    public var loose: [Copy] { copies.dropFirst().filter { $0.project == nil } }
    /// What to select for a rule. Copies inside code projects are never selected, and one copy always stays.
    public func extras(_ rule: KeepRule) -> [Copy] {
        guard rule == .newest else { return loose }
        // Equal dates are common, because copying keeps the date. Then the suggested copy stays.
        var keep = copies[0]
        for c in copies.dropFirst() where c.modified.timeIntervalSince(keep.modified) > 1 { keep = c }
        return copies.filter { $0.path != keep.path && $0.project == nil }
    }
    public var sharesStorage: Bool { frees < length / 10 }
    public init(id: String, name: String, length: Int64, copies: [Copy], keepReason: String) {
        self.id = id; self.name = name; self.length = length; self.copies = copies; self.keepReason = keepReason
    }
}

public enum Duplicates {
    public static func find(_ index: DiskIndex, home: String, atLeast: Int64 = 1_000_000, cancel: CancelFlag = CancelFlag(),
                            progress: ((Double) -> Void)? = nil) -> [DuplicateSet] {
        let cache = Places.ManagedCache(home: home)
        var bySize: [Int64: [FileRecord]] = [:]
        for f in index.files where f.length >= atLeast && !f.cloudOnly && !cache.isManaged(f.dir) { bySize[f.length, default: []].append(f) }
        // Several names for one inode are one file, not duplicates.
        let sized = bySize.values.compactMap { g -> [FileRecord]? in
            var seen = Set<UInt64>()
            let unique = g.filter { seen.insert($0.inode).inserted }
            return unique.count > 1 ? unique : nil
        }
        let likely = refine(sized, cancel: cancel, weight: { _ in 1 }, progress: { progress?($0 * 0.2) }) { quickHash($0.path, $0.length) }
        let same = refine(likely, cancel: cancel, weight: { Double($0.reduce(0) { $0 + $1.length }) }, progress: { progress?(0.2 + $0 * 0.8) }) { fullHash($0.path, cancel) }
        let projects = Places.ProjectCache(home: home)
        return same.map { makeSet($0, projects) }.sorted { $0.frees > $1.frees }
    }

    private static func refine(_ groups: [[FileRecord]], cancel: CancelFlag, weight: @escaping ([FileRecord]) -> Double,
                               progress: @escaping (Double) -> Void, by hash: @escaping (FileRecord) -> String?) -> [[FileRecord]] {
        let order = groups.sorted { $0[0].length * Int64($0.count) > $1[0].length * Int64($1.count) }
        let total = max(1, order.reduce(0) { $0 + weight($1) })
        let lock = NSLock()
        var out: [[FileRecord]] = [], done = 0.0
        // Eight readers keep an SSD busy without starving the rest of the Mac.
        let next = Counter()
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            while let i = next.take(below: order.count), !cancel.isCancelled {
                var by: [String: [FileRecord]] = [:]
                for f in order[i] { if let h = hash(f) { by[h, default: []].append(f) } }
                lock.lock()
                out += by.values.filter { $0.count > 1 }
                done += weight(order[i])
                if i % 16 == 0 { progress(done / total) }
                lock.unlock()
            }
        }
        return cancel.isCancelled ? [] : out
    }

    static func quickHash(_ path: String, _ length: Int64) -> String? {
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        var sha = SHA256()
        guard let head = try? h.read(upToCount: 16384) else { return nil }
        sha.update(data: head)
        if length > 32768 {
            for at in [UInt64(length / 2), UInt64(length - 16384)] {
                guard (try? h.seek(toOffset: at)) != nil, let d = try? h.read(upToCount: 16384) else { return nil }
                sha.update(data: d)
            }
        }
        return sha.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func fullHash(_ path: String, _ cancel: CancelFlag) -> String? {
        let fd = open(path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        _ = fcntl(fd, F_NOCACHE, 1)   // don't push other apps' files out of memory
        var sha = SHA256()
        let size = 4 << 20
        let buf = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16384)
        defer { buf.deallocate() }
        while true {
            if cancel.isCancelled { return nil }
            let n = read(fd, buf, size)
            if n < 0 { return nil }
            if n == 0 { break }
            sha.update(bufferPointer: UnsafeRawBufferPointer(start: buf, count: n))
        }
        return sha.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Lower is a better one to keep.
    static func penalty(_ path: String) -> Int {
        let l = path.lowercased(), name = (l as NSString).lastPathComponent
        var p = 0
        if l.contains("/downloads/") { p += 40 }
        if ["/backup", "/archive", "/old", "/tmp", "/temp", "/output", "/out/", "/export", "/recovered", "/build/", "/dist/"].contains(where: l.contains) { p += 25 }
        if name.contains(" copy") || name.range(of: #" \(?\d+\)?\.[a-z0-9]+$"#, options: .regularExpression) != nil { p += 30 }
        p += min(20, l.split(separator: "/").count)
        return p
    }

    private static func makeSet(_ files: [FileRecord], _ projects: Places.ProjectCache) -> DuplicateSet {
        let ranked = files.map { ($0, penalty($0.path)) }.sorted { ($0.1, $0.0.modified, $0.0.path) < ($1.1, $1.0.modified, $1.0.path) }
        let copies = ranked.map { DuplicateSet.Copy(path: $0.0.path, modified: $0.0.modified, frees: min($0.0.bytes, FileSpace.freedByDeleting($0.0.path) ?? $0.0.bytes),
                                                     project: projects.project(of: ($0.0.path as NSString).deletingLastPathComponent)) }
        let k = ranked[0]
        let gap = ranked[1].1 - k.1
        let why = gap >= 20 ? "the others are downloads, backups, exports or named as copies" : gap > 0 ? "it is closest to your main folders" : "it is the oldest copy"
        return DuplicateSet(id: k.0.path, name: k.0.name, length: k.0.length, copies: copies, keepReason: why)
    }
}

final class Counter {
    private let lock = NSLock()
    private var n = 0
    func take(below limit: Int) -> Int? { lock.lock(); defer { lock.unlock() }; guard n < limit else { return nil }; n += 1; return n - 1 }
}

public struct PhotoSet: Identifiable, Codable {
    public struct Shot: Identifiable, Codable {
        public var id: String { path }
        public let path: String
        public let bytes: Int64
        public let width: Int, height: Int
        public let taken: Date
        /// Set for videos.
        public var seconds: Double? = nil
        var bits: [UInt64] = []
        /// How alike two shots look: 0 is the same, 256 is nothing in common. The worst frame counts for videos.
        func distance(_ o: Shot) -> Int {
            guard !bits.isEmpty, bits.count == o.bits.count else { return 256 }
            return stride(from: 0, to: bits.count, by: 4).map { i in (i..<i + 4).reduce(0) { $0 + (bits[$1] ^ o.bits[$1]).nonzeroBitCount } }.max() ?? 256
        }
    }
    public var id: String { shots[0].path }
    /// What to select for a rule: only shots that look almost the same as the one that stays.
    public func extras(_ rule: KeepRule) -> [Shot] {
        var keep = shots[0]
        if rule == .newest { for s in shots.dropFirst() where s.taken.timeIntervalSince(keep.taken) > 1 { keep = s } }
        return shots.filter { $0.path != keep.path && $0.distance(keep) <= 24 }
    }
    /// First is the suggested keeper: most pixels, then the largest file.
    public let shots: [Shot]
    public init(shots: [Shot]) { self.shots = shots }
    public var extraBytes: Int64 { shots.dropFirst().reduce(0) { $0 + $1.bytes } }
}

public enum SimilarPhotos {
    struct Look { let bits: (UInt64, UInt64, UInt64, UInt64); let aspect: Double; let shot: PhotoSet.Shot }

    /// Photos from Pictures, Downloads, and loose on the Desktop. Images inside projects are material, not snapshots.
    public static func find(_ index: DiskIndex, home: String, cancel: CancelFlag = CancelFlag(), progress: ((Double) -> Void)? = nil) -> [PhotoSet] {
        let cache = Places.ManagedCache(home: home)
        let scopes = ["\(home)/Pictures/", "\(home)/Downloads/"]
        let files = index.files.filter { f in
            guard DiskIndex.imageExtensions.contains(f.ext), !f.cloudOnly, !cache.isManaged(f.dir) else { return false }
            let p = f.path
            return scopes.contains { p.hasPrefix($0) } || f.dir.path == "\(home)/Desktop"
        }
        let lock = NSLock(), next = Counter()
        var looks: [Look] = []
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            while let i = next.take(below: files.count), !cancel.isCancelled {
                let l = autoreleasepool { look(files[i]) }
                lock.lock()
                if let l { looks.append(l) }
                if i % 50 == 0 { progress?(Double(i) / Double(files.count)) }
                lock.unlock()
            }
        }
        return group(looks)
    }

    static func group(_ looks: [Look]) -> [PhotoSet] {
        // Compared only with shots taken within two minutes: bursts, retakes and edits, not lookalike documents months apart.
        let sorted = looks.sorted { ($0.shot.taken, $0.shot.path) < ($1.shot.taken, $1.shot.path) }
        var used = [Bool](repeating: false, count: sorted.count), out: [PhotoSet] = []
        for i in sorted.indices where !used[i] {
            var set = [sorted[i].shot], j = i + 1
            while j < sorted.count, sorted[j].shot.taken.timeIntervalSince(sorted[i].shot.taken) <= 120 {
                if !used[j], abs(sorted[i].aspect - sorted[j].aspect) < 0.03, distance(sorted[i], sorted[j]) <= 38 { set.append(sorted[j].shot); used[j] = true }
                j += 1
            }
            if set.count > 1 { out.append(PhotoSet(shots: set.sorted { ($0.width * $0.height, $0.bytes, $1.path) > ($1.width * $1.height, $1.bytes, $0.path) })) }
        }
        return out.sorted { $0.extraBytes > $1.extraBytes }
    }

    static func distance(_ a: Look, _ b: Look) -> Int {
        (a.bits.0 ^ b.bits.0).nonzeroBitCount + (a.bits.1 ^ b.bits.1).nonzeroBitCount + (a.bits.2 ^ b.bits.2).nonzeroBitCount + (a.bits.3 ^ b.bits.3).nonzeroBitCount
    }

    /// Whether each spot is brighter than its right-hand neighbour, on a 16 by 16 grid.
    static func fingerprint(_ thumb: CGImage) -> (UInt64, UInt64, UInt64, UInt64)? {
        let side = 17
        var px = [UInt8](repeating: 0, count: side * 16)
        guard let ctx = CGContext(data: &px, width: side, height: 16, bitsPerComponent: 8, bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(thumb, in: CGRect(x: 0, y: 0, width: side, height: 16))
        // A nearly blank picture matches every other blank picture.
        guard let lo = px.min(), let hi = px.max(), Int(hi) - Int(lo) > 24 else { return nil }
        var bits: [UInt64] = [0, 0, 0, 0]
        for y in 0..<16 { for x in 0..<16 where px[y * side + x] > px[y * side + x + 1] { let n = y * 16 + x; bits[n / 64] |= 1 << UInt64(n % 64) } }
        return (bits[0], bits[1], bits[2], bits[3])
    }

    static func look(_ f: FileRecord) -> Look? {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: f.path) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int, w > 200, h > 200,
              let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                      kCGImageSourceThumbnailMaxPixelSize: 128] as CFDictionary) else { return nil }
        guard let bits = fingerprint(thumb) else { return nil }
        var taken = f.modified
        if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any], let s = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
            let df = DateFormatter(); df.dateFormat = "yyyy:MM:dd HH:mm:ss"; df.locale = Locale(identifier: "en_US_POSIX")
            if let d = df.date(from: s) { taken = d }
        }
        return Look(bits: bits, aspect: Double(thumb.width) / Double(thumb.height),
                    shot: .init(path: f.path, bytes: f.bytes, width: w, height: h, taken: taken, bits: [bits.0, bits.1, bits.2, bits.3]))
    }
}

/// Videos of the same length and shape whose frames match: re-exports, re-downloads and compressed copies.
public enum SimilarVideos {
    public static func find(_ index: DiskIndex, home: String, cancel: CancelFlag = CancelFlag(), progress: ((Double) -> Void)? = nil) -> [PhotoSet] {
        let cache = Places.ManagedCache(home: home), projects = Places.ProjectCache(home: home)
        let scopes = ["Movies", "Pictures", "Downloads", "Desktop", "Documents"].map { "\(home)/\($0)/" }
        let files = index.files.filter { f in
            guard ["mp4", "mov", "m4v"].contains(f.ext), f.length >= 1_000_000, !f.cloudOnly, !cache.isManaged(f.dir) else { return false }
            let p = f.path
            return scopes.contains { p.hasPrefix($0) } && projects.project(of: f.dir.path) == nil
        }
        // Length is cheap to read. Frames are only read for videos that share a length and shape with another.
        let lock = NSLock(), next = Counter()
        var all: [PhotoSet.Shot] = []
        DispatchQueue.concurrentPerform(iterations: 6) { _ in
            while let i = next.take(below: files.count), !cancel.isCancelled {
                let s = autoreleasepool { measure(files[i]) }
                lock.lock(); if let s { all.append(s) }; if i % 20 == 0 { progress?(Double(i) / Double(files.count) * 0.4) }; lock.unlock()
            }
        }
        all.sort { ($0.seconds ?? 0, $0.path) < ($1.seconds ?? 0, $1.path) }
        let near = all.indices.filter { i in (i > 0 && alike(all[i - 1], all[i])) || (i + 1 < all.count && alike(all[i], all[i + 1])) }.map { all[$0] }
        let turn = Counter()
        var shots: [PhotoSet.Shot] = []
        DispatchQueue.concurrentPerform(iterations: 4) { _ in
            while let i = turn.take(below: near.count), !cancel.isCancelled {
                let b = autoreleasepool { frames(near[i]) }
                lock.lock(); if let b { var s = near[i]; s.bits = b; shots.append(s) }; progress?(0.4 + Double(i) / Double(near.count) * 0.6); lock.unlock()
            }
        }
        return cancel.isCancelled ? [] : group(shots)
    }
    static func alike(_ a: PhotoSet.Shot, _ b: PhotoSet.Shot) -> Bool { abs((a.seconds ?? 0) - (b.seconds ?? 0)) <= 0.5 }

    static func group(_ shots: [PhotoSet.Shot]) -> [PhotoSet] {
        let s = shots.sorted { ($0.seconds ?? 0, $0.path) < ($1.seconds ?? 0, $1.path) }
        var used = [Bool](repeating: false, count: s.count), out: [PhotoSet] = []
        for i in s.indices where !used[i] {
            var set = [s[i]], j = i + 1
            while j < s.count, alike(s[i], s[j]) {
                let shape = abs(Double(s[i].width) / Double(s[i].height) - Double(s[j].width) / Double(s[j].height)) < 0.03
                if !used[j], shape, s[i].distance(s[j]) <= 38 { set.append(s[j]); used[j] = true }
                j += 1
            }
            if set.count > 1 { out.append(PhotoSet(shots: set.sorted { ($0.width * $0.height, $0.bytes, $1.path) > ($1.width * $1.height, $1.bytes, $0.path) })) }
        }
        return out.sorted { $0.extraBytes > $1.extraBytes }
    }

    static func measure(_ f: FileRecord) -> PhotoSet.Shot? {
        let a = AVURLAsset(url: URL(fileURLWithPath: f.path))
        guard let t = a.tracks(withMediaType: .video).first else { return nil }
        let r = CGRect(origin: .zero, size: t.naturalSize).applying(t.preferredTransform), s = a.duration.seconds
        guard s.isFinite, s >= 1, abs(r.width) > 100, abs(r.height) > 100 else { return nil }
        return .init(path: f.path, bytes: f.bytes, width: Int(abs(r.width)), height: Int(abs(r.height)), taken: f.modified, seconds: s)
    }
    /// Five moments. A screen recording can look the same at one of them and differ at the next.
    static func frames(_ s: PhotoSet.Shot) -> [UInt64]? {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: s.path)))
        g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 160, height: 160)
        g.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 10); g.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 10)
        var out: [UInt64] = []
        for at in [0.1, 0.3, 0.5, 0.7, 0.9] {
            guard let i = try? g.copyCGImage(at: CMTime(seconds: (s.seconds ?? 0) * at, preferredTimescale: 600), actualTime: nil), let b = SimilarPhotos.fingerprint(i) else { return nil }
            out += [b.0, b.1, b.2, b.3]
        }
        return out
    }
}
