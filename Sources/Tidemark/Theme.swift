import SwiftUI
import TidemarkCore

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { a in
            let v = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        })
    }
    static let deep = Color(light: 0x0B5F66, dark: 0x46BDB9)
    static let buoy = Color(light: 0xD9480F, dark: 0xFF8A4C)
    static let page = Color(light: 0xF7F9F8, dark: 0x111A1C)
    static let card = Color(light: 0xFFFFFF, dark: 0x1A2527)
    static let line = Color(light: 0xDDE5E3, dark: 0x2B393B)
    /// Surface to seabed. Each layer is one part of the disk.
    static let strata: [Color] = [.init(light: 0x4FB3B0, dark: 0x3E9C99), .init(light: 0x36999B, dark: 0x318488), .init(light: 0x237F86, dark: 0x276E75),
                                  .init(light: 0x176670, dark: 0x1F5A63), .init(light: 0x104F5B, dark: 0x194852), .init(light: 0x0B3A47, dark: 0x133842), .init(light: 0x082A36, dark: 0x0E2A33)]
}

extension Safety {
    var label: String { switch self { case .rebuilds: "Rebuilds itself"; case .downloads: "Downloads again"; case .review: "Check first" } }
    var symbol: String { switch self { case .rebuilds: "arrow.triangle.2.circlepath"; case .downloads: "arrow.down.circle"; case .review: "eye" } }
    var color: Color { switch self { case .rebuilds: .deep; case .downloads: Color(light: 0x8A5A00, dark: 0xE8B54A); case .review: Color(light: 0xA2314B, dark: 0xF08AA0) } }
}

struct SafetyTag: View {
    let safety: Safety
    var body: some View {
        Label(safety.label, systemImage: safety.symbol).font(.caption.weight(.medium)).foregroundStyle(safety.color)
            .padding(.horizontal, 8).padding(.vertical, 3).background(safety.color.opacity(0.12), in: Capsule()).fixedSize()
    }
}

struct Bytes: View {
    let value: Int64
    var body: some View { Text(size(value)).monospacedDigit().fixedSize() }
}

struct PageHeader<Trailing: View>: View {
    let title: String, detail: String
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 26, weight: .semibold))
                Text(detail).foregroundStyle(.secondary).lineLimit(3)
            }
            Spacer(minLength: 12)
            trailing
        }.padding(.horizontal, 28).padding(.top, 24).padding(.bottom, 16)
    }
}
extension PageHeader where Trailing == EmptyView { init(title: String, detail: String) { self.init(title: title, detail: detail) { EmptyView() } } }

struct Empty: View {
    let symbol: String, title: String, detail: String
    var action: (String, () -> Void)?
    var body: some View {
        ContentUnavailableView { Label(title, systemImage: symbol) } description: { Text(detail) } actions: {
            if let action { Button(action.0, action: action.1).buttonStyle(.borderedProminent) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct RevealButton: View {
    let path: String
    var body: some View {
        Button { reveal(path) } label: { Image(systemName: "magnifyingglass.circle") }.buttonStyle(.borderless).help("Show in Finder").accessibilityLabel("Show in Finder")
    }
}
