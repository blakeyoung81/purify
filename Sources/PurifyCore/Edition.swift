import Foundation

/// Purify comes in two editions. The full one is a download. The one for the Mac App Store runs in Apple's sandbox, so it has no app updates,
/// repairs, malware scan, permission list or cloud page, and only works in the home folder you hand it.
public enum Edition {
    #if STORE
    public static let store = true
    #else
    public static let store = false
    #endif
    /// The user's own home folder. In the sandbox, NSHomeDirectory() is a private folder of the app.
    public static let home: String = getpwuid(getuid()).flatMap { $0.pointee.pw_dir }.map { String(cString: $0) } ?? NSHomeDirectory()
}
