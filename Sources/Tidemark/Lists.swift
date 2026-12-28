import QuickLookThumbnailing
import SwiftUI
import TidemarkCore

struct JunkView: View {
    @EnvironmentObject var m: Model
    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Caches and junk", detail: "Each item says what happens if you remove it. Nothing is ticked for you.") {
                Button("Tick what rebuilds itself (\(size(m.suggestedBytes)))") { m.pickSuggested() }.disabled(m.suggested.isEmpty)
            }
            List {
                ForEach(m.junk) { g in
                    Section {
                        ForEach(g.items) { i in
                            HStack(spacing: 12) {
                                if g.id == "trash" { Image(systemName: "trash").frame(width: 16) } else {
                                    Toggle("Remove \(i.title)", isOn: m.binding(i.path, title: i.title, bytes: i.bytes, source: g.title)).labelsHidden().disabled(i.runningApp != nil)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(i.title).fontWeight(.medium)
                                    Text(i.runningApp.map { "\($0) is open. Quit it first, then scan again." } ?? i.why).font(.callout).foregroundStyle(i.runningApp == nil ? Color.secondary : Color.buoy)
                                }
                                Spacer(); SafetyTag(safety: i.safety); Bytes(value: i.bytes).frame(width: 82, alignment: .trailing); RevealButton(path: i.path)
                            }.padding(.vertical, 4).alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                        }
                    } header: { HStack { Label(g.title, systemImage: g.symbol).font(.headline).foregroundStyle(.primary); Text(g.detail).font(.callout); Spacer(); Bytes(value: g.bytes) }.padding(.vertical, 6) }
                }
            }.scrollContentBackground(.hidden)
        }
    }
}

