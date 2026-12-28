import AppKit
import CoreServices
import Foundation

public struct AppInfo: Identifiable {
    public struct Related: Identifiable {
        public var id: String { path }
        public let path: String
        public let bytes: Int64
        public let isUserData: Bool     // settings and documents, as opposed to caches and logs
    }
    public var id: String { path }
    public let path: String
    public let name: String
    public let bundleID: String
    public let version: String
    public let bytes: Int64
    public let lastUsed: Date?
    public let fromAppStore: Bool
    public let isRunning: Bool
    public let related: [Related]
    public let parts: [AppPart]
    /// Parts the app can make or download again by itself.
    public var cleanable: [AppPart] { parts.filter { $0.canPick && $0.safety != .review } }
    public var relatedBytes: Int64 { parts.reduce(0) { $0 + $1.bytes } }
    public var total: Int64 { bytes + relatedBytes }
    public init(path: String, name: String, bundleID: String, version: String, bytes: Int64, lastUsed: Date?, fromAppStore: Bool, isRunning: Bool, related: [Related], parts: [AppPart]) {
        self.path = path; self.name = name; self.bundleID = bundleID; self.version = version; self.bytes = bytes; self.lastUsed = lastUsed
        self.fromAppStore = fromAppStore; self.isRunning = isRunning; self.related = related; self.parts = parts
    }
}

public enum Apps {
    public static func bundles(in folders: [String]) -> [(path: String, id: String)] {
        var out: [(String, String)] = []
        for folder in folders {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] {
                let p = folder + "/" + name
                if name.hasSuffix(".app") { if let id = Bundle(path: p)?.bundleIdentifier { out.append((p, id)) } }
                else if !name.hasPrefix("."), let sub = try? FileManager.default.contentsOfDirectory(atPath: p) {
                    for s in sub where s.hasSuffix(".app") { if let id = Bundle(path: p + "/" + s)?.bundleIdentifier { out.append((p + "/" + s, id)) } }
                }
            }
        }
        return out
    }

    public static func scan(folders: [String], home: String, index: DiskIndex, running: RunningApps) -> [AppInfo] {
        let found = bundles(in: folders).filter { !$0.id.lowercased().hasPrefix("com.apple.") }
        return found.map { app in
            let info = Bundle(path: app.path)?.infoDictionary ?? [:]
            let name = ((app.path as NSString).lastPathComponent as NSString).deletingPathExtension
            var used: Date?
            if let item = MDItemCreate(nil, app.path as CFString) { used = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date }
            let related = related(app.id, name, others: found.map { $0.id }, home: home, index: index)
            return AppInfo(path: app.path, name: name, bundleID: app.id, version: info["CFBundleShortVersionString"] as? String ?? "",
                           bytes: DiskIndex.scan(app.path).root.bytes, lastUsed: used,
                           fromAppStore: FileManager.default.fileExists(atPath: app.path + "/Contents/_MASReceipt/receipt"),
                           isRunning: running.ids[app.id.lowercased()] != nil,
                           related: related, parts: AppData.parts(of: related, bundleID: app.id, index: index))
        }.sorted { $0.total > $1.total }
    }

    static func related(_ id: String, _ name: String, others: [String], home: String, index: DiskIndex) -> [AppInfo.Related] {
        let lib = home + "/Library", wanted = id.lowercased()
        let places: [(String, Bool)] = [("Application Support", true), ("Caches", false), ("Logs", false), ("Containers", true), ("HTTPStorages", true),
                                        ("WebKit", true), ("Saved Application State", false)]
        var out: [AppInfo.Related] = []
        for (folder, user) in places {
            for child in index.node(at: lib + "/" + folder)?.children ?? [] {
                let c = child.name.lowercased().replacingOccurrences(of: ".savedstate", with: "")
                // Exact identifier or exact app name only. A near match could belong to another app.
                let helper = c.hasPrefix(wanted + ".") && !others.contains { $0.lowercased() == c || c.hasPrefix($0.lowercased() + ".") && $0.count > id.count }
                if c == wanted || helper || (c == name.lowercased() && folder != "Containers") {
                    out.append(.init(path: child.path, bytes: child.bytes, isUserData: user))
                }
            }
        }
        for a in AppData.aliases where a.id == wanted || a.id == name.lowercased() {
            if let n = index.node(at: lib + "/Application Support/" + a.folder), !out.contains(where: { $0.path == n.path }) { out.append(.init(path: n.path, bytes: n.bytes, isUserData: true)) }
        }
        let pref = "\(lib)/Preferences/\(id).plist"
        if let f = Fingerprint(pref) { out.append(.init(path: pref, bytes: f.size, isUserData: true)) }
        return out.sorted { $0.bytes > $1.bytes }
    }
}

