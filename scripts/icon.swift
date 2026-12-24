// Draws the app icon: a happy scribble in all colours, made by the pencil at its end.
//   swift scripts/icon.swift packaging/Garabato.icns
import AppKit

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}

func blend(_ stops: [UInt32], _ t: CGFloat) -> CGColor {
    let p = min(max(t, 0), 1) * CGFloat(stops.count - 1), i = min(Int(p), stops.count - 2), f = p - CGFloat(i)
    func part(_ s: UInt32) -> CGFloat { (CGFloat(stops[i] >> s & 255) * (1 - f) + CGFloat(stops[i + 1] >> s & 255) * f) / 255 }
    return CGColor(srgbRed: part(16), green: part(8), blue: part(0), alpha: 1)
}

/// The scribble, a row of loops that climbs a little.
func scribble(_ t: CGFloat) -> CGPoint {
    let a = 2 * CGFloat.pi * 2.62 * t - 0.95
    let grow = 0.80 + 0.32 * t
    return CGPoint(x: 268 + 392 * t + 118 * grow * sin(a), y: 470 + 66 * t - 172 * grow * cos(a))
}

func draw(_ size: Int) -> CGImage {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)

    // The tile. Everything stays inside it, as macOS expects.
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -10), blur: 22, color: CGColor(gray: 0, alpha: 0.32))
    c.addPath(tile); c.setFillColor(color(0x2A2E63)); c.fillPath()
    c.restoreGState()
    c.addPath(tile); c.clip()
    c.drawLinearGradient(CGGradient(colorsSpace: space, colors: [color(0x3C4390), color(0x20234F)] as CFArray, locations: nil)!, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

    // Small sizes need a bolder line.
    let width: CGFloat = size <= 32 ? 104 : size <= 64 ? 92 : 80
    let colors: [UInt32] = [0xFF5A67, 0xFF9A2E, 0xFFD43A, 0x5FD068, 0x22C3C9, 0x4C8DFF, 0xA06BFF]
    c.setLineCap(.round); c.setLineJoin(.round)
    let n = 420
    let p = (0...n).map { scribble(CGFloat($0) / CGFloat(n)) }
    for i in 0..<n {
        // A thin dark edge where the line crosses itself, then the last bit of line again on top.
        if i > 14, i < n - 4 {
            c.setStrokeColor(color(0x20234F, 0.16)); c.setLineWidth(width + 26)
            c.move(to: p[i]); c.addLine(to: p[i + 1]); c.strokePath()
        }
        c.setLineWidth(width)
        for k in max(0, i - 22)...i {
            c.setStrokeColor(blend(colors, CGFloat(k) / CGFloat(n)))
            c.move(to: p[k]); c.addLine(to: p[k + 1]); c.strokePath()
        }
    }

    // The pencil, its tip on the end of the line.
    let tip = p[n]
    c.translateBy(x: tip.x - 6, y: tip.y - 2)
    c.rotate(by: -.pi / 4 - 0.06)
    c.setShadow(offset: CGSize(width: 0, height: -8), blur: 18, color: CGColor(gray: 0, alpha: 0.38))
    c.beginTransparencyLayer(auxiliaryInfo: nil)
    c.setShadow(offset: .zero, blur: 0, color: nil)
    let w: CGFloat = 122, wood: CGFloat = 128, end: CGFloat = 372
    func part(_ pts: [(CGFloat, CGFloat)], _ k: CGColor) { c.setFillColor(k); c.addLines(between: pts.map { CGPoint(x: $0.0, y: $0.1) }); c.closePath(); c.fillPath() }
    part([(0, 0), (w / 2, wood), (-w / 2, wood)], color(0xFFE3BF))
    part([(0, 0), (w * 0.19, 48), (-w * 0.19, 48)], color(0x7A48E0))
    part([(-w / 2, wood), (-w / 6, wood - 14), (-w / 6, end), (-w / 2, end)], color(0xFFD65A))
    part([(-w / 6, wood - 14), (w / 6, wood - 14), (w / 6, end), (-w / 6, end)], color(0xFFBE2E))
    part([(w / 6, wood - 14), (w / 2, wood), (w / 2, end), (w / 6, end)], color(0xF09A12))
    part([(-w / 2, end), (w / 2, end), (w / 2, end + 34), (-w / 2, end + 34)], color(0xDDE3EE))
    part([(w / 6, end), (w / 2, end), (w / 2, end + 34), (w / 6, end + 34)], color(0xB7C0D2))
    c.addPath(CGPath(roundedRect: CGRect(x: -w / 2, y: end + 24, width: w, height: 74), cornerWidth: 30, cornerHeight: 30, transform: nil)); c.setFillColor(color(0xFF7D8E)); c.fillPath()
    part([(-w / 2, end + 24), (w / 2, end + 24), (w / 2, end + 54), (-w / 2, end + 54)], color(0xFF7D8E))
    part([(-w / 2, end), (w / 2, end), (w / 2, end + 34), (-w / 2, end + 34)], color(0xDDE3EE))
    part([(w / 6, end), (w / 2, end), (w / 2, end + 34), (w / 6, end + 34)], color(0xB7C0D2))
    c.endTransparencyLayer()
    return c.makeImage()!
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let set = FileManager.default.temporaryDirectory.appendingPathComponent("Garabato-\(getpid()).iconset")
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let image = NSBitmapImageRep(cgImage: draw(points * scale))
    try! image.representation(using: .png, properties: [:])!.write(to: set.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", set.path, "-o", out.path]
try! tool.run(); tool.waitUntilExit()
if CommandLine.arguments.count > 2 { try? FileManager.default.copyItem(at: set, to: URL(fileURLWithPath: CommandLine.arguments[2])) }
try? FileManager.default.removeItem(at: set)
exit(tool.terminationStatus)
