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
    public var relatedBytes: Int64 { related.reduce(0) { $0 + $1.bytes } }
    public var total: Int64 { bytes + relatedBytes }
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
            return AppInfo(path: app.path, name: name, bundleID: app.id, version: info["CFBundleShortVersionString"] as? String ?? "",
                           bytes: DiskIndex.scan(app.path).root.bytes, lastUsed: used,
                           fromAppStore: FileManager.default.fileExists(atPath: app.path + "/Contents/_MASReceipt/receipt"),
                           isRunning: running.ids[app.id.lowercased()] != nil,
                           related: related(app.id, name, others: found.map { $0.id }, home: home, index: index))
        }.sorted { $0.total > $1.total }
    }

    static func related(_ id: String, _ name: String, others: [String], home: String, index: DiskIndex) -> [AppInfo.Related] {
        let lib = home + "/Library", wanted = id.lowercased()
        let places: [(String, Bool)] = [("Application Support", true), ("Caches", false), ("Logs", false), ("Containers", true), ("HTTPStorages", false),
                                        ("WebKit", false), ("Saved Application State", false)]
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
        let pref = "\(lib)/Preferences/\(id).plist"
        if let f = Fingerprint(pref) { out.append(.init(path: pref, bytes: f.size, isUserData: true)) }
        return out.sorted { $0.bytes > $1.bytes }
    }
}

public struct StartupItem: Identifiable {
    public var id: String { file }
    public let file: String
    public let label: String
    public let program: String
    public let forAllUsers: Bool
    public let runsAtLogin: Bool
    public let broken: Bool
}

public enum Startup {
    public static func scan(home: String, system: Bool = true) -> [StartupItem] {
        var out: [StartupItem] = []
        for (dir, all) in [("\(home)/Library/LaunchAgents", false)] + (system ? [("/Library/LaunchAgents", true), ("/Library/LaunchDaemons", true)] : []) {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where name.hasSuffix(".plist") {
                let file = dir + "/" + name
                guard let d = NSDictionary(contentsOfFile: file) else { continue }
                let program = d["Program"] as? String ?? (d["ProgramArguments"] as? [String])?.first ?? ""
                let missing = program.hasPrefix("/") && !FileManager.default.fileExists(atPath: program)
                out.append(StartupItem(file: file, label: d["Label"] as? String ?? name, program: program, forAllUsers: all,
                                       runsAtLogin: d["RunAtLoad"] as? Bool ?? (d["KeepAlive"] != nil), broken: missing))
            }
        }
        return out.sorted { ($0.broken ? 0 : 1, $0.forAllUsers ? 1 : 0, $0.label) < ($1.broken ? 0 : 1, $1.forAllUsers ? 1 : 0, $1.label) }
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
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: tool); p.arguments = args; p.standardOutput = pipe; p.standardError = pipe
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
    public static func now(_ path: String = NSHomeDirectory()) -> DiskSpace {
        let v = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        let free = Int64(v?.volumeAvailableCapacity ?? 0)
        return DiskSpace(total: Int64(v?.volumeTotalCapacity ?? 1), free: free, reclaimable: max(0, (v?.volumeAvailableCapacityForImportantUsage ?? 0) - free))
    }
}
