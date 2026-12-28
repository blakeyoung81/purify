// Read-only report. This tool never calls Remover.
import Foundation
import TidemarkCore

let env = ProcessInfo.processInfo.environment
let home = env["TIDEMARK_HOME"] ?? NSHomeDirectory()
let appFolders = env["TIDEMARK_HOME"] == nil ? ["/Applications", home + "/Applications"] : [home + "/Applications"]
func gb(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file).padding(toLength: 11, withPad: " ", startingAt: 0) }
func timed<T>(_ name: String, _ f: () -> T) -> T { let t = Date(); let r = f(); print("\n## \(name)  (\(String(format: "%.1f", Date().timeIntervalSince(t)))s)"); return r }
setvbuf(stdout, nil, _IOLBF, 0)

let space = DiskSpace.now(home)
print("free \(gb(space.free)) macOS can reclaim \(gb(space.reclaimable)) of \(gb(space.total))")
let index = timed("Scan") { DiskIndex.scan(home) }
print("\(index.root.fileCount) files  \(gb(index.root.bytes)) unreadable \(index.unreadable.count) iCloud-only folders skipped \(index.cloudFolders)")
let running = RunningApps.current()
let junk = timed("Junk") { JunkScanner(home: home, index: index, running: running, installedBundleIDs: Set(Apps.bundles(in: appFolders).map(\.id))).scan() }
for g in junk {
    print("\(gb(g.bytes)) \(g.title)")
    for i in g.items.prefix(14) { print("   \(gb(i.bytes)) \(i.safety) \(i.suggested ? "[suggested]" : "")\(i.runningApp.map { "[open: \($0)]" } ?? "") \(i.title)") }
}
let items = junk.flatMap(\.items)
print("suggested \(gb(items.filter(\.suggested).reduce(0) { $0 + $1.bytes }))")
let big = timed("Big files") { BigFiles.find(index, home: home) }
print("\(big.count) files  \(gb(big.reduce(0) { $0 + $1.bytes }))"); for f in big.prefix(12) { print("   \(gb(f.bytes)) \(f.path)") }
let apps = timed("Apps") { Apps.scan(folders: appFolders, home: home, index: index, running: running) }
for a in apps.prefix(8) {
    print("   \(gb(a.total)) \(a.name) app \(gb(a.bytes))")
    for p in a.parts.sorted(by: { $0.bytes > $1.bytes }).prefix(8) { print("        \(gb(p.bytes)) \(p.safety)\(p.canPick ? "" : " [listed only]") \(p.title): \(p.path.dropFirst(home.count + 1))") }
}
let startup = Startup.scan(home: home, system: env["TIDEMARK_HOME"] == nil, apps: Apps.bundles(in: appFolders))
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
