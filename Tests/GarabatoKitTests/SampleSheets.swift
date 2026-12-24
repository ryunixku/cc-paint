import AppKit
import XCTest
@testable import GarabatoKit

/// Renders contact sheets to look at by eye. Runs only when GARABATO_SHEETS names a folder.
final class SampleSheets: XCTestCase {
    private func folder() throws -> URL {
        guard let p = ProcessInfo.processInfo.environment["GARABATO_SHEETS"] else { throw XCTSkip("GARABATO_SHEETS not set") }
        return URL(fileURLWithPath: p)
    }

    func testBrushSheet() throws {
        let dir = try folder()
        let c = PaintCanvas(width: 1500, height: 1180)
        let buf = StrokeBuffer(width: c.width, height: c.height)
        let colors: [UInt32] = [0x2B4EE6, 0xFFD400, 0xE8202A, 0x1E9BF0, 0x16A34A, 0xFF7A00, 0x000000, 0xF0389B, 0x000000, 0x8B35E0, 0x3B414D, 0x000000]
        for (i, b) in (BrushKind.brushes + BrushKind.pencils).enumerated() {
            let ox = CGFloat(i % 3) * 500, oy = CGFloat(i / 3) * 290
            (b.rawValue as NSString).draw(at: .zero, withAttributes: [:])
            for (k, size) in [b.defaultSize, b.defaultSize * 2].enumerated() {
                var s = StrokeSession.Settings(brush: b, color: PixelColor(hex: colors[i]), size: size)
                s.steady = false
                let st = StrokeSession(canvas: c, buffer: buf, settings: s, name: "x", seed: 11)
                let y = oy + 80 + CGFloat(k) * 120
                func pt(_ t: CGFloat) -> CGPoint { CGPoint(x: ox + 50 + t * 390, y: y + sin(t * 9) * 34) }
                st.begin(at: pt(0))
                for n in 1...70 { st.move(to: pt(CGFloat(n) / 70)) }
                st.end()
            }
        }
        // Overlaps: the marker should darken only where two strokes cross, watercolour should pool.
        try PictureFile.encode(c.raster, as: .png).write(to: dir.appendingPathComponent("brushes.png"))
    }

    func testShapeSheet() throws {
        let dir = try folder()
        let r = Raster(width: 1500, height: 900)
        for (i, k) in ShapeKind.allCases.enumerated() {
            let box = CGRect(x: 30 + CGFloat(i % 9) * 165, y: 30 + CGFloat(i / 9) * 210, width: 120, height: 150)
            r.context.addPath(k.path(in: box))
            r.context.setLineWidth(6); r.context.setLineJoin(.round); r.context.setLineCap(.round)
            r.context.setStrokeColor(PixelColor(hex: 0x232946).cgColor); r.context.setFillColor(PixelColor(hex: 0xFFD98A).cgColor)
            r.context.drawPath(using: k.isOpen ? .stroke : .fillStroke)
        }
        try PictureFile.encode(r, as: .png).write(to: dir.appendingPathComponent("shapes.png"))
    }

    func testArtSheet() throws {
        let dir = try folder()
        let r = Raster(width: 1600, height: 1120, fill: PixelColor(hex: 0xF4F6FB))
        for (i, t) in ToolKind.allCases.enumerated() {
            let x = 20 + CGFloat(i) * 158
            ToolArt.draw(t, in: CGRect(x: x, y: 20, width: 130, height: 130), tint: PixelColor(hex: 0xE8202A), second: .white, dark: false, context: r.context)
            r.context.setFillColor(PixelColor(hex: 0x262938).cgColor); r.context.fill(CGRect(x: x - 14, y: 170, width: 158, height: 150))
            ToolArt.draw(t, in: CGRect(x: x + 20, y: 200, width: 90, height: 90), tint: PixelColor(hex: 0x1C98EE), second: .white, dark: true, context: r.context)
        }
        for (i, s) in Sticker.all.enumerated() {
            r.context.drawUpright(s.image(size: 340), in: CGRect(x: 20 + CGFloat(i % 9) * 175, y: 350 + CGFloat(i / 9) * 250, width: 160, height: 160))
        }
        try PictureFile.encode(r, as: .png).write(to: dir.appendingPathComponent("art.png"))
    }
}
