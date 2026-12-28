import AppKit
import Foundation
import Security
import SQLite3

/// Which apps may use the camera, the screen, your files and so on. Purify only reads the list; changes happen in System Settings.
public struct Permission: Identifiable, Sendable {
    public struct Holder: Identifiable, Sendable {
        public var id: String { client }
        public let client: String, name: String, app: String?, since: Date
        /// Nothing with this name is on the Mac any more.
        public let gone: Bool
    }
    public var id: String { title }
    public let title: String, symbol: String, detail: String, settings: String
    public let holders: [Holder]
}

public enum Permissions {
    static let kinds: [(services: [String], title: String, symbol: String, detail: String, pane: String)] = [
        (["kTCCServiceSystemPolicyAllFiles"], "All your files", "externaldrive.fill", "Can read everything, including Mail, Messages and backups.", "Privacy_AllFiles"),
        (["kTCCServiceScreenCapture"], "Your screen", "rectangle.inset.filled.and.person.filled", "Can record what is on the screen, and sound from other apps.", "Privacy_ScreenCapture"),
        (["kTCCServiceAccessibility", "kTCCServicePostEvent"], "Control of your Mac", "accessibility", "Can click, type and read other apps' windows for you.", "Privacy_Accessibility"),
        (["kTCCServiceListenEvent"], "Your typing", "keyboard", "Can see keys you press in any app.", "Privacy_ListenEvent"),
        (["kTCCServiceCamera"], "Camera", "camera.fill", "Can use the camera.", "Privacy_Camera"),
        (["kTCCServiceMicrophone"], "Microphone", "mic.fill", "Can use the microphone.", "Privacy_Microphone"),
        (["kTCCServicePhotos"], "Photos", "photo.fill", "Can see your Photos library.", "Privacy_Photos"),
        (["kTCCServiceAddressBook", "kTCCServiceContactsFull"], "Contacts", "person.crop.circle.fill", "Can read your contacts.", "Privacy_Contacts"),
        (["kTCCServiceCalendar"], "Calendar", "calendar", "Can read your calendar.", "Privacy_Calendars"),
    ]

    /// nil when macOS does not let Purify read the list, which needs Full Disk Access.
    public static func scan(home: String, system: Bool = true, apps: [(path: String, id: String)] = []) -> [Permission]? {
        let tail = "/Library/Application Support/com.apple.TCC/TCC.db"
        var rows: [(String, String, Int32, Date)] = [], read = false
        for db in [home + tail] + (system ? [tail] : []) { if let r = grants(db) { rows += r; read = true } }
        guard read else { return nil }
        let installed = Dictionary(apps.map { ($0.id.lowercased(), $0.path) }, uniquingKeysWith: { a, _ in a })
        return kinds.compactMap { k in
            var seen = Set<String>()
            let holders = rows.filter { k.services.contains($0.0) && seen.insert($0.1).inserted }.map { r -> Permission.Holder in
                if r.2 == 1 {
                    let o = Processes.owner(r.1), there = FileManager.default.fileExists(atPath: r.1)
                    return .init(client: r.1, name: o.name, app: o.bundle.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil }, since: r.3, gone: !there)
                }
                let app = installed[r.1.lowercased()] ?? (system ? NSWorkspace.shared.urlForApplication(withBundleIdentifier: r.1)?.path : nil)
                let apple = r.1.hasPrefix("com.apple.")
                return .init(client: r.1, name: app.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension } ?? r.1, app: app, since: r.3, gone: app == nil && !apple)
            }.sorted { ($0.gone ? 0 : 1, $0.name.lowercased()) < ($1.gone ? 0 : 1, $1.name.lowercased()) }
            return holders.isEmpty ? nil : Permission(title: k.title, symbol: k.symbol, detail: k.detail, settings: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?" + k.pane, holders: holders)
        }
    }

    /// macOS 27 no longer lets any app read who may use the camera, microphone, photos, contacts and calendar.
    public static func hidden(home: String) -> Bool { !FileManager.default.fileExists(atPath: home + "/Library/Application Support/com.apple.TCC/TCC.db") }

    private static func grants(_ path: String) -> [(String, String, Int32, Date)]? {
        var db: OpaquePointer?, st: OpaquePointer?
        defer { sqlite3_finalize(st); sqlite3_close(db) }
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              sqlite3_prepare_v2(db, "SELECT service, client, client_type, last_modified FROM access WHERE auth_value IN (2, 3)", -1, &st, nil) == SQLITE_OK else { return nil }
        var out: [(String, String, Int32, Date)] = []
        while sqlite3_step(st) == SQLITE_ROW {
            guard let s = sqlite3_column_text(st, 0), let c = sqlite3_column_text(st, 1) else { continue }
            out.append((String(cString: s), String(cString: c), sqlite3_column_int(st, 2), Date(timeIntervalSince1970: Double(sqlite3_column_int64(st, 3)))))
        }
        return out
    }
}

public enum Signer {
    /// Who signed a program, as macOS reports it. nil when it is unsigned or signed without a name.
    public static func of(_ path: String) -> String? {
        var code: SecStaticCode?, info: CFDictionary?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let certs = (info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate], let first = certs.first,
              let s = SecCertificateCopySubjectSummary(first) as String? else { return nil }
        if s.hasSuffix("Software Signing") || s.hasPrefix("Apple Mac OS Application Signing") { return s.hasSuffix("Software Signing") ? "Apple" : "App Store" }
        let name = s.components(separatedBy: ": ").last ?? s
        return name.replacingOccurrences(of: #" \([A-Z0-9]{10}\)$"#, with: "", options: .regularExpression)
    }
}

public enum FullAccess {
    /// Whether macOS lets this app read everything. macOS has no question for it, so a file that only opens with the permission is tried.
    public static func isOn(home: String = NSHomeDirectory()) -> Bool {
        isOn(proofs: ["/Library/Application Support/com.apple.TCC/TCC.db", home + "/Library/Application Support/com.apple.TCC/TCC.db"])
    }
    /// macOS 27 moved the user's own list, so one missing file proves nothing. Being let into any of them does.
    static func isOn(proofs: [String]) -> Bool {
        proofs.contains { let f = open($0, O_RDONLY | O_CLOEXEC); if f >= 0 { close(f) }; return f >= 0 }
    }
    /// Below the window, else to its right or left, else over its title, which leaves the list and its buttons free.
    public static func place(_ c: CGSize, by f: CGRect, in s: CGRect) -> CGPoint {
        func x(_ v: CGFloat) -> CGFloat { min(max(v, s.minX), s.maxX - c.width) }
        let middle = min(max(f.midY - c.height / 2, s.minY), s.maxY - c.height)
        if f.minY - c.height - 10 >= s.minY { return CGPoint(x: x(f.midX - c.width / 2), y: f.minY - c.height - 10) }
        if f.maxX + 10 + c.width <= s.maxX { return CGPoint(x: f.maxX + 10, y: middle) }
        if f.minX - 10 - c.width >= s.minX { return CGPoint(x: f.minX - 10 - c.width, y: middle) }
        return CGPoint(x: x(f.midX - c.width / 2), y: min(f.maxY, s.maxY) - c.height)
    }
    public static let settings = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")!
}
