import SwiftUI
import PurifyCore

struct AIToolsView: View {
    @EnvironmentObject var m: Model
    @State private var tool = ""
    @State private var oldest = false
    @State private var search = ""
    @State private var sieve = Sieve()
    var body: some View {
        let shown = m.ai.filter { tool.isEmpty || $0.name == tool }
        VStack(spacing: 0) {
            PageHeader(title: "AI tools", detail: "What coding assistants and local models keep on this Mac. Conversations can't be recreated, so none are selected for you.") {
                SearchField(prompt: "Search conversations", text: $search)
                QuietMenu(title: "Select") {
                    Button("Conversations older than a month") { pick(30) }; Button("Conversations older than three months") { pick(90) }
                    Divider(); Button("Deselect all") { m.unpick(m.ai.flatMap { $0.items.flatMap { [$0.path] + $0.also.map(\.path) } }) }
                }
            }
            HStack(spacing: 14) {
                Choice(options: [("All", "")] + m.ai.map { ($0.name, $0.name) }, pick: $tool); Spacer(minLength: 0)
                Choice(options: [("Largest", false), ("Oldest", true)], pick: $oldest)
            }.padding(.leading, Metric.gutter - 11).padding(.trailing, Metric.gutter).padding(.bottom, 8)
            HStack(spacing: 14) { SieveBar(sieve: $sieve); if !sieve.isOpen { let l = shown.flatMap { t in t.items.map { m.item($0, of: t) } }.filter { sieve.keeps($0.total, $0.active) }; Matches(count: l.count, bytes: l.reduce(0) { $0 + $1.total }) }; Spacer(minLength: 0) }.padding(.horizontal, Metric.gutter).padding(.bottom, 10)
            if m.ai.isEmpty { Empty(symbol: Screen.ai.symbol, title: "No AI tools found", detail: "Purify looks for Claude Code, Codex, Gemini, Antigravity, opencode, Ollama, LM Studio and Hugging Face.") } else {
                Page { ForEach(shown) { t in section(t) } }
            }
        }
    }
    func pick(_ days: Double) { for i in m.oldTalks(days) where m.allowed(i.path) { m.set(i, true) } }

    @ViewBuilder func section(_ t: AITool) -> some View {
        let keep = t.items.filter { $0.kind != .conversation && search.isEmpty }.map { m.item($0, of: t) }.filter { sieve.keeps($0.total, $0.active) }.sorted { oldest ? ($0.active ?? .distantFuture) < ($1.active ?? .distantFuture) : false }
        let talks = t.items.filter { $0.kind == .conversation && sieve.keeps($0.total, $0.modified) && (search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) || $0.why.localizedCaseInsensitiveContains(search)) }
            .sorted { oldest ? ($0.modified ?? .distantPast) < ($1.modified ?? .distantPast) : $0.total > $1.total }
        let items = talks.map { m.item($0, of: t) }
        if !keep.isEmpty {
            GroupTitle(title: t.name, detail: "\(size(t.bytes)) in all") { SelectAll(items: keep) }
            ForEach(keep) { i in ItemRow(item: i, among: keep) }
        }
        if !talks.isEmpty {
            GroupTitle(title: "\(t.name) conversations", detail: "Check these before you remove them.") { HStack(spacing: 14) { SelectAll(items: items); Bytes(value: items.reduce(0) { $0 + $1.total }) } }
            ForEach(Array(zip(talks, items)), id: \.0.path) { a, i in ItemRow(item: i, among: items, date: a.modified, brief: true) }
        }
        if t.small.count > 0, search.isEmpty, sieve.isOpen { Text("\(plural(t.small.count, "smaller conversation")), \(size(t.small.bytes)) together, not listed.").font(.system(size: 12)).foregroundStyle(Color.quiet).padding(.horizontal, Metric.row).padding(.vertical, 10) }
    }
}

