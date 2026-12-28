import Foundation

/// One piece of what an app keeps, with what happens if it goes.
public struct AppPart: Identifiable {
    public var id: String { path }
    public let path: String
    public let title: String
    public let why: String
    public let bytes: Int64
    public let safety: Safety
    /// False for the small mixed remainder, which is only listed so the numbers add up.
    public var canPick = true
}

/// Breaks an app's data into parts it can explain. Anything it does not recognise is never suggested.
public enum AppData {
    struct Known { let title: String, safety: Safety, why: String }
    private static let again = "Working copies. The app makes them again."
    private static let graphics = "Prepared graphics code. The app makes it again."
    private static let fetched = "Downloaded pieces the app fetches again."

    /// Names used by the browser engine inside many apps, safe to recognise at any depth.
    static let distinct: [String: Known] = [
        "code cache": .init(title: "Prepared code", safety: .rebuilds, why: again), "cacheddata": .init(title: "Prepared code", safety: .rebuilds, why: again),
        "scriptcache": .init(title: "Prepared code", safety: .rebuilds, why: again),
        "gpucache": .init(title: "Graphics cache", safety: .rebuilds, why: graphics), "gpupersistentcache": .init(title: "Graphics cache", safety: .rebuilds, why: graphics),
        "dawncache": .init(title: "Graphics cache", safety: .rebuilds, why: graphics), "dawngraphitecache": .init(title: "Graphics cache", safety: .rebuilds, why: graphics),
        "dawnwebgpucache": .init(title: "Graphics cache", safety: .rebuilds, why: graphics), "graphitedawncache": .init(title: "Graphics cache", safety: .rebuilds, why: graphics),
        "shadercache": .init(title: "Graphics cache", safety: .rebuilds, why: graphics), "grshadercache": .init(title: "Graphics cache", safety: .rebuilds, why: graphics),
        "cachedprofilesdata": .init(title: "Cached profiles", safety: .rebuilds, why: again),
        "crashpad": .init(title: "Crash reports", safety: .rebuilds, why: "Only useful if you are reporting a crash."),
        "component_crx_cache": .init(title: "Component downloads", safety: .downloads, why: fetched), "extensions_crx_cache": .init(title: "Extension downloads", safety: .downloads, why: fetched),
        "cachedextensionvsixs": .init(title: "Extension installers", safety: .downloads, why: "Installers for extensions you already have."),
        "certificaterevocation": .init(title: "Website safety lists", safety: .downloads, why: fetched),
        "cachestorage": .init(title: "Saved web files", safety: .downloads, why: "Web pages and files kept for speed. They download again when needed."),
    ]
    /// Everyday words, trusted only where an app keeps its own housekeeping.
    static let plain: [String: Known] = [
        "cache": .init(title: "Cache", safety: .rebuilds, why: again), "caches": .init(title: "Cache", safety: .rebuilds, why: again),
        "cache.noindex": .init(title: "Cache", safety: .rebuilds, why: again),
        "logs": .init(title: "Logs", safety: .rebuilds, why: "Diaries for troubleshooting."), "log": .init(title: "Logs", safety: .rebuilds, why: "Diaries for troubleshooting."),
        "crash reports": .init(title: "Crash reports", safety: .rebuilds, why: "Only useful if you are reporting a crash."),
    ]
    /// Folders worth explaining for one app, by bundle identifier. Listed only at the top of that app's folder.
    static let special: [String: [String: Known]] = [
        "com.anthropic.claudefordesktop": [
            "vm_bundles": .init(title: "Claude's workspace", safety: .review, why: "A private computer Claude runs tasks in. Most of it can download again, but work saved only inside it would be lost."),
            "claude-code": .init(title: "Claude Code versions", safety: .downloads, why: "The app downloads the version it needs again."),
            "claude-code-vm": .init(title: "Claude Code for the workspace", safety: .downloads, why: "The app downloads the version it needs again."),
            "claude-code-sessions": .init(title: "Your coding sessions", safety: .review, why: "Records of past sessions. They can't be recreated."),
            "simulator-build-cache": .init(title: "Test build cache", safety: .rebuilds, why: "Made again the next time an app is built."),
        ],
        "com.google.chrome": ["optguideondevicemodel": .init(title: "On-device AI model", safety: .downloads, why: "Chrome may download it again if its AI features are on.")],
    ]
    static let personal: [String: String] = [
        "indexeddb": "Data saved by sites and tools inside the app. Can include work and sign-ins.", "local storage": "Settings and sign-ins.",
        "webstorage": "Data saved by sites inside the app.", "file system": "Files saved by sites inside the app.",
        "user": "Your settings, history and per-project data.", "extensions": "Add-ons you installed.",
        "user 1": "Your cards, media and review history, if this is Anki.", "memcards": "Your game saves.", "sstates": "Your saved game states.", "bios": "Console files the emulator needs.",
        "textures": "Texture packs you added.", "plugins": "Add-ons for the app.", "profiles": "Your profiles, with their settings and data.",
        "backup": "This may be your only backup.", "backups": "These may be your only backups.",
    ]
    /// Apps whose folder is not named after them: folder under Application Support, and the names it answers to.
    static let aliases: [(folder: String, id: String)] = [("Google/Chrome", "com.google.chrome"), ("BraveSoftware/Brave-Browser", "com.brave.browser"),
        ("Microsoft Edge", "com.microsoft.edgemac"), ("Code", "com.microsoft.vscode"), ("Firefox", "org.mozilla.firefox"), ("Arc", "company.thebrowser.browser"), ("Dia", "company.thebrowser.dia"), ("Vivaldi", "com.vivaldi.vivaldi"), ("Anki2", "anki"), ("UnityHub", "unity hub")]

