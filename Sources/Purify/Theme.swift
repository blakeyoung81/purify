import SwiftUI
import PurifyCore

// White on glass. The colour comes from the page behind, so everything on top stays white and easy to read.
extension Color {
    init(_ v: UInt32) { self.init(.sRGB, red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255) }
    static let soft = Color.white.opacity(0.11)
    static let line = Color.white.opacity(0.14)
    static let ink = Color.white.opacity(0.96)
    static let quiet = Color.white.opacity(0.7)
    /// Ticks, links and main buttons.
    static let deep = Color.white
    static let onDeep = Color(0x15203A)
    /// Something to be careful with.
    static let buoy = Color(0xFFC46B)
    /// The parts of the disk, biggest first.
    static let shades: [Color] = [Color(0x5FE3E0), Color(0x8FB4FF), Color(0xC79BFF), Color(0xFF9CCB), Color(0xFFD08A), .white.opacity(0.42)]
}

/// Each page has its own weather: a dark colour, a bright one, and a glow.
extension Screen {
    var hues: (dark: UInt32, mid: UInt32, glow: UInt32) {
        switch self {
        case .overview: (0x07183F, 0x0F5C86, 0x2BC4C9)
        case .smart: (0x140B45, 0x4A2AA8, 0xE06BD0)
        case .junk: (0x05291F, 0x16734A, 0xA6D64B)
        case .ai: (0x1B0C45, 0x6432B8, 0xB48CFF)
        case .downloads: (0x071C4A, 0x1C56B8, 0x59C2FF)
        case .big: (0x32140A, 0x96480F, 0xFFB648)
        case .duplicates: (0x0E1450, 0x3B45BE, 0x86B4FF)
        case .photos: (0x330A33, 0xA3286F, 0xFF9D7A)
        case .cloud: (0x06274A, 0x1A78AE, 0x93E4FF)
        case .map: (0x06282E, 0x137468, 0x7CE0A0)
        case .apps: (0x0A1550, 0x2B4FD0, 0x79D3FF)
        case .startup: (0x2B1220, 0x9A3F3A, 0xFFB26B)
        case .speed: (0x360C1C, 0xB4342F, 0xFF9A4D)
        case .permissions: (0x24103F, 0x7A3390, 0xFF9AD0)
        case .history: (0x0B2138, 0x2C6278, 0x9ADBC4)
        case .malware: (0x33061E, 0xB0204F, 0xFF7FA0)
        case .privacy: (0x2A0B3C, 0x8A2C8E, 0xFF9BE3)
        case .updates: (0x07204F, 0x2068C4, 0x6FE3FF)
        case .upkeep: (0x33190A, 0xA85A1C, 0xFFD27A)
        }
    }
    var tint: Color { Color(hues.glow) }
    /// How many soft corners its gem has.
    var corners: Int { switch self { case .overview, .cloud: 3; case .smart, .history: 5; case .junk, .speed: 7; case .ai, .photos: 6; case .downloads, .startup: 3; case .big, .duplicates, .apps, .map: 4; case .permissions, .malware: 8; case .privacy: 3; case .updates: 6; case .upkeep: 7 } }
}

/// The desktop seen through coloured glass. With Reduce Transparency on, the same colours are solid.
struct Backdrop: View {
    let screen: Screen
    @Environment(\.accessibilityReduceTransparency) private var solid
    var body: some View {
        let h = screen.hues
        GeometryReader { g in
            let r = max(g.size.width, g.size.height)
            ZStack {
                if solid { Color(h.dark) } else { Behind() }
                LinearGradient(colors: [Color(h.dark), Color(h.mid).opacity(0.92), Color(h.dark)], startPoint: .topLeading, endPoint: .bottomTrailing).opacity(solid ? 1 : 0.74)
                RadialGradient(colors: [Color(h.glow).opacity(0.5), .clear], center: UnitPoint(x: 0.86, y: -0.05), startRadius: 0, endRadius: r * 0.6)
                RadialGradient(colors: [Color(h.mid).opacity(0.75), .clear], center: UnitPoint(x: 0.12, y: 1.08), startRadius: 0, endRadius: r * 0.55)
                Color.black.opacity(0.14)   // keeps white text readable over the glow
            }
        }.accessibilityHidden(true)
    }
    private struct Behind: NSViewRepresentable {
        func makeNSView(context: Context) -> NSVisualEffectView { let v = NSVisualEffectView(); v.material = .hudWindow; v.blendingMode = .behindWindow; v.state = .active; return v }
        func updateNSView(_ v: NSVisualEffectView, context: Context) {}
    }
}
/// Lets the desktop show through the window.
struct ClearWindow: NSViewRepresentable {
    final class V: NSView { override func viewDidMoveToWindow() { window?.isOpaque = false; window?.backgroundColor = .clear; window?.titlebarAppearsTransparent = true } }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) {}
}

