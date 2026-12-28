import AppKit
import SwiftUI
import PurifyCore

/// Full Disk Access: asked for once, when Purify is first opened. After that it only comes back if you ask for it.
@MainActor final class Access: ObservableObject {
    static let shared = Access()
    /// `old`: macOS still ties the entry in its list to an earlier Purify. `added`: Purify was dropped into the list.
    enum Step: Int { case ask, drag, old, added, ready }
    /// Sample homes and picture runs never touch the real permission.
    private let real = ProcessInfo.processInfo.environment["PURIFY_HOME"] == nil && !CommandLine.arguments.contains("--snapshots")
    @Published private(set) var on = true
    @Published var step: Step?
    private var timer: Timer?, helper: Helper?

    init() {
        guard real else { return }
        if Edition.store { on = Self.reopen(); step = on || UserDefaults.standard.bool(forKey: "setupDeclined") ? nil : .ask; return }
        on = FullAccess.isOn()
        let d = UserDefaults.standard
        step = Self.first(on: on, started: d.bool(forKey: "setupStarted"), done: d.bool(forKey: "setupDone"), declined: d.bool(forKey: "setupDeclined"))
        if on { finish() }
    }
    /// Which step to open with. Coming back without access after trying means the entry in the list belongs to an earlier version.
    static func first(on: Bool, started: Bool, done: Bool, declined: Bool) -> Step? {
        if on { return started ? .ready : nil }
        return declined ? nil : started || done ? .old : .ask
    }
    private func finish() { let d = UserDefaults.standard; d.set(true, forKey: "setupDone"); d.set(false, forKey: "setupStarted") }
    /// Before each scan: with access everything is read, without it the folders macOS asks about one by one are left out.
    func check(_ home: String) { if real, !Edition.store { on = FullAccess.isOn() }; Fence.set(home: home, access: on && !Edition.store) }

    // MARK: the store edition

    /// The sandbox lets the app into a folder once it has been picked in macOS's own window, and remembers that in a bookmark.
    private static func reopen() -> Bool {
        if let d = UserDefaults.standard.data(forKey: "homeFolder") {
            var stale = false
            if let u = try? URL(resolvingBookmarkData: d, options: .withSecurityScope, bookmarkDataIsStale: &stale), u.path == Edition.home, u.startAccessingSecurityScopedResource() {
                if stale { keep(u) }
                return true
            }
        }
        return FileManager.default.isReadableFile(atPath: Edition.home + "/Library/Caches")   // a test build that is let in from the start
    }
    private static func keep(_ u: URL) { if let d = try? u.bookmarkData(options: .withSecurityScope) { UserDefaults.standard.set(d, forKey: "homeFolder") } }
    /// Whether a scan can start. Asks for the home folder if it was never chosen.
    func enter() -> Bool { if Edition.store, real, !on { chooseHome() }; return !Edition.store || !real || on }
    func chooseHome() {
        guard real else { return }
        let p = NSOpenPanel()
        p.canChooseFiles = false; p.canChooseDirectories = true; p.showsHiddenFiles = false
        p.directoryURL = URL(fileURLWithPath: Edition.home); p.prompt = "Let Purify look"; p.message = "This is your home folder. Click “Let Purify look”."
        guard p.runModal() == .OK, let u = p.url else { return }
        guard u.standardizedFileURL.path == Edition.home else { wrong = true; return }
        Self.keep(u); on = true; wrong = false; step = step == nil ? nil : .ready
    }
    /// Some other folder was picked.
    @Published private(set) var wrong = false


