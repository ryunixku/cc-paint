import AppKit
import ImageIO
import PixelCore
import UniformTypeIdentifiers

/// The formats a drawing can be saved in. Windows Paint opens and writes every one of them.
public enum PictureFormat: String, CaseIterable, Codable {
    case png, jpeg, bmp, gif, tiff

    public var type: UTType {
        switch self {
        case .png: return .png
        case .jpeg: return .jpeg
        case .bmp: return .bmp
        case .gif: return .gif
        case .tiff: return .tiff
        }
    }

    public var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        case .bmp: return "bmp"
        case .gif: return "gif"
        case .tiff: return "tif"
        }
    }

    public init?(typeIdentifier: String) {
        guard let t = UTType(typeIdentifier) else { return nil }
        guard let f = PictureFormat.allCases.first(where: { t.conforms(to: $0.type) }) else { return nil }
        self = f
    }
}

public enum PictureError: LocalizedError {
    case unreadable, tooLarge, couldNotWrite, paintProject

    public var errorDescription: String? {
        switch self {
        case .unreadable: return L("error.unreadable")
        case .tooLarge: return L("error.tooLarge")
        case .couldNotWrite: return L("error.couldNotWrite")
        case .paintProject: return L("error.paintProject")
        }
    }
    public var recoverySuggestion: String? {
        switch self {
        case .unreadable: return L("error.unreadable.help")
        case .tooLarge: return L("error.tooLarge.help")
        case .couldNotWrite: return L("error.couldNotWrite.help")
        case .paintProject: return L("error.paintProject.help")
        }
    }
}

/// A picture read from disk, laid on white paper and ready to draw on.
public struct LoadedPicture {
    public let raster: Raster
    public let dpi: Double
    /// The format to use when saving back to the same file. `nil` when saving over the original would
    /// lose something (animation, extra pages, see-through areas, finer colours) or is not possible at all,
    /// in which case the first save asks for a new file and the original stays untouched.
    public let format: PictureFormat?
    /// What the file says about the picture, such as the date and the camera of a photo.
    public var notes: CGImageMetadata?
}

public enum PictureFile {
    /// Windows Paint's own resolution. New drawings use it too, so they come out the same size in Word.
    public static let screenDPI = 96.0

    // MARK: Reading

    /// Everything the app can open.
    public static var readableTypes: [UTType] {
        var t: [UTType] = [.png, .jpeg, .bmp, .gif, .tiff, .heic, .heif, .webP, .ico, .pdf]
        if let avif = UTType("public.avif") { t.append(avif) }
        if let project = UTType(filenameExtension: "paint") { t.append(project) }
        return t
    }

    public static func load(_ url: URL) throws -> LoadedPicture { try load(url, onPaper: true) }

    /// A picture to place on a drawing. Unlike an opened file it keeps its see-through parts.
    public static func loadForPlacing(_ url: URL) throws -> CGImage { try load(url, onPaper: false).raster.makeImage() }
    public static func loadForPlacing(_ data: Data) throws -> CGImage { try load(data, onPaper: false).raster.makeImage() }

    static let pasteboardTypes = [UTType.png, .tiff, .jpeg, .heic, .webP, .gif, .bmp].map { NSPasteboard.PasteboardType($0.identifier) }

    /// The picture on a pasteboard, the right way up and with its see-through parts.
    static func picture(on pb: NSPasteboard) -> CGImage? {
        for t in pasteboardTypes { if let d = pb.data(forType: t), let i = try? loadForPlacing(d) { return i } }
        return nil
    }

    /// Also takes a PDF, such as a page scanned with a phone, and whatever else the system can turn into a picture.
    static func anyPicture(on pb: NSPasteboard) -> CGImage? {
        if let i = picture(on: pb) { return i }
        if let d = pb.data(forType: .pdf), let i = try? loadForPlacing(d) { return i }
        return NSImage(pasteboard: pb)?.tiffRepresentation.flatMap { try? loadForPlacing($0) }
    }

