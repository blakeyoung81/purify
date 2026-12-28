import SwiftUI
import PurifyCore

struct UpdatesView: View {
    @EnvironmentObject var m: Model
    @State private var asking: [AppUpdate] = []
    var body: some View {
        if m.checkingUpdates { Working(title: "Checking for updates…", value: nil) }
        else if let a = m.updates {
            let ready = m.newVersions.filter { $0.download != nil }
            VStack(spacing: 0) {
                PageHeader(title: m.newVersions.isEmpty ? "Everything is up to date" : plural(m.newVersions.count, "update"), detail: about + (a.unknown.isEmpty ? "" : " No source was found for \(a.unknown.joined(separator: ", ")).")) {
                    Button("Check again") { Task { await m.checkUpdates() } }.buttonStyle(.quiet).disabled(!m.installing.isEmpty)
                    let rest = ready.filter { m.installing[$0.app] == nil }
                    if !m.installing.isEmpty, rest.isEmpty { Button("Stop all") { for u in ready.reversed() { m.stopInstall(u) } }.buttonStyle(.quiet) }
                    else if ready.count > 1 { Button("Update all") { start(rest) }.buttonStyle(.primary) }
                }
                if a.updates.isEmpty { Empty(symbol: Screen.updates.symbol, title: a.failed ? "The list could not be reached" : "All good", detail: "\(plural(a.checked, "app")) checked.") } else { Page { ForEach(a.updates) { u in row(u) } } }
            }
            .confirmationDialog("Close \(names(asking.filter(m.isOpen))) to update?", isPresented: Binding { !asking.isEmpty } set: { if !$0 { asking = [] } }) {
                let all = asking, shut = all.filter { !m.isOpen($0) }
                Button("Close, update and reopen") { m.install(all) }
                if !shut.isEmpty { Button("Update only the closed apps") { m.install(shut) } }
                Button("Cancel", role: .cancel) {}
            } message: { Text("The download comes first. Then each app closes normally, so it can ask you to save, and opens again when it's done. Anything it is working on stops.") }
        } else {
            VStack(spacing: 0) { PageHeader(title: "App updates", detail: about); Empty(symbol: Screen.updates.symbol, title: "Not checked yet", detail: "Goes online only when you ask.", action: ("Check now", { Task { await m.checkUpdates() } })) }
        }
    }
    let about = "Asks the App Store about App Store apps, and makers about their own. For the rest it reads Homebrew's whole public list, which doesn't tell Homebrew what you have. An update is installed only if it is signed by the same maker and approved by Apple. The old version goes to the Trash."
    func start(_ list: [AppUpdate]) { if list.contains(where: m.isOpen) { asking = list } else { m.install(list) } }
    func names(_ l: [AppUpdate]) -> String { l.map(\.name).formatted(.list(type: .and)) }
    func words(_ s: Updates.Step) -> String {
        switch s {
        case .waiting: "Waiting"
        case .offline: "Waiting for the connection"
        case .downloading(let got, let all): got == 0 ? "Connecting" : all > 0 ? "\(size(got)) of \(size(all))" : size(got)
        case .checking: "Checking"
        case .closing: "Closing the app"
        case .installing: "Installing"
        }
    }
    func row(_ u: AppUpdate) -> some View {
        Row(path: u.app) {
            Picture(name: u.name, app: u.app, size: 36)
            TwoLines(title: u.name, detail: m.updateTrouble[u.app] ?? "\(u.installed)  →  \(u.latest)", color: m.updateTrouble[u.app] == nil ? .quiet : .buoy)
            Spacer(minLength: 8)
            if m.updated.contains(u.app) { Label("Updated", systemImage: "checkmark").font(.system(size: 13)).foregroundStyle(Safety.rebuilds.color) }
            else if let s = m.installing[u.app] {
                Text(words(s)).font(.system(size: 12)).monospacedDigit().foregroundStyle(Color.quiet)
                if case .downloading(let got, let all) = s, all > 0 { ProgressView(value: min(1, Double(got) / Double(all))).frame(width: 110).tint(.white) }
                else if s != .waiting { ProgressView().controlSize(.small) }
                if ![.closing, .installing].contains(s) { Button("Stop") { m.stopInstall(u) }.buttonStyle(.quiet) }
            }
            else {
                if let p = u.page, u.download == nil || m.updateTrouble[u.app] != nil { Button(u.from == .appStore ? "App Store" : "Website") { NSWorkspace.shared.open(p) }.buttonStyle(.quiet) }
                if u.download != nil { Button(m.updateTrouble[u.app] == nil ? "Update" : "Try again") { start([u]) }.buttonStyle(.quiet) }
            }
        }
    }
}

