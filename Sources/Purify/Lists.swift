import QuickLookThumbnailing
import SwiftUI
import PurifyCore

struct JunkView: View {
    @EnvironmentObject var m: Model
    @State private var sieve = Sieve()
    @State private var oldest = false
    var groups: [JunkGroup] {
        if sieve.isOpen, !oldest { return m.junk }
        return m.junk.compactMap { g in
            let i = g.items.filter { sieve.isOpen || g.id != "trash" && sieve.keeps($0.bytes, $0.active) }
            return i.isEmpty ? nil : JunkGroup(id: g.id, title: g.title, symbol: g.symbol, detail: g.detail, items: oldest ? i.sorted { ($0.active ?? .distantFuture) < ($1.active ?? .distantFuture) } : i)
        }
    }
    var body: some View {
        let groups = groups, all = groups.filter { $0.id != "trash" }.flatMap(\.items), items = all.map { m.item($0) }
        let shut = Set(all.filter { m.blocker($0) != nil }.map(\.path))
        VStack(spacing: 0) {
            PageHeader(title: "Caches and junk", detail: "Each item says what it is and whether it can go. The longer nothing has used it, the safer it is. Nothing is ticked for you.") {
                if !m.suggested.isEmpty { Button("Tick everything safe, \(size(m.suggestedBytes))") { m.pickSuggested() }.buttonStyle(.quiet) }
            }
            if m.junk.isEmpty { Empty(symbol: "sparkles", title: "Nothing to clear", detail: "No caches or leftovers over 1 MB.") } else {
                HStack(spacing: 14) { SieveBar(sieve: $sieve); if !sieve.isOpen { Matches(count: all.count, bytes: all.reduce(0) { $0 + $1.bytes }) }; Spacer(minLength: 0); Choice(options: [("Largest", false), ("Oldest", true)], pick: $oldest) }.padding(.horizontal, Metric.gutter).padding(.bottom, 10)
                if groups.isEmpty { Empty(symbol: "sparkles", title: "Nothing matches", detail: "Choose a smaller size or a shorter time.") } else { Page {
                    ForEach(groups) { g in
                        GroupTitle(title: g.title, detail: g.detail) {
                            HStack(spacing: 14) { if g.id != "trash" { SelectAll(items: g.items.map { m.item($0) }) { !shut.contains($0.path) } }; Bytes(value: g.bytes) }
                        }
                        ForEach(g.items) { i in row(i, g, items) { !shut.contains($0.path) } }
                    }
                } }
            }
        }
    }
    func row(_ i: JunkItem, _ g: JunkGroup, _ items: [Model.Item], can: @escaping (Model.Item) -> Bool) -> some View {
        let x = m.item(i), on = m.binding(x, among: items, can: can), ok = g.id != "trash" && can(x)
        return Row(picked: on.wrappedValue, path: i.path, ask: Question(x, home: m.home), tap: ok ? { m.tap(x, among: items, can: can) } : nil) {
            if g.id == "trash" { Picture(name: "trash", size: 28) }
            else { Toggle("Remove \(i.title)", isOn: on).toggleStyle(.tick).labelsHidden().disabled(!ok); ItemPicture(path: i.path) }
            TwoLines(title: i.title, detail: m.blocker(i).map { "\($0) is open. Quit it first." } ?? i.why, full: i.why + "\n" + i.path, tail: true)
            Spacer(minLength: 8)
            if g.id == "trash" { Button("Open Trash") { NSWorkspace.shared.open(URL(fileURLWithPath: i.path)) }.buttonStyle(.quiet) } else { UseText(date: i.active); AdviceTag(advice: i.advice) }
            RowBytes(value: i.bytes)
        }
    }
}

