import SwiftUI
import PurifyCore

/// Live readings. Measures only while a view that shows them is on screen.
@MainActor final class Live: ObservableObject {
    @Published var now: Vitals?
    @Published var apps: [Busy] = []
    private let meter = Meter()
    func run() async {
        while !Task.isCancelled {
            let meter = meter
            (now, apps) = await Task.detached { (meter.read(), meter.busiest()) }.value
            try? await Task.sleep(for: .seconds(apps.contains { $0.cpu > 0 } ? 3 : 1))
        }
    }
    static func quit(_ b: Busy) { for a in NSWorkspace.shared.runningApplications where a.bundleURL?.path == b.bundle { a.terminate() } }
    static func canQuit(_ b: Busy) -> Bool { b.bundle != nil && b.bundle != Bundle.main.bundlePath && NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.path == b.bundle && $0.activationPolicy == .regular && $0.bundleIdentifier != "com.apple.finder" } }
}
extension Vitals {
    var pressureWord: String { switch pressure { case .normal: "Fine"; case .high: "Getting tight"; case .critical: "Very tight" } }
    var pressureColor: Color { pressure == .normal ? Color(0x7DF0C2) : .buoy }
    var awake: String { let h = Int(uptime / 3600); return h < 48 ? plural(max(1, h), "hour") : plural(h / 24, "day") }
    func rate(_ b: Double) -> String { b < 1000 ? "0 KB/s" : size(Int64(b)) + "/s" }
}

struct SpeedView: View {
    @EnvironmentObject var m: Model
    @StateObject private var live = Live()
    @ObservedObject private var menu = MenuSwitch.shared
    @State private var byCPU = false
    @State private var quitting: Busy?
    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Right now", detail: "What your Mac is busy with right now. Quitting an app you don't need is the fix that lasts.") { Toggle(isOn: menu.binding) { Text("Show in menu bar").font(.system(size: 13)).foregroundStyle(Color.ink).fixedSize() }.toggleStyle(.labelledTick).padding(.top, 5).disabled(!menu.allowed) }
            if let v = live.now {
                Page(pane: false) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 3), spacing: 14) {
                        gauge("Memory", v.pressureWord, "\(size(v.memoryUsed)) of \(size(v.memoryTotal)) in use", Double(v.memoryUsed) / Double(max(1, v.memoryTotal)), v.pressureColor)
                        gauge("Processor", "\(Int(v.cpu * 100))%", v.hot ? "Running hot, so macOS is slowing it down" : "Temperature is fine", v.cpu, v.hot ? .buoy : Color(0x7DF0C2))
                        gauge("Disk used as memory", size(v.swap), v.swap > 4_000_000_000 ? "A restart gives this space back" : "Normal", nil, .deep)
                        if let b = v.battery { gauge("Battery", "\(b.percent)%", [b.charging ? "Charging" : b.plugged ? "Plugged in" : "On battery", b.health.map { "\($0)% of its original capacity" }, b.cycles.map { plural($0, "cycle") }].compactMap { $0 }.joined(separator: ", "), Double(b.percent) / 100, b.percent < 15 && !b.plugged ? .buoy : Color(0x7DF0C2)) }
                        gauge("Network", "↓ \(v.rate(v.down))", "↑ \(v.rate(v.up))", nil, .deep)
                        gauge("Since last restart", v.awake, v.uptime > 14 * 86400 ? "A restart may help if things feel slow" : "No need to restart", nil, .deep)
                    }.padding(.horizontal, Metric.row).padding(.top, 4)
                    GroupTitle(title: "Busiest apps", detail: "Each app with everything it runs. macOS's own programs aren't measured.") { Choice(options: [("Memory", false), ("Processor", true)], pick: $byCPU) }
                    ForEach((byCPU ? live.apps.sorted { $0.cpu > $1.cpu } : live.apps).prefix(12)) { b in row(b, v) }
                }
            } else { Working(title: "Taking a reading") }
        }
        .task { await live.run() }
        .confirmationDialog("Quit \(quitting?.name ?? "")?", isPresented: Binding { quitting != nil } set: { if !$0 { quitting = nil } }, presenting: quitting) { b in Button("Quit \(b.name)") { Live.quit(b) } } message: { _ in Text("The app closes normally and can ask you to save first.") }
    }
    func gauge(_ title: String, _ value: String, _ detail: String, _ part: Double?, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.quiet)
            Text(value).font(.system(size: 21, weight: .bold)).tracking(-0.3).monospacedDigit().foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.7).padding(.top, 5)
            GeometryReader { g in if let part { ZStack(alignment: .leading) { Capsule().fill(Color.line); Capsule().fill(color).frame(width: max(5, g.size.width * min(1, part))) } } }.frame(height: 5).padding(.vertical, 9)
            Text(detail).font(.system(size: 12)).foregroundStyle(Color.quiet).lineLimit(2, reservesSpace: true)
        }.padding(15).frame(maxWidth: .infinity, alignment: .leading).pane().accessibilityElement(children: .combine)
    }
    func row(_ b: Busy, _ v: Vitals) -> some View {
        Row(ask: Question(app: b.name, path: b.bundle, id: "run:" + b.path)) {
            if let a = b.bundle { Picture(name: b.name, app: a, size: 30) } else if let e = Pictures.shared.hint(b.name.replacingOccurrences(of: " ", with: ".")) { Picture(name: e, size: 30) } else { Image(systemName: "terminal").font(.system(size: 15)).foregroundStyle(Color.quiet).frame(width: 30, height: 30) }
            TwoLines(title: b.name, detail: b.pids.count == 1 ? "1 program" : "\(b.pids.count) programs", full: b.path); Spacer(minLength: 8)
            if Live.canQuit(b) { Button("Quit") { quitting = b }.buttonStyle(.quiet) }
            Text("\(Int(b.cpu * 100))%").font(.system(size: 13)).monospacedDigit().foregroundStyle(Color.quiet).frame(width: 52, alignment: .trailing).help("100% is one processor core")
            RowBytes(value: b.memory)
        }
    }
}

