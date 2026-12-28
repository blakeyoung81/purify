import SwiftUI
import TidemarkCore

/// Everything Tidemark is sure about, ready to go, and everything worth a look, left for you to choose.
struct SmartView: View {
    @EnvironmentObject var m: Model
    var body: some View {
        if m.phase != .ready, case .working(let what) = m.phase {
            Working(title: what, detail: "\(m.progress.files.formatted()) files read") { m.stop() }
        } else if !m.smartRan || m.phase != .ready {
            VStack(spacing: 8) {
                Drip(size: 92).padding(.bottom, 14)
                Text("Smart Scan").font(.system(size: 28, weight: .bold)).tracking(-0.4).foregroundStyle(Color.ink)
                Text("Finds what is safe to clear and selects it for you. Your own files are only suggested, never selected.").font(.system(size: 14)).foregroundStyle(Color.quiet).multilineTextAlignment(.center).frame(maxWidth: 380)
                Button("Start Smart Scan") { Task { await m.smartScan() } }.buttonStyle(.primaryLarge).keyboardShortcut(.defaultAction).padding(.top, 18)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else { results }
    }

    var results: some View {
        let safe = m.safeItems, total = safe.reduce(0) { $0 + $1.total }, open = m.waitingOnApps
        return VStack(spacing: 0) {
            PageHeader(title: total > 0 ? "\(size(total)) is safe to clear" : "Nothing left that is safe to clear",
                       detail: "These files come back by themselves when an app needs them. Nothing is removed until you review it.") {
                Button("Run again") { Task { await m.smartScan(again: true) } }.buttonStyle(.quiet)
            }
            Page {
                if !safe.isEmpty {
                    GroupTitle(title: "Safe to clear", detail: plural(safe.count, "item")) { SelectAll(items: safe) }
                    ForEach(safe) { i in ItemRow(item: i, among: safe) }
                }
                if !open.isEmpty {
                    GroupTitle(title: "Quit these apps to clear more", detail: "Clearing files while an app is using them can break it.") { EmptyView() }
                    ForEach(open, id: \.name) { o in
                        Row(path: o.path ?? "/Applications") { Picture(name: o.name, app: o.path, size: 30); TwoLines(title: o.name, detail: "Open now. This list updates when you quit it."); Spacer(); RowBytes(value: o.bytes) }
                    }
                }
                lookGroup
            }
        }
    }

    @ViewBuilder var lookGroup: some View {
        let again = m.comesBack, installers = m.junk.first { $0.id == "installers" }.map { $0.items.map { m.item($0) } } ?? []
        let old = m.untouched, apps = m.unusedApps
        GroupTitle(title: "Worth a look", detail: "Not selected, because only you know if you need them.") { EmptyView() }.padding(.top, 14)
        if m.duplicateProgress != nil || m.photoProgress != nil {
            Row {
                ProgressView().controlSize(.small).frame(width: 34)
                TwoLines(title: m.duplicateProgress != nil ? "Comparing file contents" : "Comparing photos and videos", detail: "You can clear the safe items while this runs.")
                Spacer(); ProgressBar(value: m.duplicateProgress ?? m.photoProgress).frame(width: 120)
            }
        }
        if let d = m.duplicates, !d.isEmpty { jump(.duplicates, d.reduce(0) { $0 + $1.frees }, "\(plural(d.count, "set")) of exact copies. One copy always stays.") }
        if let p = m.allSets, !p.isEmpty { jump(.photos, p.reduce(0) { $0 + $1.extraBytes }, "\(plural(p.count, "set")) that look almost the same.") }
        if !again.isEmpty {
            GroupTitle(title: "Downloads again when needed", detail: "Needs the internet, and the next use is slower.") { SelectAll(items: again) }
            ForEach(again) { i in ItemRow(item: i, among: again) }
        }
        if !installers.isEmpty {
            GroupTitle(title: "Installers in Downloads", detail: "Not needed once the app is installed.") { SelectAll(items: installers) }
            ForEach(installers) { i in ItemRow(item: i, among: installers) }
        }
        if !old.isEmpty {
            GroupTitle(title: "Big files unchanged for a year", detail: "They may still matter to you.") { SelectAll(items: old) }
            ForEach(old) { i in ItemRow(item: i, among: old) }
        }
        if !apps.isEmpty {
            GroupTitle(title: "Apps not opened in six months", detail: "Uninstall them from Apps.") { EmptyView() }
            ForEach(apps) { a in
                Row(tap: { m.openApp = a.id; m.screen = .apps }) {
                    Picture(name: a.name, app: a.path, size: 30)
                    TwoLines(title: a.name, detail: a.lastUsed.map { "Last used \($0.formatted(.relative(presentation: .named)))" } ?? ""); Spacer(); RowBytes(value: a.total)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.quiet.opacity(0.6))
                }
            }
        }
    }
    func jump(_ s: Screen, _ bytes: Int64, _ detail: String) -> some View {
        Row(tap: { m.screen = s }) {
            Image(systemName: s.symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(Color.deep).frame(width: 34, height: 34).background(Color.deep.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
            TwoLines(title: s.rawValue, detail: detail); Spacer(); RowBytes(value: bytes)
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.quiet.opacity(0.6))
        }
    }
}
