import Foundation

/// Small repairs that macOS already knows how to do. Each says when it helps, because none of them is worth doing every week.
public struct Chore: Identifiable, Sendable {
    public let id: String, title: String, symbol: String, when: String, after: String
    /// Needs your password, which macOS asks for in its own window.
    public let admin: Bool
    let command: String
}

public enum Upkeep {
    static let register = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
    public static let chores: [Chore] = [
        .init(id: "disk", title: "Check the disk", symbol: "stethoscope", when: "Files go missing or the Mac freezes. Only looks, changes nothing.", after: "", admin: false, command: "/usr/sbin/diskutil verifyVolume /"),
        .init(id: "dns", title: "Forget website addresses", symbol: "network", when: "A website won't open here but works on your phone.", after: "Addresses are looked up again as you browse.", admin: true, command: "/usr/bin/dscacheutil -flushcache; /usr/bin/killall -HUP mDNSResponder"),
        .init(id: "openwith", title: "Tidy the Open With menu", symbol: "contextualmenu.and.cursorarrow", when: "Apps show up twice, or old ones linger.", after: "The menu may take a minute to fill again.", admin: false, command: "\(register) -gc && \(register) -r -apps user,local,system"),
        .init(id: "previews", title: "Refresh previews", symbol: "eye", when: "Thumbnails or Quick Look show the wrong picture.", after: "Previews are made again as you look at files.", admin: false, command: "/usr/bin/qlmanage -r && /usr/bin/qlmanage -r cache"),
        .init(id: "spotlight", title: "Rebuild search", symbol: "magnifyingglass", when: "Spotlight misses files you know exist.", after: "Search is incomplete for an hour or more, and the Mac may run warm.", admin: true, command: "/usr/bin/mdutil -E /"),
        .init(id: "access", title: "Repair access to your files", symbol: "key", when: "macOS keeps asking for a password for your own files.", after: "Restart afterwards.", admin: true, command: "/usr/sbin/diskutil resetUserPermissions / \(getuid())"),
        .init(id: "snapshots", title: "Shrink Time Machine's local copies", symbol: "clock.arrow.circlepath", when: "You deleted a lot and free space didn't grow.", after: "Older versions from the last day can no longer be restored from this Mac. Your backup disk keeps its own.", admin: true, command: "/usr/bin/tmutil thinlocalsnapshots / 100000000000 4"),
        .init(id: "memory", title: "Empty unused memory", symbol: "memorychip", when: "Rarely needed. macOS does this by itself, so quitting a big app helps more.", after: "The next few things you open may take a moment longer.", admin: true, command: "/usr/sbin/purge"),
    ]
    public enum Outcome: Sendable, Equatable { case done, stopped, failed(String) }

    /// Runs one repair. With an administrator task, macOS shows its own password window. Purify never sees the password.
    public static func run(_ c: Chore) -> Outcome { c.admin ? asAdmin(c.command, why: c.title) : plain(c.command) }

    static func plain(_ command: String) -> Outcome { finish(process("/bin/sh", ["-c", command])) }
    static func asAdmin(_ command: String, why: String) -> Outcome {
        #if STORE
        return .stopped
        #else
        let q = { (s: String) in s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
        let r = process("/usr/bin/osascript", ["-e", "do shell script \"\(q(command))\" with prompt \"Purify wants to do this: \(q(why)).\" with administrator privileges"])
        return r.text.contains("-128") ? .stopped : finish(r)
        #endif
    }
    private static func finish(_ r: (code: Int32, text: String)) -> Outcome {
        r.code == 0 ? .done : .failed(r.text.split(separator: "\n").last.map(String.init) ?? "macOS gave no reason.")
    }
    static func process(_ tool: String, _ args: [String]) -> (code: Int32, text: String) {
        if Edition.store { return (-1, "") }
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: tool); p.arguments = args; p.standardOutput = pipe; p.standardError = pipe; p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return (-1, error.localizedDescription) }
        let d = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return (p.terminationStatus, String(decoding: d, as: UTF8.self))
    }
}

