import Foundation

/// One thing an AI tool keeps: upkeep files, an old version, a downloaded model or a past conversation.
public struct AIItem: Identifiable {
    public enum Kind: Int, CaseIterable, Sendable { case upkeep, version, model, conversation }
    public var id: String { path }
    public let kind: Kind
    public let path: String
    public let title: String
    public let why: String
    public let bytes: Int64
    public let safety: Safety
    /// Other files that belong to the same thing and go with it.
    public var also: [AppPart] = []
    public var modified: Date?
    /// Why it can't go right now, such as a conversation used today.
    public var busy: String?
    public var total: Int64 { bytes + also.reduce(0) { $0 + $1.bytes } }
}

public struct AITool: Identifiable {
    public var id: String { name }
    public let name: String
    public let items: [AIItem]
    /// Everything this tool keeps, including the parts that are not offered.
    public let bytes: Int64
    /// Conversations too small to list one by one.
    public let small: (count: Int, bytes: Int64)
    public init(name: String, items: [AIItem], bytes: Int64, small: (count: Int, bytes: Int64)) { self.name = name; self.items = items; self.bytes = bytes; self.small = small }
}

/// Knows where coding assistants and local model runners keep their files. Reads names, sizes and titles, never sends them anywhere.
public struct AITools {
    let home: String, index: DiskIndex, now: Date
    public static let listed: Int64 = 5_000_000
    /// Folders in ~/.cache that this list covers, so the caches list does not repeat them.
    static let cacheFolders: Set<String> = ["huggingface", "opencode", "lm-studio", "chrome-devtools-mcp"]
    /// Folders these tools make again by themselves, by the tool's home folder.
    static let upkeep: [String: Set<String>] = [
        ".claude": ["cache", "debug", "telemetry", "shell-snapshots", "statsig"], ".codex": ["cache", "tmp", "log", "shell_snapshots"],
        ".gemini": [], ".cursor": [], ".ollama": ["logs"], ".lmstudio": ["server-logs"],
    ]
    static let busyToday = "Used in the last day, so it may still be open."

    public init(home: String, index: DiskIndex, now: Date = Date()) { self.home = home; self.index = index; self.now = now }

    public func scan() -> [AITool] {
        [claude(), codex(), antigravity(), openCode(), ollama(), studio(), huggingFace()].compactMap { $0 }.sorted { $0.bytes > $1.bytes }
    }

    // MARK: rules used before anything is removed

    /// Folders that would take a tool's settings or every conversation with them.
    static func refusal(_ parts: [String]) -> String? {
        if let ok = upkeep[parts[0]] {
            if parts.count == 2, !ok.contains(parts[1]), parts != [".claude", "file-history"] { return "It holds a tool's settings or history. Choose single items in AI tools instead." }
            if parts.count == 3, parts[1] == "projects" || (parts[0] == ".gemini" && !["cache", "crashes"].contains(parts[2]) && AppData.distinct[parts[2].lowercased()] == nil) { return "It holds many conversations. Choose them one by one in AI tools." }
        }
        if parts.starts(with: [".local", "share", "claude"]), parts.count <= 4 { return "Claude Code runs from this folder." }
        return nil
    }
    static func isCurrentVersion(_ path: String, home: String) -> Bool {
        guard path.contains("/.local/share/claude/versions/") else { return false }
        guard let link = try? FileManager.default.destinationOfSymbolicLink(atPath: home + "/.local/bin/claude") else { return true }   // unsure, so keep it
        return (link as NSString).lastPathComponent == (path as NSString).lastPathComponent
    }

    // MARK: pieces