struct BigFilesView: View {
    @EnvironmentObject var m: Model
    @State private var kind: Kind?
    @State private var search = ""
    @State private var oldest = false
    @State private var sieve = Sieve()
    var shown: [FileRecord] {
        let f = m.big.filter { sieve.keeps($0.bytes, m.lastUse($0)) && (kind == nil || Kind.of($0.ext) == kind) && (search.isEmpty || $0.path.localizedCaseInsensitiveContains(search)) }
        return oldest ? f.sorted { m.lastUse($0) < m.lastUse($1) } : f
    }
    var body: some View {
        let shown = shown, items = shown.map { m.item($0) }
        VStack(spacing: 0) {
            PageHeader(title: "Big files", detail: "Your own files over 100 MB, with the day each was last opened or changed. Choose a size and an age together to narrow the list. Shift-click selects several at once.") { SearchField(prompt: "Search", text: $search) }
            HStack(spacing: 14) {
                Choice(options: [("All", Kind?.none)] + Kind.allCases.map { ($0.rawValue, Kind?.some($0)) }, pick: $kind)
                Spacer(minLength: 0)
                Choice(options: [("Largest", false), ("Oldest", true)], pick: $oldest)
                SelectAll(items: items)
            }.padding(.leading, Metric.gutter - 11).padding(.trailing, Metric.gutter).padding(.bottom, 8)
            HStack(spacing: 14) { SieveBar(sieve: $sieve); if !sieve.isOpen { Matches(count: shown.count, bytes: shown.reduce(0) { $0 + $1.bytes }) }; Spacer(minLength: 0) }.padding(.horizontal, Metric.gutter).padding(.bottom, 10)
            if shown.isEmpty { Empty(symbol: "doc", title: "No files match", detail: "Try another kind or clear the search.") } else {
                Page { ForEach(Array(zip(shown, items)), id: \.1.path) { f, i in file(f, i, items) } }
            }
        }
    }
    func file(_ f: FileRecord, _ i: Model.Item, _ items: [Model.Item]) -> some View {
        let on = m.binding(i, among: items)
        return Row(picked: on.wrappedValue, path: i.path, ask: Question(i, home: m.home), tap: { m.tap(i, among: items) }) {
            Toggle("Remove \(i.title)", isOn: on).toggleStyle(.tick).labelsHidden()
            Image(nsImage: NSWorkspace.shared.icon(forFile: i.path)).resizable().frame(width: 30, height: 30)
            TwoLines(title: i.title, detail: shortPath((i.path as NSString).deletingLastPathComponent, home: m.home), full: i.path)
            Spacer(minLength: 8)
            DateText(date: m.lastUse(f)).help("Last opened or changed")
            RowBytes(value: i.bytes)
        }
    }
}

