// Draws the Tidemark icon: a tank, its water, and the mark the water could drop to. Usage: swift make-icon.swift OUT.iconset
import AppKit
let out = CommandLine.arguments[1]
try! FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
func color(_ v: Int) -> NSColor { NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1) }
func draw(_ px: Int, _ name: String) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()
    let box = NSRect(x: 100, y: 100, width: 824, height: 824)
    NSBezierPath(roundedRect: box, xRadius: 186, yRadius: 186).addClip()
    color(0xEEF5F3).setFill(); box.fill()
    func wave(_ y: CGFloat, _ amp: CGFloat, _ phase: CGFloat, _ c: Int) {
        let p = NSBezierPath(); p.move(to: NSPoint(x: 100, y: 100))
        for x in stride(from: CGFloat(100), through: 924, by: 4) { p.line(to: NSPoint(x: x, y: y + amp * sin((x - 100) / 824 * 2 * .pi * 1.25 + phase))) }
        p.line(to: NSPoint(x: 924, y: 100)); p.close(); color(c).setFill(); p.fill()
    }
    wave(668, 44, 0.4, 0x4FB3B0); wave(500, 36, 2.2, 0x237F86); wave(330, 30, 4.0, 0x0B3A47)
    color(0xD9480F).setFill()   // the mark
    for x in [200, 380, 560, 740] { NSBezierPath(roundedRect: NSRect(x: x, y: 560, width: 110, height: 34), xRadius: 17, yRadius: 17).fill() }
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
}
for s in [16, 32, 128, 256, 512] { draw(s, "icon_\(s)x\(s)"); draw(s * 2, "icon_\(s)x\(s)@2x") }
