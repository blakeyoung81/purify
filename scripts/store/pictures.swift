import SwiftUI

/// Puts five pictures of the app on store cards of 2560 x 1600. Usage: pictures SHOTS_FOLDER OUT_FOLDER
@main struct Pictures {
    @MainActor static func main() {
        let a = CommandLine.arguments; try? FileManager.default.createDirectory(atPath: a[2], withIntermediateDirectories: true)
        let cards: [(String, String, String, UInt32, UInt32)] = [
            ("b-busy", "Your disk is a pile of papers.", "Purify looks through it for you.", 0x7A4BD0, 0x1C1140),
            ("c-Smart-Scan", "See what can go.", "One scan, and every page is filled in.", 0x9A4FA8, 0x23134A),
            ("3-Caches-and-junk", "Know what is safe.", "Each item says what it is and when it was last used.", 0x6FA548, 0x14301F),
            ("10-Disk-map", "Find what is big.", "Go from the largest folder down to one file.", 0x3F9A86, 0x10302E),
            ("flight-80", "Delete, or put it back.", "Burn is there for what should be gone for good.", 0x4F8F5A, 0x10281C)]
        for (n, c) in cards.enumerated() {
            guard let i = NSImage(contentsOfFile: "\(a[1])/\(c.0).png") else { print("missing", c.0); continue }
            func col(_ h: UInt32) -> Color { Color(red: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255) }
            let v = VStack(spacing: 0) {
                Text(c.1).font(.system(size: 50, weight: .semibold)).tracking(-1).padding(.top, 40)
                Text(c.2).font(.system(size: 23)).opacity(0.85).padding(.top, 6)
                Image(nsImage: i).resizable().aspectRatio(contentMode: .fit).frame(width: 992, height: 620).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(alignment: .topLeading) { HStack(spacing: 6.6) { ForEach([0xFF5F57, 0xFEBC2E, 0x28C840] as [UInt32], id: \.self) { col($0).clipShape(Circle()).frame(width: 10, height: 10) } }.padding(.leading, 8.3).padding(.top, 6.6) }
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.28))).shadow(color: .black.opacity(0.5), radius: 30, y: 16).padding(.top, 28)
                Spacer(minLength: 0)
            }.foregroundStyle(.white).frame(width: 1280, height: 800).background(LinearGradient(colors: [col(c.3), col(c.4)], startPoint: .topTrailing, endPoint: .bottomLeading))
            let r = ImageRenderer(content: v); r.scale = 2; r.isOpaque = true
            if let g = r.cgImage { try? NSBitmapImageRep(cgImage: g).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(a[2])/\(n + 1).png")) }
        }
    }
}
