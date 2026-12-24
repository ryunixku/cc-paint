import AppKit

/// Tests neither see nor change the drawings and choices of whoever runs them.
let isTesting = NSClassFromString("XCTestCase") != nil

/// Keeps safety copies of unsaved drawings, so a crash, a flat battery or a hasty "Don't Save"
/// never costs more than a few seconds of work.
///
/// `Rescue` holds drawings that are open right now. Anything found there at launch was left behind by a crash.
/// `Lost` holds drawings that were closed without saving, for a month.
///
/// One rule holds everywhere: a copy is only given up once there is a better one. When a new one cannot be
/// written, because the disk is full for instance, the old one stays or moves, which needs no room.
public final class RescueStore {
    public struct Entry {
        public let id: UUID
        public let picture: URL
        public let name: String
        public let date: Date
        public let dpi: Double
    }

    private struct Info: Codable {
        var name: String, dpi: Double, date = Date()
        /// The copy of the app that has the drawing open. After a restart the Mac hands out the same process
        /// numbers again, so every launch also has a mark of its own.
        var pid = getpid(), launch: UUID? = RescueStore.launch

        mutating func claim() { pid = getpid(); launch = RescueStore.launch }
    }
    private static let launch = UUID()
    private struct Copy { let raster: Raster; let info: Info; let ticket: Int }

    public static let shared = RescueStore(root: home)
    /// Where the app keeps its own files.
    static let home: URL = {
        let files = FileManager.default
        if let h = ProcessInfo.processInfo.environment["GARABATO_HOME"] { return URL(fileURLWithPath: h, isDirectory: true) }
        if isTesting { return files.temporaryDirectory.appendingPathComponent("garabato-tests-\(getpid())", isDirectory: true) }
        return files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Garabato", isDirectory: true)
    }()

    private let rescue: URL, lost: URL
    private let queue = DispatchQueue(label: "garabato.rescue", qos: .utility)
    /// The newest copy of each drawing that still has to be written. It replaces the one before, so slow disks never fall behind.
    private var waiting: [UUID: Copy] = [:]
    private var tickets = 0
    private let lock = NSLock()
    /// The question on closing promises a month, whatever the number of drawings.
    static let maxAge: TimeInterval = 31 * 24 * 3600

