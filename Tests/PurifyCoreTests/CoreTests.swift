import AppKit
import CryptoKit
import Network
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

    // MARK: the saved scan

    func testAScanComesBackAsItWas() throws {
        try make("Movies/film.mov", 9_000_000); try make("Movies/old/clip.mov", 7_000_000); try make("Library/Caches/a/b.bin", 2_000_000); try make("Pictures/smäll 📷.jpg", 90_000); try make("notes.txt", 300)
        let a = DiskIndex.scan(home), file = base + "/keep/lastscan", when = Date(timeIntervalSince1970: 1_700_000_000.5)
        XCTAssertTrue(a.save(to: file, date: when))
        let b = try XCTUnwrap(DiskIndex.load(file, rootPath: home)); XCTAssertEqual(b.date, when)
        func tell(_ i: DiskIndex) -> [String] {
            var out: [String] = [], stack = [i.root]
            while let n = stack.popLast() { out.append("\(n.path) \(n.bytes) \(n.ownBytes) \(n.fileCount) \(n.seen) \(n.unreadable) " + n.files.map { "\($0.path) \($0.bytes) \($0.length) \($0.modified.timeIntervalSince1970) \($0.inode)" }.sorted().joined(separator: ",")); stack += n.children }
            return out.sorted()
        }
        XCTAssertEqual(tell(a), tell(b.index)); XCTAssertEqual(Set(a.files.map(\.path)), Set(b.index.files.map(\.path)))
        XCTAssertEqual((try fm.attributesOfItem(atPath: file)[.posixPermissions] as? Int), 0o600)
        XCTAssertNil(DiskIndex.load(file, rootPath: base), "another folder's scan is not used")
    }
    func testWhatWentSinceTheScanIsLeftOut() throws {
        try make("Movies/film.mov", 9_000_000); try make("Movies/old/clip.mov", 7_000_000); try make("Movies/stay.mov", 8_000_000)
        let a = DiskIndex.scan(home), file = base + "/lastscan"; a.save(to: file)
        try fm.removeItem(atPath: home + "/Movies/old"); try fm.removeItem(atPath: home + "/Movies/film.mov")
        let b = try XCTUnwrap(DiskIndex.load(file, rootPath: home)).index
        XCTAssertEqual(b.files.map(\.name), ["stay.mov"]); XCTAssertNil(b.node(at: home + "/Movies/old"))
        XCTAssertEqual(b.root.bytes, DiskIndex.scan(home).root.bytes)
    }
    func testADamagedSavedScanIsIgnored() throws {
        try make("a/b.bin", 3_000_000); let file = base + "/lastscan"; DiskIndex.scan(home).save(to: file)
        let whole = try Data(contentsOf: URL(fileURLWithPath: file)), raw = try (whole as NSData).decompressed(using: .lz4) as Data
        XCTAssertNil(DiskIndex.load(base + "/none", rootPath: home))
        for n in stride(from: 0, to: raw.count, by: 3) { try ((raw.prefix(n)) as NSData).compressed(using: .lz4).write(toFile: file); XCTAssertNil(DiskIndex.load(file, rootPath: home), "cut at \(n)") }
        try Data("not a scan".utf8).write(to: URL(fileURLWithPath: file)); XCTAssertNil(DiskIndex.load(file, rootPath: home))
    }
    func testComparisonsComeBack() throws {
        for f in ["Documents/a.pdf", "Downloads/a.pdf"] { try make(f, 2_000_000, seed: 4) }
        let d = Duplicates.find(DiskIndex.scan(home), home: home), file = base + "/finds.json"
        SavedFinds(smart: true, duplicates: d, photos: nil, videos: []).save(to: file)
        let s = try XCTUnwrap(SavedFinds.load(file)); XCTAssertTrue(s.smart); XCTAssertNil(s.photos); XCTAssertEqual(s.duplicates?.map { $0.copies.map(\.path) }, d.map { $0.copies.map(\.path) }); XCTAssertEqual(d.count, 1)
    }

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
    func testBurnDeletesOnlyWhatWasChosen() throws {
        let p = try make("ok/file"), folder = (try make("Library/Caches/old-tool/deep/x") as NSString).deletingLastPathComponent, other = try make(".Trash/not-mine"), near = try make("ok/neighbour")
        try fm.createSymbolicLink(atPath: folder + "/link", withDestinationPath: near)   // a link inside goes, what it points to stays
        let r = remover(), (done, refused) = try r.burn([pick(p), pick(folder), pick(home + "/Documents"), pick(home + "/.ssh/key")])
        XCTAssertEqual(Set(refused.map(\.path)), [home + "/Documents", home + "/.ssh/key"])
        XCTAssertEqual(done.receipts.map(\.state), [.deleted, .deleted])
        XCTAssertFalse(fm.fileExists(atPath: p)); XCTAssertFalse(fm.fileExists(atPath: folder)); XCTAssertTrue(fm.fileExists(atPath: near))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: home + "/.Trash"), [(other as NSString).lastPathComponent])
        XCTAssertTrue(r.putBack(done.id).isEmpty); XCTAssertFalse(fm.fileExists(atPath: p))
        XCTAssertEqual(remover().history[0].receipts.map(\.state), [.deleted, .deleted])
    }
    func testBurnKeepsTheChecksOfDelete() throws {
        let p = try make("ok/file"), k = pick(p), q = try make("ok/open"), r = remover()
        try make("ok/file", 1_300_000, seed: 9); r.hold = { $0.path == q ? "Open" : nil }
        XCTAssertEqual(try r.burn([k, pick(q)]).refused.count, 2); XCTAssertTrue(fm.fileExists(atPath: p)); XCTAssertTrue(fm.fileExists(atPath: q)); XCTAssertTrue(r.history.isEmpty)
    }
    func testWhatCannotBurnStaysInTheTrash() throws {
        let p = try make("ok/box/x"), box = (p as NSString).deletingLastPathComponent, r = remover()
        let inner = box + "/locked"; try fm.createDirectory(atPath: inner, withIntermediateDirectories: false); fm.createFile(atPath: inner + "/y", contents: Data([1])); try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: inner)
        let (done, refused) = try r.burn([pick(box)]), left = done.receipts[0]
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: left.trashed + "/locked")
        XCTAssertEqual(refused.count, 1); XCTAssertEqual(left.state, .inTrash); XCTAssertTrue(fm.fileExists(atPath: left.trashed + "/locked/y"))
    }

    // MARK: full access

    func testAccessIsProvenByAnyGuardedFile() throws {
        let p = try make("proof", 10)
        XCTAssertTrue(FullAccess.isOn(proofs: [home + "/not-there", p])); XCTAssertFalse(FullAccess.isOn(proofs: [home + "/not-there"]))
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: p); XCTAssertFalse(FullAccess.isOn(proofs: [p]))
    }
    func testWithoutAccessGuardedFoldersAreNotOpened() throws {
        let inside = ["Library/Containers/a/x", "Library/Group Containers/b/x", "Library/CloudStorage/Drive/x", "Pictures/My.photoslibrary/x", "Library/Mail/x"]
        for i in inside { try make(i) }; let seen = try make("Library/Caches/c/x")
        Fence.set(home: home, access: false); defer { Fence.set(home: home, access: true) }
        let i = DiskIndex.scan(home)
        XCTAssertEqual(i.files.map(\.path), [seen]); XCTAssertEqual(i.unreadable.count, inside.count); XCTAssertTrue(Clouds.scan(home: home, index: i).isEmpty)
        Fence.set(home: home, access: true); XCTAssertEqual(DiskIndex.scan(home).files.count, inside.count + 1)
    }
    func testDragCardNeverCoversTheListButtons() {
        let s = CGRect(x: 0, y: 0, width: 1736, height: 1088), c = CGSize(width: 460, height: 124)
        for f in [CGRect(x: 500, y: 300, width: 720, height: 700), CGRect(x: 30, y: 20, width: 720, height: 1000), CGRect(x: 1000, y: 0, width: 720, height: 1000), CGRect(x: 400, y: 0, width: 900, height: 1088)] {
            let r = CGRect(origin: FullAccess.place(c, by: f, in: s), size: c)
            XCTAssertTrue(s.contains(r)); XCTAssertFalse(r.intersects(CGRect(x: f.minX, y: f.minY, width: f.width, height: f.height * 0.6)), "\(f)")
        }
    }

    // MARK: advice

    func age(_ path: String, _ days: Double) throws {
        var t = [timeval(tv_sec: Int(Date().timeIntervalSince1970 - days * 86400), tv_usec: 0), timeval(tv_sec: Int(Date().timeIntervalSince1970 - days * 86400), tv_usec: 0)]
        XCTAssertEqual(utimes(path, &t), 0)
    }
    func testAdviceUsesAgeAsOneSignal() {
        func a(_ s: Safety, _ days: Double?, ages: Bool = false) -> Advice.Level { Advice.of(s, ages: ages, active: days.map { Date().addingTimeInterval(-$0 * 86400) }).level }
        XCTAssertEqual(a(.rebuilds, 0), .safe); XCTAssertEqual(a(.downloads, 3), .again); XCTAssertEqual(a(.downloads, 120), .safe); XCTAssertEqual(a(.downloads, nil), .again)
        XCTAssertEqual(a(.review, 3, ages: true), .check); XCTAssertEqual(a(.review, 400, ages: true), .likely); XCTAssertEqual(a(.review, nil, ages: true), .check)
        XCTAssertEqual(a(.review, 4000), .check, "a backup or your own file is never called safe because it is old")
        XCTAssertEqual([1, 16, 45, 200, 800].map(Advice.span), ["1 day", "2 weeks", "6 weeks", "6 months", "2 years"])
    }
    func testSieveNeedsBoth() {
        let s = Sieve(bytes: 100, days: 30), old = Date().addingTimeInterval(-40 * 86400)
        XCTAssertTrue(s.keeps(100, old)); XCTAssertFalse(s.keeps(99, old)); XCTAssertFalse(s.keeps(100, Date())); XCTAssertFalse(s.keeps(100, nil)); XCTAssertTrue(Sieve().keeps(0, nil))
    }
    func testForgottenFoldersAreToldApart() throws {
        let old = try make("Library/Caches/old-tool/a.png", 3_000_000), new = try make("Library/Caches/new-tool/a.bin"), uv = try make(".cache/uv/w")
        try age(old, 300); try age((old as NSString).deletingLastPathComponent, 300); try age(uv, 100); try make("Library/Caches/old-tool/.DS_Store", 6000)
        let items = JunkScanner(home: home, index: DiskIndex.scan(home), running: RunningApps(ids: [:]), installedBundleIDs: []).scan().flatMap(\.items)
        func level(_ p: String) -> Advice.Level? { items.first { p.hasPrefix($0.path + "/") }?.advice.level }
        XCTAssertEqual(level(old), .likely); XCTAssertEqual(level(new), .check); XCTAssertEqual(level(uv), .safe)
        XCTAssertTrue(items.first { $0.title == "old-tool" }!.why.hasPrefix("Mostly pictures.")); XCTAssertFalse(items.first { $0.title == "old-tool" }!.suggested)
    }
    func testProjectPackagesNeedTheirList() throws {
        for (n, days) in [("old", 200.0), ("busy", 1), ("bare", 200)] {
            let x = try make("Code/\(n)/node_modules/a/x", 21_000_000), j = try make("Code/\(n)/index.js", 50); try age(j, days); try age(x, 900)
            if n != "bare" { let l = try make("Code/\(n)/package-lock.json", 50); try age(l, 900) }
        }
        try make("Code/py/venv/lib/x", 21_000_000); try make("Code/py/requirements.txt", 10)   // only looks like a Python environment
        let items = JunkScanner(home: home, index: DiskIndex.scan(home), running: RunningApps(ids: [:]), installedBundleIDs: []).scan().first { $0.id == "projects" }!.items
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: items.map { ($0.title, $0.advice.level) }), ["old: JavaScript packages": .safe, "busy: JavaScript packages": .again])
        XCTAssertTrue(items.allSatisfy { $0.path.hasSuffix("/node_modules") && Guard.refusal(for: $0.path, home: home) == nil })
    }
    func testAProgramRunningInsideKeepsAFolder() {
        let r = RunningApps(ids: [:], programs: ["/Users/x/Code/site/node_modules/esbuild/bin/esbuild"])
        XCTAssertEqual(r.using("/Users/x/Code/site/node_modules"), "esbuild"); XCTAssertNil(r.using("/Users/x/Code/site/node_modules2")); XCTAssertNil(r.using("/Users/x/Code/other"))
    }
    func testScanLeavesDatesAlone() throws {
        let p = try make("ok/file"); try age(p, 0); var t = [timeval(tv_sec: 1_600_000_000, tv_usec: 0), timeval(tv_sec: 1_700_000_000, tv_usec: 0)]; XCTAssertEqual(utimes(p, &t), 0)   // read before it was changed, so the next read would be noted
        _ = DiskIndex.scan(home); _ = try Data(contentsOf: URL(fileURLWithPath: p)); usleep(200_000)
        var s = stat(); lstat(p, &s); XCTAssertEqual(s.st_atimespec.tv_sec, 1_600_000_000)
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

    // MARK: malware rules

    private func hits(_ rules: String, _ data: [UInt8]) -> [String] { data.withUnsafeBytes { RuleSet(sources: [rules]).matches($0) } }
    private func hits(_ rules: String, _ text: String) -> [String] { hits(rules, Array(text.utf8)) }
    private func rule(_ strings: String, _ condition: String) -> String { "rule t { meta: a = \"b\" strings: \(strings)\n condition: \(condition)\n}\n" }

    func testRuleStrings() {
        XCTAssertEqual(hits(rule("$a = \"Hello\"", "$a"), "say Hello there"), ["t"])
        XCTAssertEqual(hits(rule("$a = \"Hello\"", "$a"), "say hello there"), [])
        XCTAssertEqual(hits(rule("$a = \"HeLLo\" nocase", "$a"), "say hEllO there"), ["t"])
        XCTAssertEqual(hits(rule("$a = \"evil\" wide", "$a"), Array("xx".utf8) + "evil".utf8.flatMap { [$0, 0] }), ["t"])
        XCTAssertEqual(hits(rule("$a = \"evil\" wide", "$a"), "evil"), [])
        XCTAssertEqual(hits(rule("$a = \"evil\" wide ascii", "$a"), "evil"), ["t"])
        XCTAssertEqual(hits(rule("$a = \"cat\" fullword", "$a"), "concatenate"), [])
        XCTAssertEqual(hits(rule("$a = \"cat\" fullword", "$a"), "a cat."), ["t"])
        XCTAssertEqual(hits(rule("$a = \"a\\x00b\\tc\"", "$a"), [97, 0, 98, 9, 99]), ["t"])
    }
    func testRuleBytes() {
        let r = rule("$a = { 48 8d [1-3] 80 ( 34 | 35 08 ) ?? c? }", "$a")   // a wildcard, a gap and a choice
        XCTAssertEqual(hits(r, [1, 0x48, 0x8d, 9, 9, 0x80, 0x34, 0x77, 0xc4]), ["t"])
        XCTAssertEqual(hits(r, [1, 0x48, 0x8d, 9, 0x80, 0x35, 0x08, 0x77, 0xcf]), ["t"])
        XCTAssertEqual(hits(r, [1, 0x48, 0x8d, 0x80, 0x34, 0x77, 0xc4]), [])
        XCTAssertEqual(hits(r, [1, 0x48, 0x8d, 9, 9, 0x80, 0x34, 0x77, 0xd4]), [])
        XCTAssertEqual(hits(rule("$a = { 01 02 [-] 05 06 }", "$a"), [1, 2] + [UInt8](repeating: 9, count: 5000) + [5, 6]), ["t"])
        XCTAssertEqual(hits(rule("$a = { a? 79 ?? b8 }", "$a"), [0, 0xa7, 0x79, 1, 0xb8]), ["t"]); XCTAssertEqual(hits(rule("$a = { a? 79 ?? b8 }", "$a"), [0, 0xb7, 0x79, 1, 0xb8]), [])
        XCTAssertEqual(hits(rule("$a = { 01 02 [2] 05 06 }", "$a"), [1, 2, 9, 9, 5, 6]), ["t"])
        XCTAssertEqual(hits(rule("$a = { 01 02 [2] 05 06 }", "$a"), [1, 2, 9, 5, 6]), [])
    }
    func testRulePatterns() {
        XCTAssertEqual(hits(rule("$a = /https?:\\/\\/[a-z0-9\\-\\.]+\\/curl\\/[a-f0-9]{8}/", "$a"), "get http://bad-site.test/curl/00ff00ff now"), ["t"])
        XCTAssertEqual(hits(rule("$a = /https?:\\/\\/[a-z0-9\\-\\.]+\\/curl\\/[a-f0-9]{8}/", "$a"), "get http://bad-site.test/curl/00ff now"), [])
        XCTAssertEqual(hits(rule("$a = /(\\$\\{[A-Z]{1}\\}){5,}/", "$a"), "x ${A}${B}${C}${D}${E}"), ["t"])
        XCTAssertEqual(hits(rule("$a = /(\\$\\{[A-Z]{1}\\}){5,}/", "$a"), "x ${A}${B}${C}${D}"), [])
    }
    func testRuleConditions() {
        let s = "$a1 = \"one1\" $a2 = \"two2\" $b1 = \"three\""
        func ok(_ c: String, _ d: String = "one1 two2 one1") -> Bool { hits(rule(s, c), d) == ["t"] }
        XCTAssertTrue(ok("any of them")); XCTAssertFalse(ok("all of them")); XCTAssertTrue(ok("all of ($a*)")); XCTAssertTrue(ok("2 of them")); XCTAssertFalse(ok("3 of them")); XCTAssertTrue(ok("1 of ($a1, $b1)"))
        XCTAssertTrue(ok("#a1 == 2 and not $b1")); XCTAssertTrue(ok("(#a1 + #a2) > 2")); XCTAssertFalse(ok("(#a1 + #a2) > 3")); XCTAssertTrue(ok("$a1 at 0 and $a2 in (4..6)")); XCTAssertFalse(ok("$a2 at 0"))
        XCTAssertTrue(ok("filesize < 1KB and filesize == 14")); XCTAssertFalse(ok("filesize > 1MB or $b1")); XCTAssertTrue(ok("($b1 or $a1) and $a2")); XCTAssertTrue(ok("uint16be(0) == 0x6f6e and uint8(uint8(3) - 0x31) == 0x6f"))
        XCTAssertFalse(ok("uint32(900) == 0 or uint32(900) != 0"), "a read past the end is never true")
        XCTAssertTrue(ok("for any of ($a*) : ($ at 0)")); XCTAssertFalse(ok("for all of ($a*) : ($ at 0)")); XCTAssertTrue(ok("for all i in (1..#a1 - 1) : (@a1[i] + 10 == @a1[i + 1])"))
        XCTAssertTrue(ok("hash.sha256(0, 4) == \"\(sha("one1"))\"")); XCTAssertFalse(ok("hash.sha256(0, 5) == \"\(sha("one1"))\""))
    }
    private func sha(_ s: String) -> String { SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined() }
    func testHelperRulesAndUnreadableRules() {
        let set = RuleSet(sources: ["// note\nimport \"hash\"\nprivate rule small { condition: filesize < 9 }\nrule one : tag { strings: $a = \"abcd\" condition: small and $a }\nrule odd { condition: magic.type() == 3\n}\nrule two { condition: small }\nrule three { condition: odd }"])
        XCTAssertEqual(set.count, 2); XCTAssertEqual(set.skipped, ["odd", "three"], "a rule that depends on a skipped one is skipped too")
        XCTAssertEqual(Array("abcd".utf8).withUnsafeBytes { set.matches($0) }, ["one", "two"])
        XCTAssertEqual(Array("abcdefghijkl".utf8).withUnsafeBytes { set.matches($0) }, [])
    }
    /// The harmless file every virus scanner is meant to recognise, checked with this Mac's own rules.
    func testAppleRulesFindTheStandardTestFile() throws {
        guard let s = Malware.source() else { throw XCTSkip("no rules on this Mac") }
        XCTAssertGreaterThan(s.rules.count, 300); XCTAssertEqual(s.rules.skipped, [], "every rule should be readable")
        let bad = home + "/Downloads/test.txt"
        try FileManager.default.createDirectory(atPath: home + "/Downloads", withIntermediateDirectories: true)
        let halves = ["X5O!P%@AP[4\\PZX54(P^)7CC)7}$EICAR-STANDARD", "-ANTIVIRUS-TEST-FILE!$H+H*"]
        try halves.joined().write(toFile: bad, atomically: true, encoding: .utf8)
        try "an ordinary note".write(toFile: home + "/Downloads/note.txt", atomically: true, encoding: .utf8)
        for all in [true, false] {
            let r = Malware.scan(home: home, everything: all, apps: [], startup: [], source: s, sample: true)
            XCTAssertEqual(r.findings.map(\.file), [bad]); XCTAssertEqual(r.findings.first?.level, .threat); XCTAssertEqual(r.checked, 2)
        }
    }

    func testLongRulesFitOnASmallStack() {
        // Apple's rules have "or" chains with well over a hundred parts, and background threads only have half a megabyte of stack.
        let chain = (0..<4000).map { "filesize == \($0 + 10)" }.joined(separator: " or ")
        var hit: [String] = []; let done = expectation(description: "read")
        let t = Thread { let r = RuleSet(sources: ["rule long { condition: \(chain) or filesize == 3 }"]); hit = Data("abc".utf8).withUnsafeBytes { r.matches($0) }; done.fulfill() }
        t.stackSize = 512 * 1024; t.start(); wait(for: [done], timeout: 60)
        XCTAssertEqual(hit, ["long"])
    }

    func testDisguisedProgramsAreFound() throws {
        try fm.createDirectory(atPath: home + "/Music", withIntermediateDirectories: true)
        for (n, mode) in [("song.txt", 0o755), ("notes.txt", 0o644), ("tool", 0o644), ("odd.xyz", 0o644)] {
            try "#!/bin/sh\n".write(toFile: home + "/Music/" + n, atomically: true, encoding: .utf8); try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: home + "/Music/" + n)
        }
        XCTAssertEqual(Set(Malware.candidates([home + "/Music"], home: home, deep: true, cancel: CancelFlag()).map { ($0.path as NSString).lastPathComponent }), ["song.txt", "tool", "odd.xyz"])
    }
    func testAStoppedScanCarriesOn() throws {
        guard let s = Malware.source() else { throw XCTSkip("no rules on this Mac") }
        let dir = home + "/Downloads"; try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for i in 0..<400 { try "#!/bin/sh\necho \(i)\n".write(toFile: dir + "/s\(i).sh", atomically: true, encoding: .utf8) }
        let flag = CancelFlag()
        let half = Malware.scan(home: home, everything: false, apps: [], startup: [], source: s, sample: true, cancel: flag) { if $0.checked > 0 { flag.cancel() } }
        XCTAssertGreaterThan(half.memory.clean.count, 0); XCTAssertLessThan(half.memory.clean.count, 400)
        let full = Malware.scan(home: home, everything: false, apps: [], startup: [], source: s, sample: true, memory: half.memory)
        XCTAssertTrue(half.memory.clean.isSubset(of: full.memory.clean)); XCTAssertGreaterThanOrEqual(full.checked, 400); XCTAssertTrue(full.findings.isEmpty)
    }
    func testEmptyTrashStaysInsideTheTrash() throws {
        try fm.createDirectory(atPath: home + "/.Trash/folder", withIntermediateDirectories: true); try make("keep.txt", 100); try make(".Trash/folder/a.txt", 5000)
        try fm.createSymbolicLink(atPath: home + "/.Trash/link", withDestinationPath: home + "/keep.txt")
        XCTAssertEqual(Remover.trash(home)?.count, 2)
        XCTAssertEqual(Remover(home: home, historyFile: URL(fileURLWithPath: base + "/history.json")).emptyTrash(), 0)
        XCTAssertEqual(Remover.trash(home)?.count, 0); XCTAssertTrue(fm.fileExists(atPath: home + "/keep.txt"), "what a link points to stays")
    }
    func testNewDownloadsAreChecked() throws {
        guard let s = Malware.source() else { throw XCTSkip("no rules on this Mac") }
        try fm.createDirectory(atPath: home + "/Downloads", withIntermediateDirectories: true)
        let text = ["X5O!P%@AP[4\\PZX54(P^)7CC)7}$EICAR-STANDARD", "-ANTIVIRUS-TEST-FILE!$H+H*"].joined(), start = Date().addingTimeInterval(-30)
        try text.write(toFile: home + "/Downloads/player.com.crdownload", atomically: true, encoding: .utf8)
        var r = Malware.arrived(home: home, since: start, source: s); XCTAssertTrue(r.findings.isEmpty && r.waiting, "a half-finished download waits")
        try fm.moveItem(atPath: home + "/Downloads/player.com.crdownload", toPath: home + "/Downloads/player.com")
        r = Malware.arrived(home: home, since: start, source: s); XCTAssertEqual(r.findings.map(\.file), [home + "/Downloads/player.com"]); XCTAssertFalse(r.waiting)
        XCTAssertTrue(Malware.arrived(home: home, since: Date().addingTimeInterval(60), source: s).findings.isEmpty, "older files are not checked again")
    }

    // MARK: updates

    private func app(_ folder: String, _ name: String, _ id: String, _ version: String, build: String? = nil) throws -> String {
        let p = folder + "/" + name + ".app"
        try fm.createDirectory(atPath: p + "/Contents", withIntermediateDirectories: true)
        try (["CFBundleIdentifier": id, "CFBundleShortVersionString": version, "CFBundleVersion": build ?? version, "CFBundlePackageType": "APPL"] as NSDictionary).write(to: URL(fileURLWithPath: p + "/Contents/Info.plist"))
        return p
    }
    func testVersionsCompareByNumber() {
        XCTAssertTrue(Updates.newer("1.10", than: "1.9")); XCTAssertFalse(Updates.newer("1.9", than: "1.10")); XCTAssertFalse(Updates.newer("2.0", than: "2")); XCTAssertTrue(Updates.newer("02.09.02.65", than: "2.9.1.70")); XCTAssertFalse(Updates.newer("", than: "1"))
    }
    func testAppListMatching() throws {
        let apps = home + "/Applications"
        _ = try app(apps, "Paint", "com.a.paint", "1.0"); _ = try app(apps, "Notes Plus", "com.b.notes", "3.0"); _ = try app(apps, "Clash", "com.mine.clash", "1.0"); _ = try app(apps, "Rare", "com.c.rare", "1.0")
        func cask(_ token: String, _ app: String, _ v: String, _ trash: String? = nil) -> [String: Any] { ["token": token, "version": v, "url": "https://x.test/\(token).zip", "homepage": "https://x.test", "sha256": "no_check", "artifacts": [["app": [app]]] + (trash.map { [["zap": [["trash": ["~/Library/Caches/" + $0]]]]] } ?? [])] }
        let list = [cask("paint", "Paint.app", "1.2,77", "com.a.paint"), cask("paint@beta", "Paint.app", "9.0"), cask("notes-plus", "Notes Plus.app", "3.0"), cask("clash", "Clash.app", "5.0", "org.other.clash")]
        let r = Updates.match(Updates.installed(Apps.bundles(in: [apps])), list)
        XCTAssertEqual(r.updates.map(\.name), ["Paint"]); XCTAssertEqual(r.updates.first?.latest, "1.2"); XCTAssertNil(r.updates.first?.sha256)
        XCTAssertEqual(r.unknown.sorted(), ["Clash", "Rare"], "an app that only shares its name with another is left alone")
    }
    func testMakerFeed() throws {
        _ = try app(home + "/Applications", "Feed", "com.a.feed", "1.0", build: "100")
        let a = Updates.installed(Apps.bundles(in: [home + "/Applications"]))[0]
        func item(_ v: String, _ s: String, _ extra: String = "") -> String { "<item>\(extra)<enclosure url=\"https://x.test/\(s).zip\" sparkle:version=\"\(v)\" sparkle:shortVersionString=\"\(s)\" sparkle:edSignature=\"abc\"/></item>" }
        func read(_ x: String) -> (update: AppUpdate?, known: Bool) { Updates.read(Data("<?xml version=\"1.0\"?><rss xmlns:sparkle=\"s\"><channel>\(x)</channel></rss>".utf8), for: a) }
        let r = read(item("90", "0.9") + item("120", "1.2") + item("300", "3.0", "<sparkle:channel>beta</sparkle:channel>") + item("400", "4.0", "<sparkle:minimumSystemVersion>99.0</sparkle:minimumSystemVersion>"))
        XCTAssertEqual(r.update?.latest, "1.2"); XCTAssertEqual(r.update?.signature, "abc"); XCTAssertTrue(r.known)
        XCTAssertNil(read(item("100", "1.0")).update); XCTAssertFalse(read("").known)
    }
    func testInstallingAnUpdate() async throws {
        let old = try app(home + "/Applications", "Paint", "com.a.paint", "1.0"), src = base + "/src", new = try app(src, "Paint", "com.a.paint", "1.2"), zip = base + "/paint.zip"
        _ = Health.run("/usr/bin/ditto", ["-ck", "--keepParent", new, zip])
        func version() -> String? { (NSDictionary(contentsOfFile: old + "/Contents/Info.plist"))?["CFBundleShortVersionString"] as? String }
        let r = remover()
        func go(_ sum: String?, _ who: @escaping (String) -> String?, ok: Bool = true) async -> String? {
            var u = AppUpdate(app: old, name: "Paint", bundleID: "com.a.paint", installed: "1.0", latest: "1.2", from: .homebrew, page: nil, download: URL(fileURLWithPath: zip)); u.sha256 = sum
            do { try await Updates.install(u, key: nil, remover: r, notarized: { _ in ok }, identity: who, step: { _ in }); return nil } catch { return (error as? Updates.Trouble)?.why ?? "\(error)" }
        }
        let wrongFile = await go(String(repeating: "0", count: 64), { _ in "TEAM" }); XCTAssertNotNil(wrongFile)
        let wrongMaker = await go(nil, { $0.hasPrefix(self.home + "/") ? "TEAM" : "OTHER" }); XCTAssertNotNil(wrongMaker)
        let unsigned = await go(nil, { _ in nil }); XCTAssertNotNil(unsigned)
        let refused = await go(nil, { _ in "TEAM" }, ok: false); XCTAssertNotNil(refused)
        XCTAssertEqual(version(), "1.0"); XCTAssertTrue(r.history.isEmpty, "a refused update leaves everything as it was")
        let fine = await go(try Updates.digest(zip), { _ in "TEAM" }); XCTAssertNil(fine)
        XCTAssertEqual(version(), "1.2"); XCTAssertEqual(r.history.first?.receipts.first?.original, old); XCTAssertEqual(try fm.contentsOfDirectory(atPath: home + "/Applications"), ["Paint.app"])
    }

    func testAShortcutInTheDownloadIsNotTheNewVersion() async throws {
        let old = try app(home + "/Applications", "Paint", "com.a.paint", "1.0"), src = base + "/disk", dmg = base + "/paint.dmg"
        _ = try app(src, "Paint", "com.a.paint", "1.2")
        try fm.createSymbolicLink(atPath: src + "/Applications", withDestinationPath: home + "/Applications")
        XCTAssertEqual(Updates.payload(src, id: "com.a.paint"), src + "/Paint.app")
        _ = Health.run("/usr/bin/hdiutil", ["create", "-srcfolder", src, "-format", "UDZO", dmg])
        let r = remover(), u = AppUpdate(app: old, name: "Paint", bundleID: "com.a.paint", installed: "1.0", latest: "1.2", from: .homebrew, page: nil, download: URL(fileURLWithPath: dmg))
        let blocked: String? = await { do { try await Updates.install(u, key: nil, remover: r, notarized: { _ in true }, identity: { _ in "TEAM" }, close: { "still open" }, step: { _ in }); return nil } catch { return (error as? Updates.Trouble)?.why } }()
        XCTAssertEqual(blocked, "still open"); XCTAssertEqual(Updates.installed([(old, "com.a.paint")]).first?.short, "1.0")
        try await Updates.install(u, key: nil, remover: r, notarized: { _ in true }, identity: { _ in "TEAM" }, step: { _ in })
        XCTAssertEqual(Updates.installed([(old, "com.a.paint")]).first?.short, "1.2", "the version is read again, not remembered")
        // The same download once more brings nothing new, so nothing moves.
        let again: String? = await { do { try await Updates.install(u, key: nil, remover: r, notarized: { _ in true }, identity: { _ in "TEAM" }, step: { _ in }); return nil } catch { return (error as? Updates.Trouble)?.why } }()
        XCTAssertNotNil(again); XCTAssertEqual(r.history.count, 1); XCTAssertEqual(try fm.contentsOfDirectory(atPath: home + "/Applications"), ["Paint.app"])
    }
    func testAnOpenAppIsClosedAndOpenedAgain() async throws {
        let id = "local.purify.test\(Int.random(in: 1000...9999))", a = base + "/Tiny.app", src = base + "/tiny.swift"
        try fm.createDirectory(atPath: a + "/Contents/MacOS", withIntermediateDirectories: true)
        try "import AppKit\nlet a = NSApplication.shared; a.setActivationPolicy(.accessory); a.run()".write(toFile: src, atomically: true, encoding: .utf8)
        NSDictionary(dictionary: ["CFBundleIdentifier": id, "CFBundleExecutable": "Tiny", "CFBundlePackageType": "APPL", "LSUIElement": true]).write(toFile: a + "/Contents/Info.plist", atomically: true)
        _ = Health.run("/usr/bin/swiftc", [src, "-o", a + "/Contents/MacOS/Tiny"]); _ = Health.run("/usr/bin/codesign", ["-s", "-", a])
        await Updates.reopen(a); XCTAssertTrue(Updates.isOpen(id))
        try await Task.sleep(for: .seconds(1))
        let shut = await Updates.close(id, within: 20); XCTAssertTrue(shut); XCTAssertFalse(Updates.isOpen(id))
        await Updates.reopen(a); XCTAssertTrue(Updates.isOpen(id)); _ = await Updates.close(id, within: 20)
    }
    func testADroppedDownloadCarriesOn() async throws {
        var body = Data(count: 6_000_000); for i in stride(from: 0, to: body.count, by: 997) { body[i] = UInt8(truncatingIfNeeded: i) }
        let whole = body, asked = Box<[String]>([]), l = try NWListener(using: .tcp, on: .any), q = DispatchQueue(label: "server")
        l.newConnectionHandler = { c in
            c.start(queue: q)
            c.receive(minimumIncompleteLength: 1, maximumLength: 9000) { d, _, _, _ in
                let t = String(decoding: d ?? Data(), as: UTF8.self), from = t.components(separatedBy: "bytes=").dropFirst().first.flatMap { Int($0.prefix { $0.isNumber }) }
                asked.v.append(from.map(String.init) ?? "start")
                let head = "HTTP/1.1 \(from == nil ? "200 OK" : "206 Partial Content")\r\nETag: \"a\"\r\nAccept-Ranges: bytes\r\nContent-Length: \(whole.count - (from ?? 0))\r\n" + (from.map { "Content-Range: bytes \($0)-\(whole.count - 1)/\(whole.count)\r\n" } ?? "") + "\r\n"
                let part = from == nil ? whole.prefix(3_000_000) : whole.suffix(from: from!)
                c.send(content: Data(head.utf8) + part, completion: .contentProcessed { _ in q.asyncAfter(deadline: .now() + 0.4) { c.cancel() } })
            }
        }
        let ready = expectation(description: "server"); l.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }; l.start(queue: q); await fulfillment(of: [ready], timeout: 10); defer { l.cancel() }
        let steps = Box<[Updates.Step]>([])
        try await Fetch(URL(string: "http://127.0.0.1:\(l.port!.rawValue)/a.zip")!, to: base + "/a.zip", pause: 0.1) { s in q.async { steps.v.append(s) } }.run()
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: base + "/a.zip")), whole)
        q.sync { XCTAssertGreaterThanOrEqual(asked.v.count, 2); XCTAssertNotEqual(asked.v.last, "start", "it asks only for the rest"); XCTAssertTrue(steps.v.contains(.offline)) }
    }
    func testAStoppedDownloadEnds() async throws {
        let l = try NWListener(using: .tcp, on: .any), q = DispatchQueue(label: "quiet"), held = Box<[NWConnection]>([]); l.newConnectionHandler = { held.v.append($0); $0.start(queue: q) }
        let ready = expectation(description: "server"); l.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }; l.start(queue: q); await fulfillment(of: [ready], timeout: 10); defer { l.cancel() }
        let u = URL(string: "http://127.0.0.1:\(l.port!.rawValue)/a.zip")!, f = base + "/a.zip", t = Task { try await Fetch(u, to: f) { _ in }.run() }
        try await Task.sleep(for: .milliseconds(300)); t.cancel()
        do { try await t.value; XCTFail("finished") } catch { XCTAssertTrue(error is CancellationError) }
    }

    // MARK: upkeep, browsers and clouds

    func testUpkeepReportsWhatHappened() {
        XCTAssertEqual(Upkeep.plain("true"), .done); XCTAssertEqual(Upkeep.plain("echo no luck; exit 3"), .failed("no luck"))
        XCTAssertEqual(Set(Upkeep.chores.map(\.id)).count, Upkeep.chores.count)
        for c in Upkeep.chores { for tool in c.command.components(separatedBy: CharacterSet(charactersIn: ";&")).compactMap({ $0.split(separator: " ").first.map(String.init) }) { XCTAssertTrue(fm.isExecutableFile(atPath: tool), "\(tool) is missing on this Mac") } }
        XCTAssertEqual(NetworkSpeed.read(Data("{\"dl_throughput\": 250000000, \"ul_throughput\": 20000000, \"base_rtt\": 12.5}".utf8))?.down, 250); XCTAssertNil(NetworkSpeed.read(Data("offline".utf8)))
    }
    func testBrowserTraces() throws {
        let d = "Library/Application Support/Google/Chrome/Default/"
        for f in ["History", "History-journal", "Cookies", "Login Data", "Bookmarks", "Sessions/Tabs_1"] { try make(d + f, 5000) }
        let t = Traces.scan(home: home, apps: [])
        XCTAssertEqual(t.map(\.kind), [.history, .cookies, .tabs]); XCTAssertEqual(t[0].also.count, 1)
        let all = t.flatMap { [$0.path] + $0.also.map(\.path) }
        XCTAssertFalse(all.contains { $0.contains("Login") || $0.contains("Bookmarks") }); for p in all { XCTAssertNil(Guard.refusal(for: p, home: home)) }
        XCTAssertEqual(RunningApps(ids: ["com.google.chrome": "Chrome"]).using(t[0].path), "Chrome")
    }
    func testCloudServices() throws {
        try make("Library/CloudStorage/GoogleDrive-a@b.test/My Drive/film.mov", 6_000_000); try make("Library/CloudStorage/Dropbox/small.txt", 3000); try make("Dropbox/old.zip", 7_000_000)
        let c = Clouds.scan(home: home, index: DiskIndex.scan(home))
        XCTAssertEqual(Set(c.map(\.name)), ["Google Drive", "Dropbox"]); XCTAssertEqual(c.first { $0.name == "Google Drive" }?.account, "a@b.test"); XCTAssertEqual(c.first { $0.name == "Google Drive" }?.files.map(\.name), ["film.mov"])
        XCTAssertTrue(Clouds.uploaded(record: "isuploaded = 1;\n isuploading = 0;")); XCTAssertFalse(Clouds.uploaded(record: "isuploaded = 1;\n isuploading = 1;")); XCTAssertFalse(Clouds.uploaded(record: "")); XCTAssertFalse(Clouds.uploaded(record: "isuploaded = 0;"))
        XCTAssertNotNil(Clouds.removeDownload(home + "/Library/CloudStorage/GoogleDrive-a@b.test/My Drive/film.mov"), "a file the service hasn't confirmed stays")
    }
}

final class Box<T>: @unchecked Sendable { var v: T; init(_ v: T) { self.v = v } }