struct DuplicatesView: View {
    @EnvironmentObject var m: Model
    @State private var showShared = false
    var body: some View {
        if let p = m.duplicateProgress, m.duplicates == nil { Working(title: "Comparing file contents", value: p) { m.stop() } }
        else if let sets = m.duplicates {
            let shared = sets.filter(\.sharesStorage), real = sets.filter { !$0.sharesStorage }
            let items = real.flatMap { s in s.copies.map { item($0, s) } }, owner = Dictionary(real.flatMap { s in s.copies.map { ($0.path, s) } }, uniquingKeysWith: { a, _ in a })
            VStack(spacing: 0) {
                PageHeader(title: "Duplicates", detail: "Files whose full contents match. One copy always stays, and copies inside code projects are never selected for you.") {
                    QuietMenu(title: "Select extras") {
                        Button("Older copies, keep the newest") { m.selectExtras(.newest) }
                        Button("Spare copies, keep the best-placed one") { m.selectExtras(.best) }
                        Divider(); Button("Deselect all") { m.unpick(sets.flatMap { $0.copies.map(\.path) }) }
                    }.disabled(real.isEmpty)
                }
                if sets.isEmpty { Empty(symbol: "checkmark.circle", title: "No duplicates over 1 MB", detail: "Code tools, apps and Library folders are not compared.") } else {
                    Page {
                        ForEach(real) { s in
                            GroupTitle(title: s.name, detail: "\(s.copies.count) copies, \(size(s.length)) each") { Text("Frees \(size(s.frees))").monospacedDigit() }
                            ForEach(Array(s.copies.enumerated()), id: \.element.id) { i, c in copy(s, i, c, items, owner) }
                        }
                        if !shared.isEmpty {
                            GroupTitle(title: "Already sharing storage", detail: "\(plural(shared.count, "set")). Removing copies here frees almost nothing.") {
                                Button(showShared ? "Hide" : "Show") { showShared.toggle() }.buttonStyle(.plain).foregroundStyle(Color.deep)
                            }
                            if showShared { ForEach(shared.prefix(200)) { s in Row(path: s.copies[0].path) { TwoLines(title: s.name, detail: "\(s.copies.count) copies"); Spacer(); RowBytes(value: s.length) } } }
                        }
                    }
                }
            }
        } else {
            Empty(symbol: "square.on.square", title: "Find exact copies", detail: "This reads the contents of files that have the same size, so it runs separately from the main scan.", action: ("Find duplicates", { Task { await m.findDuplicates() } }))
        }
    }
    func item(_ c: DuplicateSet.Copy, _ s: DuplicateSet) -> Model.Item { .init(path: c.path, title: s.name, detail: "", bytes: c.frees, source: "Duplicates") }
    func copy(_ s: DuplicateSet, _ i: Int, _ c: DuplicateSet.Copy, _ items: [Model.Item], _ owner: [String: DuplicateSet]) -> some View {
        // Asked again for every row in a shift-click, so a range can never take the last copy.
        let can: (Model.Item) -> Bool = { x in owner[x.path].map { s in s.copies.first { $0.path == x.path }.map { m.canPick($0, in: s) } ?? false } ?? false }
        let x = item(c, s), on = m.binding(x, among: items, can: can), ok = on.wrappedValue || can(x)
        let note = i == 0 ? "Best-placed copy: \(s.keepReason)" : c.project.map { "Inside the project \($0), which may need it here" } ?? "Extra copy"
        return Row(picked: on.wrappedValue, path: c.path, tap: ok ? { m.tap(x, among: items, can: can) } : nil) {
            Toggle("Remove this copy of \(s.name)", isOn: on).toggleStyle(.tick).labelsHidden().disabled(!ok)
            TwoLines(title: shortPath(c.path, home: m.home), detail: note, color: i == 0 ? .deep : .quiet, full: c.path)
            Spacer(minLength: 8)
            DateText(date: c.modified)
        }
    }
}

struct Thumb: View {
    let path: String
    @State private var image: CGImage?
    var body: some View {
        ZStack { Color.soft; if let image { Image(decorative: image, scale: 2).resizable().scaledToFill() } }
            .task(id: path) {
                if path.hasPrefix(PhotosLibrary.scheme) { let p = path; image = await Task.detached { PhotosLibrary.thumbnail(path: p, side: 360) }.value; return }
                let r = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: path), size: CGSize(width: 180, height: 180), scale: 2, representationTypes: .thumbnail)
                image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: r).cgImage
            }
    }
}