    private func bytes(_ path: String) -> Int64 {
        if let n = index.node(at: path) { return n.bytes }
        var s = stat(); return lstat(path, &s) == 0 ? Int64(s.st_blocks) * 512 : 0
    }
    private func list(_ dir: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { !$0.hasPrefix(".") } }
    private func changed(_ path: String) -> Date { Fingerprint(path).map { Date(timeIntervalSince1970: TimeInterval($0.modified)) } ?? .distantPast }
    private func folder(_ path: String, _ title: String, _ why: String, _ safety: Safety = .rebuilds) -> AIItem? {
        let b = bytes(path); return b < 1_000_000 ? nil : AIItem(kind: .upkeep, path: path, title: title, why: why, bytes: b, safety: safety)
    }
    private func tool(_ name: String, _ roots: [String], _ items: [AIItem?], conversations: [AIItem] = []) -> AITool? {
        let total = roots.reduce(0) { $0 + bytes($1) }
        guard total >= 1_000_000 else { return nil }
        let shown = conversations.filter { $0.total >= Self.listed }.sorted { $0.total > $1.total }
        let rest = conversations.filter { $0.total < Self.listed }
        return AITool(name: name, items: items.compactMap { $0 }.sorted { ($0.kind.rawValue, -$0.total) < ($1.kind.rawValue, -$1.total) } + shown, bytes: total,
                      small: (rest.count, rest.reduce(0) { $0 + $1.total }))
    }
    private func talk(_ path: String, _ also: [String], place: String, title: () -> String?) -> AIItem {
        let main = bytes(path), extra = also.filter { Fingerprint($0) != nil }.map { AppPart(path: $0, title: "", why: "", bytes: bytes($0), safety: .review) }
        let when = ([path] + extra.map(\.path)).map(changed).max() ?? .distantPast, big = main + extra.reduce(0) { $0 + $1.bytes } >= Self.listed
        return AIItem(kind: .conversation, path: path, title: (big ? title() : nil) ?? "Untitled conversation", why: place, bytes: main, safety: .review, also: extra, modified: when,
                      busy: when > now.addingTimeInterval(-86400) ? Self.busyToday : nil)
    }

    private func claude() -> AITool? {
        let root = home + "/.claude", versions = home + "/.local/share/claude/versions"
        var talks: [AIItem] = []
        let prefix = home.map { $0 == "/" || $0 == "." ? "-" : String($0) }.joined()
        for p in list2(root + "/projects") {
            let dir = root + "/projects/" + p, rest = p.hasPrefix(prefix) ? String(p.dropFirst(prefix.count)).trimmingCharacters(in: ["-"]) : p
            let place = rest.isEmpty ? "Home folder" : rest
            for f in list(dir) where f.hasSuffix(".jsonl") {
                let path = dir + "/" + f
                talks.append(talk(path, [String(path.dropLast(6))], place: place) { Self.lastTitle(path) })
            }
        }
        let old = list(versions).map { versions + "/" + $0 }.filter { !Self.isCurrentVersion($0, home: home) }.map {
            AIItem(kind: .version, path: $0, title: "Old version \(($0 as NSString).lastPathComponent)", why: "A newer Claude Code is in use. It downloads again if you go back to it.", bytes: bytes($0), safety: .downloads)
        }
        return tool("Claude Code", [root, home + "/.local/share/claude"], [
            folder(root + "/cache", "Cache", "Working copies. Claude Code makes them again."), folder(root + "/debug", "Debug logs", "Diaries for troubleshooting."),
            folder(root + "/telemetry", "Usage reports", "Reports waiting to be sent to the maker. Not needed for your work."), folder(root + "/statsig", "Feature settings cache", "Fetched again when needed."),
            folder(root + "/shell-snapshots", "Terminal snapshots", "Copies of your terminal setup. Made again for each session."),
            folder(root + "/file-history", "Undo copies", "Earlier versions of files Claude changed. Without them you can't rewind past sessions.", .review),
        ] + old, conversations: talks)
    }
    /// Project folders begin with a dash, never a dot, but hidden ones are skipped all the same.
    private func list2(_ dir: String) -> [String] { list(dir).filter { index.node(at: dir + "/" + $0) != nil } }

    /// The name the tool gave a conversation. It is written near the end of the file, so only the end is read.
    static func lastTitle(_ path: String) -> String? {
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        let end = (try? h.seekToEnd()) ?? 0
        for span in [UInt64(65_536), 1_048_576] {
            try? h.seek(toOffset: end > span ? end - span : 0)
            guard let d = try? h.read(upToCount: Int(span)) else { return nil }
            var ai: String?
            for line in d.split(separator: 10).reversed() where line.count < 4000 {
                guard line.range(of: Data("Title\"".utf8)) != nil, let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
                if let t = o["customTitle"] as? String, !t.isEmpty { return t }
                if ai == nil, let t = o["aiTitle"] as? String, !t.isEmpty { ai = t }
            }
            if let ai { return ai }
            if end <= span { break }
        }
        return nil
    }