    private static func load(_ url: URL, onPaper: Bool) throws -> LoadedPicture {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { throw PictureError.unreadable }
        do { return try load(data, onPaper: onPaper) } catch PictureError.unreadable where url.pathExtension.lowercased() == "paint" { throw PictureError.paintProject }
    }

    /// Looks at the bytes, not the file name, so a mislabelled file still opens.
    public static func load(_ data: Data, onPaper: Bool = true) throws -> LoadedPicture {
        if data.starts(with: [0x42, 0x4D]) {
            do {
                let p = try WindowsBitmap.decode(data)
                if p.hasTransparency && onPaper { flatten(p.raster) }
                return LoadedPicture(raster: p.raster, dpi: sane(p.dpi), format: p.hasTransparency ? nil : .bmp)
            } catch WindowsBitmap.Failure.tooLarge {
                throw PictureError.tooLarge
            } catch { /* unusual bitmap: the system may still understand it */ }
        }
        if data.starts(with: Array("%PDF".utf8)) { return try loadPDF(data) }
        do {
            if let r = try PaintProject.decode(data) { return LoadedPicture(raster: r, dpi: screenDPI, format: nil) }
        } catch is PaintProject.Unsupported { throw PictureError.paintProject }

        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(src) > 0 else { throw PictureError.unreadable }
        let count = CGImageSourceGetCount(src)
        let uti = (CGImageSourceGetType(src) as String?) ?? ""
        var index = CGImageSourceGetPrimaryImageIndex(src)
        let isIcon = UTType(uti)?.conforms(to: .ico) ?? false
        if isIcon {
            // Icon files hold several sizes: take the largest.
            index = (0..<count).max { size(src, $0).width < size(src, $1).width } ?? 0
        }
        let props = CGImageSourceCopyPropertiesAtIndex(src, index, nil) as? [CFString: Any] ?? [:]
        let s = size(src, index)
        guard s.width > 0, s.height > 0 else { throw PictureError.unreadable }

        let longest = max(s.width, s.height)
        let shrink = min(1, Double(Raster.maxSide) / longest, (Double(Raster.maxPixels) / (s.width * s.height)).squareRoot())
        let turned = (props[kCGImagePropertyOrientation] as? Int ?? 1) != 1
        let image: CGImage?
        if turned || shrink < 1 {
            // Applies the camera's rotation, so photos from phones are the right way up.
            image = CGImageSourceCreateThumbnailAtIndex(src, index, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(longest * shrink),
            ] as CFDictionary)
        } else {
            image = CGImageSourceCreateImageAtIndex(src, index, nil)
        }
        guard let image else { throw PictureError.unreadable }

        let r = Raster(image: image)
        let seeThrough = pc_has_alpha(r.pixels, Int32(r.bytesPerRow), Int32(r.width), Int32(r.height))
        if seeThrough && onPaper { flatten(r) }

