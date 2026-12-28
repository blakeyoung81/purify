import SwiftUI
import TidemarkCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Finds a small picture for a folder: the real app icon, a known emoji, or one chosen by Apple's model on this Mac.
/// Names are never sent anywhere. Without Apple Intelligence, unknown folders simply show a folder.
@MainActor final class Pictures: ObservableObject {
    static let shared = Pictures()
    @Published private var learned: [String: String]
    private var icons: [String: String] = [:]
    private var waiting: [String] = [], busy = false, failures = 0
    private let store = UserDefaults.standard

    init() { learned = store.dictionary(forKey: "folderEmoji") as? [String: String] ?? [:] }

    static let known: [String: String] = [
        "desktop": "🖥️", "documents": "📄", "downloads": "📥", "pictures": "🖼️", "movies": "🎬", "music": "🎵", "library": "📚", "app data": "📚", "applications": "🚀", "public": "👋",
        ".trash": "🗑️", "trash": "🗑️", "rest of home": "🏠", "macos and apps": "💻", "everything smaller": "🫧",
        "application support": "🧰", "caches": "⚡️", ".cache": "⚡️", "containers": "📦", "group containers": "📦", "developer": "🛠️", "logs": "📜", "preferences": "🎛️", "mail": "✉️",
        "messages": "💬", "fonts": "🔤", "mobile documents": "☁️", "cloudstorage": "☁️", "photos": "📸", "safari": "🧭", "calendars": "📅", "webkit": "🌐", "httpstorages": "🌐", "screenshots": "📸",
        "node_modules": "🧩", ".git": "🌿", ".npm": "🧩", ".venv": "🐍", "venv": "🐍", "site-packages": "🐍", ".local": "🏠", ".config": "🎛️", ".cargo": "🦀", ".rustup": "🦀", ".gradle": "🐘", ".android": "🤖",
        "build": "🏗️", ".build": "🏗️", "dist": "🏗️", ".next": "🏗️", "src": "✏️", "assets": "🎨", "backup": "🛟", "backups": "🛟", "projects": "🧪", "coding": "👩‍💻", "code": "👩‍💻", "games": "🎮",
        "claude": "🧡", ".claude": "🧡", "gemini": "♊️", ".gemini": "♊️", "hermes": "🪽", ".hermes": "🪽", "codex": "🧠", ".codex": "🧠", ".ollama": "🦙", "ollama": "🦙", "huggingface": "🤗", "models": "🧠",
        "google": "🔎", "blender": "🍊", "docker": "🐳", ".docker": "🐳", "spotify": "🎧", "steam": "🎮", "minecraft": "⛏️", "roblox": "🧱", "anki2": "🃏", "zoom.us": "📹", "xcode": "🔨", "homebrew": "🍺",
    ]
    /// What the model may choose from, so its answer is always one real emoji.
    static let palette = ["🎮", "🎨", "🎬", "🎵", "🎧", "📚", "📖", "✏️", "📷", "🧠", "🤖", "🔬", "🧪", "🩺", "💊", "🧬", "🦴", "🏥", "🎓", "📈", "💰", "🏦", "🛒", "🧾", "📅", "✉️", "💬", "📞", "🌐", "☁️", "🔒", "🔑", "🛡️",
                          "🧰", "🛠️", "⚙️", "🧩", "🏗️", "🖨️", "🧊", "🗺️", "✈️", "🚗", "🏠", "🏀", "🏈", "⚽️", "🍕", "☕️", "🌿", "🌊", "🔥", "⭐️", "🚀", "👻", "🐍", "🦊", "🐳", "🦙", "🐙", "🦉", "🐝", "👤", "👥", "💡", "🔋",
                          "📡", "🎙️", "📺", "🕹️", "🎲", "🃏", "🧵", "👗", "🎁", "❤️", "🙏", "⚖️", "🗳️", "📰", "🗄️", "🛟", "🧹", "🔤", "🖥️", "📱", "⌚️", "🪽", "🏔️", "🌙", "☀️"]

    func setApps(_ apps: [(path: String, id: String)]) {
        icons = [:]
        for a in apps {
            let n = ((a.path as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased()
            icons[n] = a.path; icons[n.replacingOccurrences(of: " ", with: "")] = a.path; icons[a.id.lowercased()] = a.path
        }
    }
    func appPath(_ name: String) -> String? {
        let n = name.lowercased()
        if let p = icons[n] { return p }
        guard n.filter({ $0 == "." }).count >= 2 else { return nil }
        return icons.first { n.hasPrefix($0.key + ".") }?.value
    }
    /// A word inside an identifier that has a picture, such as "ollama" in com.example.ollama.
    func hint(_ label: String) -> String? {
        label.lowercased().split(whereSeparator: { ".-_".contains($0) }).map(String.init).first { $0.count > 3 && (icons[$0] != nil || Self.known[$0] != nil) }
    }
    func emoji(_ name: String) -> String? { Self.known[name.lowercased()] ?? learned[name.lowercased()] }

    func wonder(_ name: String) {
        let n = name.lowercased()
        guard emoji(n) == nil, !waiting.contains(n), failures < 3 else { return }
        waiting.append(n)
        if !busy { busy = true; Task { await answer() } }
    }
    private func answer() async {
        defer { busy = false }
        #if canImport(FoundationModels)
        guard #available(macOS 26.0, *), case .available = SystemLanguageModel.default.availability else { failures = 3; waiting = []; return }
        while !waiting.isEmpty, failures < 3 {
            let n = waiting.removeFirst()
            do {
                let schema = try GenerationSchema(root: DynamicGenerationSchema(name: "Picture", anyOf: Self.palette), dependencies: [])
                let s = LanguageModelSession(instructions: "You choose the emoji that best pictures what a folder on a computer is likely to hold, judging by its name.")
                learned[n] = try await s.respond(to: "Folder name: \(n)", schema: schema, options: GenerationOptions(sampling: .greedy)).content.value(String.self)
                store.set(learned, forKey: "folderEmoji")
            } catch { failures += 1 }
        }
        #endif
        waiting = []
    }
}

struct Picture: View {
    let name: String
    var app: String?
    var size: CGFloat = 26
    @ObservedObject private var all = Pictures.shared
    var body: some View {
        Group {
            if let p = app ?? all.appPath(name) { Image(nsImage: NSWorkspace.shared.icon(forFile: p)).resizable().frame(width: size, height: size) }
            else { Text(all.emoji(name) ?? "📁").font(.system(size: size * 0.78)).frame(width: size, height: size).onAppear { all.wonder(name) } }
        }.accessibilityHidden(true)
    }
}
