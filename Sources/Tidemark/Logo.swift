import SwiftUI

/// Drip, the Tidemark droplet: freshly washed and pleased about it. Also drawn into the app icon by scripts/make-icon.swift.
struct Droplet: Shape {
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * w, y: r.minY + y * h) }
        return Path { q in
            q.move(to: p(0.5, 0))
            q.addCurve(to: p(1, 0.63), control1: p(0.6, 0.2), control2: p(1, 0.38))
            q.addCurve(to: p(0.5, 1), control1: p(1, 0.85), control2: p(0.78, 1))
            q.addCurve(to: p(0, 0.63), control1: p(0.22, 1), control2: p(0, 0.85))
            q.addCurve(to: p(0.5, 0), control1: p(0, 0.38), control2: p(0.4, 0.2))
            q.closeSubpath()
        }
    }
}
struct Sparkle: Shape {
    func path(in r: CGRect) -> Path {
        Path { q in
            let c = CGPoint(x: r.midX, y: r.midY)
            q.move(to: CGPoint(x: r.midX, y: r.minY))
            for e in [CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.minX, y: r.midY), CGPoint(x: r.midX, y: r.minY)] { q.addQuadCurve(to: e, control: c) }
        }
    }
}
private struct Arc: Shape {   // a smile, or a happy closed eye when flipped
    func path(in r: CGRect) -> Path { Path { $0.move(to: CGPoint(x: r.minX, y: r.minY)); $0.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.midX, y: r.maxY * 2 - r.minY)) } }
}

struct Drip: View {
    var size: CGFloat = 28
    var top = Color(.sRGB, red: 0.45, green: 0.87, blue: 0.86), bottom = Color(.sRGB, red: 0.05, green: 0.55, blue: 0.60)
    var face = Color.white, sparkle = Color(.sRGB, red: 1, green: 0.78, blue: 0.30)
    var body: some View {
        let s = size, line = StrokeStyle(lineWidth: max(1, s * 0.05), lineCap: .round)
        ZStack {
            Droplet().fill(LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom)).frame(width: s * 0.74, height: s * 0.94).position(x: s * 0.46, y: s * 0.52)
            Capsule().fill(.white.opacity(0.55)).frame(width: s * 0.06, height: s * 0.17).rotationEffect(.degrees(28)).position(x: s * 0.29, y: s * 0.44)
            Arc().stroke(face, style: line).frame(width: s * 0.11, height: s * 0.035).scaleEffect(y: -1).position(x: s * 0.34, y: s * 0.62)
            Arc().stroke(face, style: line).frame(width: s * 0.11, height: s * 0.035).scaleEffect(y: -1).position(x: s * 0.58, y: s * 0.62)
            Arc().stroke(face, style: line).frame(width: s * 0.15, height: s * 0.045).position(x: s * 0.46, y: s * 0.73)
            Sparkle().fill(sparkle).frame(width: s * 0.30, height: s * 0.30).position(x: s * 0.83, y: s * 0.20)
        }.frame(width: s, height: s).accessibilityHidden(true)
    }
}