struct PhotosView: View {
    @EnvironmentObject var m: Model
    @State private var libraryPicks: Set<String> = []
    var body: some View {
        if let p = m.photoProgress, !m.photosAgain { Working(title: "Comparing photos and videos", value: p) { m.stop() } }
        else if m.allSets == nil && m.libraryPhotos == nil {
            Empty(symbol: "photo.on.rectangle.angled", title: "Find near-identical photos and videos", detail: "Looks for bursts, retakes and edited photos, and for videos of the same length whose frames match.", action: ("Check my folders", { Task { await m.findPhotos() } }))
                .overlay(alignment: .bottom) { libraryButton.padding(40) }
        } else {
            VStack(spacing: 0) {
                PageHeader(title: "Photos and videos", detail: "Sets that look almost the same. Look before you clear: an edited copy can be the one you want.") {
                    if m.libraryPhotos == nil { libraryButton }
                    QuietMenu(title: "Select extras") {
                        Button("Lower quality, keep the best one") { select(.best) }
                        Button("Older ones, keep the newest") { select(.newest) }
                        Divider(); Button("Deselect all") { m.unpick((m.allSets ?? []).flatMap { $0.shots.map(\.path) }); libraryPicks = [] }
                    }
                }
                Page {
                    if let l = m.libraryPhotos {
                        GroupTitle(title: "Photos library", detail: plural(l.count, "set")) { Button("Delete \(libraryPicks.count) in Photos…") { deleteFromLibrary() }.buttonStyle(.quietWarning).disabled(libraryPicks.isEmpty) }
                        ForEach(l) { s in strip(s) { libraryPicks.contains($0.path) } can: { shot in libraryPicks.contains(shot.path) || s.shots.filter { !libraryPicks.contains($0.path) }.count > 1 }
                            toggle: { shot, on in if on { libraryPicks.insert(shot.path) } else { libraryPicks.remove(shot.path) } } }
                    }
                    group("Videos", m.videos ?? [])
                    group("Photos in folders", m.photos ?? [])
                    if m.allSets?.isEmpty == true && m.libraryPhotos == nil { Text("Nothing in your folders looks alike.").font(.system(size: 13)).foregroundStyle(Color.quiet).padding(Metric.row) }
                }
            }
        }
    }
    @ViewBuilder func group(_ title: String, _ sets: [PhotoSet]) -> some View {
        if !sets.isEmpty {
            GroupTitle(title: title, detail: plural(sets.count, "set")) { EmptyView() }
            ForEach(sets) { s in strip(s) { m.isPicked($0.path) } can: { m.canPick($0, in: s) }
                toggle: { m.set($0.path, $1, title: ($0.path as NSString).lastPathComponent, bytes: $0.bytes, source: Screen.photos.rawValue) } }
        }
    }
    func select(_ rule: KeepRule) {
        m.selectSimilar(rule)
        if let l = m.libraryPhotos { libraryPicks = Set(l.flatMap { $0.extras(rule).map(\.path) }) }
    }
    var libraryButton: some View { Button("Check the Photos library") { Task { await m.findLibraryPhotos() } }.buttonStyle(.quiet).disabled(m.isSample) }
    func deleteFromLibrary() {
        let ids = libraryPicks
        Task {
            do {
                try await PhotosLibrary.delete(Array(ids))
                m.libraryPhotos = m.libraryPhotos?.compactMap { s in let c = s.shots.filter { !ids.contains($0.path) }; return c.count > 1 ? PhotoSet(shots: c) : nil }
                libraryPicks = []
            } catch { m.notice = "Photos did not delete anything." }
        }
    }
    func strip(_ s: PhotoSet, picked: @escaping (PhotoSet.Shot) -> Bool, can: @escaping (PhotoSet.Shot) -> Bool, toggle: @escaping (PhotoSet.Shot, Bool) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(s.shots[0].taken, format: .dateTime.year().month().day().hour().minute()).foregroundStyle(Color.ink)
                Text("\(s.shots.count) \(s.shots[0].seconds == nil ? "photos" : "videos"), \(size(s.extraBytes)) in extras").foregroundStyle(Color.quiet).monospacedDigit()
            }.font(.system(size: 13))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(s.shots) { shot in
                        let on = picked(shot)
                        VStack(alignment: .leading, spacing: 8) {
                            Thumb(path: shot.path).frame(width: 176, height: 176).clipShape(RoundedRectangle(cornerRadius: 12)).opacity(on ? 0.5 : 1)
                                .overlay(alignment: .topLeading) { if !on && !can(shot) || (!on && s.shots.contains(where: picked)) { Text("Keep").font(.system(size: 11, weight: .semibold)).padding(.horizontal, 9).frame(height: 22).background(.regularMaterial, in: Capsule()).padding(8) } }
                                .overlay { if on { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.deep, lineWidth: 2) } }
                                .contentShape(Rectangle()).onTapGesture { if on || can(shot) { toggle(shot, !on) } }
                            Toggle(isOn: Binding { on } set: { toggle(shot, $0) }) {
                                Text("\(shot.width) × \(shot.height), \(size(shot.bytes))").help(shot.path).font(.system(size: 12)).monospacedDigit().foregroundStyle(Color.quiet)
                            }.toggleStyle(.labelledTick).disabled(!on && !can(shot))
                        }
                    }
                }
            }
        }.padding(.horizontal, Metric.row).padding(.vertical, 12)
    }
}

