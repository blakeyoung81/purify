import SwiftUI
import PurifyCore

/// With the menu bar view off, closing the window quits the app. With it on, Purify stays for the menu bar.
@MainActor final class Delegate: NSObject, NSApplicationDelegate {
    static var stays = false
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !Self.stays }
}

/// Whether the menu bar view is on. Kept apart from the model, so the app's windows and menus are not rebuilt at every change.
@MainActor final class MenuSwitch: ObservableObject {
    static let shared = MenuSwitch()
    let allowed = ProcessInfo.processInfo.environment["PURIFY_HOME"] == nil && !CommandLine.arguments.contains("--snapshots")
    @Published private(set) var on: Bool
    init() { on = allowed && UserDefaults.standard.object(forKey: "menuBar") as? Bool ?? true; Delegate.stays = on }
    /// SwiftUI writes the same value back while it builds the menu bar, so only a real change counts.
    var binding: Binding<Bool> { Binding { self.on } set: { v in if v != self.on, self.allowed { self.on = v; Delegate.stays = v; UserDefaults.standard.set(v, forKey: "menuBar") } } }
}

struct PurifyApp: App {
    @NSApplicationDelegateAdaptor private var delegate: Delegate
    @State private var m = Model()
    @ObservedObject private var menu = MenuSwitch.shared
    var body: some Scene {
        Window("Purify", id: "main") {
            RootView().environmentObject(m).frame(minWidth: 960, minHeight: 640).task { await Snapshots.runIfAsked(m) }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1140, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) { Button("Scan again") { Task { await m.scan() } }.keyboardShortcut("r") }
            CommandMenu("Go") { GoMenu(m: m) }
            CommandMenu("Cleanup") { ReviewItem(m: m) }
        }
        MenuBarExtra(isInserted: menu.binding) { MenuPanel().environmentObject(m) } label: { MenuLabel(m: m) }.menuBarExtraStyle(.window)
    }
}

private struct GoMenu: View {
    @ObservedObject var m: Model
    var body: some View {
        ForEach(Array(Screen.allCases.enumerated()), id: \.element) { i, s in
            Button(s.rawValue) { m.screen = s }.keyboardShortcut(i < 9 ? KeyboardShortcut(KeyEquivalent(Character("\(i + 1)"))) : nil)
        }
    }
}
private struct ReviewItem: View {
    @ObservedObject var m: Model
    var body: some View { Button("Review chosen items") { m.reviewing = true }.keyboardShortcut(.return, modifiers: .command).disabled(m.chosen.isEmpty) }
}
private struct MenuLabel: View {
    @ObservedObject var m: Model
    var body: some View { Image(systemName: "drop.halffull"); Text(size(m.space.free)) }
}