/// A pane of glass: a light film, a bright upper edge, a soft shadow.
struct Pane: ViewModifier {
    var radius: CGFloat = 20, film = 0.09, lift = false
    func body(content: Content) -> some View {
        let s = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background { s.fill(LinearGradient(colors: [.white.opacity(film * 1.5), .white.opacity(film * 0.75)], startPoint: .top, endPoint: .bottom)) }
            .overlay { s.strokeBorder(LinearGradient(colors: [.white.opacity(0.42), .white.opacity(0.1), .white.opacity(0.16)], startPoint: .top, endPoint: .bottom), lineWidth: 1).allowsHitTesting(false) }
            .background { if lift { s.fill(.black.opacity(0.35)).blur(radius: 18).offset(y: 10) } }
    }
}
extension View {
    func pane(_ radius: CGFloat = 20, film: Double = 0.09) -> some View { modifier(Pane(radius: radius, film: film)) }
    /// Glass that floats over moving content, so it blurs what is under it.
    @ViewBuilder func floating(_ radius: CGFloat) -> some View {
        let s = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(macOS 26.0, *), !CommandLine.arguments.contains("--snapshots") { background(.black.opacity(0.22), in: s).glassEffect(.regular, in: s) }
        else { background(.ultraThinMaterial, in: s).modifier(Pane(radius: radius, film: 0.06, lift: true)) }
    }
}

/// A rounded pebble with soft corners, like something the sea has polished.
struct Pebble: Shape {
    var corners: Int
    func path(in r: CGRect) -> Path {
        let n = Double(corners), depth = 0.2 / (n + 0.6), c = CGPoint(x: r.midX, y: r.midY), scale = Double(min(r.width, r.height)) / 2 / (1 + depth)
        return Path { p in
            for i in 0..<180 {
                let a = Double(i) / 180 * 2 * .pi, d = scale * (1 + depth * cos(n * a))
                let q = CGPoint(x: c.x + d * sin(a), y: c.y - d * cos(a))
                if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
            }
            p.closeSubpath()
        }
    }
}
/// The page's own sign: its symbol set in polished coloured glass.
struct Badge: View {
    let screen: Screen
    var size: CGFloat = 34
    /// Without the symbol, for a gem that holds something else.
    var bare = false
    var symbol: String?
    var body: some View {
        let h = screen.hues, s = Pebble(corners: screen.corners), big = size > 40
        ZStack {
            if big { s.fill(Color(h.glow).opacity(0.55)).blur(radius: size * 0.16).offset(y: size * 0.06) }
            s.fill(LinearGradient(colors: [Color(h.mid), Color(h.dark)], startPoint: .top, endPoint: .bottom)).offset(y: size * 0.06)   // its thickness
            s.stroke(Color.white.opacity(0.35), lineWidth: max(0.5, size * 0.012)).offset(y: size * 0.06)
            s.fill(LinearGradient(colors: [Color(h.glow), Color(h.mid)], startPoint: UnitPoint(x: 0.3, y: 0), endPoint: UnitPoint(x: 0.7, y: 1)))
            s.fill(RadialGradient(colors: [.white.opacity(0.6), .white.opacity(0)], center: UnitPoint(x: 0.32, y: 0.12), startRadius: 0, endRadius: size * 0.5))
            if big { s.scale(0.8).stroke(LinearGradient(colors: [.clear, .white.opacity(0.28)], startPoint: .center, endPoint: .bottom), lineWidth: size * 0.02).blur(radius: size * 0.012) }
            s.stroke(LinearGradient(colors: [.white.opacity(0.95), .white.opacity(0.1), .white.opacity(0.45)], startPoint: .top, endPoint: .bottom), lineWidth: max(0.7, size * 0.018))
            if !bare { Image(systemName: symbol ?? screen.symbol).font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(LinearGradient(colors: [.white, .white.opacity(0.82)], startPoint: .top, endPoint: .bottom)).shadow(color: Color(h.dark).opacity(0.65), radius: size * 0.035, y: size * 0.03) }
        }.frame(width: size * 0.94, height: size * 0.94).frame(width: size, height: size).accessibilityHidden(true)
    }
}

