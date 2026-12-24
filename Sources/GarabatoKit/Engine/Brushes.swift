import Foundation
import PixelCore

/// The kinds of brush. The raw value is saved in preferences, so do not rename cases.
public enum BrushKind: String, CaseIterable, Codable {
    case paint, marker, crayon, spray, watercolor, oil, ink, glow, rainbow, sparkle
    case pencil, pixel
    case eraser

    public static let brushes: [BrushKind] = [.paint, .marker, .crayon, .watercolor, .spray, .oil, .ink, .glow, .rainbow, .sparkle]
    public static let pencils: [BrushKind] = [.pencil, .pixel]

    public var defaultSize: CGFloat {
        switch self {
        case .paint: return 14
        case .marker: return 34
        case .crayon: return 22
        case .spray: return 70
        case .watercolor: return 54
        case .oil: return 40
        case .ink: return 22
        case .glow: return 26
        case .rainbow: return 26
        case .sparkle: return 60
        case .pencil: return 5
        case .pixel: return 2
        case .eraser: return 48
        }
    }

    public var maxSize: CGFloat {
        switch self {
        case .pencil: return 40
        case .pixel: return 40
        case .eraser: return 400
        default: return 300
        }
    }

    /// True when the brush keeps adding paint while the mouse is held still.
    var flowsWhenStill: Bool { self == .spray || self == .sparkle }
    var isMultiColored: Bool { self == .rainbow || self == .oil || self == .sparkle }

    /// Share of the radius with full coverage.
    var hardness: Float {
        switch self {
        case .crayon: return 0.55
        case .pencil: return 0.60
        case .watercolor: return 0.10
        case .glow: return 0.0
        default: return 1
        }
    }

    /// The glow brush paints a halo around its core, so it reaches further than its nominal size.
    var reach: CGFloat { self == .glow ? 2.4 : 1 }

    /// How coverage becomes paint. Built once per brush.
    var style: PCStyle { Self.styles[self]! }

    private static let styles: [BrushKind: PCStyle] = {
        var all: [BrushKind: PCStyle] = [:]
        for k in allCases {
            var s = PCStyle()
            s.blend = Int32(PCBlendNormal.rawValue)
            s.texture = Int32(PCTextureNone.rawValue)
            withUnsafeMutableBytes(of: &s.alpha) { a in
                withUnsafeMutableBytes(of: &s.white) { w in
                    let alpha = a.bindMemory(to: Float.self), white = w.bindMemory(to: Float.self)
                    for i in 0..<256 {
                        let m = Float(i) / 255
                        alpha[i] = m
                        switch k {
                        case .marker:
                            alpha[i] = m * 0.62
                        case .crayon:
                            alpha[i] = min(1, m * 6) * 0.96
                        case .pencil:
                            alpha[i] = min(1, m * 5) * 0.86
                        case .watercolor:
                            // A pale wash with darker pigment gathered along the rim.
                            let body = min(1, m / 0.10) * 0.34
                            let rim = exp(-pow((m - 0.16) / 0.085, 2)) * 0.30
                            alpha[i] = m == 0 ? 0 : body + rim
                        case .glow:
                            alpha[i] = min(1, pow(m, 1.5) * 1.25)
                            let core = max(0, min(1, (m - 0.72) / 0.18))
                            white[i] = core * core * (3 - 2 * core) * 0.92
                        default: break
                        }
                    }
                }
            }
            switch k {
            case .marker:
                s.blend = Int32(PCBlendMultiply.rawValue)
                s.lift = 0.35                                   // little, so highlighted text stays easy to read
            case .crayon: s.texture = Int32(PCTextureCrayon.rawValue)
            case .pencil: s.texture = Int32(PCTexturePencil.rawValue)
            case .watercolor:
                s.texture = Int32(PCTextureCloud.rawValue)
                s.blend = Int32(PCBlendMultiply.rawValue)
                s.lift = 0.85
            default: break
            }
            all[k] = s
        }
        return all
    }()
}

/// Draws the same stroke several times around a centre point.
public enum MirrorMode: String, CaseIterable, Codable {
    case off, sideways, fourWay, kaleidoscope

    /// Each copy as (rotation, flipped).
    var copies: [(angle: CGFloat, flip: Bool)] {
        switch self {
        case .off: return [(0, false)]
        case .sideways: return [(0, false), (0, true)]
        case .fourWay: return [(0, false), (0, true), (.pi, false), (.pi, true)]
        case .kaleidoscope: return (0..<8).flatMap { i in
            let a = CGFloat(i) * .pi / 4
            return [(a, false), (a, true)]
        }
        }
    }
}