struct BigFilesView: View {
    @EnvironmentObject var m: Model
    @State private var kind: Kind?
    @State private var search = ""
    @State private var oldest = false
    var shown: [FileRecord] {
        let f = m.big.filter { (kind == nil || Kind.of($0.ext) == kind) && (search.isEmpty || $0.path.localizedCaseInsensitiveContains(search)) }
        return oldest ? f.sorted { $0.modified < $1.modified } : f
    }
    var body: some View {
        let shown = shown
        VStack(spacing: 0) {
            PageHeader(title: "Big files", detail: "Files over 100 MB that are yours. Files inside apps, code tools and Library are left out.") {
                TextField("Search names and folders", text: $search).textFieldStyle(.roundedBorder).frame(width: 210)
            }
            HStack {
                Picker("Kind", selection: $kind) { Text("All").tag(Kind?.none); ForEach(Kind.allCases) { Text($0.rawValue).tag(Kind?.some($0)) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                Picker("Sort", selection: $oldest) { Text("Largest first").tag(false); Text("Oldest first").tag(true) }.fixedSize()
            }.padding(.horizontal, 28).padding(.bottom, 10)
            if shown.isEmpty { Empty(symbol: "doc", title: "No files match", detail: "Try another kind or clear the search.") } else {
                List(shown, id: \.path) { f in FileRow(path: f.path, bytes: f.bytes, modified: f.modified, source: "Big files") }.scrollContentBackground(.hidden)
            }
        }
    }
}

struct FileRow: View {
    @EnvironmentObject var m: Model
    let path: String, bytes: Int64, modified: Date, source: String
    var body: some View {
        let name = (path as NSString).lastPathComponent
        HStack(spacing: 12) {
            Toggle("Remove \(name)", isOn: m.binding(path, title: name, bytes: bytes, source: source)).labelsHidden()
            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(shortPath((path as NSString).deletingLastPathComponent, home: m.home)).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(path)
            }
            Spacer()
            Text(modified, format: .dateTime.year().month().day()).font(.callout).foregroundStyle(.secondary)
            Bytes(value: bytes).frame(width: 82, alignment: .trailing); RevealButton(path: path)
        }.padding(.vertical, 4)
    }
}

struct DuplicatesView: View {
    @EnvironmentObject var m: Model
    var body: some View {
        if let p = m.duplicateProgress {
            VStack(spacing: 14) { ProgressView(value: p).frame(width: 320); Text("Comparing file contents"); Button("Stop") { m.stop() } }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let sets = m.duplicates {
            let shared = sets.filter(\.sharesStorage), real = sets.filter { !$0.sharesStorage }
            VStack(spacing: 0) {
                PageHeader(title: "Duplicates", detail: "Files whose full contents match. One copy always stays.") {
                    let loose = real.reduce(Int64(0)) { $0 + $1.loose.reduce(0) { $0 + $1.frees } }
                    Button("Tick extra copies outside projects (\(size(loose)))") {
                        for s in real where !s.loose.isEmpty { m.set(s.copies[0].path, false, title: "", bytes: 0, source: ""); for c in s.loose { m.set(c.path, true, title: s.name, bytes: c.frees, source: "Duplicates") } }
                    }.disabled(loose == 0)
                }
                if sets.isEmpty { Empty(symbol: "checkmark.circle", title: "No duplicates over 1 MB", detail: "Code tools, apps and Library folders are not compared.") } else {
                    List {
                        ForEach(real) { s in section(s) }
                        if !shared.isEmpty {
                            Section { DisclosureGroup("\(plural(shared.count, "more set")) already sharing storage. Removing those copies frees almost nothing.") {
                                ForEach(shared.prefix(200)) { s in HStack { Text(s.name); Spacer(); Text("\(s.copies.count) copies"); Bytes(value: s.length) }.foregroundStyle(.secondary) }
                            } }
                        }
                    }.scrollContentBackground(.hidden)
                }
            }
        } else {
            Empty(symbol: "square.on.square", title: "Find exact copies", detail: "This reads the contents of files that have the same size, so it takes longer than the main scan.", action: ("Find duplicates", { Task { await m.findDuplicates() } }))
        }
    }
    func section(_ s: DuplicateSet) -> some View {
        Section {
            ForEach(Array(s.copies.enumerated()), id: \.element.id) { i, c in
                HStack(spacing: 12) {
                    Toggle("Remove this copy of \(s.name)", isOn: m.binding(c.path, title: s.name, bytes: c.frees, source: "Duplicates")).labelsHidden().disabled(!m.canPick(c, in: s))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(shortPath(c.path, home: m.home)).lineLimit(1).truncationMode(.middle).help(c.path)
                        if i == 0 { Text("Suggested to keep: \(s.keepReason).").font(.callout).foregroundStyle(Color.deep) }
                        else if let p = c.project { Text("Inside the project \(p), which may need it here.").font(.callout).foregroundStyle(.secondary) }
                    }
                    Spacer(); Text(c.modified, format: .dateTime.year().month().day()).font(.callout).foregroundStyle(.secondary); RevealButton(path: c.path)
                }.padding(.vertical, 2)
            }
        } header: { HStack { Text(s.name).font(.headline).foregroundStyle(.primary).lineLimit(1); Text("\(s.copies.count) copies, \(size(s.length)) each"); Spacer(); Text("Frees \(size(s.frees))").monospacedDigit() }.padding(.vertical, 6) }
    }
}

struct Thumb: View {
    let path: String
    @State private var image: CGImage?
    var body: some View {
        ZStack { Color.line; if let image { Image(decorative: image, scale: 2).resizable().scaledToFill() } }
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
        if let p = m.photoProgress {
            VStack(spacing: 14) { ProgressView(value: p).frame(width: 320); Text("Comparing photos"); Button("Stop") { m.stop() } }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if m.photos == nil && m.libraryPhotos == nil {
            Empty(symbol: "photo.on.rectangle.angled", title: "Find near-identical photos", detail: "Looks for bursts, retakes and edited copies taken within two minutes of each other.", action: ("Check Pictures, Desktop and Downloads", { Task { await m.findPhotos() } }))
                .overlay(alignment: .bottom) { libraryButton.padding(40) }
        } else {
            VStack(spacing: 0) {
                PageHeader(title: "Similar photos", detail: "The largest shot comes first and is marked Keep. Look before you tick: an edited copy can be the one you want.") { if m.libraryPhotos == nil { libraryButton } }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 22) {
                        if let l = m.libraryPhotos {
                            HStack { Text("Photos library").font(.title3.weight(.semibold)); Text(plural(l.count, "set")).foregroundStyle(.secondary); Spacer()
                                Button("Delete \(libraryPicks.count) in Photos…") { deleteFromLibrary() }.disabled(libraryPicks.isEmpty) }
                            ForEach(l) { s in strip(s) { libraryPicks.contains($0.path) } can: { shot in libraryPicks.contains(shot.path) || s.shots.filter { !libraryPicks.contains($0.path) }.count > 1 }
                                toggle: { shot, on in if on { libraryPicks.insert(shot.path) } else { libraryPicks.remove(shot.path) } } }
                        }
                        if let f = m.photos {
                            HStack { Text("Folders").font(.title3.weight(.semibold)); Text(plural(f.count, "set")).foregroundStyle(.secondary) }
                            ForEach(f) { s in strip(s) { m.isPicked($0.path) } can: { m.canPick($0, in: s) }
                                toggle: { m.set($0.path, $1, title: ($0.path as NSString).lastPathComponent, bytes: $0.bytes, source: "Similar photos") } }
                        }
                    }.padding(28)
                }
            }
        }
    }
    var libraryButton: some View { Button("Check the Photos library too") { Task { await m.findLibraryPhotos() } }.disabled(m.isSample) }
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
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text(s.shots[0].taken, format: .dateTime.year().month().day().hour().minute()); Text("\(s.shots.count) photos").foregroundStyle(.secondary); Spacer(); Text("Extras \(size(s.extraBytes))").foregroundStyle(.secondary).monospacedDigit() }
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(Array(s.shots.enumerated()), id: \.element.id) { i, shot in
                        VStack(alignment: .leading, spacing: 5) {
                            Thumb(path: shot.path).frame(width: 168, height: 168).clipShape(RoundedRectangle(cornerRadius: 10))
                                .overlay(alignment: .topLeading) { if i == 0 && !picked(shot) { Text("Keep").font(.caption.weight(.semibold)).padding(.horizontal, 8).padding(.vertical, 3).background(.regularMaterial, in: Capsule()).padding(8) } }
                                .opacity(picked(shot) ? 0.45 : 1)
                            Toggle(isOn: Binding { picked(shot) } set: { toggle(shot, $0) }) { Text("\(shot.width) × \(shot.height)").font(.caption).monospacedDigit() }.disabled(!can(shot))
                            Bytes(value: shot.bytes).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}

struct AppsView: View {
    @EnvironmentObject var m: Model
    @State private var open: String?
    @State private var search = ""
    @State private var unused = false
    var body: some View {
        if let all = m.apps {
            let shown = all.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
                .sorted { unused ? ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) : $0.total > $1.total }
            VStack(spacing: 0) {
                PageHeader(title: "Apps", detail: "Choose an app to see every file it keeps. Open apps can't be removed.") {
                    Picker("Sort", selection: $unused) { Text("Largest first").tag(false); Text("Least recently used").tag(true) }.fixedSize()
                    TextField("Search apps", text: $search).textFieldStyle(.roundedBorder).frame(width: 160)
                }
                List(shown) { a in
                    DisclosureGroup(isExpanded: Binding { open == a.id } set: { open = $0 ? a.id : nil }) {
                        file(a, a.path, "The app itself", a.bytes)
                        ForEach(a.related) { r in file(a, r.path, r.isUserData ? "Settings and data" : "Caches and logs", r.bytes) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: a.path)).resizable().frame(width: 34, height: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack { Text(a.name).fontWeight(.medium); if a.isRunning { Text("Open").font(.caption).foregroundStyle(Color.deep) } }
                                Text(a.lastUsed.map { "Last used \($0.formatted(.relative(presentation: .named)))" } ?? "Last use unknown").font(.callout).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(size(a.bytes)) app, \(size(a.relatedBytes)) data").font(.callout).foregroundStyle(.secondary).monospacedDigit()
                            Bytes(value: a.total).frame(width: 82, alignment: .trailing)
                        }.padding(.vertical, 5).contentShape(Rectangle())
                    }
                }.scrollContentBackground(.hidden)
            }
        } else { ProgressView("Measuring apps").frame(maxWidth: .infinity, maxHeight: .infinity) }
    }
    func file(_ a: AppInfo, _ path: String, _ what: String, _ bytes: Int64) -> some View {
        HStack(spacing: 12) {
            Toggle("Remove \(what)", isOn: m.binding(path, title: path == a.path ? a.name : "\(a.name): \(what.lowercased())", bytes: bytes, source: "Apps")).labelsHidden().disabled(a.isRunning)
            VStack(alignment: .leading) { Text(what); Text(shortPath(path, home: m.home)).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
            Spacer(); Bytes(value: bytes); RevealButton(path: path)
        }.padding(.leading, 8)
    }
}

