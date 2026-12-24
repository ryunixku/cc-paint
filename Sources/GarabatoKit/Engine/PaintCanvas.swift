import Compression
import Foundation
import PixelCore

/// A block of pixels squeezed with LZ4, used to remember earlier states cheaply.
struct PackedPixels {
    private let data: Data
    private let rawCount: Int
    private let isPacked: Bool
    var byteCount: Int { data.count }

    init(_ source: UnsafeRawPointer, count: Int) {
        rawCount = count
        var out = Data(count: count)
        let n = out.withUnsafeMutableBytes { dst in
            compression_encode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, count,
                                      source.assumingMemoryBound(to: UInt8.self), count, nil, COMPRESSION_LZ4)
        }
        if n > 0 && n < count {
            data = Data(out.prefix(n))
            isPacked = true
        } else {
            data = Data(bytes: source, count: count)
            isPacked = false
        }
    }

    func unpack(into dst: UnsafeMutableRawPointer) {
        data.withUnsafeBytes { src in
            guard let p = src.bindMemory(to: UInt8.self).baseAddress else { return }
            if isPacked {
                compression_decode_buffer(dst.assumingMemoryBound(to: UInt8.self), rawCount, p, data.count, nil, COMPRESSION_LZ4)
            } else {
                memcpy(dst, p, rawCount)
            }
        }
    }
}

/// A whole picture, squeezed. Needed when a change alters the size of the page.
struct PackedPicture {
    let width: Int, height: Int
    private let strips: [PackedPixels]
    private static let rows = 64
    var byteCount: Int { strips.reduce(0) { $0 + $1.byteCount } }

    init(_ r: Raster) {
        width = r.width; height = r.height
        let count = (r.height + Self.rows - 1) / Self.rows
        var out = [PackedPixels?](repeating: nil, count: count)
        out.withUnsafeMutableBufferPointer { buf in
            let p = buf.baseAddress!
            DispatchQueue.concurrentPerform(iterations: count) { i in
                let y = i * Self.rows, h = min(Self.rows, r.height - y)
                (p + i).pointee = PackedPixels(r.base + y * r.bytesPerRow, count: h * r.bytesPerRow)
            }
        }
        strips = out.map { $0! }
    }

    func restore() -> Raster {
        let r = Raster(width: width, height: height, fill: nil)
        DispatchQueue.concurrentPerform(iterations: strips.count) { i in
            strips[i].unpack(into: r.base + i * Self.rows * r.bytesPerRow)
        }
        return r
    }
}

/// The picture being drawn, plus everything needed to go back and forth in its history.
///
/// Every change happens inside an "edit". While an edit is open the original pixels of each touched
/// tile are kept aside, so a tool can redraw its preview as often as it likes and still cancel cleanly.
/// Closing the edit turns those saved tiles into one undo step.
public final class PaintCanvas {
    static let tile = 128

    private enum Step {
        case tiles(name: String, [(index: Int, pixels: PackedPixels)])
        case picture(name: String, PackedPicture)

        var name: String {
            switch self { case .tiles(let n, _): return n; case .picture(let n, _): return n }
        }
        var byteCount: Int {
            switch self {
            case .tiles(_, let t): return t.reduce(64) { $0 + $1.pixels.byteCount + 32 }
            case .picture(_, let p): return p.byteCount + 64
            }
        }
    }

    public enum HistoryEvent { case did, undid, redid }

    public private(set) var raster: Raster
    /// The colour of blank paper, shown when something is erased or cut out.
    public let paper = PixelColor.white

    public var onPixels: ((IRect) -> Void)?
    public var onResize: (() -> Void)?
    public var onHistory: ((HistoryEvent) -> Void)?

    private var original: Raster
    private var columns: Int, rows: Int
    private var isSaved: [Bool]
    private var savedTiles: [Int] = []
    public private(set) var isEditing = false
    private var editName = ""

    private var undoSteps: [Step] = []
    private var redoSteps: [Step] = []
    private var historyBytes = 0
    /// Old steps are dropped only when the history grows beyond this. For ordinary drawings that is thousands of steps.
    var historyLimit = min(1_000_000_000, Int(ProcessInfo.processInfo.physicalMemory / 10))

    public var width: Int { raster.width }
    public var height: Int { raster.height }
    public var bounds: IRect { raster.bounds }

