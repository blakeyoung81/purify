// Draws the app icon from the same droplet the app shows. Built with Logo.swift by package.sh. Usage: make-icon OUT.iconset
import AppKit
import SwiftUI

@main @MainActor struct MakeIcon {
    static func main() throws {
        let out = CommandLine.arguments[1]
        try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        for s in [16, 32, 128, 256, 512] { for scale in [1, 2] {
            let px = CGFloat(s * scale)
            let r = ImageRenderer(content: Icon(px: px)); r.scale = 1
            guard let i = r.cgImage, let png = NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:]) else { fatalError("could not draw") }
            try png.write(to: URL(fileURLWithPath: "\(out)/icon_\(s)x\(s)\(scale == 2 ? "@2x" : "").png"))
        } }
    }
}
struct Icon: View {
    let px: CGFloat
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: px * 0.182, style: .continuous)
                .fill(LinearGradient(colors: [Color(.sRGB, red: 0.36, green: 0.22, blue: 0.80), Color(.sRGB, red: 0.05, green: 0.13, blue: 0.42), Color(.sRGB, red: 0.05, green: 0.36, blue: 0.52)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay { RadialGradient(colors: [Color(.sRGB, red: 0.45, green: 0.95, blue: 0.95).opacity(0.75), .clear], center: .center, startRadius: 0, endRadius: px * 0.42) }
                .overlay { RoundedRectangle(cornerRadius: px * 0.182, style: .continuous).strokeBorder(LinearGradient(colors: [.white.opacity(0.75), .white.opacity(0.08), .white.opacity(0.3)], startPoint: .top, endPoint: .bottom), lineWidth: max(0.5, px * 0.008)) }
                .clipShape(RoundedRectangle(cornerRadius: px * 0.182, style: .continuous)).frame(width: px * 0.805, height: px * 0.805)
            Drip(size: px * 0.58).offset(x: px * 0.015)
        }.frame(width: px, height: px)
    }
}