/// The small view under the menu bar icon.
struct MenuPanel: View {
    @EnvironmentObject var m: Model
    @StateObject private var live = Live()
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) { Drip(size: 26); VStack(alignment: .leading, spacing: 1) { Text("\(size(m.space.free)) free").font(.system(size: 15, weight: .bold)); Text("of \(size(m.space.total))").font(.system(size: 11)).foregroundStyle(Color.quiet) }; Spacer() }
            if let t = m.threats.first {
                Button { open(.malware) } label: { HStack(spacing: 9) { Image(systemName: "exclamationmark.shield.fill").foregroundStyle(Color.buoy); VStack(alignment: .leading, spacing: 1) { Text(plural(m.threats.count, "threat")).fontWeight(.semibold); Text(t.title).font(.system(size: 11)).foregroundStyle(Color.quiet).lineLimit(1) }; Spacer(); Image(systemName: "chevron.right").foregroundStyle(Color.quiet) }.font(.system(size: 12.5)).padding(11).pane(12).contentShape(Rectangle()) }.buttonStyle(.plain)
            }
            if let v = live.now {
                VStack(spacing: 8) {
                    line("memorychip", "Memory", v.pressureWord, v.pressureColor); line("cpu", "Processor", "\(Int(v.cpu * 100))%", v.hot ? .buoy : .ink)
                    if let b = v.battery { line(b.charging ? "battery.100percent.bolt" : "battery.75percent", "Battery", "\(b.percent)%", b.percent < 15 && !b.plugged ? .buoy : .ink) }
                    line("network", "Network", "↓ \(v.rate(v.down))", .ink)
                }.padding(11).pane(12)
                Text("Using the most memory").font(.system(size: 11, weight: .medium)).foregroundStyle(Color.quiet)
                ForEach(live.apps.prefix(3)) { b in HStack(spacing: 8) { Picture(name: b.name, app: b.bundle, size: 18); Text(b.name).lineLimit(1); Spacer(); Bytes(value: b.memory).foregroundStyle(Color.quiet) }.font(.system(size: 12.5)) }
            }
            HStack(spacing: 8) { Button("Smart Scan") { open(.smart); Task { await m.smartScan() } }.buttonStyle(.primary); Button("Open") { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }.buttonStyle(.quiet); Spacer(); Button("Quit") { NSApp.terminate(nil) }.buttonStyle(.quiet) }.padding(.top, 2)
        }.padding(16).frame(width: 290).foregroundStyle(Color.ink).background(Backdrop(screen: .overview)).tint(.white).preferredColorScheme(.dark)
            .task { m.space = DiskSpace.now(m.home); await live.run() }
    }
    func open(_ s: Screen) { m.screen = s; openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
    func line(_ symbol: String, _ name: String, _ value: String, _ color: Color) -> some View { HStack(spacing: 8) { Image(systemName: symbol).foregroundStyle(Color.quiet).frame(width: 18); Text(name); Spacer(); Text(value).fontWeight(.medium).monospacedDigit().foregroundStyle(color) }.font(.system(size: 12.5)) }
}
