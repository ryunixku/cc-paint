import AppKit
import Metal
import QuartzCore

/// Shows the picture on screen: position, zoom, desk and grid.
protocol CanvasSurface: NSView {
    func show(_ raster: Raster)
    /// Pixels in `rect` have changed.
    func changed(_ rect: IRect)
    /// Where the top left corner of the page is, in points, and how many points one pixel takes.
    func place(origin: CGPoint, zoom: CGFloat)
    /// Distance between grid lines in pixels, 0 for none.
    var grid: CGFloat { get set }
}

enum CanvasSurfaces {
    static func make() -> CanvasSurface {
        if ProcessInfo.processInfo.environment["GARABATO_NO_METAL"] == nil, let s = MetalSurface(device: MTLCreateSystemDefaultDevice()) { return s }
        return PlainSurface(frame: .zero)
    }
}

/// Draws with the graphics card. Moving and zooming cost almost nothing, whatever the size of the picture.
final class MetalSurface: NSView, CanvasSurface {
    private struct Uniforms {
        var origin = SIMD2<Float>(0, 0)
        var size = SIMD2<Float>(1, 1)
        var desk = SIMD4<Float>(1, 1, 1, 1)
        var scale: Float = 1
        var grid: Float = 0
        var shadow: Float = 0
        var unit: Float = 1
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct U { float2 origin; float2 size; float4 desk; float scale; float grid; float shadow; float unit; };

    vertex float4 cover(uint i [[vertex_id]]) {
        return float4(i == 1 ? 3.0 : -1.0, i == 2 ? 3.0 : -1.0, 0.0, 1.0);
    }