enum Metric { static let gutter: CGFloat = 40, top: CGFloat = 44, row: CGFloat = 10 }

// MARK: controls

struct PrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) var on
    var large = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: large ? 14 : 13, weight: .semibold)).foregroundStyle(on ? Color.onDeep : .quiet)
            .padding(.horizontal, large ? 20 : 14).frame(height: large ? 40 : 30)
            .background(on ? Color.white.opacity(0.95) : .soft, in: RoundedRectangle(cornerRadius: large ? 13 : 9, style: .continuous)).shadow(color: .black.opacity(on ? 0.18 : 0), radius: large ? 10 : 3, y: large ? 4 : 1).opacity(c.isPressed ? 0.8 : 1)
    }
}
/// Only for the button that lights the fire.
struct BurnButton: ButtonStyle {
    @Environment(\.isEnabled) var on
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13, weight: .bold)).foregroundStyle(on ? Color(0x3A0A05) : .quiet).padding(.horizontal, 16).frame(height: 32)
            .background { if on { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(LinearGradient(colors: [Color(0xFFE08A), Color(0xFF9A3D)], startPoint: .top, endPoint: .bottom)) } else { RoundedRectangle(cornerRadius: 10).fill(Color.soft) } }
            .shadow(color: Color(0xFF7A2E).opacity(on ? 0.6 : 0), radius: c.isPressed ? 16 : 9).scaleEffect(c.isPressed ? 0.97 : 1)
    }
}
extension ButtonStyle where Self == BurnButton { static var burn: BurnButton { .init() } }
struct QuietButton: ButtonStyle {
    @Environment(\.isEnabled) var on
    var warns = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13, weight: .medium)).foregroundStyle(warns ? Color.buoy : .ink).lineLimit(1)
            .padding(.horizontal, 13).frame(height: 30)
            .pane(9, film: 0.12).contentShape(Rectangle()).opacity(!on ? 0.45 : c.isPressed ? 0.7 : 1)
    }
}
extension ButtonStyle where Self == PrimaryButton { static var primary: PrimaryButton { .init() }; static var primaryLarge: PrimaryButton { .init(large: true) } }
extension ButtonStyle where Self == QuietButton { static var quiet: QuietButton { .init() }; static var quietWarning: QuietButton { .init(warns: true) } }

struct Tick: ToggleStyle {
    var labelled = false
    @Environment(\.isEnabled) var on
    func makeBody(configuration c: Configuration) -> some View {
        Button { c.isOn.toggle() } label: {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 5.5).fill(c.isOn ? Color.deep : .clear)
                    RoundedRectangle(cornerRadius: 5.5).strokeBorder(c.isOn ? .clear : Color.white.opacity(0.6), lineWidth: 1.25)
                    if c.isOn { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.onDeep) }
                }.frame(width: 18, height: 18).opacity(on ? 1 : 0.4)
                if labelled { c.label }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityRepresentation { Toggle(isOn: c.$isOn) { c.label } }
    }
}
extension ToggleStyle where Self == Tick { static var tick: Tick { .init() }; static var labelledTick: Tick { .init(labelled: true) } }

