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
                .fill(LinearGradient(colors: [Color(.sRGB, red: 0.96, green: 1, blue: 0.99), Color(.sRGB, red: 0.78, green: 0.93, blue: 0.92)], startPoint: .top, endPoint: .bottom))
                .frame(width: px * 0.805, height: px * 0.805)
            Drip(size: px * 0.58).offset(x: px * 0.015)
        }.frame(width: px, height: px)
    }
}