struct UpkeepView: View {
    @EnvironmentObject var m: Model
    @State private var asking: Chore?
    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Repairs", detail: "Small jobs macOS already knows how to do. Run one when you have the problem it names. None of them needs to run regularly. For some, macOS asks for your password in its own window.")
            Page(pane: false) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 3), spacing: 14) {
                    tile("sparkles.tv", "Clean the screen", "Turns everything black and ignores keys, so you can wipe.", nil, admin: false) { ScreenCleaner.start() }
                    ForEach(Upkeep.chores) { c in tile(c.symbol, c.title, c.when, m.chores[c.id], admin: c.admin, chore: c) { if c.after.isEmpty { Task { await m.run(c) } } else { asking = c } } }
                }.padding(.horizontal, Metric.row).padding(.top, 4)
            }
        }
        .confirmationDialog(asking?.title ?? "", isPresented: Binding { asking != nil } set: { if !$0 { asking = nil } }, presenting: asking) { c in Button(c.title) { Task { await m.run(c) } } } message: { c in Text(c.after) }
    }
    func tile(_ symbol: String, _ title: String, _ when: String, _ state: Model.ChoreState?, admin: Bool, chore c: Chore? = nil, _ go: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack { Image(systemName: symbol).font(.system(size: 21, weight: .medium)).foregroundStyle(Color.ink).frame(height: 28); Spacer(); if let c { AskButton(question: Question(id: "chore:" + c.id, title: c.title, facts: "A repair job on a Mac.\nName: \(c.title)\nIt helps when: \(c.when)", written: c.after)) }; if admin { Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(Color.quiet).help("macOS asks for your password") } }
            Text(title).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.8).padding(.top, 10)
            Text(when).font(.system(size: 12)).foregroundStyle(Color.quiet).lineLimit(3, reservesSpace: true).padding(.top, 4)
            HStack(spacing: 8) {
                switch state {
                case .running: ProgressView().controlSize(.small); Text("Working").font(.system(size: 12)).foregroundStyle(Color.quiet)
                case .ended(.done): Label("Done", systemImage: "checkmark").font(.system(size: 13, weight: .medium)).foregroundStyle(Safety.rebuilds.color)
                case .ended(.failed(let why)): Button("Try again", action: go).buttonStyle(.quiet); Text(why).font(.system(size: 11)).foregroundStyle(Color.buoy).lineLimit(2).help(why)
                default: Button("Run", action: go).buttonStyle(.quiet)
                }
            }.frame(height: 32).padding(.top, 10)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).pane()
    }
}

/// Black on every display, with the keyboard ignored, until you click.
@MainActor enum ScreenCleaner {
    private static var windows: [NSWindow] = [], monitor: Any?, limit: Task<Void, Never>?
    private final class Black: NSWindow { override var canBecomeKey: Bool { true } }
    static func start() {
        guard windows.isEmpty else { return }
        windows = NSScreen.screens.map { s in
            let w = Black(contentRect: s.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = .screenSaver; w.backgroundColor = .black; w.isReleasedWhenClosed = false; w.contentView = NSHostingView(rootView: Hint { stop() }); w.setFrame(s.frame, display: true); w.makeKeyAndOrderFront(nil); return w
        }
        NSApp.presentationOptions = [.hideDock, .hideMenuBar, .disableProcessSwitching]
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { _ in nil }
        // Never leaves anyone stuck in front of a black screen.
        limit = Task { try? await Task.sleep(for: .seconds(180)); if !Task.isCancelled { stop() } }
    }
    static func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil; limit?.cancel(); limit = nil
        NSApp.presentationOptions = []; windows.forEach { $0.close() }; windows = []
    }
    private struct Hint: View {
        let done: () -> Void
        @State private var shown = true
        var body: some View {
            ZStack { Color.black; Text("Wipe away. Click the mouse when you're done.").font(.system(size: 17)).foregroundStyle(.white.opacity(0.6)).opacity(shown ? 1 : 0) }
                .contentShape(Rectangle()).onTapGesture(perform: done).task { try? await Task.sleep(for: .seconds(4)); withAnimation(.easeOut(duration: 1.5)) { shown = false } }.accessibilityAddTraits(.isButton).accessibilityLabel("Finish cleaning the screen")
        }
    }
}