struct AppsView: View {
    @EnvironmentObject var m: Model
    @State private var search = ""
    @State private var unused = false
    var body: some View {
        if let all = m.apps {
            let shown = all.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
                .sorted { unused ? ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) : $0.total > $1.total }
            VStack(spacing: 0) {
                PageHeader(title: "Apps", detail: "Smart clean selects only what an app can make or download again. Your settings and data stay.") { SearchField(prompt: "Search", text: $search) }
                HStack { Choice(options: [("Largest", false), ("Least recently used", true)], pick: $unused); Spacer() }.padding(.horizontal, Metric.gutter - 11).padding(.bottom, 8)
                if shown.isEmpty { Empty(symbol: "app.dashed", title: "No apps match", detail: "Try another name.") } else {
                    Page { ForEach(shown) { a in app(a); if m.openApp == a.id { files(a) } } }
                }
            }
        } else { Working(title: "Measuring apps") }
    }
    func app(_ a: AppInfo) -> some View {
        let open = m.isOpen(a), clean = a.cleanable.reduce(0) { $0 + $1.bytes }
        return Row(ask: Question(app: a.name, path: a.path, id: a.path), tap: { withAnimation(.easeOut(duration: 0.15)) { m.openApp = m.openApp == a.id ? nil : a.id } }) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: a.path)).resizable().frame(width: 36, height: 36)
            TwoLines(title: a.name, detail: open ? "Open now" : a.lastUsed.map { "Last used \($0.formatted(.relative(presentation: .named)))" } ?? "Last use unknown", color: open ? .deep : .quiet)
            Spacer(minLength: 8)
            if clean >= 1_000_000 { Text("\(size(clean)) can be cleaned").font(.system(size: 12)).monospacedDigit().foregroundStyle(Color.quiet).fixedSize() }
            RowBytes(value: a.total)
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.quiet.opacity(0.7)).rotationEffect(.degrees(m.openApp == a.id ? 90 : 0))
        }.accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityHint(m.openApp == a.id ? "Hides its files" : "Shows its files")
    }
    func files(_ a: AppInfo) -> some View {
        let open = m.isOpen(a), clean = m.items(a.cleanable, of: a), cleanBytes = clean.reduce(0) { $0 + $1.total }
        let whole = [Model.Item(path: a.path, title: a.name, detail: "", bytes: a.bytes, source: "Apps")] + a.related.map { Model.Item(path: $0.path, title: "\(a.name): all its data", detail: "", bytes: $0.bytes, source: "Apps") }
        let cleaned = !clean.isEmpty && clean.allSatisfy { m.isPicked($0.path) }, gone = whole.allSatisfy { m.isPicked($0.path) }
        let items = m.items(a.parts.filter(\.canPick), of: a)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button(cleaned ? "Undo smart clean" : "Smart clean, \(size(cleanBytes))") { for i in clean where cleaned || m.allowed(i.path) { m.set(i, !cleaned) } }.buttonStyle(.primary).disabled(open || clean.isEmpty || gone)
                Button(gone ? "Don't uninstall" : "Uninstall with all data, \(size(a.total))") { for i in whole where gone || m.allowed(i.path) { m.set(i, !gone) } }.buttonStyle(.quietWarning).disabled(open)
                Spacer()
            }.padding(.horizontal, Metric.row).padding(.top, 8).padding(.bottom, open ? 4 : 8)
            if open { Text("Quit \(a.name) first. Clearing files while it runs could break it.").font(.system(size: 12)).foregroundStyle(Color.buoy).padding(.horizontal, Metric.row).padding(.bottom, 8) }
            ForEach(items) { i in if let p = a.parts.first(where: { $0.path == i.path && $0.canPick }) { part(p, of: a, i, items, open) } }
            ForEach(a.parts.filter { !$0.canPick }) { p in part(p, of: a, m.item(p, of: a), items, open) }
            Row(path: a.path) { Color.clear.frame(width: 18, height: 18); TwoLines(title: "The app itself", detail: shortPath(a.path, home: m.home)); Spacer(minLength: 8); RowBytes(value: a.bytes) }
        }.padding(6).background(Color.soft.opacity(0.55), in: RoundedRectangle(cornerRadius: 12)).padding(.leading, 50).padding(.bottom, 10)
    }
    func part(_ p: AppPart, of a: AppInfo, _ i: Model.Item, _ items: [Model.Item], _ open: Bool) -> some View {
        let on = m.binding(i, among: items)
        return Row(picked: p.canPick && on.wrappedValue, path: p.path, ask: Question(id: p.path, title: "\(a.name): \(p.title)", facts: p.why.contains("doesn't recognise") ? "" : "Files that the app \(a.name) keeps.\nName: \(p.title)\nNote: \(p.why)", written: p.why, safety: p.canPick ? p.safety : nil), tap: open || !p.canPick ? nil : { m.tap(i, among: items) }) {
            if p.canPick { Toggle("Remove \(p.title)", isOn: on).toggleStyle(.tick).labelsHidden().disabled(open) } else { Image(systemName: "lock").font(.system(size: 11)).foregroundStyle(Color.quiet).frame(width: 18) }
            TwoLines(title: p.title, detail: p.canPick && p.safety != .review ? "" : p.why, full: ([p.why, p.path] + i.also.map(\.path)).joined(separator: "\n"))
            Spacer(minLength: 8); SafetyTag(safety: p.safety, keep: !p.canPick); RowBytes(value: i.total)
        }
    }
}

