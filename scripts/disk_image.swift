// Arranges the window that opens with the disk image: a picture behind the icons and each icon in its place.
//   swift scripts/disk_image.swift /Volumes/Garabato "Garabato.app" "Applications" "Ayuda - Help.pdf"
import AppKit

let volume = URL(fileURLWithPath: CommandLine.arguments[1]), names = Array(CommandLine.arguments.dropFirst(2))
let size = CGSize(width: 640, height: 430)
let places = [CGPoint(x: 160, y: 188), CGPoint(x: 480, y: 188), CGPoint(x: 320, y: 326)]

// MARK: The picture

func color(_ hex: UInt32) -> NSColor { NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1) }

func picture(scale: Int) -> NSBitmapImageRep {
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale, bitsPerSample: 8, samplesPerPixel: 4,
                             hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        .retagging(with: .sRGB)!
    r.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
    let c = NSGraphicsContext.current!.cgContext
    c.translateBy(x: 0, y: size.height); c.scaleBy(x: 1, y: -1)

    // The Finder writes names in black or white depending on the Mac's settings. Both can be read on this blue.
    NSGradient(starting: color(0x7480DC), ending: color(0x6A76D2))!.draw(in: CGRect(origin: .zero, size: size), angle: 90)

    // A scribbled arrow from the app to the folder, with the loop from the app icon.
    let colors: [UInt32] = [0xFF5A67, 0xFF9A2E, 0xFFD43A, 0x5FD068, 0x22C3C9]
    let n = 240
    func at(_ i: Int) -> CGPoint {
        let t = CGFloat(i) / CGFloat(n), a = 2 * CGFloat.pi * min(max((t - 0.18) / 0.5, 0), 1)
        return CGPoint(x: 236 + 142 * t + 20 * sin(a), y: 186 - 21 * (1 - cos(a)) + 5 * sin(t * .pi * 2))
    }
    func shade(_ i: Int) -> NSColor {
        let p = CGFloat(i) / CGFloat(n) * CGFloat(colors.count - 1), k = min(Int(p), colors.count - 2)
        return color(colors[k]).blended(withFraction: p - CGFloat(k), of: color(colors[k + 1]))!
    }
    c.setLineCap(.round); c.setLineJoin(.round); c.setLineWidth(11)
    for i in 0..<n { c.setStrokeColor(shade(i).cgColor); c.move(to: at(i)); c.addLine(to: at(i + 1)); c.strokePath() }
    let tip = at(n)
    c.setStrokeColor(shade(n - 1).cgColor)
    c.addLines(between: [CGPoint(x: tip.x - 19, y: tip.y - 21), CGPoint(x: tip.x + 4, y: tip.y), CGPoint(x: tip.x - 19, y: tip.y + 21)]); c.strokePath()

    func write(_ s: String, _ y: CGFloat, _ points: CGFloat, _ w: NSFont.Weight, _ a: CGFloat = 1) {
        let base = NSFont.systemFont(ofSize: points, weight: w)
        let f = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: points) } ?? base
        let t = NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: NSColor.white.withAlphaComponent(a)]), m = t.size()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        t.draw(at: CGPoint(x: (size.width - m.width) / 2, y: y))
        NSGraphicsContext.restoreGraphicsState()
    }
    write("Arrastra Garabato a la carpeta Applications", 34, 21, .bold)
    write("Drag Garabato onto the Applications folder", 62, 15, .medium, 0.92)
    NSGraphicsContext.restoreGraphicsState()
    return r
}

let folder = volume.appendingPathComponent(".background", isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let background = folder.appendingPathComponent("background.tiff")
let both = NSImage(size: size)
[1, 2].forEach { both.addRepresentation(picture(scale: $0)) }
try both.tiffRepresentation(using: .lzw, factor: 0)!.write(to: background)
if CommandLine.arguments.contains("--picture-only") { exit(0) }

// MARK: Where the Finder looks for that picture: an alias (older systems) and a bookmark (newer ones)

func alias(to u: URL) -> Data {
    let lib = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_NOW)
    typealias Make = @convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>, UInt32, UnsafeMutablePointer<UnsafeMutablePointer<UnsafeRawPointer>?>, UnsafeMutablePointer<UInt8>?) -> Int32
    typealias Size = @convention(c) (UnsafeMutablePointer<UnsafeRawPointer>) -> Int
    guard let make = dlsym(lib, "FSNewAliasFromPath"), let measure = dlsym(lib, "GetAliasSize") else { return Data() }
    var h: UnsafeMutablePointer<UnsafeRawPointer>?, isFolder: UInt8 = 0
    guard unsafeBitCast(make, to: Make.self)(nil, u.path, 0, &h, &isFolder) == 0, let h else { return Data() }
    return Data(bytes: h.pointee, count: unsafeBitCast(measure, to: Size.self)(h))
}