struct DownloadsView: View {
    @EnvironmentObject var m: Model
    @State private var sieve = Sieve()
    @State private var search = ""
    var body: some View {
        let shown = m.downloads.filter { sieve.keeps($0.bytes, $0.added) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || ($0.site ?? "").localizedCaseInsensitiveContains(search)) }
        let groups = Dictionary(grouping: shown, by: \.from).map { (from: $0.key, list: $0.value, bytes: $0.value.reduce(0) { $0 + $1.bytes }) }.sorted { $0.bytes > $1.bytes }
        VStack(spacing: 0) {
            PageHeader(title: "Downloads", detail: "Everything in your Downloads folder, by the app that saved it and when it arrived.") { SearchField(prompt: "Search name or website", text: $search) }
            HStack(spacing: 14) {
                SieveBar(sieve: $sieve, ageWord: "Here"); if !sieve.isOpen { Matches(count: shown.count, bytes: shown.reduce(0) { $0 + $1.bytes }) }; Spacer(minLength: 0)
                SelectAll(items: shown.map { m.item($0) })
            }.padding(.horizontal, Metric.gutter).padding(.bottom, 10)
            if shown.isEmpty { Empty(symbol: Screen.downloads.symbol, title: "Nothing here", detail: "No downloads match.") } else {
                Page {
                    ForEach(groups, id: \.from) { g in
                        let items = g.list.map { m.item($0) }
                        GroupTitle(title: g.from == "Other" ? "Source unknown" : g.from, detail: plural(g.list.count, "item")) { HStack(spacing: 14) { SelectAll(items: items); Bytes(value: g.bytes) } }
                        ForEach(Array(zip(g.list, items)), id: \.0.path) { d, i in row(d, i, items) }
                    }
                }
            }
        }
    }
    func row(_ d: Download, _ i: Model.Item, _ items: [Model.Item]) -> some View {
        let on = m.binding(i, among: items), why = on.wrappedValue ? nil : m.refusal(d.path)
        return Row(picked: on.wrappedValue, path: d.path, ask: Question(i, home: m.home), tap: { m.tap(i, among: items) }) {
            Toggle("Remove \(d.name)", isOn: on).toggleStyle(.tick).labelsHidden().disabled(why != nil)
            Image(nsImage: NSWorkspace.shared.icon(forFile: d.path)).resizable().frame(width: 30, height: 30)
            TwoLines(title: d.name, detail: why ?? d.site.map { "From \($0)" } ?? "Website not recorded", full: d.path)
            Spacer(minLength: 8); DateText(date: d.added); RowBytes(value: d.bytes)
        }
    }
}

struct CloudView: View {
    @EnvironmentObject var m: Model
    @State private var chosen: Set<String> = []
    struct Copy: Identifiable { var id: String { path }; let path: String, name: String, bytes: Int64, modified: Date, here: Bool }

    var service: CloudService? { m.clouds.first { $0.path == m.cloudTab } }
    func copies(_ s: CloudService?) -> [Copy] {
        if let s { return s.files.map { Copy(path: $0.path, name: $0.name, bytes: $0.length, modified: $0.modified, here: $0.here > 0) } }
        return m.cloud.map { Copy(path: $0.path, name: $0.name, bytes: $0.bytes, modified: $0.modified, here: true) }
    }
    var body: some View {
        let s = service, list = copies(s)
        let can = list.filter { $0.here && !m.isKept($0.path) }, bytes = can.filter { chosen.contains($0.path) }.reduce(0) { $0 + $1.bytes }, all = !can.isEmpty && chosen.count == can.count
        VStack(spacing: 0) {
            PageHeader(title: s?.name ?? "iCloud", detail: s == nil ? "Files that are safely in iCloud and also take up space here. Removing the copy keeps the file. It downloads again when you open it." : "The largest files in this service, seen without signing in. Those with a drop also take up space on this Mac, and removing that copy keeps the file online. The others take up space only in the service.") {
                if !can.isEmpty {
                    Button(all ? "Deselect all" : "Select all") { chosen = all ? [] : Set(can.map(\.path)) }.buttonStyle(.quiet)
                    Button(chosen.isEmpty ? "Remove copies" : "Remove copies, \(size(bytes))") { let c = chosen; chosen = []; Task { await m.removeDownloads(c, service: s != nil) } }.buttonStyle(.primary).disabled(chosen.isEmpty || m.cloudBusy)
                }
            }
            if !m.clouds.isEmpty { HStack { Choice(options: [("iCloud", "")] + m.clouds.map { (label($0), $0.path) }, pick: Binding { m.cloudTab } set: { m.cloudTab = $0; chosen = [] }); Spacer(); if let s { Text("\(size(s.online)) online, \(size(s.here)) here").font(.system(size: 13)).monospacedDigit().foregroundStyle(Color.quiet) } }.padding(.horizontal, Metric.gutter).padding(.bottom, 14) }
            if list.isEmpty { nothing(s) } else {
                Page {
                    ForEach(list) { c in
                        let on = chosen.contains(c.path), ok = c.here && !m.isKept(c.path)
                        Row(picked: on, path: c.path, tap: ok ? { flip(c.path) } : nil) {
                            if c.here { Toggle("Remove the copy of \(c.name)", isOn: Binding { on } set: { _ in flip(c.path) }).toggleStyle(.tick).labelsHidden().disabled(!ok) } else { Image(systemName: "icloud").font(.system(size: 13)).foregroundStyle(Color.quiet).frame(width: 18).help("Only online") }
                            Image(nsImage: NSWorkspace.shared.icon(forFileType: (c.name as NSString).pathExtension)).resizable().frame(width: 30, height: 30)
                            TwoLines(title: c.name, detail: shortPath((c.path as NSString).deletingLastPathComponent, home: s?.path ?? m.home), full: c.path); Spacer(minLength: 8)
                            if c.here, s != nil { Image(systemName: "drop.fill").font(.system(size: 11)).foregroundStyle(Safety.rebuilds.color).help("Also on this Mac") }
                            DateText(date: c.modified); RowBytes(value: c.bytes)
                        }
                    }
                }
            }
        }
    }
    /// Two accounts of one service are told apart by their account.
    func label(_ s: CloudService) -> String { !s.account.isEmpty && m.clouds.filter { $0.name == s.name }.count > 1 ? s.account : s.name }
    @ViewBuilder func nothing(_ s: CloudService?) -> some View {
        if let p = m.cloudAsk { Working(title: "Asking iCloud…", detail: "About a second for each large file", value: p) { m.stop(); m.cloudAsk = nil } }
        else if s != nil { Empty(symbol: "checkmark.icloud", title: "No large files", detail: "Nothing over 5 MB here.") }
        else if m.cloudUnsure.count > 0 { Empty(symbol: "icloud", title: "\(size(m.cloudUnsure.bytes)) may be freed", detail: "\(plural(m.cloudUnsure.count, "large file")) \(m.cloudUnsure.count == 1 ? "is" : "are") here and in iCloud Drive. Purify asks iCloud about the largest before it offers to remove a copy.", action: ("Ask iCloud", { Task { await m.askCloud() } })) }
        else { Empty(symbol: "checkmark.icloud", title: "Nothing to free", detail: "No file over 20 MB is both in iCloud and on this Mac.") }
    }
    func flip(_ p: String) { if chosen.remove(p) == nil { chosen.insert(p) } }
}

