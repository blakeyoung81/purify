import SwiftUI
import PurifyCore

/// The disk as a pile of papers in a tray that is as tall as the disk is big. Each colour is a part of the disk, as in the list beside it.
/// The sheets drop in one by one. The loose ones on top are what is safe to clear.
struct Papers: View {
    let space: DiskSpace, recover: Int64
    /// Shares of the used space, biggest first, with their colours.
    let parts: [(share: Double, color: Color)]
    @State private var began = Date()
    @Environment(\.accessibilityReduceMotion) private var still
    static let room = 40   // sheets in a full tray

    var body: some View {
        let sheets = colors, loose = recover > 0 ? min(sheets.count - 1, max(1, Int((Double(recover) / Double(max(1, space.total)) * Double(Self.room)).rounded()))) : 0
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { t in
            Canvas { c, size in Self.draw(&c, size, sheets, loose: max(0, loose), at: still ? 1000 : t.date.timeIntervalSince(began), moving: !still) }
        }.onAppear { began = Date() }.accessibilityHidden(true)
    }
    /// One colour for each sheet, from the bottom up. Every part gets at least one.
    private var colors: [Color] {
        let n = max(1, Int((Double(space.used) / Double(max(1, space.total)) * Double(Self.room)).rounded())), all = max(0.0001, parts.reduce(0) { $0 + $1.share })
        let out = parts.flatMap { p in Array(repeating: p.color, count: max(1, Int((p.share / all * Double(n)).rounded()))) }
        return out.isEmpty ? Array(repeating: Color.white, count: n) : Array(out.suffix(max(n, parts.count)))
    }

    private static func noise(_ i: Int, _ k: Double) -> Double { let v = sin(Double(i) * 12.9898 + k * 78.233) * 43758.5453; return (v - v.rounded(.down)) * 2 - 1 }

    private static func draw(_ c: inout GraphicsContext, _ size: CGSize, _ sheets: [Color], loose: Int, at t: Double, moving: Bool) {
        let w = size.width, half = CGSize(width: w * 0.25, height: w * 0.305), flat = 0.42   // how far the view looks down on the paper
        let tray = w * 0.205, floor = size.height - tray - 20, step = (floor - tray - 4) / Double(room)
        func corner(_ x: Double, _ y: Double, _ turn: Double, _ at: CGPoint) -> CGPoint { CGPoint(x: at.x + x * cos(turn) - y * sin(turn), y: at.y + (x * sin(turn) + y * cos(turn)) * flat) }
        func shape(_ hw: Double, _ hh: Double, _ turn: Double, _ at: CGPoint) -> [CGPoint] { [(-hw, -hh), (hw, -hh), (hw, hh), (-hw, hh)].map { corner($0.0, $0.1, turn, at) } }
        func path(_ p: [CGPoint]) -> Path { Path { q in q.addLines(p); q.closeSubpath() } }

        // The tray: its back first, the front last, so the paper stands inside.
        let base = CGPoint(x: w / 2, y: floor + 6), rim = CGPoint(x: w / 2, y: floor - step * Double(room)), turn = -0.5
        let low = shape(half.width * 1.24, half.height * 1.2, turn, base), high = shape(half.width * 1.24, half.height * 1.2, turn, rim)
        c.drawLayer { l in l.addFilter(.blur(radius: 9)); l.fill(path(low.map { CGPoint(x: w / 2 + ($0.x - w / 2) * 0.92, y: $0.y + 5) }), with: .color(.black.opacity(0.4))) }
        c.fill(path(low), with: .color(.white.opacity(0.12)))
        c.fill(path([low[0], low[1], high[1], high[0]]), with: .color(.white.opacity(0.045))); c.fill(path([low[0], low[3], high[3], high[0]]), with: .color(.white.opacity(0.07)))
        c.stroke(path(low), with: .color(.white.opacity(0.35)), lineWidth: 1)
        c.stroke(Path { p in p.move(to: low[0]); p.addLine(to: high[0]) }, with: .color(.white.opacity(0.16)), lineWidth: 1)

        for (i, color) in sheets.enumerated() {
            let begin = Double(i) * 0.045, fall = min(1, max(0, (t - begin) / 0.75))
            if fall <= 0 { break }
            let ease = 1 - pow(1 - fall, 3), left = 1 - ease, top = i - (sheets.count - loose)
            // A rough pile: most sheets lie nearly straight, a few stick out.
            let stray = i % 7 == 3 ? 2.4 : 1.0
            var at = CGPoint(x: w / 2 + noise(i, 1) * w * 0.022 * stray + sin(fall * 7 + Double(i)) * 20 * left, y: floor - Double(i) * step - left * size.height * 0.9), turn = turn + noise(i, 2) * 0.085 * stray + left * noise(i, 3) * 1.6, curl = 0.0
            if top >= 0 {   // loose sheets lift and settle like something that wants to go
                let settled = moving ? min(1, max(0, (t - 0.045 * Double(sheets.count) - 0.9) / 1.2)) : 1, breath = moving ? 0.5 + 0.5 * sin(t * 1.3 - Double(top) * 0.45) : 0.6
                at.y -= settled * (5 + Double(top) * 2.6 * breath + 4 * breath); at.x += settled * noise(i, 4) * 5 * breath; turn += settled * noise(i, 5) * 0.2; curl = settled * (3 + 3 * breath)
            }
            var p = shape(half.width, half.height, turn, at); p[2].y -= curl; p[0].y -= curl * 0.6
            let thick = max(2, step * 0.62), face = path(p), side = Path { q in q.move(to: p[3]); q.addLine(to: p[2]); q.addLine(to: p[1]); q.addLine(to: CGPoint(x: p[1].x, y: p[1].y + thick)); q.addLine(to: CGPoint(x: p[2].x, y: p[2].y + thick)); q.addLine(to: CGPoint(x: p[3].x, y: p[3].y + thick)); q.closeSubpath() }
            c.opacity = min(1, fall * 5)
            c.fill(side, with: .color(color)); c.fill(side, with: .linearGradient(Gradient(colors: [.white.opacity(0.35), .black.opacity(0.18)]), startPoint: p[3], endPoint: p[1]))
            c.fill(face, with: .color(color)); c.fill(face, with: .linearGradient(Gradient(colors: [.white.opacity(0.88), .white.opacity(0.7)]), startPoint: p[0], endPoint: p[2]))
            c.stroke(face, with: .color(.black.opacity(0.13)), lineWidth: 0.6)
            if i == sheets.count - 1 || top >= 0 || fall < 1 {   // writing, only where it can be seen
                for k in 0..<6 {
                    let y = -half.height * 0.62 + Double(k) * half.height * 0.24, x = half.width * 0.7
                    c.stroke(Path { q in q.move(to: corner(-x, y, turn, at)); q.addLine(to: corner(k == 0 ? -x * 0.1 : k == 5 ? x * 0.25 : x, y, turn, at)) }, with: .color(color.opacity(k == 0 ? 0.95 : 0.6)), style: .init(lineWidth: k == 0 ? 3 : 1.6, lineCap: .round))
                }
            }
        }
        c.opacity = 1
        c.fill(path([low[3], low[2], high[2], high[3]]), with: .color(.white.opacity(0.05))); c.fill(path([low[1], low[2], high[2], high[1]]), with: .color(.white.opacity(0.03)))
        for k in 1...3 { c.stroke(Path { p in p.move(to: low[k]); p.addLine(to: high[k]) }, with: .color(.white.opacity(0.3)), lineWidth: 1) }
        c.stroke(path(high), with: .color(.white.opacity(0.4)), lineWidth: 1)
    }
}
