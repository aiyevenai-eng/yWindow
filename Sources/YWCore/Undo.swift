// Undo records (JSON) and the file store. Pure Foundation; the directory is injected so it is testable.
import Foundation

public enum EntryStatus: String, Codable, Sendable {
    case pending          // persisted before any write
    case written          // write done, frame read back
    case writeFailed
    case rolledBack       // restored automatically after a failure
    case rollbackFailed
    case restored         // restored by `undo`
    case restoreFailed
    case restoreSkipped   // identity no longer matches; not touched
}

public struct UndoEntry: Codable, Equatable, Sendable {
    public var pid: Int32
    public var bundleID: String?
    public var app: String
    public var title: String?
    public var cgWindowID: UInt32?
    public var original: YRect
    public var target: YRect
    public var actual: YRect?
    public var status: EntryStatus
    public var note: String?
    public init(pid: Int32, bundleID: String?, app: String, title: String?, cgWindowID: UInt32?, original: YRect, target: YRect,
                actual: YRect? = nil, status: EntryStatus = .pending, note: String? = nil) {
        self.pid = pid; self.bundleID = bundleID; self.app = app; self.title = title; self.cgWindowID = cgWindowID
        self.original = original; self.target = target; self.actual = actual; self.status = status; self.note = note
    }
}

public struct UndoRecord: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public var version: Int
    public var id: String
    public var createdAt: String
    public var command: String
    public var displayID: UInt32?
    public var stripInset: StripInsetResolution?
    public var params: LayoutParams?
    public var outcome: String
    public var entries: [UndoEntry]
    public var log: [String]
    public var preSummary: StateSummary?
    public var postSummary: StateSummary?
    /// State captured after an automatic rollback (Phase 03.1 fix). Optional: older records decode fine.
    public var postRollbackSummary: StateSummary?
    public init(id: String, createdAt: String, command: String, displayID: UInt32?, stripInset: StripInsetResolution?, params: LayoutParams?,
                entries: [UndoEntry], outcome: String = "pending", log: [String] = []) {
        self.version = UndoRecord.currentVersion; self.id = id; self.createdAt = createdAt; self.command = command; self.displayID = displayID
        self.stripInset = stripInset; self.params = params; self.entries = entries; self.outcome = outcome; self.log = log
    }
    public static func newID(_ date: Date = Date()) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return f.string(from: date)
    }
}

public enum UndoStoreError: Error, Equatable, CustomStringConvertible {
    case noRecords(String)
    case notFound(String)
    case corrupt(String, String)
    case unsupportedVersion(Int)
    case io(String)
    public var description: String {
        switch self {
        case .noRecords(let d): "no undo records in \(d)"
        case .notFound(let id): "undo record \(id) not found"
        case .corrupt(let f, let e): "undo record \(f) is corrupt: \(e)"
        case .unsupportedVersion(let v): "undo record version \(v) not supported"
        case .io(let e): "I/O error: \(e)"
        }
    }
}

public struct UndoStore: Sendable {
    public let directory: URL
    public init(directory: URL) { self.directory = directory }
    public static func defaultDirectory() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/yWindow/undo", isDirectory: true)
    }
    public func url(for id: String) -> URL { directory.appendingPathComponent("\(id).json") }

    @discardableResult
    public func save(_ r: UndoRecord) throws -> URL {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            let u = url(for: r.id)
            try enc.encode(r).write(to: u, options: .atomic)
            return u
        } catch { throw UndoStoreError.io("\(error)") }
    }

    public func ids() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return files.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted()
    }

    public func load(id: String) throws -> UndoRecord {
        let u = url(for: id)
        guard FileManager.default.fileExists(atPath: u.path) else { throw UndoStoreError.notFound(id) }
        let data: Data
        do { data = try Data(contentsOf: u) } catch { throw UndoStoreError.io("\(error)") }
        let r: UndoRecord
        do { r = try JSONDecoder().decode(UndoRecord.self, from: data) } catch { throw UndoStoreError.corrupt(u.lastPathComponent, "\(error)") }
        guard r.version == UndoRecord.currentVersion else { throw UndoStoreError.unsupportedVersion(r.version) }
        return r
    }

    public func latest() throws -> UndoRecord {
        guard let last = ids().last else { throw UndoStoreError.noRecords(directory.path) }
        return try load(id: last)
    }
}

/// Re-identification of a recorded window before undo (pure).
public enum UndoMatch: Equatable, Sendable {
    case matched(index: Int)
    case gone                 // no window with that CG id / pid any more
    case moved(YRect)         // window found but its frame is no longer what we left it at
    case ambiguous(Int)
    case nowStaged            // window was moved into the Stage Manager strip; restoring would un-stage it
    case notControllable(String)
}

public enum UndoMatcher {
    /// candidates: current facts of windows (with current AX frame). Expected frame = entry.actual ?? entry.target.
    public static func match(_ e: UndoEntry, candidates: [WindowFacts], tol: Double = 2) -> UndoMatch {
        let samePid = candidates.filter { $0.pid == e.pid }
        let byID = e.cgWindowID.map { id in samePid.filter { $0.cgID == id } } ?? []
        // A recorded CG id that no longer exists means the window is gone (never fall back to another window).
        if e.cgWindowID != nil && byID.isEmpty { return .gone }
        let pool = byID.isEmpty ? samePid : byID
        if pool.isEmpty { return .gone }
        let expected = e.actual ?? e.target
        var hits = pool.enumerated().filter { $0.element.axFrame.map { $0.approx(expected, tol: tol) } ?? false }
        if let t = e.title, hits.count > 1 { hits = hits.filter { $0.element.title == t } }
        if hits.isEmpty {
            if let f = byID.first {
                if f.cgRuleA || f.cgRuleB || f.inAXWindowIDs == true { return .nowStaged }
                if let fr = f.axFrame { return .moved(fr) }
            }
            return .gone
        }
        if hits.count > 1 { return .ambiguous(hits.count) }
        let f = hits[0].element
        if f.cgRuleA || f.cgRuleB || f.inAXWindowIDs == true { return .nowStaged }
        if f.axMatchCount != 1 { return .ambiguous(f.axMatchCount) }
        if f.positionSettable != true || f.sizeSettable != true { return .notControllable("AXPosition/AXSize not settable") }
        if f.minimized == true { return .notControllable("minimized") }
        guard let idx = candidates.firstIndex(of: f) else { return .gone }
        return .matched(index: idx)
    }
}

/// Transactional rollback order (pure): every entry that may have been modified
/// (written / writeFailed), most recent first. Pending entries were never touched.
public enum RollbackOrder {
    public static func indices(_ statuses: [EntryStatus]) -> [Int] {
        statuses.indices.reversed().filter { statuses[$0] == .written || statuses[$0] == .writeFailed }
    }
}