struct RootView: View {
    @EnvironmentObject var m: Model
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        HStack(spacing: 0) {
            Sidebar().frame(width: 246)
            detail
        }
        .blur(radius: m.reviewing ? 9 : 0)
        .background { Backdrop(screen: m.screen).id(m.screen).transition(.opacity) }.background(ClearWindow())
        .animation(still ? nil : .easeInOut(duration: 0.35), value: m.screen)
        .overlay { if m.reviewing { ReviewSheet().environmentObject(m).transition(.opacity) } }.animation(.easeOut(duration: 0.18), value: m.reviewing)
        .overlay { BurnLayer() }
        .coordinateSpace(.named("window")).ignoresSafeArea().tint(.white).preferredColorScheme(.dark)
        .alert("Purify", isPresented: Binding { m.notice != nil } set: { if !$0 { m.notice = nil } }) { Button("OK") {} } message: { Text(m.notice ?? "") }
    }

    var detail: some View {
        Group {
            if m.screen.needsScan && m.phase != .ready {
                if case .working(let what) = m.phase { Working(title: what) { m.stop() } }
                else { Empty(symbol: m.screen.symbol, title: "Scan first", detail: "One read-only scan fills in every screen.", action: ("Scan this Mac", { Task { await m.scan() } })) }
            } else {
                switch m.screen {
                case .overview: OverviewView()
                case .smart: SmartView()
                case .junk: JunkView()
                case .ai: AIToolsView()
                case .downloads: DownloadsView()
                case .cloud: CloudView()
                case .speed: SpeedView()
                case .permissions: PermissionsView()
                case .big: BigFilesView()
                case .duplicates: DuplicatesView()
                case .photos: PhotosView()
                case .map: MapView()
                case .apps: AppsView()
                case .startup: StartupView()
                case .history: HistoryView()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) { if !m.chosen.isEmpty { tray.padding(20).transition(.move(edge: .bottom).combined(with: .opacity)) } }
        .animation(.easeOut(duration: 0.2), value: m.chosen.isEmpty)
    }

    /// One tray for the whole app, so choices from different screens are reviewed together.
    var tray: some View {
        let c = m.chosen
        return HStack(spacing: 10) {
            Text(size(m.chosenBytes)).font(.system(size: 17, weight: .semibold)).monospacedDigit().foregroundStyle(Color.ink)
            Text(plural(c.count, "item")).font(.system(size: 13)).foregroundStyle(Color.quiet)
            Spacer(minLength: 40)
            Button("Clear choices") { m.clearPicks() }.buttonStyle(.quiet); Button("Review") { m.reviewing = true }.buttonStyle(.primary)
        }
        .padding(.leading, 18).padding(.trailing, 11).frame(height: 52).frame(maxWidth: 520)
        .floating(17)
    }
}

struct Sidebar: View {
    @EnvironmentObject var m: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 9) { Drip(size: 30); Text("Purify").font(.system(size: 17, weight: .bold)).tracking(-0.2).foregroundStyle(Color.ink) }.padding(.leading, 7).padding(.bottom, 12)
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    link(.overview); link(.smart)
                    title("Free up space"); link(.junk); link(.ai); link(.downloads); link(.big); link(.duplicates); link(.photos); link(.cloud)
                    title("Look around"); link(.map); link(.apps); link(.startup); link(.speed); link(.permissions)
                    title("Undo"); link(.history)
                }
            }
            if let d = m.scannedAt {
                Button { Task { await m.scan() } } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .medium)).frame(width: 20)
                        Text("Scan again").font(.system(size: 13)); Spacer()
                        Text(d.formatted(date: .omitted, time: .shortened)).font(.system(size: 11)).monospacedDigit()
                    }.foregroundStyle(Color.quiet).padding(.horizontal, 10).frame(height: 32).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(m.phase != .ready).help("Last scanned at \(d.formatted(date: .omitted, time: .shortened))")
            }
        }
        .padding(.horizontal, 12).padding(.top, 46).padding(.bottom, 12).frame(maxHeight: .infinity).background(Color.white.opacity(0.06))
        .overlay(alignment: .trailing) { LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom).frame(width: 1) }
    }
    func title(_ t: String) -> some View { Text(t).font(.system(size: 11, weight: .medium)).foregroundStyle(Color.quiet).padding(.leading, 10).padding(.top, 11).padding(.bottom, 3) }
    func link(_ s: Screen) -> some View {
        let on = m.screen == s
        return Button { m.screen = s } label: {
            HStack(spacing: 10) {
                Badge(screen: s, size: 23)
                Text(s.rawValue).font(.system(size: 13, weight: on ? .semibold : .regular)).foregroundStyle(Color.ink).lineLimit(1).fixedSize()
                Spacer(minLength: 4)
                if let b = m.bytes(for: s), b > 0 { Text(size(b)).font(.system(size: 11)).monospacedDigit().fixedSize().foregroundStyle(Color.quiet) }
            }.padding(.horizontal, 10).frame(height: 31).background { if on { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(0.17)).overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.22))) } }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The last look before anything goes. Confirming burns this card away and shows what is behind it.
