import AppKit
import XCTest
@testable import PurifyCore

/// Every test works inside its own throwaway home folder. Nothing here can reach the real one.
final class CoreTests: XCTestCase {
    var home = "", base = ""
    let fm = FileManager.default

    override func setUpWithError() throws {
        base = NSTemporaryDirectory() + "purify-test-" + UUID().uuidString
        home = base + "/Users/sample"
        try fm.createDirectory(atPath: home, withIntermediateDirectories: true)
        base = String(cString: realpath(base, nil)); home = base + "/Users/sample"
    }
    override func tearDownWithError() throws { try fm.removeItem(atPath: base) }

    @discardableResult func make(_ rel: String, _ bytes: Int = 1_200_000, seed: UInt8 = 1) throws -> String {
        let p = home + "/" + rel
        try fm.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        var g = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15
        var d = Data(count: bytes)
        d.withUnsafeMutableBytes { b in for i in 0..<bytes { g = g &* 6364136223846793005 &+ 1442695040888963407; b[i] = UInt8(truncatingIfNeeded: g >> 33) } }
        try d.write(to: URL(fileURLWithPath: p))
        return p
    }
    func remover() -> Remover {
        let trash = home + "/.Trash"
        return Remover(home: home, historyFile: URL(fileURLWithPath: base + "/history.json")) { url in
            try self.fm.createDirectory(atPath: trash, withIntermediateDirectories: true)
            let to = URL(fileURLWithPath: trash + "/" + UUID().uuidString + "-" + url.lastPathComponent)
            try self.fm.moveItem(at: url, to: to); return to
        }
    }
    func pick(_ p: String) -> Pick { Pick(path: p, title: "t", bytes: 1, source: "test") }

    // MARK: index

