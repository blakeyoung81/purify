import CoreServices
import Foundation

/// Whether something can go, in words anyone understands. Made from what a thing is and when it last showed any use.
/// It only advises: nothing that is not certain gets ticked because of it.
public struct Advice: Equatable, Sendable {
    public enum Level: Int, Sendable, CaseIterable { case safe, again, likely, check }
    public let level: Level, reason: String

    public static let quiet = 90.0, old = 180.0

    /// `ages` is for things that get safer the longer nobody uses them, such as a folder no app claims. Backups and your own files never do.
    public static func of(_ s: Safety, ages: Bool = false, active: Date?, now: Date = Date()) -> Advice {
        let days = active.map { now.timeIntervalSince($0) / 86400 }
        switch s {
        case .rebuilds: return .init(level: .safe, reason: "It comes back by itself.")
        case .downloads:
            if let days, days >= quiet { return .init(level: .safe, reason: "No sign of use for \(Self.span(days)). If you ever need it, it downloads again.") }
            return .init(level: .again, reason: (days ?? 99) < 14 ? "Safe, but used lately, so it will probably download again soon." : "Safe. It downloads again when something needs it.")
        case .review:
            guard ages else { return .init(level: .check, reason: "It can't be made again. Only you know if you still need it.") }
            guard let days else { return .init(level: .check, reason: "There is no date to go by. Look inside first.") }
            if days >= old { return .init(level: .likely, reason: "No sign of use for \(Self.span(days)), so it is probably forgotten. Delete it instead of burning it, so you can put it back.") }
            return .init(level: .check, reason: days < 14 ? "Something used it in the last two weeks. Leave it unless you know what it is." : "Last used \(Self.span(days)) ago. Look inside first.")
        }
    }
    /// A length of time without false precision.
    public static func span(_ days: Double) -> String {
        func n(_ v: Double, _ w: String) -> String { let k = max(1, Int(v)); return "\(k) \(w)\(k == 1 ? "" : "s")" }
        return days >= 365 ? n(days / 365, "year") : days >= 60 ? n(days / 30.4, "month") : days >= 14 ? n(days / 7, "week") : n(days, "day")
    }
}

/// One choice of size and one of age, used together.
public struct Sieve: Equatable, Sendable {
    public var bytes: Int64 = 0, days = 0.0
    public init(bytes: Int64 = 0, days: Double = 0) { self.bytes = bytes; self.days = days }
    public var isOpen: Bool { bytes == 0 && days == 0 }
    /// Something without a date never counts as old.
    public func keeps(_ b: Int64, _ active: Date?, now: Date = Date()) -> Bool {
        b >= bytes && (days == 0 || active.map { now.timeIntervalSince($0) >= days * 86400 } ?? false)
    }
}

public enum Use {
    /// The latest sign of use of one file. macOS doesn't note every read, so this can be too early but not too late.
    public static func of(_ path: String) -> Date? {
        var s = stat()
        guard lstat(path, &s) == 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(max(s.st_mtimespec.tv_sec, s.st_atimespec.tv_sec)))
    }
    /// When a person last opened a file, as Finder shows it. Many files have none.
    public static func opened(_ path: String) -> Date? {
        MDItemCreate(nil, path as CFString).flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) as? Date }
    }
}

/// Says what an unknown folder mostly holds, going by its larger files.
enum Contents {
    static let kinds: [(name: String, ext: Set<String>)] = [
        ("AI model files", ["gguf", "safetensors", "onnx", "pt", "pth", "ckpt", "mlmodelc", "e5bundlecache", "tflite", "ggml", "mlpackage"]),
        ("pictures", ["png", "jpg", "jpeg", "heic", "webp", "gif", "tif", "tiff", "exr"]), ("videos", ["mp4", "mov", "mkv", "webm", "m4v"]), ("sound files", ["wav", "mp3", "m4a", "flac", "aiff", "ogg"]),
        ("game files", ["unity3d", "assets", "ress", "resource", "pak", "bundle", "uasset"]), ("program files", ["dylib", "so", "a", "o", "node", "dll", "exe", "jar", "wasm", "rlib", "swiftmodule", "pcm"]),
        ("downloaded packages", ["whl", "zip", "tgz", "gz", "xz", "zst", "bz2", "dmg", "pkg", "tar", "7z"]), ("logs", ["log", "jsonl"]), ("databases", ["db", "sqlite", "sqlite3", "ldb"]),
    ]
    static func mostly(_ n: DirNode) -> String? {
        var by: [String: Int64] = [:], stack = [(n, String?.none)], known: Int64 = 0
        while let (d, inside) = stack.popLast() {
            for f in d.files { if let k = inside ?? kind(f.ext) { by[k, default: 0] += f.bytes; known += f.bytes } }
            for c in d.children {
                let e = (c.name as NSString).pathExtension.lowercased()
                let k = inside ?? (c.name.hasPrefix("models--") || e == "mlmodelc" || e == "e5bundlecache" ? "AI model files" : ["chrome", "chromium", "firefox"].contains(c.name.lowercased()) || c.name.contains("Chrome for Testing") ? "a web browser for testing" : nil)
                stack.append((c, k))
            }
        }
        // Only said when it is clearly true of the folder as a whole.
        guard let top = by.max(by: { $0.value < $1.value }), top.value * 2 > n.bytes else { return nil }
        return top.key
    }
    private static func kind(_ e: String) -> String? { kinds.first { $0.ext.contains(e) }?.name }
}
