import AppKit
import CryptoKit
import Foundation
import Security

/// A newer version of an installed app.
public struct AppUpdate: Identifiable, Sendable {
    public enum From: Sendable { case appStore, maker, homebrew }
    public var id: String { app }
    public let app: String, name: String, bundleID: String, installed: String, latest: String, from: From
    /// The App Store page, or the maker's website.
    public let page: URL?
    /// A download Purify can install by itself, after checking it.
    public let download: URL?
    var sha256: String? = nil, signature: String? = nil
    public init(app: String, name: String, bundleID: String, installed: String, latest: String, from: From, page: URL?, download: URL?, sha256: String? = nil, signature: String? = nil) {
        self.app = app; self.name = name; self.bundleID = bundleID; self.installed = installed; self.latest = latest; self.from = from; self.page = page; self.download = download; self.sha256 = sha256; self.signature = signature
    }
}

/// Finds newer versions. This is one of the few parts of Purify that uses the network, and only when you ask.
public enum Updates {
    public struct Installed: Sendable { public let path: String, id: String, name: String, short: String, build: String, feed: URL?, key: String?, store: Bool }

    public static func installed(_ apps: [(path: String, id: String)]) -> [Installed] {
        // Shortcuts that Chrome and Google Drive make to web pages are not apps of their own.
        apps.filter { a in !["com.apple.", "com.google.chrome.app.", "com.google.drivefs.shortcuts", "local.purify."].contains { a.id.lowercased().hasPrefix($0) } }.compactMap { a in
            guard let i = info(a.path) else { return nil }
            let short = i["CFBundleShortVersionString"] as? String ?? "", build = i["CFBundleVersion"] as? String ?? ""
            guard !(short + build).isEmpty else { return nil }
            return Installed(path: a.path, id: a.id, name: ((a.path as NSString).lastPathComponent as NSString).deletingPathExtension, short: short.isEmpty ? build : short, build: build,
                             feed: (i["SUFeedURL"] as? String).flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }, key: i["SUPublicEDKey"] as? String,
                             store: FileManager.default.fileExists(atPath: a.path + "/Contents/_MASReceipt/receipt"))
        }
    }

    /// Read from the file each time. macOS remembers the first answer for a path, which would be the old version after an update.
    static func info(_ app: String) -> [String: Any]? { NSDictionary(contentsOfFile: app + "/Contents/Info.plist") as? [String: Any] ?? Bundle(path: app)?.infoDictionary }

    /// Compares versions number by number, so 1.10 is newer than 1.9.
    public static func newer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int] { s.split(whereSeparator: { !$0.isNumber }).map { Int($0) ?? 0 } }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) { let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0; if p != q { return p > q } }
        return false
    }

    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpAdditionalHeaders = ["User-Agent": "Purify"]; c.timeoutIntervalForRequest = 20; c.httpShouldSetCookies = false; c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()
    /// Tries again when the connection drops for a moment.
    static func get(_ u: URL) async throws -> Data {
        for wait in [1.5, 4] { do { return try await once(u) } catch let e as URLError where ![.badServerResponse, .cancelled].contains(e.code) { try await Task.sleep(for: .seconds(wait)) } }
        return try await once(u)
    }
    private static func once(_ u: URL) async throws -> Data {
        let (d, r) = try await session.data(from: u)
        guard (r as? HTTPURLResponse).map({ $0.statusCode == 200 }) ?? u.isFileURL else { throw URLError(.badServerResponse) }
        return d
    }

    public struct Answer: Sendable { public var updates: [AppUpdate] = [], checked = 0, unknown: [String] = [], failed = false }

    /// The App Store is asked about App Store apps, makers about their own app, and for the rest Homebrew's whole public list is read,
    /// which tells Homebrew nothing about what is installed here.
    public static func find(_ apps: [Installed], casks: URL = URL(string: "https://formulae.brew.sh/api/cask.json")!) async -> Answer {
        var out = Answer(), left: [Installed] = []
        await withTaskGroup(of: (Installed, AppUpdate?, Bool).self) { g in
            for a in apps where a.store || a.feed != nil {
                g.addTask { let r = a.store ? await store(a) : await feed(a); return (a, r.update, r.known) }
            }
            for await (a, u, known) in g { if let u { out.updates.append(u) }; if known { out.checked += 1 } else { left.append(a) } }
        }
        left += apps.filter { !$0.store && $0.feed == nil }
        let others = left.filter { !$0.store }
        if !others.isEmpty {
            if let d = try? await get(casks), let list = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] {
                let r = match(others, list); out.updates += r.updates; out.checked += others.count - r.unknown.count; out.unknown += r.unknown
            } else { out.failed = true; out.unknown += others.map(\.name) }
        }
        out.unknown += left.filter(\.store).map(\.name)
        out.updates.sort { $0.name.lowercased() < $1.name.lowercased() }; out.unknown.sort()
        return out
    }

    private static func store(_ a: Installed) async -> (update: AppUpdate?, known: Bool) {
        var c = URLComponents(string: "https://itunes.apple.com/lookup")!
        c.queryItems = [.init(name: "bundleId", value: a.id), .init(name: "entity", value: "macSoftware"), .init(name: "country", value: Locale.current.region?.identifier ?? "US")]
        guard let d = try? await get(c.url!), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let r = (j["results"] as? [[String: Any]])?.first, let v = r["version"] as? String else { return (nil, false) }
        guard newer(v, than: a.short) else { return (nil, true) }
        let page = (r["trackViewUrl"] as? String).flatMap { URL(string: $0.replacingOccurrences(of: "https://", with: "macappstore://")) }
        return (AppUpdate(app: a.path, name: a.name, bundleID: a.id, installed: a.short, latest: v, from: .appStore, page: page, download: nil), true)
    }

    private static func feed(_ a: Installed) async -> (update: AppUpdate?, known: Bool) {
        guard let f = a.feed, let d = try? await get(f) else { return (nil, false) }
        return read(d, for: a)
    }
    static func read(_ d: Data, for a: Installed) -> (update: AppUpdate?, known: Bool) {
        let p = Feed(); let x = XMLParser(data: d); x.delegate = p; x.shouldProcessNamespaces = false; x.parse()
        let os = ProcessInfo.processInfo.operatingSystemVersion, mine = "\(os.majorVersion).\(os.minorVersion)"
        // Test versions sit in a named channel, and are left out.
        let fits = p.items.filter { ["stable", "release", nil].contains($0["sparkle:channel"]) && $0["version"] != nil && !($0["sparkle:minimumSystemVersion"].map { newer($0, than: mine) } ?? false) }
        guard let best = fits.max(by: { newer($1["version"]!, than: $0["version"]!) }) else { return (nil, false) }
        let v = best["version"]!, shown = best["short"] ?? v
        guard newer(shown, than: a.short) || (!newer(a.short, than: shown) && newer(v, than: a.build.isEmpty ? a.short : a.build)) else { return (nil, true) }
        return (AppUpdate(app: a.path, name: a.name, bundleID: a.id, installed: a.short, latest: shown, from: .maker, page: best["link"].flatMap(URL.init(string:)),
                          download: best["url"].flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }, signature: best["signature"]), true)
    }
    private final class Feed: NSObject, XMLParserDelegate {
        var items: [[String: String]] = [], now: [String: String]?, text = ""
        func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
            text = ""
            if e == "item" { now = [:] }
            if e == "enclosure", now != nil, a["sparkle:deltaFrom"] == nil, now?["url"] == nil {
                now?["url"] = a["url"]; now?["signature"] = a["sparkle:edSignature"]
                if let v = a["sparkle:version"] { now?["version"] = v }; if let v = a["sparkle:shortVersionString"] { now?["short"] = v }
            }
        }
        func parser(_ p: XMLParser, foundCharacters s: String) { text += s }
        func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch e {
            case "item": if let n = now { items.append(n) }; now = nil
            case "sparkle:version": now?["version"] = t
            case "sparkle:shortVersionString": now?["short"] = t
            case "sparkle:minimumSystemVersion", "sparkle:channel", "link": if !t.isEmpty { now?[e] = t }
            default: break
            }
            text = ""
        }
    }

    static func match(_ apps: [Installed], _ list: [[String: Any]]) -> (updates: [AppUpdate], unknown: [String]) {
        var by: [String: [String: Any]] = [:], ids: [String: [String: Any]] = [:]
        for c in list {
            // Beta and older branches are written with an @, such as firefox@beta.
            guard let token = c["token"] as? String, !token.contains("@"), c["disabled"] as? Bool != true, let v = c["version"] as? String, v != "latest" else { continue }
            for a in c["artifacts"] as? [[String: Any]] ?? [] {
                // Apps that come as an installer are known by the program that has to quit first.
                for u in a["uninstall"] as? [[String: Any]] ?? [] { for q in (u["quit"] as? [String]) ?? (u["quit"] as? String).map({ [$0] }) ?? [] where !q.contains("*") && ids[q.lowercased()] == nil { ids[q.lowercased()] = c } }
                for n in a["app"] as? [Any] ?? [] { if let n = n as? String {
                let k = (n as NSString).lastPathComponent.lowercased()
                // Two different apps can share a name. The one that is named after the app is the likelier one.
                if by[k] == nil || token == (k as NSString).deletingPathExtension.replacingOccurrences(of: " ", with: "-") { by[k] = c }
            } } }
        }
        var out: [AppUpdate] = [], unknown: [String] = []
        for a in apps {
            guard let c = by[(a.path as NSString).lastPathComponent.lowercased()].flatMap({ names($0, a.id) == false ? nil : $0 }) ?? ids[a.id.lowercased()], let full = c["version"] as? String else { unknown.append(a.name); continue }
            let v = full.split(separator: ",").first.map(String.init) ?? full
            guard newer(v, than: a.short), newer(v, than: a.build) || a.build.split(separator: ".").count < 2 else { continue }
            var url: URL?
            #if arch(arm64)
            url = (c["url"] as? String).flatMap(URL.init(string:)).flatMap { $0.scheme == "https" && ["dmg", "zip"].contains($0.pathExtension.lowercased()) ? $0 : nil }
            #endif
            let sum = (c["sha256"] as? String).flatMap { $0.count == 64 ? $0 : nil }
            out.append(AppUpdate(app: a.path, name: a.name, bundleID: a.id, installed: a.short, latest: v, from: .homebrew, page: (c["homepage"] as? String).flatMap(URL.init(string:)), download: url, sha256: sum))
        }
        return (out, unknown)
    }
    /// Whether the list's own notes mention this app's identifier. nil when they mention none at all.
    private static func names(_ c: [String: Any], _ id: String) -> Bool? {
        guard let d = try? JSONSerialization.data(withJSONObject: c["artifacts"] ?? []) else { return nil }
        let t = String(decoding: d, as: UTF8.self).lowercased(), i = id.lowercased()
        if t.contains(i) { return true }
        let maker = i.split(separator: ".").prefix(2).joined(separator: ".")
        return t.contains("library\\/") ? (t.contains(maker) ? true : false) : nil
    }

    // MARK: closing and opening

    public static func isOpen(_ id: String) -> Bool { NSRunningApplication.runningApplications(withBundleIdentifier: id).contains { !$0.isTerminated } }
    /// Asks the app to quit the normal way, so it can offer to save. Never forces it.
    public static func close(_ id: String, within seconds: Double) async -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: id).forEach { $0.terminate() }
        let until = Date().addingTimeInterval(seconds)
        while isOpen(id) { if Date() > until || Task.isCancelled { return false }; try? await Task.sleep(for: .milliseconds(300)) }
        try? await Task.sleep(for: .milliseconds(700))   // its helpers follow a moment later
        return true
    }
    public static func reopen(_ app: String) async { let c = NSWorkspace.OpenConfiguration(); c.activates = false; _ = try? await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app), configuration: c) }

    // MARK: installing

    public struct Trouble: Error, Sendable { public let why: String }
    public enum Step: Sendable, Equatable { case waiting, offline, downloading(Int64, of: Int64), checking, closing, installing }

    /// The new app inside an opened download. Shortcuts are skipped: most disk images hold one to the Applications folder, where the old version is.
    static func payload(_ dir: String, id: String) -> String? {
        func inside(_ d: String) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: d)) ?? []).sorted().map { d + "/" + $0 }.filter { (try? FileManager.default.destinationOfSymbolicLink(atPath: $0)) == nil && Fingerprint($0)?.isFolder == true }
        }
        let top = inside(dir), apps = (top + top.filter { !$0.hasSuffix(".app") }.flatMap(inside)).filter { $0.hasSuffix(".app") }
        return apps.first { (info($0)?["CFBundleIdentifier"] as? String)?.lowercased() == id.lowercased() }
    }

    /// Downloads the new version, checks it, and swaps it in. The old one goes to the Trash with a receipt.
    /// Nothing is replaced unless the new app has the same identifier, the same maker's signature, Apple's approval, and a higher version.
    /// `close` runs right before the swap. It quits the app, or says why that didn't work.
    public static func install(_ u: AppUpdate, key: String?, remover: Remover, notarized: (String) -> Bool = accepted, identity: (String) -> String? = team, close: () async -> String? = { nil }, step: @escaping @Sendable (Step) -> Void) async throws {
        guard let from = u.download else { throw Trouble(why: "This one has to be downloaded from its website.") }
        let fm = FileManager.default, dir = NSTemporaryDirectory() + "purify-update-" + UUID().uuidString
        try fm.createDirectory(atPath: dir + "/open", withIntermediateDirectories: true)
        var mounted = false
        defer { if mounted { _ = Health.run("/usr/bin/hdiutil", ["detach", dir + "/open", "-force"]) }; try? fm.removeItem(atPath: dir) }

        let parent = (u.app as NSString).deletingLastPathComponent
        guard fm.isWritableFile(atPath: parent) else { throw Trouble(why: "Your account can't change this folder. Get the update from the website.") }
        let file = dir + "/download." + from.pathExtension.lowercased()
        try await Fetch(from, to: file, step: step).run()

        step(.checking)
        if let want = u.sha256, try digest(file) != want.lowercased() { throw Trouble(why: "The download is not the file that was announced, so it was thrown away.") }
        if let key, u.from == .maker {
            guard let s = u.signature.flatMap({ Data(base64Encoded: $0) }), let k = Data(base64Encoded: key), let pub = try? Curve25519.Signing.PublicKey(rawRepresentation: k),
                  pub.isValidSignature(s, for: try Data(contentsOf: URL(fileURLWithPath: file), options: .mappedIfSafe)) else { throw Trouble(why: "The download isn't signed by the app's maker, so it was thrown away.") }
        }
        if file.hasSuffix(".zip") { _ = Health.run("/usr/bin/ditto", ["-xk", file, dir + "/open"]) }
        else { _ = Health.run("/usr/bin/hdiutil", ["attach", file, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", dir + "/open"]); mounted = true }
        guard let new = payload(dir + "/open", id: u.bundleID) else { throw Trouble(why: "The download holds an installer instead of the app. Get it from the website.") }
        // Some apps, such as Blender, write files into themselves, which breaks the seal on the installed copy but not the signature on its program.
        guard let old = identity(u.app) ?? team(u.app, whole: false) else { throw Trouble(why: "The app you have isn't signed, so Purify can't tell who makes it. Get the update from the website.") }
        guard identity(new) == old else { throw Trouble(why: "The new version is signed by someone else than the one you have, so it was thrown away.") }
        guard notarized(new) else { throw Trouble(why: "macOS doesn't accept the new version, so it was thrown away.") }
        func versions(_ p: String) -> (String, String) { let i = info(p); return (i?["CFBundleShortVersionString"] as? String ?? "", i?["CFBundleVersion"] as? String ?? "") }
        let v = versions(new), now = versions(u.app)
        guard newer(v.0, than: now.0) || (!newer(now.0, than: v.0) && newer(v.1, than: now.1)) else { throw Trouble(why: "The download isn't newer than the version you have.") }

        step(.installing)
        // Copied next to the old one first, so the swap itself is instant and a full disk can't leave you without the app.
        let ready = parent + "/.purify-" + UUID().uuidString.prefix(8) + ".app"
        _ = Health.run("/usr/bin/ditto", [new, String(ready)])
        guard identity(String(ready)) == old, Malware.broken(String(ready)) == nil else { try? fm.removeItem(atPath: String(ready)); throw Trouble(why: "The new version could not be copied. Check that there is enough free space.") }
        if Task.isCancelled { try? fm.removeItem(atPath: String(ready)); throw CancellationError() }
        step(.closing)
        if let no = await close() { try? fm.removeItem(atPath: String(ready)); throw Trouble(why: no) }
        step(.installing)
        let r = try remover.moveToTrash([Pick(path: u.app, title: "\(u.name) \(u.installed), before its update", bytes: DiskIndex.exists(u.app), source: "Updates")])
        if let no = r.refused.first { try? fm.removeItem(atPath: String(ready)); throw Trouble(why: no.reason.contains("permission") ? "macOS blocked the change. Allow Purify in System Settings, Privacy & Security, App Management." : no.reason) }
        do { try fm.moveItem(atPath: String(ready), toPath: u.app) }
        catch { _ = remover.putBack(r.done.id); try? fm.removeItem(atPath: String(ready)); throw Trouble(why: "The swap failed, so the old version was put back.") }
        guard identity(u.app) == old, versions(u.app) == v else { throw Trouble(why: "The new version didn't arrive in one piece. The old one is in the Trash, and you can put it back.") }
    }

    static func digest(_ file: String) throws -> String {
        let h = try FileHandle(forReadingFrom: URL(fileURLWithPath: file)); var s = SHA256()
        while let d = try h.read(upToCount: 4_000_000), !d.isEmpty { s.update(data: d) }
        return s.finalize().map { String(format: "%02x", $0) }.joined()
    }
    /// The maker's ten-letter team code from a valid signature.
    public static func team(_ path: String) -> String? { team(path, whole: true) }
    static func team(_ path: String, whole: Bool) -> String? {
        var code: SecStaticCode?, info: CFDictionary?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: whole ? kSecCSCheckAllArchitectures | kSecCSStrictValidate : kSecCSCheckAllArchitectures | kSecCSDoNotValidateResources), nil) == errSecSuccess,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }
    /// Whether macOS would open this app, which needs Apple's notarization.
    public static func accepted(_ path: String) -> Bool { Health.run("/usr/sbin/spctl", ["--assess", "--type", "execute", "-v", path]).contains(": accepted") }
}