struct SearchField: View {
    let prompt: String
    @Binding var text: String
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.quiet)
            TextField(prompt, text: $text).textFieldStyle(.plain).font(.system(size: 13))
            if !text.isEmpty { Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Color.quiet) }.buttonStyle(.plain).accessibilityLabel("Clear search") }
        }.padding(.horizontal, 10).frame(width: 200, height: 30).background(Color.black.opacity(0.16), in: RoundedRectangle(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.line))
    }
}

/// Words in a row; the chosen one is filled. Used for filters and sorting.
struct Choice<T: Hashable>: View {
    let options: [(String, T)]
    @Binding var pick: T
    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, o in
                Button { pick = o.1 } label: {
                    Text(o.0).font(.system(size: 13, weight: pick == o.1 ? .semibold : .regular)).foregroundStyle(pick == o.1 ? Color.ink : .quiet)
                        .padding(.horizontal, 11).frame(height: 28).background(pick == o.1 ? Color.soft : .clear, in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(pick == o.1 ? .isSelected : [])
            }
        }.fixedSize()
    }
}

/// Looks like the quiet button, opens a menu.
struct QuietMenu<Items: View>: View {
    let title: String
    /// A choice is in force.
    var lit = false
    @ViewBuilder var items: Items
    var body: some View {
        Menu { items } label: { HStack(spacing: 6) { if lit { Circle().fill(Color.white).frame(width: 6, height: 6) }; Text(title); Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.quiet) } }
            .menuStyle(.button).buttonStyle(.quiet).menuIndicator(.hidden).fixedSize()
    }
}

/// Ticks a whole list, or clears it when everything is ticked.
struct SelectAll: View {
    @EnvironmentObject var m: Model
    let items: [Model.Item]
    var can: (Model.Item) -> Bool = { _ in true }
    var body: some View {
        let open = items.filter { ($0.busy == nil && can($0)) || m.isPicked($0.path) }, all = !open.isEmpty && open.allSatisfy { m.isPicked($0.path) }
        Button(all ? "Deselect all" : "Select all") { for i in open where all || m.allowed(i.path) { m.set(i, !all) } }
            .buttonStyle(.plain).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.deep).disabled(open.isEmpty).fixedSize()
    }
}

/// A row that can be ticked, with what happens if it goes.
struct ItemRow: View {
    @EnvironmentObject var m: Model
    let item: Model.Item, among: [Model.Item]
    var date: Date?, brief = false
    var body: some View {
        let on = m.binding(item, among: among), why = on.wrappedValue ? nil : item.busy ?? m.refusal(item.path)
        Row(picked: on.wrappedValue, path: item.path, ask: Question(item, home: m.home), tap: { m.tap(item, among: among) }) {
            Toggle("Remove \(item.title)", isOn: on).toggleStyle(.tick).labelsHidden().disabled(why != nil)
            ItemPicture(path: item.path)
            TwoLines(title: item.title, detail: why ?? item.detail, full: why ?? item.detail, tail: item.safety != nil)
            Spacer(minLength: 8); if let date { DateText(date: date) } else if item.active != nil { UseText(date: item.active) }; if let a = item.advice { AdviceTag(advice: a, brief: brief) }; RowBytes(value: item.total)
        }
    }
}
struct DateText: View {
    let date: Date
    var body: some View { Text(date, format: .dateTime.year().month().day()).font(.system(size: 12)).monospacedDigit().foregroundStyle(Color.quiet).fixedSize() }
}
/// When something was last used, in the words people use. Long unused is easier to see, because that is what makes it safer.
struct UseText: View {
    let date: Date?
    var body: some View {
        let days = date.map { -$0.timeIntervalSinceNow / 86400 }
        Text(days.map { $0 < 2 ? "Used lately" : $0 < Advice.quiet ? "\(Advice.span($0)) ago" : "Unused \(Advice.span($0))" } ?? "").font(.system(size: 12, weight: (days ?? 0) >= Advice.quiet ? .semibold : .regular)).monospacedDigit().foregroundStyle((days ?? 0) >= Advice.quiet ? Color.ink : .quiet).lineLimit(1)
            .frame(width: 104, alignment: .trailing).help(date.map { "Last sign of use: \($0.formatted(date: .abbreviated, time: .omitted)). macOS doesn't note every time a file is read." } ?? "")
    }
}
/// The owning app's icon, an emoji for a known kind of folder, or the file's own icon.
struct ItemPicture: View {
    let path: String
    var body: some View {
        let parts = path.split(separator: "/").map(String.init)
        // The app that owns something in Library is named by one of the folders on the way down.
        if let l = parts.firstIndex(of: "Library"), let app = parts[(l + 1)...].lazy.compactMap({ Pictures.shared.appPath($0) }).first { Picture(name: "", app: app, size: 28) }
        else if let t = [("/.claude/", "claude"), ("/share/claude/", "claude"), ("/.codex/", "codex"), ("/.gemini/", "gemini"), ("/.ollama/", "ollama"), ("/.lmstudio/", "lm studio"), ("huggingface", "huggingface")].first(where: { path.contains($0.0) }) { Picture(name: t.1, size: 28) }
        else if path.contains("/Library/Logs/") { Picture(name: "logs", size: 28) }
        else if path.contains("/Caches/") || path.contains("/.cache/") { Picture(name: "caches", size: 28) }
        else if path.contains("/Library/Developer/") { Picture(name: "developer", size: 28) }
        else if path.contains("/.npm") || path.contains("/.gradle") || path.contains("/.cargo") { Picture(name: ".npm", size: 28) }
        else { Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 28, height: 28).accessibilityHidden(true) }
    }
}