    public static func parts(of related: [AppInfo.Related], bundleID: String, index: DiskIndex) -> [AppPart] {
        var out: [AppPart] = []
        let special = special[bundleID.lowercased()] ?? [:]
        for r in related {
            let area = r.path.components(separatedBy: "/Library/").dropFirst().first?.split(separator: "/").first.map(String.init) ?? ""
            switch area {
            case "Caches": out.append(.init(path: r.path, title: "Cache", why: again, bytes: r.bytes, safety: .rebuilds)); continue
            case "Logs": out.append(.init(path: r.path, title: "Logs", why: "Diaries for troubleshooting.", bytes: r.bytes, safety: .rebuilds)); continue
            case "Saved Application State": out.append(.init(path: r.path, title: "Window positions", why: "The app forgets which windows were open.", bytes: r.bytes, safety: .rebuilds)); continue
            case "HTTPStorages", "WebKit": out.append(.init(path: r.path, title: "Website data", why: "Can hold sign-ins. Removing it may sign you out.", bytes: r.bytes, safety: .review)); continue
            case "Preferences": out.append(.init(path: r.path, title: "Settings", why: "The app starts over with its default settings.", bytes: r.bytes, safety: .review)); continue
            default: break
            }
            guard let root = index.node(at: r.path) else { continue }
            var found: [AppPart] = [], left = root.bytes
            func walk(_ d: DirNode, _ depth: Int) -> Int64 {   // returns the bytes it explained
                var sum: Int64 = 0
                let engine = d.children.contains { ["code cache", "gpucache"].contains($0.name.lowercased()) }
                let housekeeping = depth == 0 || engine || (area == "Containers" && (d.path == r.path + "/Data/Library"))
                for c in d.children where c.bytes >= 1_000_000 {
                    let n = c.name.lowercased()
                    if let k = (depth == 0 ? special[n] : nil) ?? distinct[n] ?? (housekeeping ? plain[n] : nil) {
                        found.append(.init(path: c.path, title: k.title, why: k.why, bytes: c.bytes, safety: k.safety)); sum += c.bytes
                    } else if depth < 4 { sum += walk(c, depth + 1) }
                }
                return sum
            }
            for c in root.children where c.bytes >= 20_000_000 {
                let n = c.name.lowercased()
                if special[n] != nil || distinct[n] != nil || plain[n] != nil { continue }
                let before = found.count, known = walk(c, 1), rest = c.bytes - known
                left -= known
                // A folder is offered whole only if nothing in it was split out, so nothing is listed twice.
                if found.count == before {
                    found.append(.init(path: c.path, title: c.name, why: personal[n] ?? "Purify doesn't recognise this folder. Leave it unless you do.", bytes: rest, safety: .review)); left -= rest
                }
            }
            // The small folders and the known ones at the top.
            let top = found.count
            for c in root.children where c.bytes >= 1_000_000 {
                let n = c.name.lowercased()
                if let k = special[n] ?? distinct[n] ?? plain[n] { found.append(.init(path: c.path, title: k.title, why: k.why, bytes: c.bytes, safety: k.safety)) }
                else if c.bytes < 20_000_000 { _ = walk(c, 1) }
            }
            left -= found[top...].reduce(0) { $0 + $1.bytes }
            out += found
            if left > 0 { out.append(.init(path: r.path, title: found.isEmpty ? "Settings and data" : "Everything else", why: "Settings, sign-ins and your own data. Kept unless you uninstall the app.", bytes: left, safety: .review, canPick: false)) }
        }
        return out.sorted { ($0.canPick ? 0 : 1, $0.safety, -$0.bytes) < ($1.canPick ? 0 : 1, $1.safety, -$1.bytes) }
    }
}
