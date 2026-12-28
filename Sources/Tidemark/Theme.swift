import SwiftUI
import TidemarkCore

// One cool neutral, one accent, one warning. Colour is only used where it means something.
extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { a in
            let v = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        })
    }
    static let page = Color(light: 0xFFFFFF, dark: 0x15181B)
    static let side = Color(light: 0xF5F7F8, dark: 0x101315)
    static let raised = Color(light: 0xFFFFFF, dark: 0x1F2428)
    static let soft = Color(light: 0xF0F3F4, dark: 0x22272B)
    static let line = Color(light: 0xE8ECEE, dark: 0x272D31)
    static let ink = Color(light: 0x12181B, dark: 0xF1F4F5)
    static let quiet = Color(light: 0x5F6B71, dark: 0x98A3A9)
    static let deep = Color(light: 0x0B7A80, dark: 0x4FC8C2)
    static let onDeep = Color(light: 0xFFFFFF, dark: 0x062523)
    static let buoy = Color(light: 0xC9430C, dark: 0xFF9466)
    /// Shades for the parts of the disk, strongest first.
    static let shades: [Color] = [.init(light: 0x0B7A80, dark: 0x4FC8C2), .init(light: 0x45A3A6, dark: 0x38999A), .init(light: 0x86C5C5, dark: 0x2A7276),
                                  .init(light: 0xB7DDDC, dark: 0x235358), .init(light: 0xCDD6DA, dark: 0x4A555B), .init(light: 0xE1E7E9, dark: 0x333C41)]
}

enum Metric { static let gutter: CGFloat = 40, top: CGFloat = 44, row: CGFloat = 10 }

// MARK: controls

struct PrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) var on
    var large = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: large ? 14 : 13, weight: .semibold)).foregroundStyle(on ? Color.onDeep : .quiet)
            .padding(.horizontal, large ? 20 : 14).frame(height: large ? 40 : 30)
            .background(on ? Color.deep : .soft, in: RoundedRectangle(cornerRadius: large ? 11 : 8)).opacity(c.isPressed ? 0.8 : 1)
    }
}
struct QuietButton: ButtonStyle {
    @Environment(\.isEnabled) var on
    var warns = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13, weight: .medium)).foregroundStyle(warns ? Color.buoy : .ink).lineLimit(1)
            .padding(.horizontal, 13).frame(height: 30)
            .background(Color.soft, in: RoundedRectangle(cornerRadius: 8)).opacity(!on ? 0.45 : c.isPressed ? 0.7 : 1)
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
                    RoundedRectangle(cornerRadius: 5.5).strokeBorder(c.isOn ? .clear : Color.quiet.opacity(0.55), lineWidth: 1.25)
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
        }.padding(.horizontal, 10).frame(width: 200, height: 30).background(Color.soft, in: RoundedRectangle(cornerRadius: 8))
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
    @ViewBuilder var items: Items
    var body: some View {
        Menu { items } label: { HStack(spacing: 6) { Text(title); Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.quiet) } }
            .menuStyle(.button).buttonStyle(.quiet).menuIndicator(.hidden).fixedSize()
    }
}

/// Ticks a whole list, or clears it when everything is ticked.
struct SelectAll: View {
    @EnvironmentObject var m: Model
    let items: [Model.Item]
    var can: (Model.Item) -> Bool = { _ in true }
    var body: some View {
        let open = items.filter { can($0) || m.isPicked($0.path) }, all = !open.isEmpty && open.allSatisfy { m.isPicked($0.path) }
        Button(all ? "Deselect all" : "Select all") { for i in open where all || m.allowed(i.path) { m.set(i, !all) } }
            .buttonStyle(.plain).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.deep).disabled(open.isEmpty).fixedSize()
    }
}

/// A row that can be ticked, with what happens if it goes.
struct ItemRow: View {
    @EnvironmentObject var m: Model
    let item: Model.Item, among: [Model.Item]
    var body: some View {
        let on = m.binding(item, among: among)
        Row(picked: on.wrappedValue, path: item.path, tap: { m.tap(item, among: among) }) {
            Toggle("Remove \(item.title)", isOn: on).toggleStyle(.tick).labelsHidden()
            ItemPicture(path: item.path)
            TwoLines(title: item.title, detail: item.detail)
            Spacer(minLength: 8); if let s = item.safety { SafetyTag(safety: s) }; RowBytes(value: item.total)
        }
    }
}
/// The owning app's icon, an emoji for a known kind of folder, or the file's own icon.
struct ItemPicture: View {
    let path: String
    var body: some View {
        let parts = path.split(separator: "/").map(String.init)
        // The app that owns something in Library is named by one of the folders on the way down.
        if let l = parts.firstIndex(of: "Library"), let app = parts[(l + 1)...].lazy.compactMap({ Pictures.shared.appPath($0) }).first { Picture(name: "", app: app, size: 28) }
        else if path.contains("/Library/Logs/") { Picture(name: "logs", size: 28) }
        else if path.contains("/Caches/") || path.contains("/.cache/") { Picture(name: "caches", size: 28) }
        else if path.contains("/Library/Developer/") { Picture(name: "developer", size: 28) }
        else if path.contains("/.npm") || path.contains("/.gradle") || path.contains("/.cargo") { Picture(name: ".npm", size: 28) }
        else { Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 28, height: 28).accessibilityHidden(true) }
    }
}