struct StartupView: View {
    @EnvironmentObject var m: Model
    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Startup items", detail: "Programs that run in the background, with what each one is for. When unsure, keep it.") {
                Button("Open System Settings") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!) }.buttonStyle(.quiet)
            }
            if m.startup.isEmpty { Empty(symbol: "power", title: "No startup items", detail: "Nothing extra runs in the background.") } else {
                Page {
                    group("Leftovers", "They point to programs that are gone.", .leftover)
                    group("Your choice", "Turn these off in System Settings if you don't need them.", .choice)
                    group("Keep", "Something may stop working without these.", .keep)
                }
            }
        }
    }
    @ViewBuilder func group(_ title: String, _ detail: String, _ advice: StartupItem.Advice) -> some View {
        let list = m.startup.filter { $0.advice == advice }
        let items = list.filter { advice == .leftover && !$0.forAllUsers }.map { Model.Item(path: $0.file, title: "Startup item: \($0.title)", detail: "", bytes: 4096, source: "Startup items") }
        if !list.isEmpty {
            GroupTitle(title: title, detail: detail) { if !items.isEmpty { SelectAll(items: items) } }
            // The same program is often listed several times, so it gets one line. Leftovers stay apart, because each can be removed.
            let shown = advice == .leftover ? list.map { [$0] } : Dictionary(grouping: list) { $0.title + $0.why }.values.sorted { ($0[0].title, $0[0].file) < ($1[0].title, $1[0].file) }
            ForEach(shown, id: \.first!.file) { same in
                let s = same[0]
                let i = items.first { $0.path == s.file }
                Row(picked: i != nil && m.isPicked(s.file), path: s.file, ask: Question(id: s.file, title: s.title, facts: s.broken || s.app == nil ? "" : "A small program that runs in the background on a Mac.\nName: \(s.title)\nLabel: \(s.label)\nMade by: \(s.signer ?? "unknown")\nNote: \(s.why)", written: s.why), tap: i.map { i in { m.tap(i, among: items) } }) {
                    if let i { Toggle("Remove \(s.title)", isOn: m.binding(i, among: items)).toggleStyle(.tick).labelsHidden() }
                    if let a = s.app { Picture(name: s.title, app: a, size: 32) }
                    else if !s.broken, let n = Pictures.shared.hint(s.label) { Picture(name: n, size: 32) }
                    else { Image(systemName: s.broken ? "questionmark.app.dashed" : s.program.hasPrefix(m.home) ? "terminal" : "gearshape.2").font(.system(size: 16)).foregroundStyle(s.broken ? Color.buoy : .quiet).frame(width: 32, height: 32) }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(s.title).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Color.ink).lineLimit(1)
                        Text(s.why).font(.system(size: 12)).foregroundStyle(Color.quiet).lineLimit(2)
                        Text(same.count > 1 ? "Listed \(same.count) times" : s.signer.map { "Signed by \($0). \(s.label)" } ?? s.label).font(.system(size: 11)).foregroundStyle(Color.quiet.opacity(0.75)).lineLimit(1).truncationMode(.middle)
                    }.help(same.map(\.file).joined(separator: "\n"))
                    Spacer(minLength: 8)
                    Text(same.contains { $0.runsAtLogin } ? "Starts by itself" : "Runs when needed").font(.system(size: 12)).foregroundStyle(Color.quiet).fixedSize()
                }
            }
        }
    }
}