// MARK: .DS_Store, the file the Finder keeps window layouts in

func be32(_ v: Int) -> Data { withUnsafeBytes(of: UInt32(v).bigEndian) { Data($0) } }
func plist(_ d: [String: Any]) -> Data { try! PropertyListSerialization.data(fromPropertyList: d, format: .binary, options: 0) }

var records: [(name: String, key: String, body: Data)] = []
func blob(_ d: Data) -> Data { Data("blob".utf8) + be32(d.count) + d }
var view: [String: Any] = ["viewOptionsVersion": 1, "backgroundType": 2, "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0,
                           "gridOffsetX": 0.0, "gridOffsetY": 0.0, "gridSpacing": 100.0, "arrangeBy": "none", "showIconPreview": false, "showItemInfo": false,
                           "labelOnBottom": true, "textSize": 13.0, "iconSize": 92.0, "scrollPositionX": 0.0, "scrollPositionY": 0.0]
let old = alias(to: background)
if !old.isEmpty { view["backgroundImageAlias"] = old }
records.append((".", "bwsp", blob(plist(["ShowStatusBar": false, "ShowToolbar": false, "ShowTabView": false, "ShowPathbar": false, "ShowSidebar": false, "ContainerShowSidebar": false,
                                         "PreviewPaneVisibility": false, "SidebarWidth": 180, "WindowBounds": "{{360, 260}, {\(Int(size.width)), \(Int(size.height) + 28)}}"]))))
records.append((".", "icvp", blob(plist(view))))
records.append((".", "pBBk", blob(try background.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil))))
records.append((".", "vSrn", Data("long".utf8) + be32(1)))
for (n, p) in zip(names, places) { records.append((n, "Iloc", blob(be32(Int(p.x)) + be32(Int(p.y)) + Data([255, 255, 255, 255, 255, 255, 0, 0])))) }
records.sort { ($0.name.lowercased(), $0.key) < ($1.name.lowercased(), $1.key) }

// One leaf node with every record
var leaf = be32(0) + be32(records.count)
for r in records {
    let n = Array(r.name.utf16)
    leaf += be32(n.count) + n.reduce(into: Data()) { $0 += [UInt8($1 >> 8), UInt8($1 & 255)] } + Data(r.key.utf8) + r.body
}
let page = leaf.count <= 4096 ? 4096 : leaf.count <= 8192 ? 8192 : 16384, power = page.trailingZeroBitCount
precondition(leaf.count <= page)

// Blocks: the list of blocks (2048 bytes at 0x800), the tree's header (32 at 0x20) and the leaf (at its own size)
let addresses = [0x800 | 11, 0x20 | 5, page | power]
var list = be32(addresses.count) + be32(0) + addresses.reduce(into: Data()) { $0 += be32($1) }
list += Data(count: 4 * (256 - addresses.count)) + be32(1) + Data([4]) + Data("DSDB".utf8) + be32(1)
for p in 0..<32 {
    // What is left over in each power of two
    let used = p < 5 || p == 5 || p == 11 || p == power || p == 31
    let free: [Int] = used ? [] : p == 12 && power > 12 ? [4096] : [1 << p]
    list += be32(free.count) + free.reduce(into: Data()) { $0 += be32($1) }
}
var file = Data(count: 2 * page)
func put(_ d: Data, at i: Int) { file.replaceSubrange(i..<(i + d.count), with: d) }
put(be32(2) + be32(0) + be32(records.count) + be32(1) + be32(4096), at: 0x20)
put(list, at: 0x800)
put(leaf, at: page)
put(Data("Bud1".utf8) + be32(0x800) + be32(0x800) + be32(0x800) + Data([0, 0, 0x10, 0x0C, 0, 0, 0, 0x87, 0, 0, 0x20, 0x0B, 0, 0, 0, 0]), at: 0)
try (be32(1) + file).write(to: volume.appendingPathComponent(".DS_Store"))
print("layout: \(records.count) records, alias \(old.count) bytes")