    fragment float4 paint(float4 pos [[position]], constant U &u [[buffer(0)]], texture2d<float> page [[texture(0)]]) {
        constexpr sampler smooth(coord::pixel, filter::linear, address::clamp_to_edge);
        float2 q = (pos.xy - u.origin) / u.scale;
        float2 away = max(-q, q - u.size) * u.scale;
        float edge = max(away.x, away.y);

        // Desk with a soft shadow under the paper.
        float2 below = max(away - float2(0.0, 3.0 * u.unit), 0.0);
        float dark = u.shadow * exp(-length(below) / (7.0 * u.unit));
        float3 desk = mix(u.desk.rgb, float3(0.05, 0.06, 0.12), dark);
        if (edge >= 0.5) return float4(desk, 1.0);

        float3 c;
        if (u.scale >= 1.0) {
            // Crisp pixels, with only the seams between them smoothed.
            float2 seam = floor(q + 0.5);
            c = page.sample(smooth, seam + clamp((q - seam) * u.scale, -0.5, 0.5)).rgb;
        } else {
            // Average everything that falls under this point, so thin lines survive zooming out.
            float width = 1.0 / u.scale;
            int n = clamp(int(ceil(width)), 1, 10);
            c = float3(0.0);
            for (int y = 0; y < n; y++)
                for (int x = 0; x < n; x++)
                    c += page.sample(smooth, q + ((float2(x, y) + 0.5) / float(n) - 0.5) * width).rgb;
            c /= float(n * n);
        }
        if (u.grid > 0.0) {
            float2 g = abs(fract(q / u.grid + 0.5) - 0.5) * u.grid * u.scale;
            float line = 1.0 - smoothstep(0.3, 1.0, min(g.x, g.y) / (0.5 * u.unit));
            float lum = dot(c, float3(0.3, 0.6, 0.1));
            c = mix(c, lum > 0.5 ? float3(0.25, 0.35, 0.6) : float3(0.75, 0.82, 1.0), line * 0.32);
        }
        return float4(mix(c, desk, clamp(edge + 0.5, 0.0, 1.0)), 1.0);
    }
    """

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let metalLayer = CAMetalLayer()
    private var texture: MTLTexture?
    private var raster: Raster?
    private var stale = StaleTiles(width: 1, height: 1)
    private var origin = CGPoint.zero
    private var zoom: CGFloat = 1
    var grid: CGFloat = 0 { didSet { if grid != oldValue { needsDisplay = true } } }

    init?(device found: MTLDevice?) {
        guard let d = found, let q = d.makeCommandQueue(),
              let lib = try? d.makeLibrary(source: Self.source, options: nil) else { return nil }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = lib.makeFunction(name: "cover")
        desc.fragmentFunction = lib.makeFunction(name: "paint")
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let p = try? d.makeRenderPipelineState(descriptor: desc) else { return nil }
        device = d; queue = q; pipeline = p
        super.init(frame: .zero)
        metalLayer.device = d
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.framebufferOnly = true
        metalLayer.colorspace = Raster.colorSpace
        metalLayer.isOpaque = true
        // Keeps the page and the handles drawn on top of it in the same frame.
        metalLayer.presentsWithTransaction = true
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
        // The Metal layer sits inside an ordinary one. A view backed directly by a Metal layer is not
        // reliably asked to redraw, and what happens differs between versions of macOS.
        layer?.addSublayer(metalLayer)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ r: Raster) {
        raster = r
        let sameSize = texture?.width == r.width && texture?.height == r.height
        if !sameSize {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: r.width, height: r.height, mipmapped: false)
            d.usage = .shaderRead
            d.storageMode = device.hasUnifiedMemory ? .shared : .managed
            texture = device.makeTexture(descriptor: d)
        }
        stale = StaleTiles(width: r.width, height: r.height)
        stale.add(r.bounds)
        needsDisplay = true
    }

    func changed(_ rect: IRect) { stale.add(rect); needsDisplay = true }

    func place(origin o: CGPoint, zoom z: CGFloat) {
        guard o != origin || z != zoom else { return }
        origin = o; zoom = z
        needsDisplay = true
    }

    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); needsDisplay = true }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); needsDisplay = true }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }

    override func updateLayer() {
        guard let raster, let texture, bounds.width >= 1, bounds.height >= 1 else { return }
        for r in stale.take() {
            texture.replace(region: MTLRegionMake2D(Int(r.x0), Int(r.y0), r.width, r.height), mipmapLevel: 0,
                            withBytes: raster.row(Int(r.y0)) + Int(r.x0), bytesPerRow: raster.bytesPerRow)
        }

        let unit = window?.backingScaleFactor ?? 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        metalLayer.frame = bounds
        metalLayer.contentsScale = unit
        let size = CGSize(width: (bounds.width * unit).rounded(), height: (bounds.height * unit).rounded())
        if metalLayer.drawableSize != size { metalLayer.drawableSize = size }
        guard let drawable = metalLayer.nextDrawable(), let commands = queue.makeCommandBuffer() else {
            // The screen is busy or asleep. Try again shortly instead of dropping the update.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.needsDisplay = true }
            return
        }
        let desk = PixelColor(resolved(Theme.desk))
        var u = Uniforms()
        u.origin = SIMD2(Float((origin.x * unit).rounded()), Float((origin.y * unit).rounded()))
        u.size = SIMD2(Float(raster.width), Float(raster.height))
        u.desk = SIMD4(Float(desk.r) / 255, Float(desk.g) / 255, Float(desk.b) / 255, 1)
        u.scale = Float(zoom * unit)
        u.grid = Float(grid)
        u.shadow = isDark ? 0.55 : 0.26
        u.unit = Float(unit)

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let e = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        e.setRenderPipelineState(pipeline)
        e.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
        e.setFragmentTexture(texture, index: 0)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
        commands.commit()
        commands.waitUntilScheduled()
        drawable.present()
    }
}

/// Remembers which parts of the page the graphics card has not seen yet.
struct StaleTiles {
    private static let side = 256
    private let width: Int, height: Int, columns: Int, rows: Int
    private var flags: [Bool]
    private var isEmpty = true

    init(width: Int, height: Int) {
        self.width = width; self.height = height
        columns = (width + Self.side - 1) / Self.side; rows = (height + Self.side - 1) / Self.side
        flags = Array(repeating: false, count: columns * rows)
    }

    mutating func add(_ rect: IRect) {
        let r = rect.intersection(IRect(x: 0, y: 0, width: width, height: height))
        guard !r.isEmpty else { return }
        isEmpty = false
        for y in Int(r.y0) / Self.side...(Int(r.y1) - 1) / Self.side {
            for x in Int(r.x0) / Self.side...(Int(r.x1) - 1) / Self.side { flags[y * columns + x] = true }
        }
    }

    /// The parts to send, as few rectangles as neighbouring tiles allow, and starts over.
    mutating func take() -> [IRect] {
        guard !isEmpty else { return [] }
        isEmpty = true
        var out: [IRect] = []
        for y in 0..<rows {
            var x = 0
            while x < columns {
                guard flags[y * columns + x] else { x += 1; continue }
                let first = x
                while x < columns, flags[y * columns + x] { flags[y * columns + x] = false; x += 1 }
                let run = IRect(x: first * Self.side, y: y * Self.side, width: min(x * Self.side, width) - first * Self.side, height: min(Self.side, height - y * Self.side))
                // Continue the rectangle above when it has the same sides.
                if let i = out.firstIndex(where: { $0.x0 == run.x0 && $0.x1 == run.x1 && $0.y1 == run.y0 }) { out[i].y1 = run.y1 } else { out.append(run) }
            }
        }
        return out
    }
}

extension NSView {
    /// A dynamic colour as it looks in this view right now.
    func resolved(_ c: NSColor) -> NSColor {
        var out = c
        effectiveAppearance.performAsCurrentDrawingAppearance { out = c.usingColorSpace(.sRGB) ?? c }
        return out
    }
}

/// Fallback for the rare Mac without usable graphics hardware.
final class PlainSurface: NSView, CanvasSurface {
    private var raster: Raster?
    private var origin = CGPoint.zero
    private var zoom: CGFloat = 1
    var grid: CGFloat = 0 { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ r: Raster) { raster = r; needsDisplay = true }

    func changed(_ r: IRect) {
        let a = r.cgRect
        setNeedsDisplay(CGRect(x: origin.x + a.minX * zoom, y: origin.y + a.minY * zoom, width: a.width * zoom, height: a.height * zoom).insetBy(dx: -2, dy: -2))
    }

    func place(origin o: CGPoint, zoom z: CGFloat) {
        guard o != origin || z != zoom else { return }
        origin = o; zoom = z
        needsDisplay = true
    }

    override func draw(_ dirty: NSRect) {
        Theme.desk.setFill(); dirty.fill()
        guard let raster, let c = NSGraphicsContext.current?.cgContext else { return }
        let page = CGRect(x: origin.x, y: origin.y, width: CGFloat(raster.width) * zoom, height: CGFloat(raster.height) * zoom)
        let seen = dirty.intersection(page)
        guard !seen.isEmpty else { return }
        // Only copy the part of the picture that is about to be drawn.
        let part = IRect(covering: CGRect(x: (seen.minX - page.minX) / zoom, y: (seen.minY - page.minY) / zoom, width: seen.width / zoom, height: seen.height / zoom))
            .insetBy(-1).intersection(raster.bounds)
        c.saveGState()
        c.clip(to: seen)
        c.interpolationQuality = zoom >= 1.5 ? .none : .medium
        let a = part.cgRect
        c.drawUpright(raster.makeImage(part), in: CGRect(x: page.minX + a.minX * zoom, y: page.minY + a.minY * zoom, width: a.width * zoom, height: a.height * zoom))
        if grid > 0 {
            c.setFillColor(CGColor(srgbRed: 0.35, green: 0.45, blue: 0.7, alpha: 0.35))
            var x = (a.minX / grid).rounded(.down) * grid
            while x <= a.maxX { c.fill(CGRect(x: page.minX + x * zoom, y: seen.minY, width: 0.5, height: seen.height)); x += grid }
            var y = (a.minY / grid).rounded(.down) * grid
            while y <= a.maxY { c.fill(CGRect(x: seen.minX, y: page.minY + y * zoom, width: seen.width, height: 0.5)); y += grid }
        }
        c.restoreGState()
    }
}