struct HistoryView: View {
    @EnvironmentObject var m: Model
    @State private var deleting: Cleanup?
    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Cleanup history", detail: (m.freedSoFar > 0 ? "\(size(m.freedSoFar)) freed so far. " : "") + "Removed items stay in the Trash, taking up space, until you burn them or empty the Trash.")
            if m.history.isEmpty && m.kept.isEmpty { Empty(symbol: "clock.arrow.circlepath", title: "Nothing removed yet", detail: "After a cleanup you can put items back from here.") } else {
                Page {
                    if !m.kept.isEmpty {
                        GroupTitle(title: "Always left alone", detail: "Never suggested or removed. Right-click any item to add it here.") { EmptyView() }
                        ForEach(m.kept.sorted(), id: \.self) { p in
                            Row(path: p) { ItemPicture(path: p); TwoLines(title: (p as NSString).lastPathComponent, detail: shortPath((p as NSString).deletingLastPathComponent, home: m.home), full: p); Spacer(minLength: 8); Button("Allow again") { m.keep(p, false) }.buttonStyle(.quiet) }
                        }
                    }
                    ForEach(m.history) { c in
                        GroupTitle(title: c.date.formatted(.dateTime.year().month().day().hour().minute())) {
                            if c.receipts.contains(where: { $0.state == .inTrash }) {
                                HStack(spacing: 8) { Button("Put back") { m.putBack(c) }.buttonStyle(.quiet); Button("Burn…") { deleting = c }.buttonStyle(.quietWarning).disabled(m.burning) }
                            }
                        }
                        ForEach(c.receipts) { r in
                            Row {
                                TwoLines(title: r.title, detail: shortPath(r.original, home: m.home), full: r.original)
                                Spacer(minLength: 8); Text(state(r.state)).font(.system(size: 12)).foregroundStyle(Color.quiet); RowBytes(value: r.bytes)
                            }
                        }
                    }
                }
            }
        }
        .burnable("history").confirmationDialog("Burn \(size(deleting?.bytesInTrash ?? 0))?", isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } }, presenting: deleting) { c in
            Button("Burn for good", role: .destructive) { Task { await Burner.shared.burn("history", tint: .history) { await m.burn(c) } } }
        } message: { _ in Text("These items leave the Trash and can't be put back. Other things in your Trash are not touched.") }
    }
    func state(_ s: Receipt.State) -> String { switch s { case .inTrash: "In Trash"; case .putBack: "Put back"; case .deleted: "Burned"; case .missing: "No longer in Trash" } }
}