// MARK: page parts

struct PageHeader<Trailing: View>: View {
    @EnvironmentObject var m: Model
    let title: String, detail: String
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 12) {
            if m.section != .history {
                Button { m.go(m.section) } label: { Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)) }.buttonStyle(.quiet).keyboardShortcut("[").help("Back").accessibilityLabel("Back to \(m.section.rawValue)")
            }
            Badge(screen: m.screen, size: 38)
            Text(title).font(.system(size: 24, weight: .semibold)).tracking(-0.4).foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.8)
            Info(text: detail)
            Spacer(minLength: 12)
            HStack(spacing: 8) { trailing }
        }.padding(.horizontal, Metric.gutter).padding(.top, Metric.top - 8).padding(.bottom, 16)
    }
}
/// Words for whoever wants them, behind a small sign.
struct Info: View {
    let text: String
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: { Image(systemName: "info.circle").font(.system(size: 14)).foregroundStyle(Color.quiet).frame(width: 22, height: 22).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(text).accessibilityLabel("About this page")
            .popover(isPresented: $open, arrowEdge: .bottom) { Text(text).font(.system(size: 13)).lineSpacing(2).frame(width: 280, alignment: .leading).fixedSize(horizontal: false, vertical: true).padding(16) }
    }
}
extension PageHeader where Trailing == EmptyView { init(title: String, detail: String) { self.init(title: title, detail: detail) { EmptyView() } } }

/// The scrolling part of a page. Lists sit on one pane of glass; pages made of cards go without it.
struct Page<Content: View>: View {
    @EnvironmentObject var m: Model
    var pane = true
    @ViewBuilder var content: Content
    var body: some View {
        let list = ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, pane ? 14 : Metric.gutter - Metric.row).padding(.top, pane ? 6 : 0).padding(.bottom, m.chosen.isEmpty ? 20 : 92)
        }.scrollContentBackground(.hidden)
        if pane { list.clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous)).pane().padding(.horizontal, Metric.gutter - 14).padding(.bottom, 22) } else { list }
    }
}

struct GroupTitle<Trailing: View>: View {
    let title: String
    var detail = ""
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.middle).layoutPriority(1)
            Text(detail).font(.system(size: 12)).foregroundStyle(Color.quiet).lineLimit(1)
            Spacer(minLength: 8)
            trailing.font(.system(size: 13, weight: .medium)).foregroundStyle(Color.quiet).padding(.trailing, 30)   // lines up with the sizes below
        }.padding(.horizontal, Metric.row).padding(.top, 20).padding(.bottom, 6)
    }
}

