import SwiftUI
import UniformTypeIdentifiers
import PurifyCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Something a person may want explained.
struct Question: Equatable {
    let id: String, title: String, facts: String
    /// What Purify itself says, from its own rules. Always shown, and the only thing that decides what is safe.
    let written: String
    var safety: Safety?
    var advice: Advice?
}
extension Question {
    init(_ i: Model.Item, home: String) {
        // Purify says so itself when it doesn't know a folder. A guess from the model would only sound sure.
        let unknown = ["No installed app claims", "doesn't recognise"].contains { i.detail.contains($0) }
        // A conversation is what its title says. The model would only guess at it.
        let talk = i.path.hasSuffix(".jsonl"), type = UTType(filenameExtension: (i.path as NSString).pathExtension).flatMap { $0.isDynamic ? nil : $0.localizedDescription }
        let kind = i.source == Screen.junk.rawValue && i.safety == .rebuilds ? "Working copies or logs that belong to what the name says, not the app itself" : i.source == Screen.junk.rawValue ? "Files that belong to what the name says, not the app itself" : type ?? i.source
        self.init(id: i.path, title: i.title, facts: unknown || talk ? "" : "Name: \(i.title)\nPlace: \(shortPath(i.path, home: home))\nKind: \(kind)\nNote: \(i.detail)", written: i.detail, safety: i.safety, advice: i.advice)
    }
    /// An app, described by what its own information file says about it.
    init(app name: String, path: String?, id: String) {
        let info = path.flatMap { Bundle(path: $0)?.infoDictionary } ?? [:], short = { (s: String) in s.replacingOccurrences(of: "public.app-category.", with: "").replacingOccurrences(of: "-", with: " ") }
        let opens = (info["CFBundleDocumentTypes"] as? [[String: Any]] ?? []).compactMap { $0["CFBundleTypeName"] as? String }.prefix(6).joined(separator: ", ")
        self.init(id: id, title: name, facts: ["An app or program on a Mac.", "Name: \(name)", (info["CFBundleIdentifier"] as? String).map { "Identifier: \($0)" }, (info["LSApplicationCategoryType"] as? String).map { "Category: \(short($0))" }, opens.isEmpty ? nil : "Opens: \(opens)", path == nil ? nil : (info["NSHumanReadableCopyright"] as? String).map { "Maker: \($0)" }].compactMap { $0 }.joined(separator: "\n"), written: "")
    }
}

/// Puts Purify's facts into friendlier words with Apple's model on this Mac. Nothing is sent anywhere.
/// The model only explains. It never decides what is safe, what gets ticked or what is removed.
@MainActor final class Explainer: ObservableObject {
    static let shared = Explainer()
    @Published private(set) var answers: [String: String] = [:]
    @Published private(set) var thinking: Set<String> = []
    static var available: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), case .available = SystemLanguageModel.default.availability { return true }
        #endif
        return false
    }
    func ask(_ q: Question) async {
        guard Self.available, !q.facts.isEmpty, answers[q.id] == nil, !thinking.contains(q.id) else { return }
        thinking.insert(q.id); defer { thinking.remove(q.id) }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let s = LanguageModelSession(instructions: """
            You tell someone who is not technical what one thing on their Mac is. Write one or two short sentences in plain words: what it is and what it does for them. \
            Rely on the facts given and on what is widely known about the app or tool it names. If you don't know the app, say only what the facts say. \
            Never say what happens if it is removed, closed or turned off, never say whether it is safe, and don't repeat the folder, the identifier or the maker. Don't use lists.
            """)
            if let a = try? await s.respond(to: q.facts, options: GenerationOptions(sampling: .greedy, maximumResponseTokens: 120)).content.trimmingCharacters(in: .whitespacesAndNewlines), !a.isEmpty { answers[q.id] = a }
        }
        #endif
    }
}

struct AskButton: View {
    let question: Question
    var shown = true
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: { Image(systemName: "questionmark.circle").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.quiet).frame(width: 22, height: 22).contentShape(Rectangle()) }
            .buttonStyle(.plain).opacity(shown || open ? 1 : 0).help("What is this?").accessibilityLabel("What is \(question.title)?")
            .popover(isPresented: $open, arrowEdge: .trailing) { AnswerCard(question: question) }
    }
}
struct AnswerCard: View {
    let question: Question
    @ObservedObject private var e = Explainer.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(question.title).font(.system(size: 15, weight: .semibold)).lineLimit(2)
            if let a = question.advice { VStack(alignment: .leading, spacing: 4) { Label(a.label, systemImage: a.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(a.color); Text(a.reason).font(.system(size: 13)) } }
            else if let s = question.safety { HStack(alignment: .firstTextBaseline, spacing: 7) { Circle().fill(s.color).frame(width: 8, height: 8); Text(s.meaning).font(.system(size: 13)) } }
            if !question.written.isEmpty { Text(question.written).font(.system(size: 13)).foregroundStyle(.secondary) }
            if let a = e.answers[question.id] {
                Divider(); Text(a).font(.system(size: 13)).lineSpacing(2)
                Label("Apple Intelligence, on this Mac. It can be wrong.", systemImage: "apple.intelligence").font(.system(size: 11)).foregroundStyle(.secondary)
            } else if e.thinking.contains(question.id) { Divider(); HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Looking at it").font(.system(size: 12)).foregroundStyle(.secondary) } }
        }.fixedSize(horizontal: false, vertical: true).frame(width: 300, alignment: .leading).padding(16).task { await e.ask(question) }
    }
}
