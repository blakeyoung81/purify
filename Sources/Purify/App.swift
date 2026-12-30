import StoreKit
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
    let allowed = !Edition.store && ProcessInfo.processInfo.environment["PURIFY_HOME"] == nil && !CommandLine.arguments.contains("--snapshots")
    @Published private(set) var on: Bool
    init() { on = allowed && UserDefaults.standard.object(forKey: "menuBar") as? Bool ?? true; Delegate.stays = on }
    /// SwiftUI writes the same value back while it builds the menu bar, so only a real change counts.
    var binding: Binding<Bool> { Binding { self.on } set: { v in if v != self.on, self.allowed { self.on = v; Delegate.stays = v; UserDefaults.standard.set(v, forKey: "menuBar") } } }
}

struct PurifyApp: App {
    @NSApplicationDelegateAdaptor private var delegate: Delegate
    @State private var m = Model()
    @ObservedObject private var menu = MenuSwitch.shared
    @ObservedObject private var tips = Tip.shared
    var body: some Scene {
        Window("Purify", id: "main") {
            RootView().environmentObject(m).frame(minWidth: 960, minHeight: 640).task { if m.watching, Access.shared.step == nil, UserDefaults.standard.bool(forKey: "scannedMalware") { m.watch.start() }; if CommandLine.arguments.contains("--snapshots") { await Snapshots.runIfAsked(m) } else { m.carryOn() } }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1140, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) { Button("Scan again") { Task { await m.scan() } }.keyboardShortcut("r") }
            CommandGroup(replacing: .help) { if let tip = tips.link { Button("Leave a Tip…") { NSWorkspace.shared.open(tip) } } }
            CommandMenu("Go") { GoMenu(m: m) }
            CommandMenu("Cleanup") { ReviewItem(m: m) }
        }
        MenuBarExtra(isInserted: menu.binding) { MenuPanel().environmentObject(m) } label: { MenuLabel(m: m) }.menuBarExtraStyle(.window)
    }
}

/// Purify is free. A tip opens in the browser, unlocks nothing and is never asked for.
/// The store edition shows it only where Apple allows links to other ways to pay, which is the United States storefront.
@MainActor final class Tip: ObservableObject {
    static let shared = Tip()
    @Published private(set) var link: URL?
    init() {
        let page = URL(string: "https://buy.stripe.com/14A4gA2mY5vhcyWaPQ9MY00")
        if Edition.store { Task { if await Storefront.current?.countryCode == "USA" { link = page } } } else { link = page }
    }
}

private struct GoMenu: View {
    @ObservedObject var m: Model
    var body: some View {
        ForEach(Array(Section.allCases.enumerated()), id: \.element) { i, s in Button(s.rawValue) { m.go(s) }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)"))) }
        Divider()
        ForEach(Section.allCases.filter { $0.pages.count > 1 }) { s in Menu(s.rawValue) { ForEach(s.pages) { p in Button(p.rawValue) { m.screen = p } } } }
    }
}
private struct ReviewItem: View {
    @ObservedObject var m: Model
    var body: some View { Button("Review chosen items") { m.reviewing = true }.keyboardShortcut(.return, modifiers: .command).disabled(m.chosen.isEmpty) }
}
private struct MenuLabel: View {
    @ObservedObject var m: Model
    var body: some View { Image(systemName: m.threats.isEmpty ? "drop.halffull" : "exclamationmark.shield.fill"); Text(m.threats.isEmpty ? size(m.space.free) : plural(m.threats.count, "threat")) }
}

struct RootView: View {
    @EnvironmentObject var m: Model
    @Environment(\.accessibilityReduceMotion) private var still
    @ObservedObject private var access = Access.shared
    var body: some View {
        HStack(spacing: 0) {
            if let s = access.step { SetupView(step: s) } else {
                Rail().zIndex(1)
                detail
            }
        }
        .blur(radius: m.reviewing ? 9 : 0)
        .background { Backdrop(screen: page).id(page).transition(.opacity) }.background(ClearWindow())
        .animation(still ? nil : .easeInOut(duration: 0.35), value: page)
        .overlay { if m.reviewing { ReviewSheet().environmentObject(m).transition(.opacity) } }.animation(.easeOut(duration: 0.18), value: m.reviewing)
        .overlay { FlightLayer() }.overlay { BurnLayer() }
        .coordinateSpace(.named("window")).ignoresSafeArea().tint(.white).preferredColorScheme(.dark)
        .alert("Purify", isPresented: Binding { m.notice != nil } set: { if !$0 { m.notice = nil } }) { Button("OK") {} } message: { Text(m.notice ?? "") }
    }

