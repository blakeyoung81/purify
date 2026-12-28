import AppKit
import Foundation

/// How much it costs you if a thing is removed.
public enum Safety: Int, Comparable, CaseIterable, Codable, Sendable {
    case rebuilds      // the app recreates it by itself
    case downloads     // comes back, but needs a download or a slow rebuild
    case review        // might be yours, or can't be recreated
    public static func < (a: Safety, b: Safety) -> Bool { a.rawValue < b.rawValue }
}

public struct JunkItem: Identifiable {
    public var id: String { path }
    public let path: String
    public let title: String
    public let bytes: Int64
    public let safety: Safety
    public let why: String
    /// Set when the owning app is open; clearing a live cache can crash it.
    public let runningApp: String?
    public var suggested: Bool { safety == .rebuilds && runningApp == nil }
}

public struct JunkGroup: Identifiable {
    public let id: String
    public let title: String
    public let symbol: String
    public let detail: String
    public let items: [JunkItem]
    public var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    public init(id: String, title: String, symbol: String, detail: String, items: [JunkItem]) {
        self.id = id; self.title = title; self.symbol = symbol; self.detail = detail; self.items = items
    }
}

public struct RunningApps {
    public let ids: [String: String]   // lowercase bundle id or app name -> name
    public let tools: Set<String>      // command line tools, such as Claude Code
    public init(ids: [String: String], tools: Set<String> = []) { self.ids = ids; self.tools = tools }
    public static func current() -> RunningApps {
        var d: [String: String] = [:]
        for a in NSWorkspace.shared.runningApplications { if let b = a.bundleIdentifier { d[b.lowercased()] = a.localizedName ?? b }
            // Some apps name their folder after themselves, such as Logs/Claude.
            if a.activationPolicy == .regular, let n = a.localizedName { d[n.lowercased()] = n }
        }
        return RunningApps(ids: d, tools: Processes.tools())
    }
    /// The open app that is using this path, if any. Checked again right before removal.
    public func using(_ path: String) -> String? {
        if path.hasSuffix(".app"), let id = Bundle(path: path)?.bundleIdentifier { return ids[id.lowercased()] }
        if path.hasSuffix("/Caches/Google/Chrome") { return ids["com.google.chrome"] }
        if path.contains("/Library/Developer/Xcode/DerivedData") { return ids["com.apple.dt.xcode"] }
        // Conversations are checked by when they were last used, because one can be old while the tool is open.
        for (folder, tool) in [("/.claude/", "Claude Code"), ("/.codex/", "Codex"), ("/.gemini/", "Antigravity"), ("/.ollama/", "Ollama"), ("/.lmstudio/", "LM Studio"), ("/opencode", "opencode")]
            where tools.contains(tool) && path.contains(folder) && !["/projects/", "sessions/", "/brain/", "/conversations/"].contains(where: path.contains) { return tool }
        guard path.contains("/Library/") || path.contains("/.cache/") else { return nil }
        // Anything inside an app's own folder belongs to that app, however deep it is.
        if let inside = path.components(separatedBy: "/Library/").dropFirst().first {
            let p = inside.split(separator: "/").map(String.init)
            if p.count > 1, ["Application Support", "Containers", "Caches", "Logs", "HTTPStorages", "WebKit"].contains(p[0]) {
                let rest = p.dropFirst().joined(separator: "/") + "/"
                for a in AppData.aliases where p[0] == "Application Support" && rest.hasPrefix(a.folder + "/") { if let n = ids[a.id] { return n } }
                // A maker's folder, such as Google, is in use while any of its apps inside is.
                for a in AppData.aliases where p[0] == "Application Support" && (a.folder + "/").hasPrefix(rest) { if let n = ids[a.id] { return n } }
                if let n = owner(of: p[1]) { return n }
            }
        }
        return owner(of: ((path as NSString).lastPathComponent as NSString).replacingOccurrences(of: ".savedState", with: ""))
    }
    func owner(of folder: String) -> String? {
        let f = folder.lowercased()
        if let exact = ids[f] { return exact }
        // "com.vendor.App.helper" belongs to a running com.vendor.App.
        return ids.first { f.hasPrefix($0.key + ".") }?.value
    }
}

public struct JunkScanner {
    let home: String
    let index: DiskIndex
    let running: RunningApps
    let installed: Set<String>
    static let minimum: Int64 = 1_000_000

    public init(home: String, index: DiskIndex, running: RunningApps, installedBundleIDs: Set<String>) {
        self.home = home; self.index = index; self.running = running
        installed = Set(installedBundleIDs.map { $0.lowercased() })
    }

    private struct Known { let title: String; let safety: Safety; let why: String }