struct PermissionsView: View {
    @EnvironmentObject var m: Model
    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Permissions", detail: "What macOS lets each app do. Purify only reads this list. Changes happen in System Settings.")
            if let all = m.permissions {
                Page {
                    let gone = Set(all.flatMap { $0.holders.filter(\.gone).map(\.client) }).count
                    if gone > 0 { Text("\(plural(gone, "app")) still on the list \(gone == 1 ? "is" : "are") no longer on this Mac. You can remove \(gone == 1 ? "it" : "them") in System Settings.").font(.system(size: 13)).foregroundStyle(Color.ink).padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Screen.permissions.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 12)).padding(.horizontal, 4).padding(.top, 8) }
                    if !m.isSample, Permissions.hidden(home: m.home) { Text("This version of macOS doesn't let apps see who uses the camera, microphone, photos, contacts and calendar. Those lists are in System Settings, Privacy & Security.").font(.system(size: 13)).foregroundStyle(Color.quiet).padding(14) }
                    ForEach(all) { p in
                        GroupTitle(title: p.title, detail: p.detail) { Button("Change") { URL(string: p.settings).map { _ = NSWorkspace.shared.open($0) } }.buttonStyle(.plain).foregroundStyle(Color.deep) }
                        ForEach(p.holders) { h in
                            Row(path: h.app) {
                                if let a = h.app { Picture(name: h.name, app: a, size: 28) } else { Image(systemName: h.gone ? "questionmark.app.dashed" : "terminal").font(.system(size: 16)).foregroundStyle(h.gone ? Color.buoy : .quiet).frame(width: 28, height: 28) }
                                TwoLines(title: h.name, detail: h.gone ? "Not on this Mac any more" : "Allowed since \(h.since.formatted(date: .abbreviated, time: .omitted))", color: h.gone ? .buoy : .quiet, full: h.client); Spacer()
                            }
                        }
                    }
                }
            } else if m.permissionsRead {
                Empty(symbol: "lock.fill", title: "macOS keeps this list private", detail: "Turn on Full Disk Access for Purify to see which apps can use your camera, screen and files.",
                      action: ("Turn it on", { Access.shared.openSettings() }))
            } else { Working(title: "Reading permissions") }
        }.task { await m.readPermissions() }
    }
}
