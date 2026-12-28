import SwiftUI
import TidemarkCore

struct TidemarkApp: App {
    @StateObject private var m = Model()
    var body: some Scene {
        Window("Tidemark", id: "main") {
            RootView().environmentObject(m).frame(minWidth: 960, minHeight: 640).task { await Snapshots.runIfAsked(m) }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1140, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) { Button("Scan again") { Task { await m.scan() } }.keyboardShortcut("r") }
            CommandMenu("Go") { ForEach(Array(Screen.allCases.enumerated()), id: \.element) { i, s in Button(s.rawValue) { m.screen = s }.keyboardShortcut(KeyEquivalent(Character("\((i + 1) % 10)"))) } }
            CommandMenu("Cleanup") { Button("Review chosen items") { m.reviewing = true }.keyboardShortcut(.return, modifiers: .command).disabled(m.chosen.isEmpty) }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var m: Model
    var body: some View {
        HStack(spacing: 0) {
            Sidebar().frame(width: 252)
            detail
        }
        .background(Color.page).ignoresSafeArea().tint(.deep)
        .sheet(isPresented: $m.reviewing) { ReviewSheet().environmentObject(m) }
        .alert("Tidemark", isPresented: Binding { m.notice != nil } set: { if !$0 { m.notice = nil } }) { Button("OK") {} } message: { Text(m.notice ?? "") }
    }

    var detail: some View {
        Group {
            if m.screen != .overview && m.screen != .smart && m.screen != .history && m.phase != .ready {
                if case .working(let what) = m.phase { Working(title: what) { m.stop() } }
                else { Empty(symbol: m.screen.symbol, title: "Scan first", detail: "One read-only scan fills in every screen.", action: ("Scan this Mac", { Task { await m.scan() } })) }
            } else {
                switch m.screen {
                case .overview: OverviewView()
                case .smart: SmartView()
                case .junk: JunkView()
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
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.page)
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
        .background(Color.raised, in: RoundedRectangle(cornerRadius: 15)).overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(Color.line))
        .shadow(color: .black.opacity(0.14), radius: 18, y: 6)
    }
}

struct Sidebar: View {
    @EnvironmentObject var m: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) { Drip(size: 26); Text("Tidemark").font(.system(size: 15, weight: .bold)).foregroundStyle(Color.ink) }.padding(.leading, 7).padding(.bottom, 12)
            link(.overview); link(.smart)
            title("Free up space"); link(.junk); link(.big); link(.duplicates); link(.photos)
            title("Look around"); link(.map); link(.apps); link(.startup)
            title("Undo"); link(.history)
            Spacer()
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
        .padding(.horizontal, 12).padding(.top, 46).padding(.bottom, 14).frame(maxHeight: .infinity).background(Color.side)
    }
    func title(_ t: String) -> some View { Text(t).font(.system(size: 11, weight: .medium)).foregroundStyle(Color.quiet).padding(.leading, 10).padding(.top, 20).padding(.bottom, 4) }
    func link(_ s: Screen) -> some View {
        let on = m.screen == s
        return Button { m.screen = s } label: {
            HStack(spacing: 10) {
                Image(systemName: s.symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(on ? Color.deep : .quiet).frame(width: 20)
                Text(s.rawValue).font(.system(size: 13, weight: on ? .semibold : .regular)).foregroundStyle(Color.ink).lineLimit(1).fixedSize()
                Spacer(minLength: 4)
                if let b = m.bytes(for: s), b > 0 { Text(size(b)).font(.system(size: 11)).monospacedDigit().fixedSize().foregroundStyle(Color.quiet) }
            }.padding(.horizontal, 10).frame(height: 32).background(on ? Color.deep.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct ReviewSheet: View {
    @EnvironmentObject var m: Model
    @Environment(\.dismiss) var dismiss
    @State private var confirmDelete = false
    @State private var cloud: Set<String> = []
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { if let r = m.lastResult { result(r) } else { review } }
            .frame(width: 600, height: 520).background(Color.page).tint(.deep).onDisappear { m.lastResult = nil }
    }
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
            heading("Move \(plural(c.count, "item")) to the Trash?", "About \(size(m.chosenBytes)). You can put everything back from Cleanup history.")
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
            footer { Spacer(); Button("Cancel") { dismiss() }.buttonStyle(.quiet).keyboardShortcut(.cancelAction); Button("Move to Trash") { m.moveChosenToTrash() }.buttonStyle(.primary).disabled(c.isEmpty) }
        }.task { let p = c.map(\.path); cloud = await Task.detached { Set(p.filter(Places.inICloud)) }.value }
    }
    func result(_ r: (done: Cleanup, refused: [Refusal])) -> some View {
        let waiting = r.done.receipts.contains { $0.state == .inTrash }, moved = r.done.receipts.count
        let title = moved == 0 ? "Nothing was moved" : waiting ? "Moved \(plural(moved, "item")) to the Trash" : r.done.receipts.allSatisfy { $0.state == .putBack } ? "Everything is back" : "Done"
        let detail = waiting ? "They still take up \(size(r.done.bytesInTrash)) until you delete them for good." : "\(size(m.space.free)) is free now."
        return Group {
            if r.refused.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: moved == 0 ? "circle.slash" : "checkmark.circle").font(.system(size: 44, weight: .light)).foregroundStyle(Color.deep).padding(.bottom, 8)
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
        }.confirmationDialog("Delete \(size(r.done.bytesInTrash)) for good?", isPresented: $confirmDelete) { Button("Delete for good", role: .destructive) { m.deleteForGood(r.done) } } message: { Text("These items leave the Trash and can't be put back. Other things in your Trash are not touched.") }
    }
}
