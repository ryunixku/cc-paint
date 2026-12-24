import XCTest
@testable import GarabatoKit

/// The same strokes must always give the same pixels, however the work is divided up.
/// The numbers were recorded with the first, simple version of the engine, which drew one mark after another.
/// After changing the look of a brush on purpose, record it again: GARABATO_RECORD=1 swift test --filter StrokeRecord
final class StrokeRecordTests: XCTestCase {
    static func fingerprint(_ r: Raster) -> UInt64 {
        var h: UInt64 = 0xCBF29CE484222325
        for y in 0..<r.height { let p = r.row(y); for x in 0..<r.width { h = (h ^ UInt64(p[x])) &* 0x100000001B3 } }
        return h
    }

    static func draw(_ k: BrushKind, _ m: MirrorMode, steady: Bool, straight: Bool) -> UInt64 {
        let r = Raster(width: 900, height: 620)
        r.fill(PixelColor(hex: 0x9ACBEE), in: IRect(x: 200, y: 100, width: 400, height: 300))
        let c = PaintCanvas(r), b = StrokeBuffer(width: 900, height: 620)
        for (n, size) in [k.defaultSize, k.maxSize, 1].enumerated() {
            var s = StrokeSession.Settings(brush: k, color: PixelColor(hex: 0xC03A8E), size: size)
            s.mirror = m; s.mirrorCenter = CGPoint(x: 450, y: 310); s.steady = steady
            let t = StrokeSession(canvas: c, buffer: b, settings: s, name: "", seed: UInt64(n + 3))
            t.begin(at: CGPoint(x: 120.3, y: 90.7))
            for i in 1...30 {
                let a = CGFloat(i)
                let p = CGPoint(x: 120 + a * 23.4, y: 300 + 190 * sin(a * 0.45 + CGFloat(n)))
                if straight && i > 20 { t.straight(from: CGPoint(x: 120.3, y: 90.7), to: p) } else { t.move(to: p, pressure: i % 3 == 0 ? 0.5 : 1) }
                if i % 4 == 0 { t.tick() }
            }
            t.end()
        }
        return fingerprint(c.raster)
    }

    func testStrokesNeverChange() {
        let record = ProcessInfo.processInfo.environment["GARABATO_RECORD"] != nil
        for k in BrushKind.allCases { for m in [MirrorMode.off, .kaleidoscope] { for (steady, straight) in [(false, false), (true, true)] {
            let name = "\(k.rawValue) \(m.rawValue)\(steady ? " steady, straight" : "")", got = Self.draw(k, m, steady: steady, straight: straight)
            if record { print("        \"\(name)\": 0x\(String(got, radix: 16, uppercase: true)),") } else { XCTAssertEqual(got, Self.recorded[name], name) }
        } } }
    }

    static let recorded: [String: UInt64] = [
        "paint off": 0x6A54F2ACB58D76E8,
        "paint off steady, straight": 0xD7FCA15DADCC5AC4,
        "paint kaleidoscope": 0xFEA793161078C7B5,
        "paint kaleidoscope steady, straight": 0xFEA793161078C7B5,
        "marker off": 0x35FB7526ABAD0B30,
        "marker off steady, straight": 0xE1E712AE99618BCD,
        "marker kaleidoscope": 0xAFCD200718DF71C9,
        "marker kaleidoscope steady, straight": 0x76BE016166EFBDDC,
        "crayon off": 0xCF3910E8C4C22973,
        "crayon off steady, straight": 0x7680E40500F975AE,
        "crayon kaleidoscope": 0xDC60812EE4C2B660,
        "crayon kaleidoscope steady, straight": 0x4FB2C4DEB5C2E18,
        "spray off": 0x47E8196F5891C330,
        "spray off steady, straight": 0xAD0AB06A987F7511,
        "spray kaleidoscope": 0xC089A3AF7AC07C7F,
        "spray kaleidoscope steady, straight": 0x232C9CC4E3F91F62,
        "watercolor off": 0x9AB72E5233A98437,
        "watercolor off steady, straight": 0x45F94970558A8894,
        "watercolor kaleidoscope": 0xCDBD6D835E5EB433,
        "watercolor kaleidoscope steady, straight": 0x345E597281F216F8,
        "oil off": 0x7BB6EF8BAE64C4FF,
        "oil off steady, straight": 0xED439546294FAEFE,
        "oil kaleidoscope": 0xBA7B647625FB27B7,
        "oil kaleidoscope steady, straight": 0x67C707B87F727949,
        "ink off": 0xED3EA9A37BA75D86,
        "ink off steady, straight": 0x53CAF6650498EB9,
        "ink kaleidoscope": 0x316407CE77681D9D,
        "ink kaleidoscope steady, straight": 0x98666D651E2C8D0E,
        "glow off": 0x194FF42548DA2EC0,
        "glow off steady, straight": 0xF20A1CC37BB2018,
        "glow kaleidoscope": 0x9D38DA0C16964F1C,
        "glow kaleidoscope steady, straight": 0x624A28EA94CD0EF7,
        "rainbow off": 0x98A41170D85172,
        "rainbow off steady, straight": 0xBF7A23388FA90E75,
        "rainbow kaleidoscope": 0xE1D0B228A0FF0D30,
        "rainbow kaleidoscope steady, straight": 0xCA09346E2FBC6120,
        "sparkle off": 0xFE20E4AE54431E38,
        "sparkle off steady, straight": 0x174EAE8205C29EA1,
        "sparkle kaleidoscope": 0xC99FD342A3531D36,
        "sparkle kaleidoscope steady, straight": 0x87A410B5FC17F271,
        "pencil off": 0x56B553DEECD9A82E,
        "pencil off steady, straight": 0xCCD6E60EC1E345EF,
        "pencil kaleidoscope": 0xDC2152074926ED83,
        "pencil kaleidoscope steady, straight": 0x7DEA9C8B7D83D8C4,
        "pixel off": 0x9CE112292D0FD62,
        "pixel off steady, straight": 0x353A8B1053C2C9E1,
        "pixel kaleidoscope": 0x3133DD16A48F7A6C,
        "pixel kaleidoscope steady, straight": 0x8C0E1DE6073340B,
        "eraser off": 0x838BB2F256A273DC,
        "eraser off steady, straight": 0x71D4D92BD3D7F41E,
        "eraser kaleidoscope": 0x85DAB2AA3596B0E5,
        "eraser kaleidoscope steady, straight": 0x85DAB2AA3596B0E5,
    ]
}