public struct StartupItem: Identifiable {
    public enum Advice: Int, Sendable { case leftover, choice, keep }
    public var id: String { file }
    public let file: String
    public let label: String
    public let program: String
    public let forAllUsers: Bool
    public let runsAtLogin: Bool
    public let broken: Bool
    /// A name people know, such as the app it belongs to.
    public let title: String
    /// The app it belongs to, for its icon.
    public let app: String?
    public let advice: Advice
    public let why: String
    /// The company or person whose signature is on the program.
    public let signer: String?
}

public enum Startup {
    static let interpreters: Set<String> = ["sh", "bash", "zsh", "python", "python3", "node", "ruby", "perl", "osascript", "env", "bun", "deno"]
    static let vendors: [(prefix: String, name: String)] = [("com.adobe", "Adobe"), ("com.google", "Google"), ("com.microsoft", "Microsoft"), ("com.docker", "Docker"), ("us.zoom", "Zoom"),
        ("com.dropbox", "Dropbox"), ("com.spotify", "Spotify"), ("com.valvesoftware", "Steam"), ("com.logi", "Logitech"), ("org.virtualbox", "VirtualBox"), ("com.parallels", "Parallels"),
        ("com.tailscale", "Tailscale"), ("io.tailscale", "Tailscale"), ("com.oracle", "Java"), ("com.nordvpn", "NordVPN"), ("com.expressvpn", "ExpressVPN"), ("org.pqrs", "Karabiner"), ("com.bjango", "iStat Menus")]

    /// Reads the startup files. `apps` are the installed apps, used to say what each item belongs to.
    public static func scan(home: String, system: Bool = true, apps: [(path: String, id: String)] = []) -> [StartupItem] {
        let fm = FileManager.default
        var out: [StartupItem] = []
        for (dir, all) in [("\(home)/Library/LaunchAgents", false)] + (system ? [("/Library/LaunchAgents", true), ("/Library/LaunchDaemons", true)] : []) {
            for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where name.hasSuffix(".plist") {
                let file = dir + "/" + name
                guard let d = NSDictionary(contentsOfFile: file) else { continue }
                let args = d["ProgramArguments"] as? [String] ?? [], program = d["Program"] as? String ?? args.first ?? "", label = d["Label"] as? String ?? name
                let runner = interpreters.contains((program as NSString).lastPathComponent)
                let script = runner ? args.dropFirst().first { $0.hasPrefix("/") } : nil
                // A disk that is not connected right now is not the same as a missing program.
                func gone(_ p: String) -> Bool { p.hasPrefix("/") && !p.hasPrefix("/Volumes/") && !fm.fileExists(atPath: p) }
                // A folder that can't be opened looks missing too, so its parent has to be readable.
                func surely(_ p: String) -> Bool {
                    guard gone(p) else { return false }
                    var up = (p as NSString).deletingLastPathComponent
                    while up.count > 1, !fm.fileExists(atPath: up) { up = (up as NSString).deletingLastPathComponent }
                    return fm.isReadableFile(atPath: up) && fm.isExecutableFile(atPath: up)
                }
                let missing = surely(program) || (script.map(surely) ?? false)
                let j = judge(label: label, program: program, script: script, home: home, forAll: all, missing: missing,
                              ids: (d["AssociatedBundleIdentifiers"] as? [String]) ?? (d["AssociatedBundleIdentifiers"] as? String).map { [$0] } ?? [], apps: apps)
                out.append(StartupItem(file: file, label: label, program: script ?? program, forAllUsers: all, runsAtLogin: d["RunAtLoad"] as? Bool ?? (d["KeepAlive"] != nil), broken: missing,
                                       title: j.title, app: j.app, advice: j.advice, why: j.why, signer: missing ? nil : Signer.of(script ?? program)))
            }
        }
        return out.sorted { ($0.advice.rawValue, $0.forAllUsers ? 1 : 0, $0.title.lowercased(), $0.label) < ($1.advice.rawValue, $1.forAllUsers ? 1 : 0, $1.title.lowercased(), $1.label) }
    }