struct ReviewSheet: View {
    @EnvironmentObject var m: Model
    @State private var confirmDelete = false
    @State private var cloud: Set<String> = []
    var body: some View {
        let h = m.screen.hues
        ZStack {
            Color.black.opacity(0.42).contentShape(Rectangle()).onTapGesture {}
            VStack(alignment: .leading, spacing: 0) { if let r = m.lastResult { result(r) } else { review } }
                .frame(width: 640, height: 560)
                .background(LinearGradient(colors: [Color(h.mid), Color(h.dark)], startPoint: .topTrailing, endPoint: .bottomLeading).opacity(0.94), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous)).pane(24, film: 0.05)
                .shadow(color: .black.opacity(0.4), radius: 40, y: 20).burnable("review")
        }.accessibilityAddTraits(.isModal)
    }
    private func dismiss() { m.reviewing = false }
    func heading(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 22, weight: .bold)).tracking(-0.2).foregroundStyle(Color.ink)
            Text(detail).font(.system(size: 13)).foregroundStyle(Color.quiet)
        }.padding(.horizontal, 28).padding(.top, 28).padding(.bottom, 14)
    }
    func footer<B: View>(@ViewBuilder _ buttons: () -> B) -> some View {
        VStack(spacing: 0) { Color.line.frame(height: 1); HStack(spacing: 8) { buttons() }.padding(.horizontal, 20).padding(.vertical, 14) }
    }
    var review: some View {
        let c = m.chosen, inCloud = c.filter { cloud.contains($0.path) }
        return Group {
            heading("Move \(plural(c.count, "item")) to the Trash?", "They burn on screen only. Everything goes to the Trash, and you can put it back.")
            if !inCloud.isEmpty {
                Label("\(inCloud.count) \(inCloud.count == 1 ? "item is" : "items are") in iCloud Drive. Removing \(inCloud.count == 1 ? "it" : "them") here also removes \(inCloud.count == 1 ? "it" : "them") from your other devices.", systemImage: "icloud")
                    .font(.system(size: 13)).foregroundStyle(Color.buoy).padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Color.buoy.opacity(0.1), in: RoundedRectangle(cornerRadius: 10)).padding(.horizontal, 28).padding(.bottom, 8)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(c) { p in
                        Row {
                            ItemPicture(path: p.path)
                            if let why = m.refusal(p.path) { TwoLines(title: p.title, detail: why + " It will be left alone.", color: .buoy, full: p.path) }
                            else { TwoLines(title: p.title, detail: shortPath(p.path, home: m.home), full: p.path) }
                            Spacer(minLength: 8); if cloud.contains(p.path) { Image(systemName: "icloud").foregroundStyle(Color.buoy) }
                            RowBytes(value: p.bytes)
                            Button { m.set(p.path, false, title: "", bytes: 0, source: "") } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.quiet).frame(width: 20, height: 20).contentShape(Rectangle()) }
                                .buttonStyle(.plain).help("Keep this").accessibilityLabel("Keep \(p.title)")
                        }
                    }
                }.padding(.horizontal, 18).padding(.bottom, 12)
            }
            footer { Spacer(); Button("Cancel") { dismiss() }.buttonStyle(.quiet).keyboardShortcut(.cancelAction); Button { Burner.shared.burn("review", tint: m.screen) { m.moveChosenToTrash(); return !(m.lastResult?.done.receipts.isEmpty ?? true) } } label: { Label("Burn \(size(m.chosenBytes))", systemImage: "flame.fill") }.buttonStyle(.burn).disabled(c.isEmpty).help("Moves them to the Trash") }
        }.task { let p = c.map(\.path); cloud = await Task.detached { Set(p.filter(Places.inICloud)) }.value }
    }
    func result(_ r: (done: Cleanup, refused: [Refusal])) -> some View {
        let waiting = r.done.receipts.contains { $0.state == .inTrash }, moved = r.done.receipts.count
        let title = moved == 0 ? "Nothing was moved" : waiting ? "Moved \(plural(moved, "item")) to the Trash" : r.done.receipts.allSatisfy { $0.state == .putBack } ? "Everything is back" : "Done"
        let detail = waiting ? "Nothing is lost yet. They take up \(size(r.done.bytesInTrash)) until you delete them for good." : "\(size(m.space.free)) is free now."
        return Group {
            if r.refused.isEmpty {
                VStack(spacing: 8) {
                    if moved == 0 { Image(systemName: "circle.slash").font(.system(size: 44, weight: .light)).foregroundStyle(Color.ink).padding(.bottom, 8) } else { Drip(size: 120).padding(.bottom, 14) }
                    Text(title).font(.system(size: 22, weight: .bold)).foregroundStyle(Color.ink); Text(detail).font(.system(size: 13)).foregroundStyle(Color.quiet)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                heading(title, detail)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        GroupTitle(title: "Left alone") { EmptyView() }
                        ForEach(r.refused) { x in Row { TwoLines(title: (x.path as NSString).lastPathComponent, detail: x.reason); Spacer() } }
                    }.padding(.horizontal, 18)
                }
            }
            footer {
                if waiting { Button("Put back") { m.putBack(r.done) }.buttonStyle(.quiet); Button("Delete for good…", role: .destructive) { confirmDelete = true }.buttonStyle(.quietWarning) }
                Spacer(); Button("Done") { dismiss() }.buttonStyle(.primary).keyboardShortcut(.defaultAction)
            }
        }.confirmationDialog("Delete \(size(r.done.bytesInTrash)) for good?", isPresented: $confirmDelete) { Button("Delete for good", role: .destructive) { Burner.shared.burn("review", tint: m.screen) { m.deleteForGood(r.done); return m.lastResult?.done.receipts.contains { $0.state == .deleted } ?? false } } } message: { Text("These items leave the Trash and can't be put back. Other things in your Trash are not touched.") }
    }
}