/// Every list in the app uses this row: a quiet line that lights up under the pointer.
struct Row<Inside: View>: View {
    @EnvironmentObject var m: Model
    var picked = false
    var path: String?
    var ask: Question?
    var tap: (() -> Void)?
    @ViewBuilder var content: Inside
    @State private var over = false
    var body: some View {
        HStack(spacing: 14) {
            content
            if let ask { AskButton(question: ask, shown: over) }
            if let path {
                Button { reveal(path) } label: { Image(systemName: "arrow.up.forward").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.quiet).frame(width: 22, height: 22).contentShape(Rectangle()) }
                    .buttonStyle(.plain).opacity(over ? 1 : 0).help("Show in Finder").accessibilityLabel("Show in Finder")
            }
        }
        .padding(.leading, Metric.row).padding(.trailing, path == nil ? Metric.row : 4).padding(.vertical, 9)
        .background(picked ? Color.white.opacity(0.16) : over ? Color.white.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .contentShape(Rectangle()).onHover { over = $0 }
        .modifier(Tap(action: tap))
        .contextMenu {
            if let path {
                Button("Show in Finder") { reveal(path) }
                Button(m.kept.contains(path) ? "Allow this again" : "Always leave this alone") { m.keep(path, !m.kept.contains(path)) }
            }
        }
    }
    private struct Tap: ViewModifier {
        let action: (() -> Void)?
        func body(content: Content) -> some View { if let action { content.onTapGesture(perform: action) } else { content } }
    }
}

/// Name over a quieter second line.
struct TwoLines: View {
    let title: String, detail: String
    var color: Color = .quiet
    var full: String?
    /// Cut sentences at the end and paths in the middle.
    var tail = false
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.middle)
            if !detail.isEmpty { Text(detail).font(.system(size: 12)).foregroundStyle(color).lineLimit(1).truncationMode(tail ? .tail : .middle) }
        }.help(full ?? detail)
    }
}

struct Bytes: View {
    let value: Int64
    var body: some View { Text(size(value)).monospacedDigit().fixedSize() }
}
struct RowBytes: View {
    let value: Int64
    var body: some View { Bytes(value: value).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Color.ink).frame(width: 78, alignment: .trailing) }
}

extension Safety {
    var label: String { switch self { case .rebuilds: "Rebuilds itself"; case .downloads: "Downloads again"; case .review: "Check first" } }
    var meaning: String { switch self { case .rebuilds: "Safe. The app makes it again by itself."; case .downloads: "Safe, but it has to be downloaded or built again when you need it."; case .review: "Only you know if you still need it." } }
    var color: Color { switch self { case .rebuilds: Color(0x7DF0C2); case .downloads: Color(0xFFD36E); case .review: Color(0xFF9DB6) } }
}
struct SafetyTag: View {
    let safety: Safety
    var keep = false, brief = false
    var body: some View {
        // The colour says it. Words are kept for what needs care.
        HStack(spacing: 7) { Circle().fill(keep ? Color.quiet : safety.color).frame(width: 8, height: 8); if keep || safety == .review && !brief { Text(keep ? "Keep" : safety.label).font(.system(size: 12)).foregroundStyle(Color.quiet) } }
            .frame(width: brief ? 8 : 82, alignment: .leading).help(keep ? "Keep this" : safety.meaning).accessibilityElement(children: .ignore).accessibilityLabel(keep ? "Keep" : safety.label)
    }
}

extension Advice {
    var label: String { switch level { case .safe: "Safe"; case .again: "Downloads again"; case .likely: "Probably safe"; case .check: "Check first" } }
    var color: Color { switch level { case .safe: Color(0x7DF0C2); case .again: Color(0xFFD36E); case .likely: Color(0xC9E87A); case .check: Color(0xFF9DB6) } }
    var symbol: String { switch level { case .safe: "checkmark.circle.fill"; case .again: "arrow.down.circle.fill"; case .likely: "checkmark.circle"; case .check: "eye.circle.fill" } }
}
/// The verdict on one item: a sign and two words at most.
struct AdviceTag: View {
    let advice: Advice
    var brief = false
    var body: some View {
        HStack(spacing: 6) { Image(systemName: advice.symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(advice.color); if !brief { Text(advice.label).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.ink).lineLimit(1) } }
            .frame(width: brief ? 16 : 122, alignment: .leading).help(advice.reason).accessibilityElement(children: .ignore).accessibilityLabel("\(advice.label). \(advice.reason)")
    }
}