    /// Opens the right page of System Settings and puts a small card with Purify's icon next to it.
    func openSettings() {
        guard real else { return }
        if Edition.store { chooseHome(); return }
        let d = UserDefaults.standard, again = d.bool(forKey: "setupTried") || (d.bool(forKey: "setupDone") && !d.bool(forKey: "setupDeclined"))
        d.set(true, forKey: "setupStarted"); d.set(true, forKey: "setupTried"); if step != .old { step = again && step != .drag ? .old : .drag }
        NSWorkspace.shared.open(FullAccess.settings)
        if helper == nil { helper = Helper() }
        helper?.follow()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in Task { @MainActor in self?.look() } }
    }
    private func look() {
        if FullAccess.isOn() { on = true; step = .ready; finish(); stop(); NSApp.activate(); return }
        helper?.follow()
    }
    /// The icon was dropped somewhere that took it.
    func dropped() { if step == .drag || step == .old { step = .added } }
    private func stop() { timer?.invalidate(); timer = nil; helper?.close(); helper = nil }
    /// Setup is not shown again by itself after this.
    func skip() { stop(); finish(); UserDefaults.standard.set(true, forKey: "setupDeclined"); step = nil }
    func done() { step = nil }
    /// For pictures of the app without access.
    func pretend(on: Bool) { if !real { self.on = on } }
    /// macOS gives a program its new access only when it starts, so Purify closes and opens again.
    func restart() {
        guard real else { return }
        stop()
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.1; done; /usr/bin/open \"$2\"", "sh", "\(ProcessInfo.processInfo.processIdentifier)", Bundle.main.bundlePath]
        do { try p.run(); NSApp.terminate(nil) } catch { NSSound.beep() }
    }

    /// A card that stays above System Settings, so the icon can be dragged straight into the list.
    @MainActor private final class Helper {
        let panel: NSPanel
        init() {
            panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 124), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = .floating; panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true; panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.contentView = NSHostingView(rootView: DragCard().environment(\.colorScheme, .dark))
        }
        /// Sits beside the System Settings window and never over the buttons under its list, wherever the window is moved.
        func follow() {
            let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            let ids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").map { Int($0.processIdentifier) })
            guard let w = all.first(where: { ids.contains($0[kCGWindowOwnerPID as String] as? Int ?? -1) && ($0[kCGWindowLayer as String] as? Int) == 0 }), let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b), r.height > 200, let top = NSScreen.screens.first?.frame.maxY else { panel.orderOut(nil); return }
            let f = CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height)
            let o = FullAccess.place(panel.frame.size, by: f, in: NSScreen.screens.first { $0.frame.intersects(f) }?.visibleFrame ?? .zero)
            if panel.frame.origin != o { panel.setFrameOrigin(o) }
            if !panel.isVisible { panel.orderFrontRegardless() }
        }
        func close() { panel.close() }
    }
}

/// The app's own icon, which can be dragged into another window as a file.
struct DragIcon: NSViewRepresentable {
    var size: CGFloat = 64
    final class Handle: NSImageView, NSDraggingSource {
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { frame.contains(p) ? self : nil }
        override func mouseDown(with event: NSEvent) {}
        override func mouseDragged(with event: NSEvent) {
            let i = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL); i.setDraggingFrame(bounds, contents: image)
            beginDraggingSession(with: [i], event: event, source: self)
        }
        func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { c == .outsideApplication ? [.copy, .link, .generic] : [] }
        func draggingSession(_ s: NSDraggingSession, endedAt p: NSPoint, operation: NSDragOperation) { if !operation.isEmpty { Access.shared.dropped() } }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    }
    func makeNSView(context: Context) -> Handle {
        let v = Handle(); v.image = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath); v.imageScaling = .scaleProportionallyUpOrDown; v.isEditable = false; v.unregisterDraggedTypes(); v.setAccessibilityLabel("Purify, drag me into the list")
        return v
    }
    func updateNSView(_ v: Handle, context: Context) {}
    func sizeThatFits(_ p: ProposedViewSize, nsView: Handle, context: Context) -> CGSize? { CGSize(width: size, height: size) }
}

struct DragCard: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @ObservedObject private var a = Access.shared
    var fixed: Access.Step?
    var body: some View {
        let step = fixed ?? a.step
        HStack(spacing: 18) {
            if step == .added { Image(systemName: "checkmark.circle.fill").font(.system(size: 44)).foregroundStyle(Color(0x7DF0C2)).frame(width: 68) } else {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { t in
                    DragIcon(size: 68).offset(y: still ? 0 : -abs(sin(t.date.timeIntervalSinceReferenceDate * 2)) * 6)
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(step == .added ? "Purify is in the list" : step == .old ? "Take out the old Purify first" : "Drag Purify into the list").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.ink)
                Text(step == .added ? "Check that its switch is on, then reopen Purify." : step == .old ? "Click Purify in the list and press the minus button under it. Then drag this icon in." : "Drop this icon anywhere in the list, and check that its switch is on.").font(.system(size: 12)).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if step == .added { Button("Reopen") { a.restart() }.buttonStyle(.primary) }
        }.padding(.horizontal, 22).frame(width: 460, height: 124)
            .background(LinearGradient(colors: [Color(Screen.permissions.hues.mid), Color(Screen.permissions.hues.dark)], startPoint: .topTrailing, endPoint: .bottomLeading), in: RoundedRectangle(cornerRadius: 22, style: .continuous)).pane(22, film: 0.05)
    }
}