    public init(_ raster: Raster) {
        self.raster = raster
        original = Raster(width: raster.width, height: raster.height, fill: nil)
        columns = (raster.width + Self.tile - 1) / Self.tile
        rows = (raster.height + Self.tile - 1) / Self.tile
        isSaved = Array(repeating: false, count: columns * rows)
    }

    public convenience init(width: Int, height: Int) { self.init(Raster(width: width, height: height)) }

    // MARK: Editing

    public func beginEdit(_ name: String) {
        if isEditing { commitEdit() }
        isEditing = true
        editName = name
    }

    public func renameEdit(_ name: String) { editName = name }

    /// The picture as it was before the current edit. Only valid inside areas passed to `touch`.
    var originalPixels: UnsafeMutablePointer<UInt32> { original.pixels }

    /// Call before changing any pixels in `rect`.
    public func touch(_ rect: IRect) {
        if !isEditing {
            // Never lose a drawing over this: carry on as a change of its own.
            assertionFailure("touch outside an edit")
            beginEdit(editName)
        }
        let r = rect.intersection(bounds)
        guard !r.isEmpty else { return }
        let t = Self.tile
        for ty in Int(r.y0) / t...(Int(r.y1) - 1) / t {
            for tx in Int(r.x0) / t...(Int(r.x1) - 1) / t {
                let i = ty * columns + tx
                if isSaved[i] { continue }
                isSaved[i] = true
                savedTiles.append(i)
                original.copyPixels(from: raster, in: tileRect(i))
            }
        }
    }

    public func changed(_ rect: IRect) {
        let r = rect.intersection(bounds)
        if !r.isEmpty { onPixels?(r) }
    }

    /// Puts back the original pixels in `rect` and keeps the edit open.
    public func revert(in rect: IRect) {
        let r = rect.intersection(bounds)
        guard !r.isEmpty else { return }
        let t = Self.tile
        for ty in Int(r.y0) / t...(Int(r.y1) - 1) / t {
            for tx in Int(r.x0) / t...(Int(r.x1) - 1) / t {
                let i = ty * columns + tx
                if isSaved[i] { raster.copyPixels(from: original, in: tileRect(i).intersection(r)) }
            }
        }
    }

    /// Whether the current edit has changed anything, so that keeping it would leave an undo step behind.
    var hasChange: Bool {
        let (a, b, bpr) = (raster.pixels, original.pixels, Int32(raster.bytesPerRow))
        return isEditing && savedTiles.contains { !pc_same_pixels(a, b, bpr, tileRect($0)) }
    }

    /// Keeps the current edit as one undo step. An edit that changed no pixel leaves no step behind.
    public func commitEdit() {
        guard isEditing else { return }
        isEditing = false
        let (a, b, bpr) = (raster.pixels, original.pixels, Int32(raster.bytesPerRow))
        let changedTiles = savedTiles.filter { !pc_same_pixels(a, b, bpr, tileRect($0)) }
        if !changedTiles.isEmpty {
            var packed = [PackedPixels?](repeating: nil, count: changedTiles.count)
            packed.withUnsafeMutableBufferPointer { buf in
                let p = buf.baseAddress!
                DispatchQueue.concurrentPerform(iterations: changedTiles.count) { n in
                    (p + n).pointee = pack(changedTiles[n], from: original)
                }
            }
            push(.tiles(name: editName, zip(changedTiles, packed).map { ($0, $1!) }))
        }
        forgetSavedTiles()
    }

    public func cancelEdit() {
        guard isEditing else { return }
        isEditing = false
        var area = IRect.empty
        for i in savedTiles {
            raster.copyPixels(from: original, in: tileRect(i))
            area = area.union(tileRect(i))
        }
        forgetSavedTiles()
        changed(area)
    }

    /// Takes the current edit off the page again, but as a step of its own: Undo brings back what was there.
    /// `more` can change the cleaned page further, inside the area the edit has touched.
    public func commitRemoval(_ name: String, _ more: ((Raster) -> Void)? = nil) {
        guard isEditing else { return }
        let before = savedTiles.map { (index: $0, pixels: pack($0, from: original)) }
        commitEdit()
        beginEdit(name)
        var area = IRect.empty
        for t in before {
            let r = tileRect(t.index)
            touch(r)
            unpack(t.pixels, to: t.index)
            area = area.union(r)
        }
        more?(raster)
        changed(area)
        commitEdit()
    }

