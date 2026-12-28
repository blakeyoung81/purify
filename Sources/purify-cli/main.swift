// Read-only report. The one exception is --try-updates, which only runs on a sample home.
import Foundation
import PurifyCore

let env = ProcessInfo.processInfo.environment
let home = env["PURIFY_HOME"] ?? NSHomeDirectory()
let appFolders = env["PURIFY_HOME"] == nil ? ["/Applications", home + "/Applications"] : [home + "/Applications"]
func gb(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file).padding(toLength: 11, withPad: " ", startingAt: 0) }
func timed<T>(_ name: String, _ f: () -> T) -> T { let t = Date(); let r = f(); print("\n## \(name)  (\(String(format: "%.1f", Date().timeIntervalSince(t)))s, \(gb(Meter.ownMemory()).trimmingCharacters(in: .whitespaces)) of memory)"); return r }
setvbuf(stdout, nil, _IOLBF, 0)

if let i = CommandLine.arguments.firstIndex(of: "--malware") {
    let all = CommandLine.arguments.dropFirst(i + 1).first == "everything"
    guard let s = timed("Rules", { Malware.source() }) else { print("This Mac's malware rules can't be read."); exit(1) }
    print("version \(s.version), \(s.rules.count) rules, skipped \(s.rules.skipped), short \(s.rules.short.count) \(s.rules.short.prefix(60).joined(separator: " "))")
    let apps = Apps.bundles(in: appFolders)
    let keep = CommandLine.arguments.last!.hasSuffix(".plist") ? CommandLine.arguments.last! : nil
    let began = Date(); nonisolated(unsafe) var told = Date()
    let r = Malware.scan(home: home, everything: all, apps: apps.map(\.path), startup: Startup.scan(home: home, system: env["PURIFY_HOME"] == nil, apps: apps), source: s, sample: env["PURIFY_HOME"] != nil, memory: keep.map(Malware.Memory.load) ?? .init()) { p in
        let now = Date(); if now.timeIntervalSince(told) > 15 { told = now; FileHandle.standardError.write(Data("\(Int(now.timeIntervalSince(began))) s, \(Int(p.part * 100))%, \(p.checked) checked\n".utf8)) }
    }
    keep.map(r.memory.save)
    print("\(r.checked) files checked, \(r.unread) not readable, \(Int(r.seconds)) s"); for f in r.findings { print("   \(f.level) \(f.title): \(f.why)\n        \(f.file)") }
    exit(0)
}
if CommandLine.arguments.contains("--updates") {
    // The only part of this tool that uses the network.
    let a = await Updates.find(Updates.installed(Apps.bundles(in: appFolders)))
    print("\(a.checked) apps checked, \(a.updates.count) newer versions, not found: \(a.unknown.joined(separator: ", "))")
    for u in a.updates { print("   \(u.name) \(u.installed) -> \(u.latest) [\(u.from)] \(u.download == nil ? "opens a page" : "can install")") }
    exit(0)
}
if CommandLine.arguments.contains("--try-updates") {
    // Real downloads and checks on copies of apps, to prove that updating works without touching the apps in use.
    guard env["PURIFY_HOME"] != nil else { print("Only for a sample home."); exit(1) }
    let r = Remover(home: home, historyFile: URL(fileURLWithPath: home + "/.purify/try.json")) { u in
        let t = home + "/.Trash/" + UUID().uuidString + "-" + u.lastPathComponent
        try FileManager.default.createDirectory(atPath: home + "/.Trash", withIntermediateDirectories: true); try FileManager.default.moveItem(atPath: u.path, toPath: t); return URL(fileURLWithPath: t)
    }
    for u in await Updates.find(Updates.installed(Apps.bundles(in: appFolders))).updates {
        let began = Date()
        do { try await Updates.install(u, key: Bundle(path: u.app)?.infoDictionary?["SUPublicEDKey"] as? String, remover: r) { _ in }; print("\(u.name): \(u.installed) -> \(Updates.installed([(u.app, u.bundleID)]).first?.short ?? "?") in \(Int(Date().timeIntervalSince(began))) s") }
        catch { print("\(u.name): \((error as? Updates.Trouble)?.why ?? "\(error)")") }
    }
    exit(0)
}
let space = DiskSpace.now(home)
print("free \(gb(space.free)) macOS can reclaim \(gb(space.reclaimable)) of \(gb(space.total))")
let index = timed("Scan") { DiskIndex.scan(home) }
print("\(index.root.fileCount) files  \(gb(index.root.bytes)) unreadable \(index.unreadable.count) iCloud-only folders skipped \(index.cloudFolders)")
let running = RunningApps.current()
let junk = timed("Junk") { JunkScanner(home: home, index: index, running: running, installedBundleIDs: Set(Apps.bundles(in: appFolders).map(\.id))).scan() }
for g in junk {
    print("\(gb(g.bytes)) \(g.title)")
    for i in g.items.prefix(14) { print("   \(gb(i.bytes)) \(i.advice.level) \(i.active.map { Advice.span(-$0.timeIntervalSinceNow / 86400) } ?? "-") \(i.safety) \(i.suggested ? "[suggested]" : "")\(i.runningApp.map { "[open: \($0)]" } ?? "") \(i.title) | \(i.why.prefix(60))") }
}
if CommandLine.arguments.contains("--junk") { exit(0) }
let items = junk.flatMap(\.items)
print("suggested \(gb(items.filter(\.suggested).reduce(0) { $0 + $1.bytes }))")
let big = timed("Big files") { BigFiles.find(index, home: home) }
print("\(big.count) files  \(gb(big.reduce(0) { $0 + $1.bytes }))"); for f in big.prefix(12) { print("   \(gb(f.bytes)) \(f.path)") }
let apps = timed("Apps") { Apps.scan(folders: appFolders, home: home, index: index, running: running) }
for a in apps.prefix(8) {
    print("   \(gb(a.total)) \(a.name) app \(gb(a.bytes))")
    for p in a.parts.sorted(by: { $0.bytes > $1.bytes }).prefix(8) { print("        \(gb(p.bytes)) \(p.safety)\(p.canPick ? "" : " [listed only]") \(p.title): \(p.path.dropFirst(home.count + 1))") }
}
let startup = Startup.scan(home: home, system: env["PURIFY_HOME"] == nil, apps: Apps.bundles(in: appFolders))
print("\n## Startup \(startup.count) items, broken: \(startup.filter(\.broken).map(\.label))")
for s in startup { print("   \(s.advice) \(s.title) (\(s.label)): \(s.why)") }
let videos = timed("Similar videos") { SimilarVideos.find(index, home: home) }
print("\(videos.count) sets  \(gb(videos.reduce(0) { $0 + $1.extraBytes })), close enough to auto-select: \(videos.reduce(0) { $0 + $1.extras(.best).count })")
for s in videos.prefix(6) { print("   " + s.shots.map { "\(($0.path as NSString).lastPathComponent) \($0.width)x\($0.height)" }.joined(separator: " | ")) }
let photos = timed("Similar photos") { SimilarPhotos.find(index, home: home) }
print("\(photos.count) sets  \(gb(photos.reduce(0) { $0 + $1.extraBytes }))")
if CommandLine.arguments.contains("--duplicates") {
    let d = timed("Duplicates") { Duplicates.find(index, home: home) }
    let loose = d.filter { !$0.sharesStorage }.reduce(Int64(0)) { $0 + $1.loose.reduce(0) { $0 + $1.frees } }
    print("outside code projects: \(ByteCountFormatter.string(fromByteCount: loose, countStyle: .file))")
    let nominal = d.reduce(0) { $0 + $1.length * Int64($1.copies.count - 1) }
    print("\(d.count) sets  extra copies \(gb(nominal)) really frees \(gb(d.reduce(0) { $0 + $1.frees })) sharing storage: \(d.filter(\.sharesStorage).count) sets")
    for s in d.prefix(8) { print("   \(gb(s.frees)) \(s.name)\n        keep \(s.copies[0].path) (\(s.keepReason))"); for c in s.copies.dropFirst().prefix(2) { print("        extra \(c.path)") } }
}
let ai = timed("AI tools") { AITools(home: home, index: index).scan() }
for t in ai {
    print("\(gb(t.bytes)) \(t.name), \(t.items.count) listed, \(t.small.count) small conversations")
    for i in t.items.prefix(12) { print("   \(gb(i.total)) \(i.kind) \(i.safety) \(i.busy == nil ? "" : "[busy]") \(i.title)  (\(i.why))") }
}
let downloads = timed("Downloads") { Downloads.scan(home: home, index: index) }
for (app, l) in Dictionary(grouping: downloads, by: \.from).sorted(by: { $0.value.count > $1.value.count }) { print("\(gb(l.reduce(0) { $0 + $1.bytes })) \(app), \(l.count) items") }
let cloud = timed("In iCloud and also here") { CloudCopies.scan(home: home, index: index) }
print("\(gb(cloud.reduce(0) { $0 + $1.bytes })) in \(cloud.count) files")
let allowed = timed("Permissions") { Permissions.scan(home: home, system: env["PURIFY_HOME"] == nil) }
print(allowed.map { $0.map { "\($0.title): \($0.holders.count), \($0.holders.filter(\.gone).count) gone" }.joined(separator: "\n") } ?? "Not readable without Full Disk Access")
let meter = Meter(); _ = meter.read(); _ = meter.busiest(); Thread.sleep(forTimeInterval: 1)
let v = timed("Right now") { meter.read() }
print("memory \(gb(v.memoryUsed)) of \(gb(v.memoryTotal)) pressure \(v.pressure) swap \(gb(v.swap)) cpu \(Int(v.cpu * 100))% up \(Int(v.uptime / 3600))h battery \(v.battery.map { "\($0.percent)% health \($0.health ?? -1) cycles \($0.cycles ?? -1)" } ?? "none")")
for b in meter.busiest().prefix(6) { print("   \(gb(b.memory)) \(Int(b.cpu * 100))% \(b.name) (\(b.pids.count))") }
print("Time Machine snapshots: \(LocalSnapshots.timeMachine())")
print("\n## Cloud services"); for c in Clouds.scan(home: home, index: index) { print("\(gb(c.here)) here of \(gb(c.online)) \(c.name), \(c.files.count) large files") }
print("\n## Browsers"); for x in Traces.scan(home: home, apps: Apps.bundles(in: appFolders)) { print("\(gb(x.bytes)) \(x.browser) \(x.profile): \(x.kind.rawValue)") }