/// First run: three steps, one button each time.
struct SetupView: View {
    @ObservedObject private var a = Access.shared
    let step: Access.Step
    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 20)
            ZStack { Badge(screen: .permissions, size: 190, bare: true); if step == .ready { Image(systemName: "checkmark").font(.system(size: 74, weight: .semibold)).foregroundStyle(.white) } else { DragIcon(size: 112) } }.padding(.bottom, 26)
            Text(title).font(.system(size: 34, weight: .light)).tracking(-0.6).foregroundStyle(Color.ink)
            Text(line).font(.system(size: 14)).foregroundStyle(Color.quiet).multilineTextAlignment(.center).lineSpacing(2).frame(maxWidth: 440).padding(.top, 10)
            if step != .ready {
                VStack(alignment: .leading, spacing: 14) {
                    if Edition.store { row(1, "Open the folder window", false); row(2, "Click “Let Purify look”", false) } else {
                    if step == .old { row(1, "Click Purify in the list and press the minus button", false); row(2, "Drag Purify into the list and switch it on", false) }
                    else { row(1, "Open System Settings", step != .ask); row(2, "Drag Purify into the list and switch it on", step == .added) }
                    row(3, "Quit and reopen Purify", false)
                    }
                }.padding(.vertical, 20).padding(.horizontal, 26).pane(20).padding(.top, 28)
            }
            HStack(spacing: 10) {
                switch step {
                case .ask: Button(Edition.store ? "Choose Home Folder…" : "Open System Settings") { a.openSettings() }.buttonStyle(.primaryLarge).keyboardShortcut(.defaultAction)
                case .old: Button("Quit and reopen") { a.restart() }.buttonStyle(.quiet); Button("Open System Settings") { a.openSettings() }.buttonStyle(.primaryLarge).keyboardShortcut(.defaultAction)
                case .drag, .added: Button("Show System Settings again") { a.openSettings() }.buttonStyle(.quiet); Button("Quit and reopen") { a.restart() }.buttonStyle(.primaryLarge).keyboardShortcut(.defaultAction)
                case .ready: Button("Start") { a.done() }.buttonStyle(.primaryLarge).keyboardShortcut(.defaultAction)
                }
            }.padding(.top, 28)
            if step != .ready { Button("Not now") { a.skip() }.buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(Color.quiet).padding(.top, 16).help(Edition.store ? "Purify can't scan until you choose the folder. It asks again when you press Scan." : "Purify works without it, but leaves out other apps' folders, Mail, Photos and cloud drives. You can turn it on later under Protection, Permissions.") }
            Spacer(minLength: 20)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private var title: String { step == .ready ? "All set" : step == .ask ? (Edition.store ? "Let Purify see your files" : "Let Purify see the whole disk") : step == .old ? "macOS kept an old entry" : step == .added ? "Added. Now reopen Purify" : "Drag it in, then reopen" }
    private var line: String {
        switch step {
        case .ask where Edition.store: a.wrong ? "That was another folder. Purify needs your home folder, the one with the house icon and your name." : "A window opens on your home folder. Click “Let Purify look” there. You do this once, and nothing it reads leaves this Mac."
        case .ask: "macOS calls this Full Disk Access. You turn it on once, and Purify doesn't ask again. Nothing it reads leaves this Mac."
        case .old: "Purify may look switched on, but macOS tied that entry to an earlier version and still keeps this one out. Take it out once and add Purify again. Later updates keep the access."
        case .added: "Check that the switch next to Purify is on. The access starts when Purify opens again."
        case .drag: "macOS may offer to quit and reopen Purify by itself. Either way works."
        case .ready: Edition.store ? "Purify can look through your home folder now. macOS may still ask about Desktop, Documents or Downloads once." : "Purify can see everything now and won't ask again."
        }
    }
    private func row(_ n: Int, _ text: String, _ done: Bool) -> some View {
        HStack(spacing: 12) {
            ZStack { Circle().fill(done ? Color.white : .soft); if done { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.onDeep) } else { Text("\(n)").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.ink) } }.frame(width: 26, height: 26)
            Text(text).font(.system(size: 14)).foregroundStyle(done ? Color.quiet : .ink)
        }.accessibilityElement(children: .combine).accessibilityValue(done ? "Done" : "")
    }
}