/// Measures the connection with the tool that comes with macOS, against Apple's servers.
public struct NetworkSpeed: Sendable {
    public let down: Double, up: Double, delay: Double?   // megabits a second, milliseconds
    /// Tries twice, because a connection that drops for a second ends Apple's test at once.
    public static func measure() -> NetworkSpeed? {
        for i in 0..<2 { if i > 0 { Thread.sleep(forTimeInterval: 3) }; if let r = read(Data(Upkeep.process("/usr/bin/networkQuality", ["-c", "-M", "20"]).text.utf8)) { return r } }
        return nil
    }
    static func read(_ d: Data) -> NetworkSpeed? {
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let a = (j["dl_throughput"] as? NSNumber)?.doubleValue, let b = (j["ul_throughput"] as? NSNumber)?.doubleValue, a > 0 else { return nil }
        return NetworkSpeed(down: a / 1_000_000, up: b / 1_000_000, delay: (j["base_rtt"] as? NSNumber)?.doubleValue)
    }
}

/// What browsers remember about you. Passwords and bookmarks are never listed.
public struct Trace: Identifiable, Sendable {
    public enum Kind: String, Sendable, CaseIterable { case history = "Browsing history", cookies = "Cookies", tabs = "Tabs from last time" }
    public var id: String { path }
    public let browser: String, app: String?, profile: String, kind: Kind, path: String, also: [AppPart], bytes: Int64
    public var why: String {
        switch kind {
        case .history: "The pages you visited. Address suggestions start fresh."
        case .cookies: "Keeps you signed in. Without them you sign in to websites again."
        case .tabs: "The tabs and windows that reopen after a restart."
        }
    }
}
public enum Traces {
    static let chromium: [(folder: String, name: String, id: String)] = [("Google/Chrome", "Chrome", "com.google.chrome"), ("BraveSoftware/Brave-Browser", "Brave", "com.brave.browser"), ("Microsoft Edge", "Edge", "com.microsoft.edgemac"),
        ("Arc/User Data", "Arc", "company.thebrowser.browser"), ("Vivaldi", "Vivaldi", "com.vivaldi.vivaldi"), ("Chromium", "Chromium", "org.chromium.chromium"), ("Dia/User Data", "Dia", "company.thebrowser.dia")]

    public static func scan(home: String, apps: [(path: String, id: String)]) -> [Trace] {
        let fm = FileManager.default, support = home + "/Library/Application Support/"
        var out: [Trace] = []
        func add(_ browser: String, _ id: String, _ profile: String, _ dir: String, _ kind: Trace.Kind, _ names: [String]) {
            let there = names.compactMap { n in Fingerprint(dir + "/" + n).map { _ in AppPart(path: dir + "/" + n, title: kind.rawValue, why: "", bytes: DiskIndex.exists(dir + "/" + n), safety: .review) } }
            guard let first = there.first else { return }
            out.append(Trace(browser: browser, app: apps.first { $0.id.lowercased() == id }?.path, profile: profile, kind: kind, path: first.path, also: Array(there.dropFirst()), bytes: there.reduce(0) { $0 + $1.bytes }))
        }
        for b in chromium {
            let root = support + b.folder
            // The names people gave their profiles.
            let state = (try? Data(contentsOf: URL(fileURLWithPath: root + "/Local State"))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let people = (state?["profile"] as? [String: Any])?["info_cache"] as? [String: [String: Any]] ?? [:]
            for p in ((try? fm.contentsOfDirectory(atPath: root)) ?? []).filter({ $0 == "Default" || $0.hasPrefix("Profile ") }).sorted() {
                let d = root + "/" + p, q = (people[p]?["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? p
                add(b.name, b.id, q, d, .history, ["History", "History-journal", "Visited Links", "Top Sites", "Top Sites-journal"])
                let c = fm.fileExists(atPath: d + "/Network/Cookies") ? d + "/Network" : d
                add(b.name, b.id, q, c, .cookies, ["Cookies", "Cookies-journal"])
                add(b.name, b.id, q, d, .tabs, ["Sessions", "Sessions_Encrypted"])
            }
        }
        // Firefox keeps bookmarks in the same file as its history, so its history has to be cleared in Firefox.
        for p in ((try? fm.contentsOfDirectory(atPath: support + "Firefox/Profiles")) ?? []).sorted() {
            let d = support + "Firefox/Profiles/" + p, n = p.split(separator: ".").last.map(String.init) ?? p
            add("Firefox", "org.mozilla.firefox", n, d, .cookies, ["cookies.sqlite", "cookies.sqlite-wal", "cookies.sqlite-shm"])
            add("Firefox", "org.mozilla.firefox", n, d, .tabs, ["sessionstore.jsonlz4", "sessionstore-backups"])
        }
        return out
    }
}