    private func codex() -> AITool? {
        let root = home + "/.codex"
        var names: [String: String] = [:]
        for line in ((try? String(contentsOfFile: root + "/session_index.jsonl", encoding: .utf8)) ?? "").split(separator: "\n") {
            if let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], let i = o["id"] as? String, let n = o["thread_name"] as? String { names[i] = n }
        }
        var talks: [AIItem] = []
        for (dir, place) in [("sessions", "Recent list"), ("archived_sessions", "Archived")] {
            guard let e = FileManager.default.enumerator(atPath: root + "/" + dir) else { continue }
            for case let f as String in e where f.contains("rollout-") && f.contains(".jsonl") {
                let id = String(((f as NSString).lastPathComponent as NSString).deletingPathExtension.replacingOccurrences(of: ".jsonl", with: "").suffix(36))
                talks.append(talk(root + "/" + dir + "/" + f, [], place: place) { names[id] })
            }
        }
        return tool("Codex", [root], [folder(root + "/cache", "Cache", "Working copies. Codex makes them again."), folder(root + "/tmp", "Temporary files", "Left from finished tasks."),
                                      folder(root + "/log", "Logs", "Diaries for troubleshooting."), folder(root + "/shell_snapshots", "Terminal snapshots", "Copies of your terminal setup. Made again for each session.")], conversations: talks)
    }

    private func antigravity() -> AITool? {
        let base = home + "/.gemini"
        var items: [AIItem?] = [], talks: [AIItem] = []
        for d in list2(base) where d.hasPrefix("antigravity") {
            let root = base + "/" + d
            items += [folder(root + "/cache", "Cache", "Working copies. Antigravity makes them again."), folder(root + "/crashes", "Crash reports", "Only useful if you are reporting a crash.")]
            if let n = index.node(at: root) { items += engine(n, "Antigravity's browser") }
            var ids = Set(list(root + "/brain").filter { index.node(at: root + "/brain/" + $0) != nil })
            for f in list(root + "/conversations") {
                let id = (f as NSString).deletingPathExtension, path = root + "/conversations/" + f
                guard ["db", "pb"].contains((f as NSString).pathExtension) else { continue }
                ids.remove(id)
                talks.append(talk(path, [root + "/brain/" + id, path + "-shm", path + "-wal"], place: "With its plans, screenshots and files") { Self.heading(in: root + "/brain/" + id) })
            }
            for id in ids { talks.append(talk(root + "/brain/" + id, [], place: "Plans, screenshots and files from a past task") { Self.heading(in: root + "/brain/" + id) }) }
        }
        return tool("Gemini and Antigravity", [base], items, conversations: talks)
    }
    /// The browser engine's own caches, wherever they sit inside a profile.
    private func engine(_ d: DirNode, _ whose: String, _ depth: Int = 0) -> [AIItem] {
        d.children.flatMap { c -> [AIItem] in
            guard c.bytes >= 1_000_000, !["brain", "conversations"].contains(c.name) else { return [] }
            if let k = AppData.distinct[c.name.lowercased()] { return [AIItem(kind: .upkeep, path: c.path, title: "\(whose): \(k.title.lowercased())", why: k.why, bytes: c.bytes, safety: k.safety)] }
            return depth < 5 ? engine(c, whose, depth + 1) : []
        }
    }
    static func heading(in dir: String) -> String? {
        for f in ["task.md", "implementation_plan.md", "walkthrough.md"] {
            guard let h = FileHandle(forReadingAtPath: dir + "/" + f) else { continue }
            defer { try? h.close() }
            let s = String(decoding: (try? h.read(upToCount: 2000)) ?? Data(), as: UTF8.self)
            if let l = s.split(separator: "\n").first(where: { $0.hasPrefix("#") }) {
                let t = l.drop { $0 == "#" || $0 == " " }.trimmingCharacters(in: .whitespaces)
                if !t.isEmpty, !["task", "tasks", "walkthrough", "implementation plan"].contains(t.lowercased()) { return t }
            }
        }
        return nil
    }

    private func openCode() -> AITool? {
        let root = home + "/.local/share/opencode", cache = home + "/.cache/opencode"
        return tool("opencode", [root, cache], [folder(cache, "Cache", "Packages and working copies. opencode downloads them again.", .downloads), folder(root + "/log", "Logs", "Diaries for troubleshooting.")])
    }

    /// Ollama keeps layers that several models can share, so only the layers no other model uses are counted and removed.
    private func ollama() -> AITool? {
        let root = home + "/.ollama", models = root + "/models", manifests = models + "/manifests"
        var parts: [(path: String, name: String, blobs: Set<String>)] = []
        for f in FileManager.default.enumerator(atPath: manifests)?.compactMap({ $0 as? String }) ?? [] {
            guard let d = FileManager.default.contents(atPath: manifests + "/" + f), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
            let layers = ((o["layers"] as? [[String: Any]] ?? []) + [o["config"] as? [String: Any] ?? [:]]).compactMap { $0["digest"] as? String }
            let bits = f.split(separator: "/").map(String.init)
            guard bits.count >= 2 else { continue }
            parts.append((manifests + "/" + f, bits.suffix(2).joined(separator: ":"), Set(layers.map { $0.replacingOccurrences(of: ":", with: "-") })))
        }
        var uses: [String: Int] = [:]
        for p in parts { for b in p.blobs { uses[b, default: 0] += 1 } }
        let items = parts.map { p -> AIItem in
            let own = p.blobs.filter { uses[$0] == 1 && !$0.contains("/") }.sorted().map { models + "/blobs/" + $0 }.filter { Fingerprint($0) != nil }
            let shared = p.blobs.count > own.count
            return AIItem(kind: .model, path: p.path, title: p.name, why: shared ? "Runs on this Mac. Parts shared with another model stay." : "Runs on this Mac. Ollama can download it again.", bytes: bytes(p.path), safety: .downloads,
                          also: own.map { AppPart(path: $0, title: "", why: "", bytes: bytes($0), safety: .downloads) })
        }
        return tool("Ollama", [root], items + [folder(root + "/logs", "Logs", "Diaries for troubleshooting.")])
    }

    private func studio() -> AITool? {
        let roots = [home + "/.lmstudio", home + "/.cache/lm-studio"]
        let items = roots.flatMap { r in list2(r + "/models").flatMap { p in list2(r + "/models/" + p).map { r + "/models/" + p + "/" + $0 } } }.compactMap { path -> AIItem? in
            let b = bytes(path)
            return b < 1_000_000 ? nil : AIItem(kind: .model, path: path, title: (path as NSString).lastPathComponent, why: "Runs on this Mac. LM Studio can download it again.", bytes: b, safety: .downloads)
        }
        return tool("LM Studio", roots, items)
    }

    private func huggingFace() -> AITool? {
        let root = home + "/.cache/huggingface", hub = root + "/hub"
        let why = "Scripts download it again. Ones that run offline stop working until they do."
        func name(_ f: String) -> String { f.replacingOccurrences(of: "models--", with: "").replacingOccurrences(of: "datasets--", with: "").replacingOccurrences(of: "--", with: "/") }
        let found = list2(hub).filter { $0.contains("--") }
        var items: [AIItem?]
        if bytes(hub + "/blobs") > 1_000_000 {   // newer versions keep every model's data in one shared folder
            let names = found.map(name).sorted()
            items = [AIItem(kind: .model, path: hub, title: names.count == 1 ? names[0] : "\(names.count) models", why: names.prefix(3).joined(separator: ", ") + ". " + why, bytes: bytes(hub), safety: .downloads)]
        } else {
            items = found.map { f in bytes(hub + "/" + f) < 1_000_000 ? nil : AIItem(kind: .model, path: hub + "/" + f, title: name(f), why: why, bytes: bytes(hub + "/" + f), safety: .downloads) }
        }
        items.append(folder(root + "/xet", "Download cache", "Pieces kept to speed up later downloads."))
        return tool("Hugging Face", [root], items)
    }
}