        let format = PictureFormat(typeIdentifier: uti)
        // Drawings have 256 steps per colour. Scans and pictures made for print can have more, or other inks.
        let isFiner = ((props[kCGImagePropertyDepth] as? NSNumber)?.intValue ?? 8) > 8
        let model = props[kCGImagePropertyColorModel] as? String
        let hasOtherInks = model == (kCGImagePropertyColorModelCMYK as String) || model == (kCGImagePropertyColorModelLab as String)
        let losesSomething = seeThrough || count > 1 || shrink < 1 || isFiner || hasOtherInks
        let dpi = (props[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue
        return LoadedPicture(raster: r, dpi: sane(dpi), format: losesSomething ? nil : format, notes: losesSomething || format == nil ? nil : notes(src, index))
    }

    /// Date, camera, place, title and so on, without anything that describes the old pixels.
    private static func notes(_ src: CGImageSource, _ index: Int) -> CGImageMetadata? {
        guard let all = CGImageSourceCopyMetadataAtIndex(src, index, nil) else { return nil }
        let kept = CGImageMetadataCreateMutable()
        let aboutPixels: Set = ["Orientation", "XResolution", "YResolution", "ResolutionUnit", "Compression", "PhotometricInterpretation", "BitsPerSample", "SamplesPerPixel",
                                "ImageWidth", "ImageLength", "PlanarConfiguration", "PixelXDimension", "PixelYDimension", "ColorSpace", "ComponentsConfiguration",
                                "CompressedBitsPerPixel", "InteroperabilityIndex", "NativeDigest", "YCbCrPositioning", "YCbCrSubSampling", "ICCProfile", "ColorMode"]
        var any = false
        for t in CGImageMetadataCopyTags(all) as? [CGImageMetadataTag] ?? [] {
            guard let prefix = CGImageMetadataTagCopyPrefix(t) as String?, let name = CGImageMetadataTagCopyName(t) as String?, !aboutPixels.contains(name),
                  !["xmpMM", "crs", "mwg-rs", "apple-fi", "HDRGainMap"].contains(prefix) else { continue }
            if CGImageMetadataSetTagWithPath(kept, nil, "\(prefix):\(name)" as CFString, t) { any = true }
        }
        return any ? kept : nil
    }

    private static func size(_ src: CGImageSource, _ i: Int) -> CGSize {
        let p = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any] ?? [:]
        return CGSize(width: (p[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0,
                      height: (p[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0)
    }

    private static func sane(_ dpi: Double?) -> Double {
        guard let dpi, dpi.isFinite, dpi >= 20, dpi <= 2400 else { return screenDPI }
        return dpi
    }

    private static func flatten(_ r: Raster) {
        pc_flatten(r.pixels, Int32(r.bytesPerRow), Int32(r.width), Int32(r.height), PixelColor.white.bgra)
    }

    /// School worksheets often arrive as PDF. The first page becomes a picture to draw on.
    private static func loadPDF(_ data: Data) throws -> LoadedPicture {
        guard let doc = CGPDFDocument(CGDataProvider(data: data as CFData)!), let page = doc.page(at: 1) else { throw PictureError.unreadable }
        var box = page.getBoxRect(.cropBox)
        let turned = page.rotationAngle % 180 != 0
        if turned { box = CGRect(x: 0, y: 0, width: box.height, height: box.width) }
        guard box.width > 1, box.height > 1 else { throw PictureError.unreadable }
        let dpi = min(200, 72 * 6000 / max(box.width, box.height))
        let w = Int((box.width * dpi / 72).rounded()), h = Int((box.height * dpi / 72).rounded())
        let r = Raster(width: w, height: h)
        let c = r.context
        c.saveGState()
        c.translateBy(x: 0, y: CGFloat(r.height))
        c.scaleBy(x: 1, y: -1)
        c.scaleBy(x: CGFloat(r.width) / box.width, y: CGFloat(r.height) / box.height)
        c.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: box.size), rotate: 0, preserveAspectRatio: true))
        c.drawPDFPage(page)
        c.restoreGState()
        flatten(r)
        return LoadedPicture(raster: r, dpi: Double(dpi), format: nil)
    }

    // MARK: Writing

    public static func encode(_ r: Raster, as format: PictureFormat, dpi: Double = screenDPI, notes: CGImageMetadata? = nil) throws -> Data {
        if format == .bmp { return WindowsBitmap.encode(r, dpi: dpi) }
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, format.type.identifier as CFString, 1, nil) else { throw PictureError.couldNotWrite }
        var props: [CFString: Any] = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi]
        switch format {
        case .jpeg:
            props[kCGImageDestinationLossyCompressionQuality] = 0.93
        case .tiff:
            props[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFCompression: 5,      // LZW, as Windows Paint uses
                                                     kCGImagePropertyTIFFXResolution: dpi, kCGImagePropertyTIFFYResolution: dpi,
                                                     kCGImagePropertyTIFFResolutionUnit: 2] as [CFString: Any]
        default: break
        }
        CGImageDestinationAddImageAndMetadata(dst, r.makeOpaqueImage(), notes, props as CFDictionary)
        guard CGImageDestinationFinalize(dst) else { throw PictureError.couldNotWrite }
        var data = out as Data
        // The system labels its GIF files "87a" although they contain a block that only exists since "89a".
        if format == .gif, data.starts(with: Array("GIF87a".utf8)) { data[data.startIndex + 4] = UInt8(ascii: "9") }
        return data
    }
}