// MARK: page parts

struct PageHeader<Trailing: View>: View {
    let title: String, detail: String
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 28, weight: .bold)).tracking(-0.4).foregroundStyle(Color.ink)
                Text(detail).font(.system(size: 13)).foregroundStyle(Color.quiet).lineLimit(3)
            }
            Spacer(minLength: 12)
            HStack(spacing: 8) { trailing }.padding(.top, 3)
        }.padding(.horizontal, Metric.gutter).padding(.top, Metric.top).padding(.bottom, 18)
    }
}
extension PageHeader where Trailing == EmptyView { init(title: String, detail: String) { self.init(title: title, detail: detail) { EmptyView() } } }

/// The scrolling part of a page. Rows fade out under the header instead of being cut by it.
struct Page<Content: View>: View {
    @EnvironmentObject var m: Model
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, Metric.gutter - Metric.row).padding(.top, 10).padding(.bottom, m.chosen.isEmpty ? 32 : 100)
        }
        .overlay(alignment: .top) { LinearGradient(colors: [.page, .page.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 12).allowsHitTesting(false) }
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
        }.padding(.horizontal, Metric.row).padding(.top, 26).padding(.bottom, 8)
    }
}

/// Every list in the app uses this row: a quiet line that lights up under the pointer.
struct Row<Inside: View>: View {
    var picked = false
    var path: String?
    var tap: (() -> Void)?
    @ViewBuilder var content: Inside
    @State private var over = false
    var body: some View {
        HStack(spacing: 14) {
            content
            if let path {
                Button { reveal(path) } label: { Image(systemName: "arrow.up.forward").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.quiet).frame(width: 22, height: 22).contentShape(Rectangle()) }
                    .buttonStyle(.plain).opacity(over ? 1 : 0).help("Show in Finder").accessibilityLabel("Show in Finder")
            }
        }
        .padding(.leading, Metric.row).padding(.trailing, path == nil ? Metric.row : 4).padding(.vertical, 9)
        .background(picked ? Color.deep.opacity(0.09) : over ? Color.soft.opacity(0.7) : .clear, in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle()).onHover { over = $0 }
        .modifier(Tap(action: tap))
        .contextMenu { if let path { Button("Show in Finder") { reveal(path) } } }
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
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.middle)
            Text(detail).font(.system(size: 12)).foregroundStyle(color).lineLimit(1).truncationMode(.middle)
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
    var color: Color { switch self { case .rebuilds: .deep; case .downloads: Color(light: 0xC58A12, dark: 0xE9B955); case .review: Color(light: 0xC23B5A, dark: 0xF28BA3) } }
}
struct SafetyTag: View {
    let safety: Safety
    var keep = false
    var body: some View {
        HStack(spacing: 7) { Circle().fill(keep ? Color.quiet : safety.color).frame(width: 7, height: 7); Text(keep ? "Keep" : safety.label).font(.system(size: 12)).foregroundStyle(Color.quiet) }.frame(width: 118, alignment: .leading)
    }
}

struct Empty: View {
    let symbol: String, title: String, detail: String
    var action: (String, () -> Void)?
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 30, weight: .light)).foregroundStyle(Color.deep).frame(height: 40).padding(.bottom, 6)
            Text(title).font(.system(size: 20, weight: .semibold)).foregroundStyle(Color.ink)
            Text(detail).font(.system(size: 13)).foregroundStyle(Color.quiet).multilineTextAlignment(.center).frame(maxWidth: 360)
            if let action { Button(action.0, action: action.1).buttonStyle(.primaryLarge).padding(.top, 14) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct Working: View {
    let title: String
    var detail: String?
    var value: Double?
    var stop: (() -> Void)?
    var body: some View {
        VStack(spacing: 16) {
            Text(title).font(.system(size: 20, weight: .semibold)).foregroundStyle(Color.ink)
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