    func testIndexMatchesDu() throws {
        for i in 0..<30 { try make("a/b\(i % 5)/f\(i)", 30_000 + i * 5000, seed: UInt8(i)) }
        try fm.linkItem(atPath: home + "/a/b0/f0", toPath: home + "/a/hard")
        try fm.createSymbolicLink(atPath: home + "/a/loop", withDestinationPath: home)
        let du = Health.run("/usr/bin/du", ["-sk", home + "/a"]).split(separator: "\t")[0]
        let idx = DiskIndex.scan(home)
        XCTAssertEqual(idx.node(at: home + "/a")!.bytes / 1024, Int64(du)!)
        XCTAssertEqual(idx.root.bytes, idx.node(at: home + "/a")!.bytes)
    }
    func testUnreadableFolderIsReported() throws {
        try make("locked/x")
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: home + "/locked")
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home + "/locked") }
        XCTAssertEqual(DiskIndex.scan(home).unreadable, [home + "/locked"])
    }

    // MARK: guard

    func testGuardRefusals() throws {
        for p in ["Desktop/x", "Library/Keychains/k", "Library/Caches/com.apple.thing/x", "Library/Mail/m", ".ssh/id", "Pictures/P.photoslibrary/originals/a.jpg",
                  "Library/Caches/com.vendor.app/x", "Library/Developer/Xcode/y", "Library/Application Support/CloudDocs/session", ".tool/x", "ok/file"] { try make(p, 10) }
        func no(_ r: String, line: UInt = #line) { XCTAssertNotNil(Guard.refusal(for: r.hasPrefix("/") ? r : home + "/" + r, home: home), r, line: line) }
        func yes(_ r: String, line: UInt = #line) { XCTAssertNil(Guard.refusal(for: home + "/" + r, home: home), r, line: line) }
        ["/", "/System", "/Users", "/etc/hosts", home, base, "/Applications", "Desktop", "Library", "Library/Caches", "Library/Developer/Xcode", "Library/Caches/com.apple.thing",
         "Library/Keychains/k", "Library/Mail/m", ".ssh", ".ssh/id", "Pictures/P.photoslibrary", "Pictures/P.photoslibrary/originals/a.jpg", "ok/../Desktop", "ok/", "Library/Caches/com.apple.thing/x", "Library/Application Support/CloudDocs", "Library/Application Support/CloudDocs/session", ".tool"].forEach { no($0) }
        ["ok/file", "ok", "Desktop/x", "Library/Caches/com.vendor.app"].forEach { yes($0) }
    }
    func testGuardRefusesThroughSymlinkedParent() throws {
        let outside = base + "/outside"; try fm.createDirectory(atPath: outside, withIntermediateDirectories: true)
        fm.createFile(atPath: outside + "/precious", contents: Data([1]))
        try fm.createSymbolicLink(atPath: home + "/link", withDestinationPath: outside)
        XCTAssertNotNil(Guard.refusal(for: home + "/link/precious", home: home))
    }

    // MARK: removal

    func testTrashThenPutBack() throws {
        let p = try make("ok/file"), before = fm.contents(atPath: p), r = remover()
        let (done, refused) = try r.moveToTrash([pick(p)])
        XCTAssertTrue(refused.isEmpty); XCTAssertFalse(fm.fileExists(atPath: p))
        let reopened = remover()   // history survives a relaunch
        XCTAssertTrue(reopened.putBack(done.id).isEmpty)
        XCTAssertEqual(fm.contents(atPath: p), before)
        XCTAssertEqual(reopened.history[0].receipts[0].state, .putBack)
    }
    func testChangedFileIsNotRemoved() throws {
        let p = try make("ok/file"), k = pick(p)
        try make("ok/file", 1_300_000, seed: 9)
        let (done, refused) = try remover().moveToTrash([k])
        XCTAssertEqual(refused.count, 1); XCTAssertTrue(done.receipts.isEmpty); XCTAssertTrue(fm.fileExists(atPath: p))
    }
    func testPutBackNeverOverwrites() throws {
        let p = try make("ok/file"), r = remover(), done = try r.moveToTrash([pick(p)]).done
        try make("ok/file", 50, seed: 4)
        XCTAssertEqual(r.putBack(done.id).count, 1)
        XCTAssertEqual(try fm.attributesOfItem(atPath: p)[.size] as? Int, 50)
        XCTAssertEqual(r.history[0].receipts[0].state, .inTrash)
    }
    func testDeleteForGoodOnlyTouchesItsOwnItems() throws {
        let p = try make("ok/file"); try make(".Trash/not-mine")
        let r = remover(), done = try r.moveToTrash([pick(p)]).done
        XCTAssertTrue(r.deleteForGood(done.id).isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: done.receipts[0].trashed))
        XCTAssertTrue(fm.fileExists(atPath: home + "/.Trash/not-mine"))
    }
    func testDeleteForGoodRefusesASwappedItem() throws {
        let p = try make("ok/file"), r = remover(), done = try r.moveToTrash([pick(p)]).done
        let t = done.receipts[0].trashed
        try fm.moveItem(atPath: t, toPath: t + ".aside"); fm.createFile(atPath: t, contents: Data([7]))
        XCTAssertEqual(r.deleteForGood(done.id).count, 1); XCTAssertTrue(fm.fileExists(atPath: t))
    }
    func testNothingMovesWhenHistoryCannotBeWritten() throws {
        let p = try make("ok/file")
        fm.createFile(atPath: base + "/blocker", contents: nil)
        let r = Remover(home: home, historyFile: URL(fileURLWithPath: base + "/blocker/history.json")) { _ in XCTFail("moved"); throw CocoaError(.fileWriteUnknown) }
        XCTAssertThrowsError(try r.moveToTrash([pick(p)])); XCTAssertTrue(fm.fileExists(atPath: p))
    }
    func testHoldStopsAMove() throws {
        let p = try make("Library/Caches/com.open.app/x"), folder = (p as NSString).deletingLastPathComponent, r = remover()
        let running = RunningApps(ids: ["com.open.app": "Open"])
        r.hold = { running.using($0.path) }
        XCTAssertEqual(RunningApps(ids: ["claude": "Claude"]).using("/Users/x/Library/Logs/Claude"), "Claude")
        XCTAssertEqual(try r.moveToTrash([pick(folder)]).refused.map(\.reason), ["Open"]); XCTAssertTrue(fm.fileExists(atPath: p))
    }
    func testCopiesInsideCodeProjectsAreNotLoose() throws {
        let data = Data((0..<1_200_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        for p in ["Documents/a.bin", "Downloads/a.bin", "Code/app/assets/a.bin"] { try data.write(to: URL(fileURLWithPath: make(p))) }
        _ = try make("Code/app/package.json")
        let s = try XCTUnwrap(Duplicates.find(DiskIndex.scan(home), home: home).first)
        XCTAssertEqual(s.copies.count, 3)
        XCTAssertEqual(s.loose.map { ($0.path as NSString).deletingLastPathComponent }, [home + "/Downloads"])
        XCTAssertEqual(s.copies.first { $0.path.contains("/Code/") }?.project, "app")
    }
    func testOverlapCountsOnce() {
        let k = ["/h/a", "/h/a/b/c", "/h/ab"].map { Pick(path: $0, title: "", bytes: 5, source: "") }
        XCTAssertEqual(Pick.withoutOverlap(k).map(\.path), ["/h/a", "/h/ab"])
    }

    // MARK: finders

    func testDuplicatesIgnoreHardLinksClonesAndProjectInternals() throws {
        let a = try make("Documents/report.bin", 3_000_000), copy = home + "/Downloads/report (1).bin"
        try make("Downloads/report (1).bin", 3_000_000)
        try fm.linkItem(atPath: a, toPath: home + "/Documents/hard.bin")
        try make("proj/node_modules/x/report.bin", 3_000_000)
        var late = fm.contents(atPath: a)!; late[late.count / 3] ^= 1      // same size, ends and middle; differs once
        fm.createFile(atPath: home + "/Documents/near.bin", contents: late)
        let v = try make("Movies/clip.mov", 4_000_000, seed: 7)
        XCTAssertEqual(clonefile(v, home + "/Movies/clip copy.mov", 0), 0)
        let sets = Duplicates.find(DiskIndex.scan(home), home: home)
        XCTAssertEqual(sets.count, 2)
        let report = sets.first { $0.length == 3_000_000 }!
        XCTAssertEqual(report.copies.count, 2); XCTAssertEqual(report.copies[1].path, copy); XCTAssertGreaterThan(report.frees, 2_900_000)
        let clip = sets.first { $0.length == 4_000_000 }!
        XCTAssertTrue(clip.sharesStorage); XCTAssertEqual(clip.copies[0].path, v)
    }
    func testJunkTiers() throws {
        try make("Library/Caches/com.vendor.app/x"); try make("Library/Caches/com.open.app/x"); try make("Library/Caches/com.apple.Music/x")
        try make("Library/Caches/CloudKit/x"); try make("Library/Caches/my-script/x"); try make(".cache/uv/x")
        try make("Library/Application Support/com.gone.app/x"); try make("Library/Application Support/com.vendor.app/x")
        let groups = JunkScanner(home: home, index: DiskIndex.scan(home), running: RunningApps(ids: ["com.open.app": "Open"]), installedBundleIDs: ["com.vendor.app"]).scan()
        let byName = Dictionary(uniqueKeysWithValues: groups.flatMap(\.items).map { (($0.path as NSString).lastPathComponent, $0) })
        XCTAssertEqual(Set(byName.keys), ["com.vendor.app", "com.open.app", "my-script", "uv", "com.gone.app"])
        XCTAssertTrue(byName["com.vendor.app"]!.suggested); XCTAssertFalse(byName["com.open.app"]!.suggested)
        XCTAssertEqual(byName["my-script"]!.safety, .review); XCTAssertEqual(byName["uv"]!.safety, .downloads)
        XCTAssertEqual(byName["com.gone.app"]!.safety, .review)
    }
    func testRelatedFilesDoNotCrossApps() throws {
        for f in ["Caches/com.v.app", "Caches/com.v.app.helper", "Caches/com.v.apple", "Caches/com.v.app.pro", "Application Support/App"] { try make("Library/\(f)/x") }
        let r = Apps.related("com.v.app", "App", others: ["com.v.app", "com.v.app.pro"], home: home, index: DiskIndex.scan(home))
        XCTAssertEqual(Set(r.map { ($0.path as NSString).lastPathComponent }), ["com.v.app", "com.v.app.helper", "App"])
    }
    func testSimilarPhotos() throws {
        func photo(_ name: String, shift: CGFloat, hue: CGFloat, size: Int) throws {
            let ctx = CGContext(data: nil, width: size, height: size * 3 / 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            let s = CGFloat(size)
            for i in 0..<40 {
                let r = Double((i * 7919) % 101) / 101, q = Double((i * 104729) % 97) / 97
                ctx.setFillColor(NSColor(hue: hue, saturation: 0.6, brightness: hue > 0.5 ? r : q, alpha: 1).cgColor)
                ctx.fill(hue > 0.5 ? CGRect(x: s * q + shift, y: s * r * 0.7, width: s / 5, height: s / 6) : CGRect(x: s * r + shift, y: s * q * 0.7, width: s / 9, height: s / 3))
            }
            let p = home + "/Pictures/" + name
            try fm.createDirectory(atPath: home + "/Pictures", withIntermediateDirectories: true)
            try NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: p))
            var d = fm.contents(atPath: p)!; if d.count < 70_000 { d.append(Data(count: 70_000 - d.count)); try d.write(to: URL(fileURLWithPath: p)) }
        }
        try photo("a.png", shift: 0, hue: 0.1, size: 1600); try photo("a-small.png", shift: 2, hue: 0.1, size: 800); try photo("other.png", shift: 0, hue: 0.8, size: 1600)
        let sets = SimilarPhotos.find(DiskIndex.scan(home), home: home)
        XCTAssertEqual(sets.count, 1); XCTAssertEqual(sets.first?.shots.map { ($0.path as NSString).lastPathComponent }, ["a.png", "a-small.png"])
    }
    func testAutoSelectAlwaysLeavesOne() {
        func c(_ p: String, _ t: Double, _ project: String? = nil) -> DuplicateSet.Copy { .init(path: p, modified: Date(timeIntervalSince1970: t), frees: 1, project: project) }
        func set(_ c: [DuplicateSet.Copy]) -> DuplicateSet { DuplicateSet(id: "x", name: "x", length: 1, copies: c, keepReason: "") }
        XCTAssertEqual(set([c("a", 100), c("b", 300), c("c", 200)]).extras(.newest).map(\.path), ["a", "c"])
        XCTAssertEqual(set([c("a", 100), c("b", 100)]).extras(.newest).map(\.path), ["b"])           // same date: the suggested copy stays
        XCTAssertEqual(set([c("a", 100), c("b", 300, "proj")]).extras(.newest).map(\.path), ["a"])
        XCTAssertEqual(set([c("a", 300), c("b", 100, "proj")]).extras(.newest).map(\.path), [])        // never a project's own copy
        func s(_ p: String, _ t: Double, _ b: UInt64) -> PhotoSet.Shot { .init(path: p, bytes: 1, width: 9, height: 9, taken: Date(timeIntervalSince1970: t), bits: [b, 0, 0, 0]) }
        let photos = PhotoSet(shots: [s("big", 10, 0), s("late", 20, 3), s("different", 15, .max)])
        XCTAssertEqual(photos.extras(.best).map(\.path), ["late"]); XCTAssertEqual(photos.extras(.newest).map(\.path), ["big"])
    }
    func testAppDataIsExplainedAndAddsUp() throws {
        let root = "Library/Application Support/Chatty"
        for (p, n) in [("Cache/d", 2_000_000), ("Code Cache/d", 2_000_000), ("vm/disk", 25_000_000), ("Partitions/one/Code Cache/d", 3_000_000), ("Partitions/one/Cache/d", 3_000_000),
                       ("Projects/mine/cache/d", 22_000_000), ("settings.json", 5000)] { try make("\(root)/\(p)", n) }
        try make("Library/HTTPStorages/com.v.chatty/c")
        let index = DiskIndex.scan(home), rel = Apps.related("com.v.chatty", "Chatty", others: ["com.v.chatty"], home: home, index: index)
        let parts = AppData.parts(of: rel, bundleID: "com.v.chatty", index: index)
        XCTAssertEqual(parts.reduce(0) { $0 + $1.bytes }, rel.reduce(0) { $0 + $1.bytes })
        XCTAssertEqual(Set(parts.filter { $0.safety == .rebuilds }.map { String($0.path.dropFirst((home + "/" + root).count + 1)) }), ["Cache", "Code Cache", "Partitions/one/Code Cache", "Partitions/one/Cache"])
        XCTAssertTrue(parts.contains { $0.path.hasSuffix("/Projects") && $0.safety == .review })
        XCTAssertEqual(parts.first { $0.path.contains("HTTPStorages") }?.safety, .review)
        XCTAssertEqual(RunningApps(ids: ["com.google.chrome": "Chrome"]).using(home + "/Library/Application Support/Google"), "Chrome")
        // An open app protects everything inside its own folder.
        XCTAssertEqual(RunningApps(ids: ["chatty": "Chatty"]).using(home + "/" + root + "/Partitions/one/Cache"), "Chatty")
        XCTAssertEqual(RunningApps(ids: ["com.google.chrome": "Chrome"]).using(home + "/Library/Application Support/Google/Chrome/Default/Cache"), "Chrome")
    }
    func testStartupAdvice() throws {
        func j(_ label: String, _ program: String, script: String? = nil, all: Bool = false, missing: Bool = false, apps: [(path: String, id: String)] = []) -> StartupItem.Advice {
            Startup.judge(label: label, program: program, script: script, home: home, forAll: all, missing: missing, ids: [], apps: apps).advice
        }
        XCTAssertEqual(j("com.gone.helper", "/nope", missing: true), .leftover); XCTAssertEqual(j("com.google.keystone.agent", "/bin/ls"), .choice)
        XCTAssertEqual(j("me.sync", "/bin/bash", script: home + "/sync.sh"), .keep); XCTAssertEqual(j("com.what.ever", "/usr/local/bin/x"), .keep)
        XCTAssertEqual(j("com.v.app.daemon", "/Library/PrivilegedHelperTools/x", all: true, apps: [("/Applications/V.app", "com.v.app")]), .keep)
        XCTAssertEqual(j("com.v.app.login", "/usr/local/x", apps: [("/Applications/V.app", "com.v.app")]), .choice)
    }
    func testSimilarVideosNeedEveryFrameToMatch() {
        func v(_ p: String, _ sec: Double, _ frames: [UInt64], w: Int = 1920) -> PhotoSet.Shot { .init(path: p, bytes: 1, width: w, height: w * 9 / 16, taken: Date(), seconds: sec, bits: frames.flatMap { [$0, 0, 0, 0] }) }
        let sets = SimilarVideos.group([v("a", 10, [1, 2, 3]), v("small", 10.2, [1, 2, 7], w: 1280), v("other", 10.1, [1, 2, .max]), v("long", 12, [1, 2, 3])])
        XCTAssertEqual(sets.map { $0.shots.map(\.path) }, [["a", "small"]])
    }
    func testStartupFindsBroken() throws {
        try fm.createDirectory(atPath: home + "/Library/LaunchAgents", withIntermediateDirectories: true)
        for (n, prog) in [("good", "/bin/ls"), ("bad", "/nope/tool")] {
            NSDictionary(dictionary: ["Label": n, "ProgramArguments": [prog], "RunAtLoad": true]).write(toFile: home + "/Library/LaunchAgents/\(n).plist", atomically: true)
        }
        XCTAssertEqual(Startup.scan(home: home, system: false).map { "\($0.label) \($0.broken)" }, ["bad true", "good false"])
    }

    // MARK: AI tools

    private func age(_ p: String, days: Double) throws { try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-days * 86400)], ofItemAtPath: p) }

    func testConversationsAreNamedDatedAndProtectedWhenRecent() throws {
        let old = try make(".claude/projects/-x-site/aaaa.jsonl", 6_000_000), new = try make(".claude/projects/-x-site/bbbb.jsonl", 6_000_000, seed: 2)
        let h = try XCTUnwrap(FileHandle(forWritingAtPath: old)); h.seekToEndOfFile(); h.write(Data("\n{\"type\":\"ai-title\",\"aiTitle\":\"Fix the page\"}\n".utf8)); try h.close()
        try make(".claude/projects/-x-site/aaaa/tool-results/big", 3_000_000); try age(old, days: 40); try age(home + "/.claude/projects/-x-site/aaaa", days: 40)
        let t = try XCTUnwrap(AITools(home: home, index: DiskIndex.scan(home)).scan().first { $0.name == "Claude Code" })
        let a = try XCTUnwrap(t.items.first { $0.path == old })
        XCTAssertEqual(a.title, "Fix the page"); XCTAssertNil(a.busy); XCTAssertEqual(a.safety, .review); XCTAssertEqual(a.also.count, 1); XCTAssertGreaterThan(a.total, 8_900_000)
        XCTAssertNotNil(t.items.first { $0.path == new }?.busy)
    }
    func testToolSettingsAndWholeHistoriesCannotGo() throws {
        for p in [".claude/projects/-x/s.jsonl", ".claude/skills/a", ".codex/sessions/s", ".gemini/antigravity/brain/b", ".claude/debug/d", ".ollama/models/blobs/b"] { try make(p) }
        for p in [".claude/projects", ".claude/projects/-x", ".claude/skills", ".codex/sessions", ".gemini/antigravity", ".gemini/antigravity/brain", ".ollama/models"] { XCTAssertNotNil(Guard.refusal(for: home + "/" + p, home: home), p) }
        for p in [".claude/debug", ".claude/projects/-x/s.jsonl", ".gemini/antigravity/brain/b"] { XCTAssertNil(Guard.refusal(for: home + "/" + p, home: home), p) }
    }
    func testOnlyOldClaudeVersionsAreOffered() throws {
        let old = try make(".local/share/claude/versions/1.0"), now = try make(".local/share/claude/versions/2.0")
        XCTAssertNotNil(Guard.refusal(for: old, home: home), "without the link there is no way to know which one is in use")
        try fm.createDirectory(atPath: home + "/.local/bin", withIntermediateDirectories: true); try fm.createSymbolicLink(atPath: home + "/.local/bin/claude", withDestinationPath: now)
        XCTAssertNil(Guard.refusal(for: old, home: home)); XCTAssertNotNil(Guard.refusal(for: now, home: home)); XCTAssertNotNil(Guard.refusal(for: home + "/.local/share/claude", home: home))
        XCTAssertEqual(AITools(home: home, index: DiskIndex.scan(home)).scan().first?.items.filter { $0.kind == .version }.map(\.path), [old])
    }
    func testSharedModelLayersStay() throws {
        for (b, n) in [("sha256-a", 4_000_000), ("sha256-b", 3_000_000), ("sha256-s", 2_000_000)] { try make(".ollama/models/blobs/" + b, n) }
        for (n, own) in [("one", "a"), ("two", "b")] {
            let p = home + "/.ollama/models/manifests/r/library/\(n)/latest"
            try fm.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try Data("{\"layers\":[{\"digest\":\"sha256:\(own)\"},{\"digest\":\"sha256:s\"}]}".utf8).write(to: URL(fileURLWithPath: p))
        }
        let items = try XCTUnwrap(AITools(home: home, index: DiskIndex.scan(home)).scan().first?.items)
        XCTAssertEqual(items.count, 2); XCTAssertEqual(items.first { $0.title == "one:latest" }?.also.map { ($0.path as NSString).lastPathComponent }, ["sha256-a"])
    }
    func testAnOpenToolKeepsItsUpkeepFiles() throws {
        let r = RunningApps(ids: [:], tools: ["Claude Code"])
        XCTAssertEqual(r.using(home + "/.claude/shell-snapshots"), "Claude Code"); XCTAssertNil(r.using(home + "/.claude/projects/p/a.jsonl")); XCTAssertNil(r.using(home + "/.codex/cache"))
    }

    // MARK: downloads, growth, permissions

    func testDownloadsKnowTheirSource() throws {
        let p = try make("Downloads/a.zip")
        let q = Array("0081;6b000000;Safari;".utf8), w = [UInt8](try PropertyListSerialization.data(fromPropertyList: ["https://www.example.com/a.zip"], format: .binary, options: 0))
        setxattr(p, "com.apple.quarantine", q, q.count, 0, 0); setxattr(p, "com.apple.metadata:kMDItemWhereFroms", w, w.count, 0, 0)
        try make("Downloads/folder/b", 2_000_000)
        let d = Downloads.scan(home: home, index: DiskIndex.scan(home))
        XCTAssertEqual(d.map(\.name), ["folder", "a.zip"]); XCTAssertEqual(d[1].from, "Safari"); XCTAssertEqual(d[1].site, "example.com"); XCTAssertEqual(d[0].from, "Other")
    }
    func testGrowthNamesTheFolderThatGrew() throws {
        try make("a/b/c/one", 21_000_000); try make("a/other/two", 21_000_000, seed: 2)
        let file = base + "/sizes.json"
        XCTAssertNil(Growths.update(DiskIndex.scan(home), file: file))
        try make("a/b/c/three", 120_000_000, seed: 3)
        let g = try XCTUnwrap(Growths.update(DiskIndex.scan(home), file: file))
        XCTAssertEqual(g.grew.map(\.path), [home + "/a/b/c"]); XCTAssertGreaterThan(g.grew[0].by, 119_000_000)
    }
    func testScanGivesEachFolderOnlyTheRoomItNeeds() throws {
        for i in 0..<3000 { try fm.createDirectory(atPath: home + "/many/d\(i)/x", withIntermediateDirectories: true) }
        let n = try XCTUnwrap(DiskIndex.scan(home).node(at: home + "/many"))
        XCTAssertEqual(n.children.count, 3000); XCTAssertLessThan(n.children.map(\.children.capacity).max() ?? 0, 100)
    }
    func testFilesOutsideICloudAreNeverEvicted() throws {
        let p = try make("Documents/a", 25_000_000)
        XCTAssertTrue(CloudCopies.scan(home: home, index: DiskIndex.scan(home)).isEmpty); XCTAssertNotNil(CloudCopies.removeDownload(p)); XCTAssertTrue(fm.fileExists(atPath: p))
    }
    func testReadingsMakeSense() {
        let m = Meter(); _ = m.read(); _ = m.busiest(); let v = m.read()
        XCTAssertGreaterThan(v.memoryUsed, 0); XCTAssertLessThanOrEqual(v.memoryUsed, v.memoryTotal); XCTAssertGreaterThan(v.uptime, 0); XCTAssertFalse(m.busiest().isEmpty)
        XCTAssertEqual(Processes.owner("/Applications/A.app/Contents/Frameworks/H.app/Contents/MacOS/H").name, "A")
        XCTAssertEqual(Signer.of("/bin/ls"), "Apple")
    }
}
