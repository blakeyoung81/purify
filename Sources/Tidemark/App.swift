import SwiftUI
import TidemarkCore

struct TidemarkApp: App {
    @StateObject private var m = Model()
    var body: some Scene {
        Window("Tidemark", id: "main") { RootView().environmentObject(m).frame(minWidth: 980, minHeight: 640).task { await Snapshots.runIfAsked(m) } }
            .defaultSize(width: 1180, height: 780)
            .commands {
                CommandGroup(replacing: .newItem) { Button("Scan again") { Task { await m.scan() } }.keyboardShortcut("r") }
                CommandMenu("Cleanup") { Button("Review chosen items") { m.reviewing = true }.keyboardShortcut(.return, modifiers: .command).disabled(m.chosen.isEmpty) }
            }
    }
}

struct RootView: View {
    @EnvironmentObject var m: Model
    var body: some View {
        NavigationSplitView { sidebar.navigationSplitViewColumnWidth(230) } detail: { detail }
            .tint(.deep)
            .sheet(isPresented: $m.reviewing) { ReviewSheet().environmentObject(m) }
            .alert("Tidemark", isPresented: Binding { m.notice != nil } set: { if !$0 { m.notice = nil } }) { Button("OK") {} } message: { Text(m.notice ?? "") }
    }
    var sidebar: some View {
        List(selection: Binding { m.screen } set: { if let s = $0 { m.screen = s } }) {
            link(.overview)
            Section("Free up space") { link(.junk); link(.big); link(.duplicates); link(.photos) }
            Section("Look around") { link(.map); link(.apps); link(.startup) }
            Section("Undo") { link(.history) }
        }
        .safeAreaInset(edge: .bottom) {
            if let d = m.scannedAt {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Scanned \(d.formatted(date: .omitted, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                    Button("Scan again") { Task { await m.scan() } }.disabled(m.phase != .ready)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
            }
        }
    }
    func link(_ s: Screen) -> some View {
        HStack { Label { Text(s.rawValue) } icon: { Image(systemName: s.symbol).foregroundStyle(Color.deep) }; Spacer(); if let b = m.bytes(for: s), b > 0 { Text(size(b)).font(.caption).monospacedDigit().foregroundStyle(.secondary) } }.tag(s)
    }
    var detail: some View {
        VStack(spacing: 0) {
            Group {
                if m.screen != .overview && m.screen != .history && m.phase != .ready {
                    if case .working = m.phase { ProgressView("Scanning").frame(maxWidth: .infinity, maxHeight: .infinity) }
                    else { Empty(symbol: m.screen.symbol, title: "Scan first", detail: "One read-only scan fills in every screen.", action: ("Scan this Mac", { Task { await m.scan() } })) }
                } else {
                    switch m.screen {
                    case .overview: OverviewView()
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
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            if !m.chosen.isEmpty { tray }
        }.background(Color.page)
    }
    /// One tray for the whole app, so choices from different screens are reviewed together.
    var tray: some View {
        let c = m.chosen
        return HStack(spacing: 12) {
            Text("\(c.count) \(c.count == 1 ? "item" : "items") chosen").fontWeight(.medium); Text(size(m.chosenBytes)).monospacedDigit().foregroundStyle(.secondary)
            Spacer(); Button("Clear choices") { m.clearPicks() }; Button("Review…") { m.reviewing = true }.buttonStyle(.borderedProminent)
        }.padding(.horizontal, 28).padding(.vertical, 12).background(Color.card).overlay(alignment: .top) { Divider() }
    }
}

struct ReviewSheet: View {
    @EnvironmentObject var m: Model
    @Environment(\.dismiss) var dismiss
    @State private var confirmDelete = false
    @State private var cloud: Set<String> = []
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { if let r = m.lastResult { result(r) } else { review } }
            .frame(width: 640, height: 540).background(Color.page).tint(.deep).onDisappear { m.lastResult = nil }
    }
    var review: some View {
        let c = m.chosen, inCloud = c.filter { cloud.contains($0.path) }
        return Group {
            VStack(alignment: .leading, spacing: 4) {
                Text("Move \(c.count) \(c.count == 1 ? "item" : "items") to the Trash?").font(.title2.weight(.semibold))
                Text("About \(size(m.chosenBytes)). You can put everything back from Cleanup history.").foregroundStyle(.secondary)
            }.padding(24)
            if !inCloud.isEmpty {
                Label("\(inCloud.count) \(inCloud.count == 1 ? "item is" : "items are") in iCloud Drive. Removing \(inCloud.count == 1 ? "it" : "them") here also removes \(inCloud.count == 1 ? "it" : "them") from your other devices.", systemImage: "icloud")
                    .foregroundStyle(Color.buoy).padding(.horizontal, 24).padding(.bottom, 12)
            }
            List(c) { p in
                HStack { VStack(alignment: .leading) { HStack { Text(p.title).fontWeight(.medium); Text(p.source).font(.caption).foregroundStyle(.secondary) }
                    Text(shortPath(p.path, home: m.home)).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(p.path) }
                    Spacer(); if cloud.contains(p.path) { Image(systemName: "icloud").foregroundStyle(Color.buoy) }; Bytes(value: p.bytes)
                    Button { m.set(p.path, false, title: "", bytes: 0, source: "") } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.borderless).help("Keep this").accessibilityLabel("Keep \(p.title)") }
            }.scrollContentBackground(.hidden)
            HStack { Spacer(); Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction); Button("Move to Trash") { m.moveChosenToTrash() }.buttonStyle(.borderedProminent).disabled(c.isEmpty) }.padding(20)
        }.task { let p = c.map(\.path); cloud = await Task.detached { Set(p.filter(Places.inICloud)) }.value }
    }
    func result(_ r: (done: Cleanup, refused: [Refusal])) -> some View {
        let waiting = r.done.receipts.contains { $0.state == .inTrash }, moved = r.done.receipts.count
        return Group {
            VStack(alignment: .leading, spacing: 6) {
                Text(moved == 0 ? "Nothing was moved" : waiting ? "Moved \(moved) \(moved == 1 ? "item" : "items") to the Trash" : r.done.receipts.allSatisfy { $0.state == .putBack } ? "Everything is back" : "Done").font(.title2.weight(.semibold))
                Text(waiting ? "They still take up \(size(r.done.bytesInTrash)) until you delete them for good." : "\(size(m.space.free)) is free now.").foregroundStyle(.secondary)
            }.padding(24)
            if r.refused.isEmpty { Spacer() } else {
                Text("Left alone").font(.headline).padding(.horizontal, 24)
                List(r.refused) { x in VStack(alignment: .leading) { Text((x.path as NSString).lastPathComponent); Text(x.reason).font(.callout).foregroundStyle(.secondary) } }.scrollContentBackground(.hidden)
            }
            HStack {
                if waiting { Button("Put back") { m.putBack(r.done) }; Button("Delete for good…", role: .destructive) { confirmDelete = true } }
                Spacer(); Button("Done") { dismiss() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }.padding(20)
        }.confirmationDialog("Delete \(size(r.done.bytesInTrash)) for good?", isPresented: $confirmDelete) { Button("Delete for good", role: .destructive) { m.deleteForGood(r.done) } } message: { Text("These items leave the Trash and can't be put back. Other things in your Trash are not touched.") }
    }
}
