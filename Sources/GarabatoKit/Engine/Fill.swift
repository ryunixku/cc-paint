import Foundation
import PixelCore

public enum FillStyle: String, CaseIterable, Codable {
    /// One flat colour.
    case solid
    /// A smooth change from colour 1 to colour 2 along a line.
    case blend
    /// A smooth change from colour 1 in the middle to colour 2 around it.
    case glow
}

/// The bucket. Finds the area once, then can recolour it as often as needed while the pointer is dragged.
public final class FillSession {
    private let canvas: PaintCanvas
    private let coverage: UnsafeMutablePointer<UInt8>
    private let seedColor: UInt32
    private var area = IRect.empty
    private let start: CGPoint
    public let pixelCount: Int

    /// How different a pixel may be and still belong to the area. Forgiving enough for photos and
    /// soft shading, strict enough to tell the lightest palette colours from white paper.
    static let tolerance: Int32 = 22
    /// Openings up to about twice this many pixels are treated as closed.
    static let gap: Int32 = 3

    public init(canvas: PaintCanvas, at p: CGPoint, stopAtGaps: Bool, name: String) {
        self.canvas = canvas
        start = p
        let w = canvas.width, h = canvas.height
        coverage = .cleared(w * h)
        let x = p.x.pixel, y = p.y.pixel
        seedColor = canvas.raster[Int(x), Int(y)]
        let r = canvas.raster
        pixelCount = Int(pc_flood(r.pixels, Int32(r.bytesPerRow), Int32(w), Int32(h), x, y, Self.tolerance,
                                  stopAtGaps ? Self.gap : 0, coverage, &area))
        pc_flood_soften(r.pixels, Int32(r.bytesPerRow), Int32(w), Int32(h), seedColor, coverage, &area, 3)
        canvas.beginEdit(name)
        canvas.touch(area)
    }

    deinit { free(coverage) }

    /// Colours the area. `end` is where the pointer is now; dragging aims the blend.
    public func paint(style: FillStyle, color: PixelColor, second: PixelColor, end: CGPoint) {
        guard !area.isEmpty, canvas.isEditing else { return }
        let box = area.cgRect
        var a = start, b = end
        let aimed = start.distance(to: end) > 6
        switch style {
        case .solid: break
        case .blend:
            // A plain click runs the blend from the top of the area to the bottom.
            if !aimed { a = CGPoint(x: box.midX, y: box.minY); b = CGPoint(x: box.midX, y: box.maxY) }
        case .glow:
            if !aimed {
                let far = [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY),
                           CGPoint(x: box.minX, y: box.maxY), CGPoint(x: box.maxX, y: box.maxY)]
                    .map { $0.distance(to: start) }.max() ?? 1
                b = CGPoint(x: start.x + far, y: start.y)
            }
        }
        let kind = style == .solid ? PCFillSolid : style == .blend ? PCFillLinear : PCFillRadial
        pc_fill_apply(canvas.raster.pixels, canvas.originalPixels, Int32(canvas.raster.bytesPerRow), coverage, Int32(canvas.width),
                      area, seedColor, color.bgra, second.bgra, Int32(kind.rawValue),
                      Float(a.x), Float(a.y), Float(b.x), Float(b.y))
        canvas.changed(area)
    }

    public func finish() { canvas.commitEdit() }
    public func cancel() { canvas.cancelEdit() }
}
