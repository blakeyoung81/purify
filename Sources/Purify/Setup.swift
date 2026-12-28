import AppKit
import SwiftUI
import PurifyCore

/// Full Disk Access: asked for once, when Purify is first opened. After that it only comes back if you ask for it.
@MainActor final class Access: ObservableObject {
    static let shared = Access()
    enum Step: Int { case ask, drag, restart, ready }
    /// Sample homes and picture runs never touch the real permission.
    private let real = ProcessInfo.processInfo.environment["PURIFY_HOME"] == nil && !CommandLine.arguments.contains("--snapshots")
    @Published private(set) var on = true
    @Published var step: Step?
    private var timer: Timer?, helper: Helper?

    init() {
        guard real else { return }
        on = FullAccess.isOn()
        let d = UserDefaults.standard
        if on {
            // Back from the restart at the end of setup: say so once.
            if d.bool(forKey: "setupStarted") { step = .ready }
            finish()
        } else if !d.bool(forKey: "setupDone") { step = d.bool(forKey: "setupStarted") ? .drag : .ask }
    }
    private func finish() { let d = UserDefaults.standard; d.set(true, forKey: "setupDone"); d.set(false, forKey: "setupStarted") }

    /// Opens the right page of System Settings and puts a small card with Purify's icon next to it.
    func openSettings() {
        guard real else { return }
        UserDefaults.standard.set(true, forKey: "setupStarted"); step = .drag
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
    private func stop() { timer?.invalidate(); timer = nil; helper?.close(); helper = nil }
    /// Setup is not shown again by itself after this.
    func skip() { stop(); finish(); step = nil }
    func done() { step = nil }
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
        /// Sits on the lower edge of the System Settings window, wherever that is moved.
        func follow() {
            let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            let ids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").map { Int($0.processIdentifier) })
            guard let w = all.first(where: { ids.contains($0[kCGWindowOwnerPID as String] as? Int ?? -1) && ($0[kCGWindowLayer as String] as? Int) == 0 }), let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b), r.height > 200, let top = NSScreen.screens.first?.frame.maxY else { panel.orderOut(nil); return }
            let screen = NSScreen.screens.first { $0.frame.intersects(CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height)) }?.visibleFrame ?? .zero
            var o = CGPoint(x: r.midX - panel.frame.width / 2 + 100, y: top - r.maxY - panel.frame.height - 10)
            if o.y < screen.minY { o.y = top - r.maxY + 14 }   // no room below, so it lies over the bottom of the window
            o.x = min(max(o.x, screen.minX), screen.maxX - panel.frame.width)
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
    var body: some View {
        HStack(spacing: 18) {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { t in
                DragIcon(size: 68).offset(y: still ? 0 : -abs(sin(t.date.timeIntervalSinceReferenceDate * 2)) * 6)
            }
            VStack(alignment: .leading, spacing: 5) {
                Label("Drag Purify into the list above", systemImage: "arrow.up").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.ink)
                Text("Then switch it on. If Purify is already there, select it, press the minus button, and drag it in again.").font(.system(size: 12)).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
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
                    row(1, "Open System Settings", step.rawValue > 0); row(2, "Drag Purify into the list and switch it on", step.rawValue > 1); row(3, "Quit and reopen Purify", false)
                }.padding(.vertical, 20).padding(.horizontal, 26).pane(20).padding(.top, 28)
            }
            HStack(spacing: 10) {
                switch step {
                case .ask: Button("Open System Settings") { a.openSettings() }.buttonStyle(.primaryLarge).keyboardShortcut(.defaultAction)
                case .drag, .restart: Button("Show System Settings again") { a.openSettings() }.buttonStyle(.quiet); Button("Quit and reopen") { a.restart() }.buttonStyle(.primaryLarge).keyboardShortcut(.defaultAction)
                case .ready: Button("Start") { a.done() }.buttonStyle(.primaryLarge).keyboardShortcut(.defaultAction)
                }
            }.padding(.top, 28)
            if step != .ready { Button("Not now") { a.skip() }.buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(Color.quiet).padding(.top, 16).help("Purify works without it, but macOS hides some folders and asks about others one by one. You can turn it on later under Protection, Permissions.") }
            Spacer(minLength: 20)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private var title: String { step == .ready ? "All set" : step == .ask ? "Let Purify see the whole disk" : "Drag it in, then reopen" }
    private var line: String {
        switch step {
        case .ask: "macOS calls this Full Disk Access. You turn it on once, and Purify doesn't ask again. Nothing it reads leaves this Mac."
        case .drag, .restart: "macOS may offer to quit and reopen Purify by itself. Either way works."
        case .ready: "Purify can see everything now and won't ask again."
        }
    }
    private func row(_ n: Int, _ text: String, _ done: Bool) -> some View {
        HStack(spacing: 12) {
            ZStack { Circle().fill(done ? Color.white : .soft); if done { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.onDeep) } else { Text("\(n)").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.ink) } }.frame(width: 26, height: 26)
            Text(text).font(.system(size: 14)).foregroundStyle(done ? Color.quiet : .ink)
        }.accessibilityElement(children: .combine).accessibilityValue(done ? "Done" : "")
    }
}