/// Size and age, chosen together. Both have to fit.
struct SieveBar: View {
    @Binding var sieve: Sieve
    var ageWord = "Unused"
    static let sizes: [(String, Int64)] = [("Any size", 0), ("Over 10 MB", 10_000_000), ("Over 100 MB", 100_000_000), ("Over 500 MB", 500_000_000), ("Over 1 GB", 1_000_000_000), ("Over 5 GB", 5_000_000_000)]
    private var ages: [(String, Double)] { [("Any date", 0), ("\(ageWord) for 2 weeks", 14), ("\(ageWord) for 1 month", 30), ("\(ageWord) for 3 months", 90), ("\(ageWord) for 6 months", 180), ("\(ageWord) for 1 year", 365), ("\(ageWord) for 2 years", 730)] }
    var body: some View {
        HStack(spacing: 8) {
            QuietMenu(title: Self.sizes.first { $0.1 == sieve.bytes }?.0 ?? "Any size", lit: sieve.bytes > 0) { Picker("Size", selection: $sieve.bytes) { ForEach(Self.sizes, id: \.1) { Text($0.0).tag($0.1) } }.pickerStyle(.inline).labelsHidden() }
            QuietMenu(title: ages.first { $0.1 == sieve.days }?.0 ?? "Any date", lit: sieve.days > 0) { Picker("Date", selection: $sieve.days) { ForEach(ages, id: \.1) { Text($0.0).tag($0.1) } }.pickerStyle(.inline).labelsHidden() }
            if !sieve.isOpen { Button { sieve = Sieve() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Color.quiet) }.buttonStyle(.plain).help("Show everything").accessibilityLabel("Clear filters") }
        }.fixedSize()
    }
}
/// How much a filter leaves.
struct Matches: View {
    let count: Int, bytes: Int64
    var body: some View { Text("\(plural(count, "item")), \(size(bytes))").font(.system(size: 13)).monospacedDigit().foregroundStyle(Color.quiet).fixedSize() }
}

struct Empty: View {
    @EnvironmentObject var m: Model
    let symbol: String, title: String, detail: String
    var action: (String, () -> Void)?
    var body: some View {
        VStack(spacing: 8) {
            Badge(screen: m.screen, size: 132).padding(.bottom, 22)
            Text(title).font(.system(size: 26, weight: .semibold)).tracking(-0.3).foregroundStyle(Color.ink)
            Text(detail).font(.system(size: 13)).foregroundStyle(Color.quiet).multilineTextAlignment(.center).frame(maxWidth: 360)
            if let action { Button(action.0, action: action.1).buttonStyle(.primaryLarge).padding(.top, 14) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct Working: View {
    @EnvironmentObject var m: Model
    let title: String
    var detail: String?
    var value: Double?
    var stop: (() -> Void)?
    var body: some View {
        VStack(spacing: 16) {
            Badge(screen: m.screen, size: 132).padding(.bottom, 12)
            Text(title).font(.system(size: 26, weight: .semibold)).tracking(-0.3).foregroundStyle(Color.ink)
            ProgressBar(value: value).frame(width: 280)
            if let detail { Text(detail).font(.system(size: 13)).monospacedDigit().foregroundStyle(Color.quiet) }
            if let stop { Button("Stop", action: stop).buttonStyle(.quiet).padding(.top, 6) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
struct ProgressBar: View {
    var value: Double?
    var body: some View {
        if let value {
            GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(Color.soft); Capsule().fill(Color.deep).frame(width: max(6, g.size.width * min(1, value))) } }
                .frame(height: 6).accessibilityElement().accessibilityLabel("Progress").accessibilityValue("\(Int(value * 100)) percent")
        } else { ProgressView().progressViewStyle(.linear).tint(.deep) }
    }
}
