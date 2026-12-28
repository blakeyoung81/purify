import MetalKit
import SwiftUI

/// Burns a part of the window away. The app takes a picture of it, changes what is underneath, then lets fire eat the picture
/// from the button outwards. The fire is only a picture. PurifyCore deletes the files.
@MainActor final class Burner: ObservableObject {
    static let shared = Burner()
    struct Fire: Identifiable { let id = UUID(); let picture: CGImage; let frame: CGRect; let origin: CGPoint; let tint: Screen; let start = CACurrentMediaTime() }
    static let length = 2.3
    @Published private(set) var fire: Fire?
    /// Frames drawn since launch, so the snapshot run can tell that fires really play.
    var drawn = 0
    var frames: [String: CGRect] = [:]

    /// `change` does the real work and says whether anything went. Nothing burns if nothing went.
    func burn(_ id: String, tint: Screen, from: CGPoint? = nil, _ change: () async -> Bool) async {
        let window = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first { $0.isVisible && $0.styleMask.contains(.titled) }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, Kiln.shared != nil, let f = frames[id], let view = window?.contentView, let p = Self.picture(of: view, f) else { _ = await change(); return }
        let m = view.convert(window!.mouseLocationOutsideOfEventStream, from: nil), at = CGPoint(x: m.x, y: view.isFlipped ? m.y : view.bounds.height - m.y)
        guard await change() else { return }
        let new = Fire(picture: p, frame: f, origin: from ?? (f.contains(at) ? at : CGPoint(x: f.maxX - 80, y: f.maxY - 30)), tint: tint)
        fire = new
        Task { try? await Task.sleep(for: .seconds(Self.length)); if fire?.id == new.id { fire = nil } }
    }
    /// What the app itself has drawn in this part of its window. The rest of the screen is never read.
    static func picture(of view: NSView, _ f: CGRect) -> CGImage? {
        let r = view.isFlipped ? f : CGRect(x: f.minX, y: view.bounds.height - f.maxY, width: f.width, height: f.height)
        guard let rep = view.bitmapImageRepForCachingDisplay(in: r) else { return nil }
        view.cacheDisplay(in: r, to: rep); return rep.cgImage
    }
}
extension View {
    func burnable(_ id: String) -> some View {
        background { GeometryReader { g in let f = g.frame(in: .named("window")); Color.clear.onAppear { Burner.shared.frames[id] = f }.onChange(of: f) { Burner.shared.frames[id] = f } } }
    }
}
struct BurnLayer: View {
    @ObservedObject private var burner = Burner.shared
    var body: some View { if let f = burner.fire { Flames(fire: f).id(f.id).allowsHitTesting(false).accessibilityHidden(true) } }
}
private struct Flames: NSViewRepresentable {
    let fire: Burner.Fire
    final class Glass: MTKView { override func hitTest(_ p: NSPoint) -> NSView? { nil } }
    @MainActor final class Painter: NSObject, MTKViewDelegate {
        let fire: Burner.Fire, texture: MTLTexture?
        init(_ f: Burner.Fire) { fire = f; texture = Kiln.shared?.texture(f.picture) }
        func mtkView(_ v: MTKView, drawableSizeWillChange s: CGSize) {}
        func draw(in v: MTKView) {
            guard let k = Kiln.shared, let texture, let pass = v.currentRenderPassDescriptor, let d = v.currentDrawable, let b = k.queue.makeCommandBuffer() else { return }
            k.draw(b, pass, texture, fire, progress: (CACurrentMediaTime() - fire.start) / Burner.length, size: v.bounds.size)
            b.present(d); b.commit(); Burner.shared.drawn += 1
        }
    }
    func makeCoordinator() -> Painter { Painter(fire) }
    func makeNSView(context: Context) -> Glass {
        let v = Glass(frame: .zero, device: Kiln.shared?.device)
        v.colorPixelFormat = .bgra8Unorm; v.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0); v.layer?.isOpaque = false; v.preferredFramesPerSecond = 60; v.delegate = context.coordinator
        return v
    }
    func updateNSView(_ v: Glass, context: Context) {}
}

/// Holds the fire program. It is built once, from the text below, by Metal on this Mac.
@MainActor final class Kiln {
    static let shared = Kiln()
    let device: MTLDevice, queue: MTLCommandQueue, pipe: MTLRenderPipelineState
    struct Settings { var size, origin, low, high: SIMD2<Float>; var tint: SIMD4<Float>; var progress, time, unit, reach: Float }