    static func judge(label: String, program: String, script: String?, home: String, forAll: Bool, missing: Bool, ids: [String],
                      apps: [(path: String, id: String)]) -> (title: String, app: String?, advice: StartupItem.Advice, why: String) {
        let l = label.lowercased(), run = script ?? program
        var app: String?
        if let r = run.range(of: ".app/") { let p = String(run[..<r.lowerBound]) + ".app"; if FileManager.default.fileExists(atPath: p) { app = p } }
        let wanted = ids.map { $0.lowercased() }
        app = app ?? apps.first { wanted.contains($0.id.lowercased()) }?.path ?? apps.first { l == $0.id.lowercased() || l.hasPrefix($0.id.lowercased() + ".") }?.path
        let maker = vendors.first { l.hasPrefix($0.prefix) }, vendor = maker?.name
        let named = app
        // Without an exact match, another app from the same maker still gives a familiar icon.
        app = app ?? maker.flatMap { v in (apps.first { $0.id.lowercased() == v.prefix + ".chrome" } ?? apps.first { $0.id.lowercased().hasPrefix(v.prefix + ".") })?.path }
        let appName = named.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }
        let mine = run.hasPrefix(home + "/") && named == nil && vendor == nil
        let title = appName ?? vendor ?? (mine ? (run as NSString).lastPathComponent : label)
        if missing {
            return (title, app, .leftover, forAll ? "The program it starts is gone, so it does nothing. Removing it needs an administrator, so Purify leaves it alone."
                                                  : "The program it starts is gone, so it does nothing. Safe to remove.")
        }
        if l.hasPrefix("homebrew.mxcl.") { return (String(label.dropFirst(14)), nil, .choice, "A background service you started with Homebrew. Keep it if your projects use it.") }
        if ["update", "keystone", "upgrade"].contains(where: l.contains) {
            let whose = vendor ?? appName.flatMap { $0.lowercased().contains("updat") ? nil : $0 }
            return (whose.map { $0 + " updater" } ?? title, app, .choice, "Keeps \(whose.map { "\($0) software" } ?? "its app") up to date. If you turn it off, install updates yourself.")
        }
        if mine { return (title, nil, .keep, "Runs a program from your home folder, probably one you or a tool set up. Keep it unless you know you're done with it.") }
        if let n = appName { return (title, app, forAll ? .keep : .choice, forAll ? "Part of \(n). Some of its features stop working without it." : "Lets \(n) work in the background. \(n) still opens without it.") }
        if let v = vendor { return (title, app, .keep, "Part of \(v) software. Keep it while you use anything from \(v).") }
        return (title, nil, .keep, "Runs \((run as NSString).lastPathComponent). No installed app claims it, so keep it unless you know what it is.")
    }
}

public struct HealthCheck: Identifiable, Sendable {
    public var id: String { title }
    public let title: String
    public let ok: Bool?
    public let detail: String
    public let settings: String
}

public enum Health {
    static func run(_ tool: String, _ args: [String]) -> String {
        if Edition.store { return "" }
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: tool); p.arguments = args; p.standardOutput = pipe; p.standardError = pipe; p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let d = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return String(decoding: d, as: UTF8.self).lowercased()
    }
    static func verdict(_ s: String, on: String, off: String) -> Bool? { s.contains(on) ? true : s.contains(off) ? false : nil }

    /// Reads four macOS settings. Changes none of them.
    public static func scan() -> [HealthCheck] {
        let pane = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
        return [
            .init(title: "FileVault", ok: verdict(run("/usr/bin/fdesetup", ["status"]), on: "filevault is on", off: "filevault is off"), detail: "Encrypts the disk if the Mac is lost", settings: pane + "?FileVault"),
            .init(title: "Firewall", ok: verdict(run("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getglobalstate"]), on: "enabled", off: "disabled"), detail: "Blocks unwanted incoming connections", settings: "x-apple.systempreferences:com.apple.Network-Settings.extension?Firewall"),
            .init(title: "Gatekeeper", ok: verdict(run("/usr/sbin/spctl", ["--status"]), on: "assessments enabled", off: "assessments disabled"), detail: "Checks apps before they first open", settings: pane),
            .init(title: "System protection", ok: verdict(run("/usr/bin/csrutil", ["status"]), on: "status: enabled", off: "status: disabled"), detail: "Keeps macOS files from being changed", settings: pane),
        ]
    }
}

public struct DiskSpace: Sendable {
    public let total: Int64, free: Int64, reclaimable: Int64
    public var used: Int64 { total - free }
    public static func now(_ path: String = Edition.home) -> DiskSpace {
        // Pictures of the app show a made-up disk: "total,free" in bytes, only together with a sample home.
        let e = ProcessInfo.processInfo.environment
        if e["PURIFY_HOME"] != nil, let d = e["PURIFY_DISK"]?.split(separator: ",").compactMap({ Int64($0) }), d.count == 2 { return DiskSpace(total: d[0], free: d[1], reclaimable: 0) }
        let v = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        let free = Int64(v?.volumeAvailableCapacity ?? 0)
        return DiskSpace(total: Int64(v?.volumeTotalCapacity ?? 1), free: free, reclaimable: max(0, (v?.volumeAvailableCapacityForImportantUsage ?? 0) - free))
    }
}
