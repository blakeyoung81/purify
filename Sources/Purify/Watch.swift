import AppKit
import PurifyCore

/// Looks at what lands in Downloads and in your startup folder while Purify is open, menu bar included.
/// Asleep until macOS says one of the folders changed. Uses the same rules on this Mac as the malware scan.
@MainActor final class Watch {
    static let key = "watchDownloads"
    private var sources: [DispatchSourceFileSystemObject] = [], since = Date(), waiting: Task<Void, Never>?
    private let home: String, found: ([Finding]) -> Void
    init(home: String, found: @escaping ([Finding]) -> Void) { self.home = home; self.found = found }

    func start() {
        guard sources.isEmpty else { return }
        since = Date()
        for dir in Malware.landing(home) {
            let fd = open(dir, O_EVTONLY); guard fd >= 0 else { continue }
            let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
            s.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.changed() } }
            s.setCancelHandler { close(fd) }; s.resume(); sources.append(s)
        }
    }
    func stop() { sources.forEach { $0.cancel() }; sources = []; waiting?.cancel(); waiting = nil }
    /// Downloads change many times while they arrive, so this waits until they settle.
    private func changed() {
        waiting?.cancel()
        waiting = Task { [home, since] in
            try? await Task.sleep(for: .seconds(3)); if Task.isCancelled { return }
            let now = Date(), r = await Task.detached(priority: .utility) { Malware.arrived(home: home, since: since) }.value
            if Task.isCancelled { return }
            self.since = r.waiting ? since : now
            if !r.findings.isEmpty { self.found(r.findings) }
            if r.waiting { try? await Task.sleep(for: .seconds(20)); if !Task.isCancelled { self.changed() } }
        }
    }
}
