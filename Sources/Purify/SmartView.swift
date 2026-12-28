import SwiftUI
import PurifyCore

/// Everything Purify is sure about, ready to go, and everything worth a look, left for you to choose.
struct SmartView: View {
    @EnvironmentObject var m: Model
    var body: some View {
        if m.phase != .ready, case .working(let what) = m.phase {
            Working(title: what, detail: "\(m.progress.files.formatted()) files read") { m.stop() }
        } else if !m.smartRan || m.phase != .ready {
            VStack(spacing: 8) {
                ZStack { Badge(screen: .smart, size: 210).opacity(0.9); Drip(size: 112) }.padding(.bottom, 22)
                Text("Smart Scan").font(.system(size: 34, weight: .semibold)).tracking(-0.6).foregroundStyle(Color.ink)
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
            Page(pane: false) {
                cards(total)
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
    /// The whole result at a glance. Each card opens its page.
    func cards(_ safe: Int64) -> some View {
        let talks = m.oldTalks(30), old = m.oldDownloads(180), apps = m.unusedApps
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 3), spacing: 14) {
            card(.ai, talks.isEmpty ? nil : talks.reduce(0) { $0 + $1.total }, talks.isEmpty ? "No old AI conversations" : "\(plural(talks.count, "AI conversation")) older than a month")
            card(.downloads, old.isEmpty ? nil : old.reduce(0) { $0 + $1.total }, old.isEmpty ? "No downloads older than six months" : "\(plural(old.count, "download")) older than six months")
            card(.big, m.big.isEmpty ? nil : m.big.reduce(0) { $0 + $1.bytes }, "\(plural(m.big.count, "file")) over 100 MB")
            card(.duplicates, m.duplicates?.reduce(0) { $0 + $1.frees }, m.duplicates.map { "\(plural($0.count, "set")) of exact copies" } ?? "Exact copies, still checking")
            card(.photos, m.allSets?.reduce(0) { $0 + $1.extraBytes }, m.allSets.map { "\(plural($0.count, "set")) that look alike" } ?? "Photos that look alike, still checking")
            card(.apps, apps.isEmpty ? nil : apps.reduce(0) { $0 + $1.total }, apps.isEmpty ? "No apps left unused" : "\(plural(apps.count, "app")) not opened in six months")
        }.padding(.horizontal, Metric.row).padding(.top, 4)
    }
    func card(_ s: Screen, _ bytes: Int64?, _ detail: String) -> some View { ScreenCard(screen: s, value: bytes.map { size($0) } ?? "None", detail: detail) { m.screen = s } }
}
/// A pane with the page's gem and one number, used wherever a page is summed up.
struct ScreenCard: View {
    let screen: Screen, value: String, detail: String
    let action: () -> Void
    @State private var over = false
    var body: some View {
        let h = screen.hues
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 62)
                Text(screen.rawValue).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.ink.opacity(0.85)).lineLimit(1)
                Text(value).font(.system(size: 25, weight: .semibold)).tracking(-0.5).monospacedDigit().foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.7)
                Text(detail).font(.system(size: 12)).foregroundStyle(Color.quiet).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading).padding(.top, 3)
            }.padding(16).frame(maxWidth: .infinity, minHeight: 158, alignment: .leading)
                .background(alignment: .topTrailing) { Badge(screen: screen, size: 96).scaleEffect(over ? 1.06 : 1).offset(x: 14, y: -14).animation(.spring(duration: 0.35), value: over) }
                .background(LinearGradient(colors: [Color(h.mid).opacity(0.35), Color(h.glow).opacity(over ? 0.34 : 0.2)], startPoint: .top, endPoint: .bottom))
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous)).pane(20, film: 0.07).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }.accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
}