    /// Folders with a meaning the name alone does not give away.
    private static let known: [String: Known] = [
        "uv": .init(title: "uv packages", safety: .downloads, why: "Python packages. uv downloads them again when a project needs them."),
        "pip": .init(title: "pip packages", safety: .downloads, why: "Python packages. pip downloads them again when needed."),
        "homebrew": .init(title: "Homebrew downloads", safety: .downloads, why: "Installer downloads for tools you already have."),
        "cocoapods": .init(title: "CocoaPods", safety: .downloads, why: "Library sources. The next pod install downloads them again."),
        "org.swift.swiftpm": .init(title: "Swift packages", safety: .downloads, why: "Package checkouts. Xcode downloads them again."),
        "huggingface": .init(title: "Hugging Face models", safety: .downloads, why: "AI models. Large downloads, and scripts that run offline stop working until they return."),
        "torch": .init(title: "PyTorch models", safety: .downloads, why: "Model weights that download again on next use."),
        "whisper": .init(title: "Whisper models", safety: .downloads, why: "Speech models that download again on next use."),
        "codex-runtimes": .init(title: "Codex runtimes", safety: .downloads, why: "Tool runtimes Codex downloads again when it starts."),
        "ms-playwright": .init(title: "Playwright browsers", safety: .downloads, why: "Test browsers. Needs playwright install to come back."),
        "puppeteer": .init(title: "Puppeteer browsers", safety: .downloads, why: "Test browsers that need a download to come back."),
        "selenium": .init(title: "Selenium drivers", safety: .downloads, why: "Browser drivers that download again."),
        "node-gyp": .init(title: "Node build headers", safety: .downloads, why: "Downloaded again on the next native build."),
        "deno": .init(title: "Deno modules", safety: .downloads, why: "Modules Deno downloads again."),
        "yarn": .init(title: "Yarn packages", safety: .downloads, why: "Packages Yarn downloads again."),
        "pnpm": .init(title: "pnpm packages", safety: .downloads, why: "Packages pnpm downloads again."),
        "go-build": .init(title: "Go build cache", safety: .rebuilds, why: "Compiled pieces Go makes again."),
        "arduino": .init(title: "Arduino builds", safety: .rebuilds, why: "Compiled sketches the Arduino IDE makes again."),
        "cycles": .init(title: "Blender render kernels", safety: .rebuilds, why: "Blender compiles these again. The first render afterwards starts slowly."),
    ]

    private static let browsers: [(folder: String, name: String, id: String)] = [
        ("Google/Chrome", "Chrome", "com.google.chrome"), 
        ("Firefox", "Firefox", "org.mozilla.firefox"), ("Mozilla", "Firefox", "org.mozilla.firefox"),
        ("Microsoft Edge", "Edge", "com.microsoft.edgemac"), ("BraveSoftware", "Brave", "com.brave.browser"),
        ("company.thebrowser.Browser", "Arc", "company.thebrowser.browser"),
    ]

    public func scan() -> [JunkGroup] {
        [browserGroup(), appCaches(), developer(), logs(), installers(), backups(), leftovers(), trash()]
            .filter { !$0.items.isEmpty }
    }

    private func item(_ path: String, _ title: String, _ safety: Safety, _ why: String, owner: String? = nil) -> JunkItem? {
        guard let n = index.node(at: path), n.bytes >= Self.minimum else { return nil }
        return JunkItem(path: path, title: title, bytes: n.bytes, safety: safety, why: why,
                        runningApp: owner.flatMap { running.owner(of: $0) })
    }
    private func group(_ id: String, _ title: String, _ symbol: String, _ detail: String, _ items: [JunkItem?]) -> JunkGroup {
        JunkGroup(id: id, title: title, symbol: symbol, detail: detail, items: items.compactMap { $0 }.sorted { $0.bytes > $1.bytes })
    }

    private func browserGroup() -> JunkGroup {
        group("browsers", "Browser caches", "globe", "Saved copies of web pages. Bookmarks, passwords and sign-ins live elsewhere and are not touched.",
              Self.browsers.map { b in item("\(home)/Library/Caches/\(b.folder)", b.name, .rebuilds, "Pages load a little slower the first time.", owner: b.id) })
    }

    private func appCaches() -> JunkGroup {
        let browserFolders = Set(Self.browsers.map { $0.folder })
        var out: [JunkItem?] = []
        for base in ["\(home)/Library/Caches", "\(home)/.cache"] {
            guard let node = index.node(at: base) else { continue }
            for child in node.children where child.bytes >= Self.minimum {
                let name = child.name, path = base + "/" + name
                if browserFolders.contains(name) { continue }
                if name == "Google" {   // Chrome is listed under browsers; show the rest separately.
                    for sub in child.children where sub.name != "Chrome" {
                        out.append(item(path + "/" + sub.name, "Google " + sub.name, .rebuilds, "Google's app recreates it.", owner: "com.google." + sub.name))
                    }
                    continue
                }
                // macOS manages its own caches, and iCloud keeps files in transit in CloudKit.
                if Guard.isSystemOwned(name) || AITools.cacheFolders.contains(name) { continue }
                if let k = Self.known[name.lowercased()] {
                    out.append(item(path, k.title, k.safety, k.why, owner: name)); continue
                }
                if name.split(separator: ".").count >= 3 {
                    out.append(item(path, appName(name), .rebuilds, "The app recreates it when it next runs.", owner: name))
                } else {
                    out.append(item(path, name, .review, "No installed app claims this folder. It may belong to one of your own scripts or projects.", owner: name))
                }
            }
        }
        return group("caches", "App caches", "square.stack.3d.up", "Working copies apps keep to run faster.", out)
    }