    public init(root: URL) {
        rescue = root.appendingPathComponent("Rescue", isDirectory: true)
        lost = root.appendingPathComponent("Lost", isDirectory: true)
        for d in [rescue, lost] { try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
    }

    // MARK: Drawings that are open

    /// Writes a safety copy in the background. The picture must be a copy nobody else changes.
    func keep(_ id: UUID, _ r: Raster, name: String, dpi: Double) {
        lock.lock()
        let queued = waiting[id]?.ticket
        if queued == nil { tickets += 1 }
        let ticket = queued ?? tickets
        waiting[id] = Copy(raster: r, info: Info(name: name, dpi: dpi), ticket: ticket)
        lock.unlock()
        guard queued == nil else { return }         // the one already in line takes this picture along
        queue.async { [self] in
            guard let c = takeWaiting(id, ticket) else { return }
            write(c, id, to: rescue)
        }
    }

    private func takeWaiting(_ id: UUID, _ ticket: Int? = nil) -> Copy? {
        lock.lock()
        defer { lock.unlock() }
        guard let c = waiting[id], ticket == nil || c.ticket == ticket else { return nil }
        waiting[id] = nil
        return c
    }

    /// Drops the safety copy once the drawing is saved, or nothing in it is worth saving.
    func forget(_ id: UUID) {
        _ = takeWaiting(id)
        queue.async { [self] in remove(id, in: rescue) }
    }

    /// Files a drawing that was closed without saving under "Lost Drawings".
    func lose(_ id: UUID, _ r: Raster, name: String, dpi: Double) {
        _ = takeWaiting(id)
        let c = Copy(raster: r, info: Info(name: name, dpi: dpi), ticket: 0)
        queue.async { [self] in
            if write(c, id, to: lost) { remove(id, in: rescue) } else { move(id, from: rescue, to: lost) }
            for e in entries(in: lost) where -e.0.date.timeIntervalSinceNow > Self.maxAge { remove(e.0.id, in: lost) }
        }
    }

    /// Waits until everything is safely on disk.
    public func flush() { queue.sync {} }

    // MARK: Bringing drawings back

    /// Drawings a crashed session left behind.
    public func leftovers() -> [Entry] {
        flush()
        return entries(in: rescue).filter { _, i in
            // Skip drawings that are open here or in another copy of the app.
            guard let i else { return true }
            if i.pid == getpid() { return i.launch != Self.launch }
            return NSRunningApplication(processIdentifier: i.pid)?.executableURL?.lastPathComponent != ProcessInfo.processInfo.processName
        }.map(\.0)
    }

    public func lostDrawings() -> [Entry] { entries(in: lost).map(\.0) }

    /// Hands a stored drawing to a window, which goes on using its files as the safety copy. They are moved,
    /// never written again, so there is a good copy at every moment. Returns `nil` if that is not possible.
    func take(_ e: Entry) -> UUID? {
        queue.sync {
            if e.picture.deletingLastPathComponent().lastPathComponent != rescue.lastPathComponent { return move(e.id, from: lost, to: rescue) ? e.id : nil }
            // From now on it belongs to this session.
            if var i = info(e.id, in: rescue) { i.claim(); put(i, e.id, in: rescue) }
            return e.id
        }
    }

    func removeLost(_ all: [Entry]) { queue.sync { for e in all { remove(e.id, in: lost) } } }

    // MARK: Files

    private func png(_ id: UUID, _ folder: URL) -> URL { folder.appendingPathComponent("\(id.uuidString).png") }
    private func json(_ id: UUID, _ folder: URL) -> URL { folder.appendingPathComponent("\(id.uuidString).json") }

    private func info(_ id: UUID, in folder: URL) -> Info? {
        (try? Data(contentsOf: json(id, folder))).flatMap { try? JSONDecoder().decode(Info.self, from: $0) }
    }

    @discardableResult private func put(_ i: Info, _ id: UUID, in folder: URL) -> Bool {
        guard let d = try? JSONEncoder().encode(i) else { return false }
        return (try? d.write(to: json(id, folder), options: .atomic)) != nil
    }

    /// Written to a temporary file first and then swapped in, so neither a crash nor a full disk can leave half a picture.
    @discardableResult private func write(_ c: Copy, _ id: UUID, to folder: URL) -> Bool {
        guard let d = try? PictureFile.encode(c.raster, as: .png, dpi: c.info.dpi), (try? d.write(to: png(id, folder), options: .atomic)) != nil else { return false }
        put(c.info, id, in: folder)                 // without its note the picture still counts, only its name is lost
        return true
    }

    @discardableResult private func move(_ id: UUID, from a: URL, to b: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: png(id, a).path) else { return false }
        // The note first: a note without a picture means nothing, so whenever this stops there is exactly one drawing.
        var isNoted = false
        if var i = info(id, in: a) { i.claim(); i.date = Date(); isNoted = put(i, id, in: b) }
        guard rename(png(id, a).path, png(id, b).path) == 0 else { if isNoted { try? FileManager.default.removeItem(at: json(id, b)) }; return false }
        // Without room for a new note the old one moves along.
        if isNoted { try? FileManager.default.removeItem(at: json(id, a)) } else { rename(json(id, a).path, json(id, b).path) }
        return true
    }

    private func remove(_ id: UUID, in folder: URL) { for u in [png(id, folder), json(id, folder)] { try? FileManager.default.removeItem(at: u) } }

    private func entries(in folder: URL) -> [(Entry, Info?)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.pathExtension == "png" }.compactMap { p in
            guard let id = UUID(uuidString: p.deletingPathExtension().lastPathComponent) else { return nil }
            let i = info(id, in: folder), changed = (try? p.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            return (Entry(id: id, picture: p, name: i?.name ?? L("doc.rescued"), date: i?.date ?? changed ?? Date(), dpi: i?.dpi ?? PictureFile.screenDPI), i)
        }.sorted { $0.0.date > $1.0.date }
    }
}