    init?() {
        guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue(), let l = try? d.makeLibrary(source: Self.program, options: nil) else { return nil }
        let p = MTLRenderPipelineDescriptor()
        p.vertexFunction = l.makeFunction(name: "corner"); p.fragmentFunction = l.makeFunction(name: "fire"); p.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let s = try? d.makeRenderPipelineState(descriptor: p) else { return nil }
        device = d; queue = q; pipe = s
    }
    func texture(_ i: CGImage) -> MTLTexture? { try? MTKTextureLoader(device: device).newTexture(cgImage: i, options: [.SRGB: false]) }
    func draw(_ b: MTLCommandBuffer, _ pass: MTLRenderPassDescriptor, _ t: MTLTexture, _ f: Burner.Fire, progress: Double, size: CGSize) {
        guard let e = b.makeRenderCommandEncoder(descriptor: pass) else { return }
        let unit = min(f.frame.width, f.frame.height), h = f.tint.hues.glow
        let far = [CGPoint(x: f.frame.minX, y: f.frame.minY), CGPoint(x: f.frame.maxX, y: f.frame.minY), CGPoint(x: f.frame.minX, y: f.frame.maxY), CGPoint(x: f.frame.maxX, y: f.frame.maxY)].map { hypot($0.x - f.origin.x, $0.y - f.origin.y) }.max()! / unit
        func v(_ x: CGFloat, _ y: CGFloat) -> SIMD2<Float> { .init(Float(x), Float(y)) }
        var s = Settings(size: v(size.width, size.height), origin: v(f.origin.x, f.origin.y), low: v(f.frame.minX, f.frame.minY), high: v(f.frame.maxX, f.frame.maxY),
                         tint: .init(Float(h >> 16 & 255) / 255, Float(h >> 8 & 255) / 255, Float(h & 255) / 255, 1), progress: Float(min(1, max(0, progress))), time: Float(progress * Burner.length), unit: Float(unit), reach: Float(far))
        e.setRenderPipelineState(pipe); e.setFragmentTexture(t, index: 0); e.setFragmentBytes(&s, length: MemoryLayout<Settings>.stride, index: 0)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4); e.endEncoding()
    }
    /// One frame as a picture, for checking the look without a screen.
    func still(_ f: Burner.Fire, progress: Double, size: CGSize) -> CGImage? {
        let w = Int(size.width), h = Int(size.height), d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false); d.usage = .renderTarget; d.storageMode = .shared
        guard let out = device.makeTexture(descriptor: d), let t = texture(f.picture), let b = queue.makeCommandBuffer() else { return nil }
        let pass = MTLRenderPassDescriptor(); pass.colorAttachments[0].texture = out; pass.colorAttachments[0].loadAction = .clear; pass.colorAttachments[0].storeAction = .store
        draw(b, pass, t, f, progress: progress, size: size); b.commit(); b.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: w * h * 4); out.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        return CGDataProvider(data: Data(bytes) as CFData).flatMap { CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: $0, decode: nil, shouldInterpolate: false, intent: .defaultIntent) }
    }

    static let program = """
    #include <metal_stdlib>
    using namespace metal;
    struct Settings { float2 size, origin, low, high; float4 tint; float progress, time, unit, reach; };
    struct Out { float4 at [[position]]; float2 uv; };
    vertex Out corner(uint i [[vertex_id]]) { float2 p = float2(i & 1, i >> 1); Out o; o.at = float4(p * 2 - 1, 0, 1); o.uv = float2(p.x, 1 - p.y); return o; }

    static float rnd(float2 p) { return fract(sin(dot(p, float2(41.3, 289.1))) * 43758.5453); }
    static float noise(float2 p) {
        float2 i = floor(p), f = fract(p), u = f * f * f * (f * (f * 6 - 15) + 10);
        return mix(mix(rnd(i), rnd(i + float2(1, 0)), u.x), mix(rnd(i + float2(0, 1)), rnd(i + 1), u.x), u.y);
    }
    static float cloud(float2 p) { float s = 0, a = 0.53; for (int i = 0; i < 4; i++) { s += a * noise(p); p = float2(p.x * 1.6 - p.y * 1.2, p.x * 1.2 + p.y * 1.6) + 3.7; a *= 0.5; } return s; }
    /// How far a point is ahead of the fire. Below zero it has burned.
    static float ahead(float2 q, float front, float t) {
        float rough = cloud(q * 2.6 + 11.0) - 0.5, fine = cloud(q * 11.0 + float2(0, t * 0.15)) - 0.5;
        return length(q) - front * (1.0 + 0.42 * rough) - smoothstep(0.0, 0.15, front) * (0.13 * rough + 0.05 * fine);
    }
    static float inside(float2 p, constant Settings &s, float r) {   // rounded card: 1 inside, 0 outside
        float2 c = (s.low + s.high) * 0.5, h = (s.high - s.low) * 0.5 - r, d = abs(p - c) - h;
        return 1.0 - smoothstep(-0.7, 0.7, length(max(d, 0.0)) + min(max(d.x, d.y), 0.0) - r);
    }
    static float3 heat(float x) {   // cool to hot
        float3 c = mix(float3(0.10, 0.01, 0.02), float3(0.80, 0.10, 0.04), smoothstep(0.02, 0.3, x));
        c = mix(c, float3(1.0, 0.46, 0.08), smoothstep(0.25, 0.55, x)); c = mix(c, float3(1.0, 0.84, 0.36), smoothstep(0.5, 0.8, x));
        return mix(c, float3(1.0, 0.98, 0.90), smoothstep(0.78, 1.0, x));
    }
    fragment float4 fire(Out in [[stage_in]], constant Settings &s [[buffer(0)]], texture2d<float> card [[texture(0)]]) {
        constexpr sampler smp(filter::linear, address::clamp_to_edge);
        float2 p = in.uv * s.size, q = (p - s.origin) / s.unit; float t = s.time;
        float k = s.progress, front = s.reach * 1.45 * (0.10 * (1.0 - pow(1.0 - min(1.0, k / 0.12), 2.0)) + 0.72 * k * k + 0.30 * k), dying = 1.0 - smoothstep(0.78, 1.0, k);
        float e = ahead(q, front, t), on = inside(p, s, 24.0);
        float3 col = 0; float a = 0;
        if (e > 0) {   // still there: it shimmers, browns and chars as the fire comes near
            float near = exp(-e / 0.05);
            float2 w = (float2(noise(q * 14.0 + float2(0, t * 4.0)), noise(q * 14.0 + float2(9.0, t * 4.0))) - 0.5) * near * 12.0;
            float3 c = card.sample(smp, (p + w - s.low) / (s.high - s.low)).rgb;
            float burnt = clamp(exp(-e / (0.055 + 0.05 * cloud(q * 6.0))) * 1.25, 0.0, 1.0);
            c = mix(c, c * float3(0.62, 0.34, 0.16), smoothstep(0.0, 0.5, burnt)); c = mix(c, float3(0.035, 0.015, 0.01), smoothstep(0.45, 0.95, burnt));
            float veins = smoothstep(0.42, 0.5, noise(q * 42.0 + 5.0)) * smoothstep(0.06, 0.0, e) * (0.6 + 0.4 * sin(t * 9.0 + q.x * 30.0));
            c += heat(0.62) * veins * 0.9 + heat(0.9) * exp(-e / 0.006) + float3(1.0, 0.45, 0.12) * near * 0.16;
            col = c * on; a = on;
        } else {   // burned: a last glow, cooling into the colour of the page
            float g = exp(e / 0.018), cool = exp(e / 0.09) * 0.30 * dying;
            col = (heat(0.55 + 0.45 * g) * g + mix(float3(0.9, 0.25, 0.1), s.tint.rgb, 0.65) * cool) * on; a = max(g, cool) * on;
        }
        // Flames rise, so look for the burning edge below this point.
        float f = 0;
        for (int i = 0; i < 9; i++) {
            float h = float(i) / 9.0, up = h * h * 0.34 + h * 0.05;
            float2 b = q + float2((cloud(float2(q.x * 5.0, q.y * 4.0 + t * 2.2)) - 0.5) * up * 0.9, up);
            float2 bp = s.origin + b * s.unit;
            f += exp(-abs(ahead(b, front, t)) / (0.016 + 0.02 * h)) * (1.0 - h) * inside(bp, s, 24.0);
        }
        float lick = cloud(float2(q.x * 9.0, q.y * 5.0 + t * 3.4)), tongue = cloud(float2(q.x * 21.0 + 4.0, q.y * 9.0 + t * 5.5));
        f = clamp(f * (0.18 + 1.35 * lick * lick + 0.35 * tongue) - 0.16, 0.0, 1.0) * dying * smoothstep(0.0, 0.05, k);
        float fa = smoothstep(0.0, 0.42, f); float3 fc = heat(0.25 + f * 0.9);
        col = col * (1.0 - fa * 0.85) + fc * fa; a = a + fa * (1.0 - a);
        // Sparks and ash carried up.
        for (int l = 0; l < 3; l++) {
            float n = float(l), scale = 16.0 + 13.0 * n; float2 g = q * scale + float2(sin(t * 1.3 + n * 2.0 + q.y * 3.0) * 0.7, t * (6.5 + 2.5 * n)); float2 c = floor(g);
            float r = rnd(c + n * 17.0), r2 = rnd(c * 1.7 + 3.1 + n); float2 o = fract(g) - 0.5 - (float2(r2, rnd(c + 8.8)) - 0.5) * 0.6;
            float below = ahead(q + float2(0, 0.10 + 0.14 * r2), front, t), close = exp(-abs(below) / 0.13) * inside(clamp(p, s.low + 2.0, s.high - 2.0), s, 24.0) * exp(-max(0.0, (s.low.y - p.y) / s.unit) * 5.0) * exp(-max(0.0, max(s.low.x - p.x, p.x - s.high.x) / s.unit) * 14.0);
            float spark = smoothstep(0.16 * r2 + 0.05, 0.0, length(o * float2(1.5, 0.8))) * step(1.0 - 0.34 * close, r) * dying * (0.55 + 0.45 * sin(t * 14.0 + r * 40.0));
            col += heat(0.6 + 0.4 * r2) * spark; a = max(a, spark);
        }
        return float4(min(col, 1.0), clamp(a, 0.0, 1.0));
    }
    """
}