    private var page: Screen { access.step == nil ? m.screen : .permissions }
    var detail: some View {
        Group {
            if !m.inside { Landing(section: m.section).id(m.section) } else
            if m.screen.needsScan && m.phase != .ready {
                if case .working(let what) = m.phase { Working(title: what) { m.stop() } }
                else { Empty(symbol: m.screen.symbol, title: "Scan first", detail: "One scan fills in every page.", action: ("Scan this Mac", { Task { await m.scan() } })) }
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
                case .malware: MalwareView()
                case .privacy: PrivacyView()
                case .updates: UpdatesView()
                case .upkeep: UpkeepView()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottomLeading) { if m.refreshing, !m.inside { again.padding(18) } else if !access.on, !m.inside { limited.padding(18) } }
        .onChange(of: access.step) { if $1 == nil { m.carryOn() } }
        .overlay(alignment: .bottom) { if m.inside, !m.chosen.isEmpty { tray.padding(20).transition(.move(edge: .bottom).combined(with: .opacity)) } }
        .animation(.easeOut(duration: 0.2), value: m.chosen.isEmpty)
    }

    /// A newer scan is running behind the results on screen.
    var again: some View {
        HStack(spacing: 9) { Ring(value: m.scanPart ?? -1, width: 2.5).frame(width: 14, height: 14); Text("Looking again").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.ink); Button { m.stop() } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.quiet).frame(width: 18, height: 18).contentShape(Rectangle()) }.buttonStyle(.plain).help("Stop and keep the last results").accessibilityLabel("Stop looking again") }
            .padding(.horizontal, 12).frame(height: 30).floating(15).help("The last results stay until the new ones are ready.")
    }
    /// The one quiet sign that something is missing.
    var limited: some View {
        Button { access.openSettings() } label: { Label(Edition.store ? "Choose your home folder" : "Some folders are left out", systemImage: "lock.fill").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.ink).padding(.horizontal, 12).frame(height: 30).floating(15) }
            .buttonStyle(.plain).help(Edition.store ? "Purify can only look at the folder you choose. Pick your home folder once." : "Without Full Disk Access, Purify leaves out other apps' folders, Mail, Photos and cloud drives, so macOS doesn't ask about each one. Click to turn it on.")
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

/// The last look before anything goes. Delete moves things to the Trash. Burn deletes them for good, and sets this card on fire.
struct ReviewSheet: View {
    @EnvironmentObject var m: Model
    @State private var confirmDelete = false
    @State private var confirmBurn = false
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
            heading("Remove \(plural(c.count, "item"))?", "Delete moves them to the Trash, where you can put them back. Burn deletes them for good.")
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
            footer {
                if m.burning { ProgressView().controlSize(.small); Text("Deleting for good…").font(.system(size: 13)).foregroundStyle(Color.quiet) }
                Spacer(); Button("Cancel") { dismiss() }.buttonStyle(.quiet).keyboardShortcut(.cancelAction).disabled(m.burning)
                Button { confirmBurn = true } label: { Label("Burn", systemImage: "flame.fill") }.buttonStyle(.burn).disabled(c.isEmpty || m.burning).help("Deletes them for good, also from the Trash")
                Button { m.moveChosenToTrash(); if m.lastResult?.done.receipts.contains(where: { $0.state == .inTrash }) == true { Flight.shared.go(from: "review") } } label: { Label("Delete", systemImage: "trash") }.buttonStyle(.primary).keyboardShortcut(.defaultAction).disabled(c.isEmpty || m.burning).help("Moves them to the Trash")
            }
        }.confirmationDialog("Burn \(plural(c.count, "item")), \(size(m.chosenBytes))?", isPresented: $confirmBurn) {
            Button("Burn for good", role: .destructive) { Task { await Burner.shared.burn("review", tint: m.screen) { await m.burnChosen() } } }
        } message: { Text((burnWarning(c).map { $0 + " " } ?? "") + "They are deleted from this Mac and don't stay in the Trash. This can't be undone.") }
        .task { let p = c.map(\.path); cloud = await Task.detached { Set(p.filter(Places.inICloud)) }.value }
    }
    /// Names what can't come back, when there is any among the chosen things.
    func burnWarning(_ c: [Pick]) -> String? { let n = c.filter { m.careful.contains($0.path) }.count; return n == 0 ? nil : "\(n) of these can't be made or downloaded again." }
    func result(_ r: (done: Cleanup, refused: [Refusal])) -> some View {
        let waiting = r.done.receipts.contains { $0.state == .inTrash }, moved = r.done.receipts.count
        let title = moved == 0 ? "Nothing was moved" : waiting ? "Moved \(plural(r.done.receipts.filter { $0.state == .inTrash }.count, "item")) to the Trash" : r.done.receipts.contains { $0.state == .deleted } ? "\(size(r.done.receipts.filter { $0.state == .deleted }.reduce(0) { $0 + $1.bytes })) burned" : r.done.receipts.allSatisfy { $0.state == .putBack } ? "Everything is back" : "Done"
        let detail = waiting ? "Nothing is lost yet. They take up \(size(r.done.bytesInTrash)) until you burn them or empty the Trash." : "\(size(m.space.free)) is free now."
        return Group {
            if r.refused.isEmpty {
                VStack(spacing: 8) {
                    if moved == 0 { Image(systemName: "circle.slash").font(.system(size: 44, weight: .light)).foregroundStyle(Color.ink).padding(.bottom, 8) } else { Papers(space: m.space, recover: 0, parts: Papers.plain, margin: 120, count: waiting ? min(24, 3 + r.done.receipts.count) : 1).frame(width: 160, height: 174).padding(.bottom, 24) }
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
                if waiting { Button("Put back") { m.putBack(r.done) }.buttonStyle(.quiet); Button("Burn…", role: .destructive) { confirmDelete = true }.buttonStyle(.quietWarning).disabled(m.burning) }
                Spacer(); if moved > 0, let tip = Tip.shared.link { Button { NSWorkspace.shared.open(tip) } label: { Label("Leave a tip", systemImage: "heart") }.buttonStyle(.quiet).help("Purify is free. A tip opens in your browser.") }
                Button("Done") { dismiss() }.buttonStyle(.primary).keyboardShortcut(.defaultAction)
            }
        }.confirmationDialog("Burn \(size(r.done.bytesInTrash))?", isPresented: $confirmDelete) { Button("Burn for good", role: .destructive) { Task { await Burner.shared.burn("review", tint: m.screen) { await m.burn(r.done) } } } } message: { Text("These items leave the Trash and can't be put back. Other things in your Trash are not touched.") }
    }
}
