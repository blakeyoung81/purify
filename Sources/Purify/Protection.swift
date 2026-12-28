import SwiftUI
import PurifyCore

struct MalwareView: View {
    @EnvironmentObject var m: Model
    var body: some View {
        if let p = m.malwareProgress { Working(title: "Looking for malware…", detail: shortPath(p.path, home: m.home), value: p.part) { m.stopMalware() } }
        else {
            VStack(spacing: 0) {
                PageHeader(title: m.malware == nil && m.caught.isEmpty ? "Malware" : m.threats.isEmpty ? "No known malware" : "\(plural(m.threats.count, "threat")) found", detail: about) {
                    Toggle(isOn: $m.watching) { Text("Check new downloads").font(.system(size: 13)).foregroundStyle(Color.ink).fixedSize() }.toggleStyle(.labelledTick)
                    Choice(options: [("Quick", false), ("Everything", true)], pick: $m.malwareEverything).help("Quick checks the places malware settles. Everything reads your whole home folder and takes several minutes.")
                    Button(m.malware == nil ? "Scan" : "Scan again") { Task { await m.scanMalware() } }.buttonStyle(.primary)
                }
                if let r = m.malware {
                    if m.findings.isEmpty { Empty(symbol: Screen.malware.symbol, title: "All clear", detail: "\(r.checked.formatted()) programs, scripts and downloads checked. None match Apple's malware rules.") }
                    else { lists }
                } else if !m.caught.isEmpty { lists } else { Empty(symbol: Screen.malware.symbol, title: "Not checked yet", detail: "Compares your programs, scripts and downloads with the malware rules Apple keeps on this Mac.") }
            }
        }
    }
    var lists: some View { Page { group("Threats", .threat); group("Worth a look", .caution) } }
    var about: String {
        let s = m.malwareSource.map { " \($0.count) rules, version \($0.version)\($0.updated.map { ", from \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "")." } ?? ""
        return "Uses the malware rules that Apple keeps up to date on every Mac.\(s) It finds known malware for the Mac. It can't recognise brand-new threats or look inside unopened disk images and zip files. While Purify is open, menu bar included, it also checks new downloads. Nothing leaves this Mac."
    }
    @ViewBuilder func group(_ title: String, _ level: Finding.Level) -> some View {
        let list = m.findings.filter { $0.level == level }, items = list.filter { !$0.remove.isEmpty && m.allowed($0.remove) }.map { m.item($0) }
        if !list.isEmpty {
            GroupTitle(title: title, detail: level == .threat ? "Move these to the Trash." : "Unusual, but often harmless.") { if !items.isEmpty, level == .threat { SelectAll(items: items) } }
            ForEach(list) { f in
                let i = m.item(f), on = m.binding(i, among: items), no = f.remove.isEmpty ? "" : m.refusal(f.remove)
                Row(picked: on.wrappedValue, path: f.file, ask: Question(id: f.id, title: f.title, facts: "A security scan on a Mac noticed this.\nName: \(f.title)\nWhat it noticed: \(f.why)", written: f.why), tap: no == nil ? { m.tap(i, among: items) } : nil) {
                    if no == nil { Toggle("Remove \(f.title)", isOn: on).toggleStyle(.tick).labelsHidden() } else { Color.clear.frame(width: 18, height: 18) }
                    Image(systemName: level == .threat ? "exclamationmark.shield.fill" : "eye.fill").font(.system(size: 17)).foregroundStyle(level == .threat ? Color.buoy : .quiet).frame(width: 30)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(f.title).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Color.ink).lineLimit(1)
                        Text(f.why + (no.map { $0.isEmpty ? "" : " Purify can't remove it here: \($0)" } ?? "")).font(.system(size: 12)).foregroundStyle(Color.quiet).lineLimit(2)
                    }.help(f.file)
                    Spacer(minLength: 8); if f.bytes > 0 { RowBytes(value: f.bytes) }
                }
            }
        }
    }
}

struct PrivacyView: View {
    @EnvironmentObject var m: Model
    var open: [(name: String, path: String)] {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.path }); var seen = Set<String>()
        return m.traces.compactMap { t in t.app.flatMap { running.contains($0) && seen.insert($0).inserted ? (t.browser, $0) : nil } }
    }
    var body: some View {
        let groups = Dictionary(grouping: m.traces) { ($0.path as NSString).deletingLastPathComponent.replacingOccurrences(of: "/Network", with: "") }.sorted { $0.key < $1.key }
        VStack(spacing: 0) {
            PageHeader(title: "Browser traces", detail: "What your browsers remember about where you went. Quit a browser before clearing it. Saved passwords and bookmarks are never listed. Moved to the Trash, so you can put them back.")
            ForEach(open, id: \.path) { b in
                HStack(spacing: 10) {
                    Picture(name: b.name, app: b.path, size: 26); Text("\(b.name) is open").font(.system(size: 13.5, weight: .medium)).foregroundStyle(Color.ink); Spacer()
                    Button("Quit \(b.name)") { for a in NSWorkspace.shared.runningApplications where a.bundleURL?.path == b.path { a.terminate() } }.buttonStyle(.quiet).help("It closes normally and can ask you to save first.")
                }.padding(.horizontal, 16).frame(height: 50).pane(14).padding(.horizontal, Metric.gutter - 10).padding(.bottom, 12)
            }
            Page {
                ForEach(groups, id: \.key) { _, list in
                    let items = list.map { m.item($0) }, t = list[0]
                    GroupTitle(title: t.profile == "Default" ? t.browser : "\(t.browser), \(t.profile)") { SelectAll(items: items) { m.refusal($0.path) == nil } }
                    ForEach(Array(zip(list, items)), id: \.0.path) { t, i in
                        let on = m.binding(i, among: items), no = on.wrappedValue ? nil : m.refusal(i.path)
                        Row(picked: on.wrappedValue, path: i.path, ask: Question(i, home: m.home), tap: { m.tap(i, among: items) }) {
                            Toggle("Remove \(i.title)", isOn: on).toggleStyle(.tick).labelsHidden().disabled(no != nil)
                            if let a = t.app { Picture(name: t.browser, app: a, size: 28) } else { Image(systemName: "globe").font(.system(size: 17)).foregroundStyle(Color.quiet).frame(width: 28, height: 28) }; TwoLines(title: i.title, detail: no != nil && open.contains { $0.path == t.app } ? "" : no ?? i.detail, full: no ?? i.detail); Spacer(minLength: 8); RowBytes(value: i.total)
                        }
                    }
                }
                GroupTitle(title: "Safari") { EmptyView() }
                Row { Picture(name: "Safari", app: "/Applications/Safari.app", size: 28); TwoLines(title: "Browsing history", detail: "macOS protects it. In Safari, choose History, then Clear History."); Spacer(); Button("Open Safari") { NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Safari.app")) }.buttonStyle(.quiet) }
            }
        }.task { m.readTraces() }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in m.readTraces() }
    }
}