    private func appName(_ bundleID: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return url.deletingPathExtension().lastPathComponent
        }
        return bundleID
    }

    private func developer() -> JunkGroup {
        let dev = "\(home)/Library/Developer"
        return group("developer", "Developer files", "hammer", "Build output and package stores.", [
            item("\(dev)/Xcode/DerivedData", "Xcode build output", .rebuilds, "Xcode rebuilds it. The next build of each project is slower.", owner: "com.apple.dt.Xcode"),
            item("\(dev)/Xcode/iOS DeviceSupport", "iPhone debugging files", .downloads, "Copied from the phone again when you connect it.", owner: "com.apple.dt.Xcode"),
            item("\(dev)/Xcode/Archives", "Xcode archives", .review, "Past app releases. Without them, crash reports for those versions can't be read."),
            item("\(home)/.npm/_cacache", "npm packages", .downloads, "npm downloads them again."),
            item("\(home)/.gradle/caches", "Gradle packages", .downloads, "Gradle downloads them again on the next Android build."),
            item("\(home)/.cargo/registry", "Cargo packages", .downloads, "Cargo downloads them again."),
        ])
    }

    private func logs() -> JunkGroup {
        let node = index.node(at: "\(home)/Library/Logs")
        return group("logs", "Logs", "doc.plaintext", "Diaries that apps write for troubleshooting.",
                     (node?.children ?? []).filter { !Guard.isSystemOwned($0.name) }.map {
                         item($0.path, appName($0.name), .rebuilds, "Only useful if you are reporting a problem with the app.", owner: $0.name)
                     })
    }

    private func installers() -> JunkGroup {
        let kinds: Set<String> = ["dmg", "pkg", "iso", "xip", "mpkg"]
        let prefix = "\(home)/Downloads/"
        let found = index.files.filter { kinds.contains($0.ext) && !$0.cloudOnly && $0.path.hasPrefix(prefix) }
        return group("installers", "Installers in Downloads", "shippingbox", "Disk images and installer packages.", found.map {
            JunkItem(path: $0.path, title: $0.name, bytes: $0.bytes, safety: .review,
                     why: "Not needed after installing. Check that you no longer need it, or can download it again.", runningApp: nil)
        })
    }

    private func backups() -> JunkGroup {
        let node = index.node(at: "\(home)/Library/Application Support/MobileSync/Backup")
        return group("backups", "iPhone and iPad backups", "iphone", "Local device backups.", (node?.children ?? []).map {
            let info = NSDictionary(contentsOfFile: $0.path + "/Info.plist"), name = info?["Device Name"] as? String ?? "Backup \($0.name.prefix(8))"
            let when = (info?["Last Backup Date"] as? Date).map { ", made \($0.formatted(date: .abbreviated, time: .omitted))" } ?? ""
            return item($0.path, name, .review, "\(info?["Product Name"] as? String ?? "Device backup")\(when). This may be your only backup of it.")
        })
    }

    private func leftovers() -> JunkGroup {
        guard !installed.isEmpty else { return group("leftovers", "", "", "", []) }
        var out: [JunkItem?] = []
        for folder in ["Application Support", "Containers", "HTTPStorages", "WebKit", "Saved Application State"] {
            for child in index.node(at: "\(home)/Library/\(folder)")?.children ?? [] {
                let id = child.name.lowercased().replacingOccurrences(of: ".savedstate", with: "")
                guard id.split(separator: ".").count >= 3, !Guard.isSystemOwned(id), !isInstalled(id) else { continue }
                out.append(item(child.path, child.name, .review, "No app with this identifier is installed. It can hold settings or documents from the old app."))
            }
        }
        return group("leftovers", "Left by removed apps", "puzzlepiece", "Folders whose app is no longer on this Mac.", out)
    }

    /// Generous on purpose: a sibling from the same vendor and product counts as installed.
    private func isInstalled(_ id: String) -> Bool {
        if installed.contains(id) || running.ids[id] != nil { return true }
        let stem = id.split(separator: ".").prefix(3).joined(separator: ".")
        return installed.contains { $0 == stem || $0.hasPrefix(stem + ".") || id.hasPrefix($0 + ".") }
            || NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil
    }

    private func trash() -> JunkGroup {
        let n = index.node(at: "\(home)/.Trash")
        let bytes = n?.bytes ?? 0
        return JunkGroup(id: "trash", title: "Already in the Trash", symbol: "trash",
                         detail: "These files still take up space until you empty the Trash in Finder.",
                         items: bytes < Self.minimum ? [] : [JunkItem(path: "\(home)/.Trash", title: "Trash", bytes: bytes, safety: .review,
                                                                    why: "Emptying it is permanent, so Purify leaves that to you in Finder.", runningApp: nil)])
    }
}