    /// Runs a complete edit that may touch the whole page.
    public func edit(_ name: String, in rect: IRect? = nil, _ body: (Raster) -> Void) {
        beginEdit(name)
        touch(rect ?? bounds)
        body(raster)
        changed(rect ?? bounds)
        commitEdit()
    }

    /// Swaps in a different picture, usually of another size, as one undo step.
    public func replace(with new: Raster, name: String) {
        // Whatever is still being placed has to be set down first, or it would end up on the new page twice.
        assert(!isEditing, "the page was replaced in the middle of an edit")
        commitEdit()
        push(.picture(name: name, PackedPicture(raster)))
        install(new)
    }

    // MARK: History

    public var canUndo: Bool { !undoSteps.isEmpty }
    public var canRedo: Bool { !redoSteps.isEmpty }
    public var undoName: String? { undoSteps.last?.name }
    public var redoName: String? { redoSteps.last?.name }
    public var undoCount: Int { undoSteps.count }
    /// Goes up with every new step, so callers can tell whether something left one behind.
    public private(set) var stepsMade = 0

    public func undo() {
        commitEdit()
        guard let step = undoSteps.popLast() else { return }
        redoSteps.append(swap(step))
        recount()
        onHistory?(.undid)
    }

    public func redo() {
        commitEdit()
        guard let step = redoSteps.popLast() else { return }
        undoSteps.append(swap(step))
        recount()
        onHistory?(.redid)
    }

    /// Applies a step and returns the step that reverses it.
    private func swap(_ step: Step) -> Step {
        switch step {
        case .picture(let name, let old):
            let now = PackedPicture(raster)
            install(old.restore())
            return .picture(name: name, now)
        case .tiles(let name, let tiles):
            let now = tiles.map { (index: $0.index, pixels: pack($0.index, from: raster)) }
            var area = IRect.empty
            for t in tiles { unpack(t.pixels, to: t.index); area = area.union(tileRect(t.index)) }
            changed(area)
            return .tiles(name: name, now)
        }
    }

    private func push(_ step: Step) {
        stepsMade += 1
        undoSteps.append(step)
        redoSteps.removeAll()
        recount()
        while historyBytes > historyLimit && undoSteps.count > 1 {
            historyBytes -= undoSteps.removeFirst().byteCount
        }
        onHistory?(.did)
    }

    private func recount() {
        historyBytes = undoSteps.reduce(0) { $0 + $1.byteCount } + redoSteps.reduce(0) { $0 + $1.byteCount }
    }

    private func install(_ new: Raster) {
        let sameSize = new.width == width && new.height == height
        raster = new
        if !sameSize {
            original = Raster(width: new.width, height: new.height, fill: nil)
            columns = (new.width + Self.tile - 1) / Self.tile
            rows = (new.height + Self.tile - 1) / Self.tile
            isSaved = Array(repeating: false, count: columns * rows)
        }
        savedTiles.removeAll()
        onResize?()
    }

    // MARK: Tiles

    private func tileRect(_ i: Int) -> IRect {
        let t = Self.tile
        return IRect(x: i % columns * t, y: i / columns * t, width: t, height: t).intersection(bounds)
    }

    private func forgetSavedTiles() {
        for i in savedTiles { isSaved[i] = false }
        savedTiles.removeAll(keepingCapacity: true)
    }

    private func pack(_ i: Int, from r: Raster) -> PackedPixels {
        let t = tileRect(i), n = t.width * 4
        return withUnsafeTemporaryAllocation(byteCount: n * t.height, alignment: 16) { buf in
            for y in 0..<t.height { memcpy(buf.baseAddress! + y * n, r.row(Int(t.y0) + y) + Int(t.x0), n) }
            return PackedPixels(buf.baseAddress!, count: n * t.height)
        }
    }

    private func unpack(_ p: PackedPixels, to i: Int) {
        let t = tileRect(i), n = t.width * 4
        withUnsafeTemporaryAllocation(byteCount: n * t.height, alignment: 16) { buf in
            p.unpack(into: buf.baseAddress!)
            for y in 0..<t.height { memcpy(raster.row(Int(t.y0) + y) + Int(t.x0), buf.baseAddress! + y * n, n) }
        }
    }
}