struct StartupView: View {
    @EnvironmentObject var m: Model
    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Startup items", detail: "Background programs set to run on this Mac. Tidemark shows them; you turn them on or off in System Settings.") {
                Button("Open Login Items settings") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!) }
            }
            if m.startup.isEmpty { Empty(symbol: "power", title: "No startup items", detail: "Nothing extra runs in the background.") } else {
                List(m.startup) { s in
                    HStack(spacing: 12) {
                        Image(systemName: s.broken ? "exclamationmark.triangle.fill" : "gearshape").foregroundStyle(s.broken ? Color.buoy : .secondary).frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.label).fontWeight(.medium)
                            Text(s.broken ? "Its program is missing: \(s.program)" : s.program).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(s.program)
                        }
                        Spacer(); Text(s.forAllUsers ? "All users" : "Only you").foregroundStyle(.secondary); Text(s.runsAtLogin ? "Starts at login" : "Runs when needed").foregroundStyle(.secondary).frame(width: 120, alignment: .trailing); RevealButton(path: s.file)
                    }.padding(.vertical, 4)
                }.scrollContentBackground(.hidden)
            }
        }
    }
}

struct HistoryView: View {
    @EnvironmentObject var m: Model
    @State private var deleting: Cleanup?
    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Cleanup history", detail: "Everything Tidemark removed. Items stay in the Trash, taking up space, until you delete them for good.")
            if m.history.isEmpty { Empty(symbol: "clock.arrow.circlepath", title: "Nothing removed yet", detail: "After a cleanup you can put items back from here.") } else {
                List(m.history) { c in
                    Section {
                        ForEach(c.receipts) { r in
                            HStack { VStack(alignment: .leading) { Text(r.title); Text(shortPath(r.original, home: m.home)).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                                Spacer(); Text(state(r.state)).foregroundStyle(.secondary); Bytes(value: r.bytes).frame(width: 82, alignment: .trailing) }
                        }
                    } header: { HStack { Text(c.date, format: .dateTime.year().month().day().hour().minute()).font(.headline).foregroundStyle(.primary); Spacer()
                        if c.bytesInTrash > 0 || c.receipts.contains(where: { $0.state == .inTrash }) { Button("Put back") { m.putBack(c) }; Button("Delete for good…") { deleting = c } } }.padding(.vertical, 6) }
                }.scrollContentBackground(.hidden)
            }
        }
        .confirmationDialog("Delete \(size(deleting?.bytesInTrash ?? 0)) for good?", isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } }, presenting: deleting) { c in
            Button("Delete for good", role: .destructive) { m.deleteForGood(c) }
        } message: { _ in Text("These items leave the Trash and can't be put back. Other things in your Trash are not touched.") }
    }
    func state(_ s: Receipt.State) -> String { switch s { case .inTrash: "In Trash"; case .putBack: "Put back"; case .deleted: "Deleted for good"; case .missing: "No longer in Trash" } }
}
