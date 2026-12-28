import Foundation

/// Folders macOS guards one by one. Without Full Disk Access, only looking into them brings up a question for each app,
/// so Purify stays out of them and says they were left out.
public enum Fence {
    private static let lock = NSLock()
    private static var closed: Set<String> = []
    static let guarded = ["Library/Containers", "Library/Group Containers", "Library/Daemon Containers", "Library/CloudStorage", "Library/Mobile Documents", "Library/Mail", "Library/Messages", "Library/Safari",
                          "Library/Calendars", "Library/Reminders", "Library/Cookies", "Library/HomeKit", "Library/Suggestions", "Library/Application Support/AddressBook", "Library/Application Support/CallHistoryDB",
                          "Library/Application Support/com.apple.TCC", "Library/Application Support/MobileSync", "Library/Application Support/FileProvider", "Music/Music", "Music/iTunes", "Movies/TV"]
    static let libraries = [".photoslibrary", ".musiclibrary", ".tvlibrary", ".aplibrary"]

    /// Closes the fence when Purify can't see everything, and opens it when it can.
    public static func set(home: String, access: Bool) { lock.lock(); closed = access ? [] : Set(guarded.map { home + "/" + $0 }); lock.unlock() }
    /// A copy to use for a whole scan.
    static var now: Set<String> { lock.lock(); defer { lock.unlock() }; return closed }
    static func holds(_ path: String, _ closed: Set<String>) -> Bool { !closed.isEmpty && (closed.contains(path) || libraries.contains(where: path.hasSuffix)) }
}
