import AppKit
import SwiftUI
import PurifyCore

/// `Purify --snapshots DIR` runs the real app in a window off the edge of the screen, saves a PNG of every page, and quits.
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
        if ProcessInfo.processInfo.environment["SNAP_STORE"] == "1" { w.setFrame(NSRect(x: -4000, y: 0, width: 1200, height: 750), display: true) }
        if let h = ProcessInfo.processInfo.environment["SNAP_WIDE"], h == "1" { w.setFrame(NSRect(x: -4000, y: 0, width: 960, height: 640), display: true) }
        await shot("00-start")
        for s in Section.allCases.dropLast() { m.go(s); await shot("a-\(s.rawValue.replacingOccurrences(of: " ", with: "-"))-before") }
        let panel = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 290, height: 420), styleMask: .borderless, backing: .buffered, defer: false)
        panel.contentView = NSHostingView(rootView: MenuPanel().environmentObject(m)); panel.alphaValue = 0; panel.orderFront(nil); try? await Task.sleep(for: .seconds(3))
        if let v = panel.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: rep); try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/menu.png")) }
        panel.close()
        if m.isSample {   // a second scan takes over from the first, and the first must not blank the screen when it ends
            let one = Task { await m.scan() }; try? await Task.sleep(for: .milliseconds(3)); let two = Task { await m.scan() }
            let a = await one.value, during = m.phase, b = await two.value; print("two scans:", a, during, b, m.phase, "big files", m.big.count)
            m.smartRan = true; let again = Task { await m.scan() }; try? await Task.sleep(for: .milliseconds(2)); m.go(.clutter); await shot("b-again"); print("results stay during a new scan:", m.phase == .ready && !m.big.isEmpty); m.stop(); _ = await again.value
            print("results stay after Stop:", m.phase == .ready && !m.big.isEmpty); try? await Task.sleep(for: .seconds(1))
            let next = Model(); await next.resume(); print("opened again:", next.phase, "big files", next.big.count, "of", m.big.count, "junk", next.junk.flatMap(\.items).count, "of", m.junk.flatMap(\.items).count)
        }
        m.go(.smart); let scan = Task { await m.scan() }; try? await Task.sleep(for: .milliseconds(m.isSample ? 50 : 4000)); await shot("b-scanning"); await scan.value
        if m.isSample { let p = m.phase; m.phase = .working("Scanning"); m.go(.smart); try? await Task.sleep(for: .seconds(3)); await shot("b-busy"); m.go(.cleanup); await shot("b-busy-2"); m.phase = p; m.go(.smart) }
        // Reading file contents and photos is only done for a sample home, to keep a run on a real Mac short.
        if m.isSample { await m.smartScan(); m.clearPicks() } else { m.smartRan = true; let t = Date(); await m.scanMalware(); print("malware scan in the app: \(m.malware?.checked ?? -1) files, \(m.malware?.findings.count ?? -1) findings, \(Int(-t.timeIntervalSinceNow))s"); await m.checkUpdates(); print("updates:", m.updates?.updates.count ?? -1) }
        m.openApp = m.apps?.first?.id
        try? await Task.sleep(for: .seconds(6))   // time for the emoji
        if m.isSample {
            if !Edition.store { await m.checkUpdates() }; print("updates:", m.updates.map { $0.updates.map { "\($0.name) \($0.installed) \($0.latest)" } } ?? [], "malware:", m.malware?.findings.map(\.title) ?? [])
            if let u = m.newVersions.first { m.install([u]); await m.updateWorker?.value; print("install of an unsigned sample:", m.updateTrouble[u.app] ?? (m.updated.contains(u.app) ? "went in" : "not started, it has no direct download")) }
            // Every state an update can be in, on made-up apps.
            let real = m.updates, site = URL(string: "https://example.com/a.dmg")
            let steps: [Updates.Step?] = [nil, .waiting, .offline, .downloading(84_000_000, of: 210_000_000), .checking, .closing, .installing, nil, nil]
            m.updates?.updates = steps.indices.map { AppUpdate(app: "/sample/App \($0 + 1).app", name: "App \($0 + 1)", bundleID: "sample.\($0)", installed: "1.\($0)", latest: "2.\($0)", from: .maker, page: site, download: site) }
            for (u, s) in zip(m.updates?.updates ?? [], steps) { m.installing[u.app] = s }
            m.updateTrouble["/sample/App 8.app"] = "The download didn't finish. The network connection was lost."; m.updated.insert("/sample/App 9.app")
            if !Edition.store { m.go(.apps); m.screen = .updates }; await shot("update-states"); m.installing = [:]; m.updates = real
        }
        if m.isSample, let bad = m.threats.first {   // the same harmless test file arrives while the app is open
            try? await Task.sleep(for: .seconds(2)); try? FileManager.default.copyItem(atPath: bad.file, toPath: m.home + "/Downloads/second-player.com"); try? await Task.sleep(for: .seconds(8))
            print("caught on arrival:", m.caught.map { ($0.file as NSString).lastPathComponent }); try? FileManager.default.removeItem(atPath: m.home + "/Downloads/second-player.com"); m.caught = []
        }
        for s in Section.allCases.dropLast() { m.go(s); await shot("c-\(s.rawValue.replacingOccurrences(of: " ", with: "-"))") }
        do {
            for (n, s) in Screen.allCases.enumerated() where Section.allCases.contains(where: { $0.pages.contains(s) }) { m.screen = s; if s == .speed || s == .overview { try? await Task.sleep(for: .seconds(s == .overview ? 5 : 2)) }; await shot("\(n + 1)-\(s.rawValue.replacingOccurrences(of: " ", with: "-"))") }
        }
        // Further into the map, where app folders and unknown names are.
        m.screen = .map
        if let l = m.index?.root.children.first(where: { $0.name == "Library" }), let s = l.children.first(where: { $0.name == "Application Support" }) {
            m.trail = [l, s]; await shot("map-inside"); try? await Task.sleep(for: .seconds(m.isSample ? 1 : 25)); await shot("map-inside"); m.trail = []
        }
        if m.isSample {   // the full removal flow, on sample files only
            for i in m.safeItems { m.set(i, true) }; m.screen = .smart; await shot("smart-ready"); m.clearPicks()
            m.selectExtras(.newest); m.selectSimilar(.best)
            print("auto-selected:", m.chosen.map { ($0.path as NSString).lastPathComponent }.sorted())
            m.screen = .duplicates; await shot("extras-duplicates"); m.screen = .photos; await shot("extras-photos"); m.clearPicks()
            for i in m.oldTalks(30) { m.set(i, true) }; m.screen = .ai; await shot("ai-old-selected"); m.clearPicks()
            if let d = m.downloads.first { m.keep(d.path, true); m.set(m.item(d), true); print("kept item allowed:", m.allowed(d.path)); m.screen = .history; await shot("kept"); m.keep(d.path, false) }
            m.pickSuggested(); m.screen = .junk; await shot("tray")
            m.reviewing = true; await shot("review")
            if let v = w.contentView, let f = Burner.shared.frames["review"], let card = Burner.picture(of: v, f), let k = Kiln.shared {
                let fire = Burner.Fire(picture: card, frame: f, origin: CGPoint(x: f.maxX - 80, y: f.maxY - 30), tint: .junk)
                m.moveChosenToTrash(); await shot("review-done"); try? await Task.sleep(for: .seconds(1.5)); await shot("review-done")
                for x in [0.35, 0.8, 1.3] {
                    let r = ImageRenderer(content: Canvas { c, _ in FlightLayer.draw(&c, .init(frame: f), at: x) }.frame(width: v.bounds.width, height: v.bounds.height).background { if let u = Burner.picture(of: v, v.bounds) { Image(decorative: u, scale: 2) } })
                    if let i = r.cgImage { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/flight-\(Int(x * 100)).png")) }
                }
                let under = Burner.picture(of: v, v.bounds)
                for p in [4, 12, 25, 45, 65, 80] {
                    guard let half = k.still(fire, progress: Double(p) / 100, size: v.bounds.size) else { continue }
                    let both = NSImage(size: v.bounds.size, flipped: false) { r in if let under { NSImage(cgImage: under, size: r.size).draw(in: r) }; NSImage(cgImage: half, size: r.size).draw(in: r); return true }
                    if let t = both.tiffRepresentation { try? NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/burn-\(p).png")) }
                }
                w.makeKeyAndOrderFront(nil)
                await Burner.shared.burn("review", tint: .junk) { true }
                let lit = Burner.shared.fire != nil
                try? await Task.sleep(for: .seconds(Burner.length + 0.4))
                print("reduce motion: \(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion), live burn: \(lit), frames: \(Burner.shared.drawn), out: \(Burner.shared.fire == nil)")
            } else { print("no burn"); m.moveChosenToTrash() }
            m.reviewing = false; m.screen = .history; await shot("history")
            if let c = m.history.first { m.putBack(c) }
            print("put back:", m.history.first?.receipts.allSatisfy { $0.state == .putBack } ?? false, "notice:", m.notice ?? "none")
            // Burning for good, on sample files: gone from their place and from the sample Trash, with everything else in there untouched.
            let other = m.home + "/.Trash/keep-me.txt"; try? FileManager.default.createDirectory(atPath: m.home + "/.Trash", withIntermediateDirectories: true); FileManager.default.createFile(atPath: other, contents: Data("x".utf8))
            await m.scan(); m.pickSuggested(); let paths = m.chosen.map(\.path); m.screen = .junk; m.reviewing = true; let went = await m.burnChosen(); await shot("burned"); m.reviewing = false
            print("burned:", went, "still in place:", paths.filter { FileManager.default.fileExists(atPath: $0) }.count, "of", paths.count, "left in the Trash:", (try? FileManager.default.contentsOfDirectory(atPath: m.home + "/.Trash")) ?? [], "states:", Set(m.history.first?.receipts.map(\.state.rawValue) ?? []))
            m.screen = .history; await shot("history-burned")
            Access.shared.pretend(on: false); m.screen = .junk; await shot("limited"); m.screen = .smart; await shot("limited-smart"); Access.shared.pretend(on: true)
            func f(_ on: Bool, _ s: Bool, _ d: Bool, _ no: Bool) -> String { Access.first(on: on, started: s, done: d, declined: no).map { "\($0)" } ?? "none" }
            print("setup opens with:", f(false, false, false, false), f(false, true, false, false), f(false, false, true, false), f(false, true, true, true), f(true, true, false, false), f(true, false, true, false), "expected: ask old old none ready none")
            for (n, s) in [Access.Step.ask, .drag, .old, .added, .ready].enumerated() {
                let v = NSHostingView(rootView: SetupView(step: s).background(Color(Screen.permissions.hues.dark))); v.frame = NSRect(x: 0, y: 0, width: 960, height: 640); v.appearance = NSAppearance(named: .darkAqua)
                let k = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 960, height: 640), styleMask: .borderless, backing: .buffered, defer: false); k.isReleasedWhenClosed = false; k.contentView = v; k.alphaValue = 0; k.orderFront(nil); try? await Task.sleep(for: .seconds(1))
                if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: rep); try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/setup-\(n + 1).png")) }
                k.close()
            }
            for (n, s) in [Access.Step.drag, .old, .added].enumerated() {
            let d = NSHostingView(rootView: DragCard(fixed: s)); d.frame = NSRect(x: 0, y: 0, width: 460, height: 124); let k = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 460, height: 124), styleMask: .borderless, backing: .buffered, defer: false); k.isReleasedWhenClosed = false; k.contentView = d; k.alphaValue = 0; k.orderFront(nil); try? await Task.sleep(for: .seconds(1))
            if let rep = d.bitmapImageRepForCachingDisplay(in: d.bounds) { d.cacheDisplay(in: d.bounds, to: rep); try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/setup-card-\(n + 1).png")) }; k.close() }
        }
        if let i = m.junk.first?.items.first {
            let q = Question(m.item(i), home: m.home), card = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 332, height: 300), styleMask: .borderless, backing: .buffered, defer: false)
            await Explainer.shared.ask(q); card.contentView = NSHostingView(rootView: AnswerCard(question: q).background(.black.opacity(0.8))); card.appearance = NSAppearance(named: .darkAqua); card.alphaValue = 0; card.orderFront(nil); try? await Task.sleep(for: .seconds(1))
            if let v = card.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: rep); try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/ask.png")) }
            print("explained:", Explainer.available, Explainer.shared.answers[q.id] ?? "written words only")
        }
        // How the on-device explanations read, for a few kinds of thing.
        if m.isSample {
            let apps = ["Blender", "BambuStudio", "OBS", "Anki", "Google Chrome", "Unity Hub", "Tailscale"].map { Question(app: $0, path: "/Applications/\($0).app", id: $0) }
            let qs = m.junk.flatMap(\.items).map { Question(m.item($0), home: m.home) } + m.oldTalks(30).prefix(1).map { Question($0, home: m.home) } + Upkeep.chores.prefix(4).map { Question(id: $0.id, title: $0.title, facts: "A repair job on a Mac.\nName: \($0.title)\nIt helps when: \($0.when)", written: $0.after) } + apps
            for q in qs { let t = Date(); await Explainer.shared.ask(q); print("ask", q.title, "|", Explainer.shared.answers[q.id] ?? "-", "|", String(format: "%.1fs", -t.timeIntervalSinceNow)) }
        }
        exit(0)
    }
}
