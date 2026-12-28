import AppKit
import SwiftUI
import TidemarkCore

/// `Tidemark --snapshots DIR` runs the real app in a window off the edge of the screen, saves a PNG of every page, and quits.
@MainActor enum Snapshots {
    static func runIfAsked(_ m: Model) async {
        guard let i = CommandLine.arguments.firstIndex(of: "--snapshots"), CommandLine.arguments.count > i + 1, let w = NSApp.windows.first(where: { $0.isVisible }) else { return }
        let dir = CommandLine.arguments[i + 1]
        NSApp.setActivationPolicy(.accessory); w.alphaValue = 0   // drawn, but never shown
        w.setFrame(NSRect(x: -4000, y: 0, width: 1180, height: 780), display: true)
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        func shot(_ name: String) async {
            try? await Task.sleep(for: .milliseconds(700))
            guard let v = (w.attachedSheet ?? w).contentView?.superview, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
        await shot("00-start")
        await m.scan()
        // Reading file contents and photos is only done for a sample home, to keep a run on a real Mac short.
        if m.isSample { await m.smartScan(); m.clearPicks() } else { m.smartRan = true }
        m.openApp = m.apps?.first?.id
        try? await Task.sleep(for: .seconds(6))   // time for the emoji
        for look in ["light", "dark"] {
            NSApp.appearance = NSAppearance(named: look == "dark" ? .darkAqua : .aqua)
            for (n, s) in Screen.allCases.enumerated() { m.screen = s; await shot("\(look)-\(n + 1)-\(s.rawValue.replacingOccurrences(of: " ", with: "-"))") }
        }
        // Further into the map, where app folders and unknown names are.
        m.screen = .map
        if let l = m.index?.root.children.first(where: { $0.name == "Library" }), let s = l.children.first(where: { $0.name == "Application Support" }) {
            m.trail = [l, s]; await shot("map-inside"); try? await Task.sleep(for: .seconds(m.isSample ? 1 : 25)); await shot("map-inside"); m.trail = []
        }
        if m.isSample {   // the full removal flow, on sample files only
            NSApp.appearance = NSAppearance(named: .aqua)
            for i in m.safeItems { m.set(i, true) }; m.screen = .smart; await shot("smart-ready"); m.clearPicks()
            m.selectExtras(.newest); m.selectSimilar(.best)
            print("auto-selected:", m.chosen.map { ($0.path as NSString).lastPathComponent }.sorted())
            m.screen = .duplicates; await shot("extras-duplicates"); m.screen = .photos; await shot("extras-photos"); m.clearPicks()
            m.pickSuggested(); m.screen = .junk; await shot("tray")
            m.reviewing = true; await shot("review")
            m.moveChosenToTrash(); await shot("review-done")
            m.reviewing = false; m.screen = .history; await shot("history")
            if let c = m.history.first { m.putBack(c) }
            print("put back:", m.history.first?.receipts.allSatisfy { $0.state == .putBack } ?? false, "notice:", m.notice ?? "none")
        }
        exit(0)
    }
}
