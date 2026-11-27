// Pre/post state comparison (pure).
import Foundation

public struct StateSummary: Codable, Equatable, Sendable {
    public var takenAt: String
    public var mouseDisplayID: UInt32?
    public var frontmostPID: Int32?
    public var stripRect: YRect?                 // measured strip on the mouse screen
    public var stagedCGIDs: [UInt32]             // rule A/B windows on any screen (sorted)
    public var axWindowIDGroups: [[UInt32]]?     // nil if unavailable/disabled
    public var activeCGIDs: [UInt32]             // ACTIVE windows on mouse screen, front-to-back
    public var windowBounds: [String: YRect]     // all considered on-screen layer-0 app windows, all screens (key = CG id)
    public init(takenAt: String, mouseDisplayID: UInt32?, frontmostPID: Int32?, stripRect: YRect?, stagedCGIDs: [UInt32],
                axWindowIDGroups: [[UInt32]]?, activeCGIDs: [UInt32], windowBounds: [String: YRect]) {
        self.takenAt = takenAt; self.mouseDisplayID = mouseDisplayID; self.frontmostPID = frontmostPID; self.stripRect = stripRect
        self.stagedCGIDs = stagedCGIDs; self.axWindowIDGroups = axWindowIDGroups; self.activeCGIDs = activeCGIDs; self.windowBounds = windowBounds
    }
}

public struct Violation: Codable, Equatable, Sendable, CustomStringConvertible {
    public var kind: String
    public var detail: String
    public init(_ kind: String, _ detail: String) { self.kind = kind; self.detail = detail }
    public var description: String { "[\(kind)] \(detail)" }
}

public enum Verifier {
    static func normGroups(_ g: [[UInt32]]?) -> Set<[UInt32]>? { g.map { Set($0.map { $0.sorted() }) } }

    /// Compare two summaries. `expectedChanged` = CG ids we intentionally moved (their bounds may change).
    /// `checkOrder` = also require same front-to-back order of active windows (group-switch guard before writing).
    public static func compare(before b: StateSummary, after a: StateSummary, expectedChanged: Set<UInt32>,
                               stripTol: Double = 2, boundsTol: Double = 1, checkOrder: Bool = false) -> [Violation] {
        var v: [Violation] = []
        if b.mouseDisplayID != a.mouseDisplayID { v.append(.init("screen", "mouse screen changed \(String(describing: b.mouseDisplayID)) -> \(String(describing: a.mouseDisplayID))")) }
        if b.frontmostPID != a.frontmostPID { v.append(.init("frontmost", "frontmost app changed \(String(describing: b.frontmostPID)) -> \(String(describing: a.frontmostPID))")) }
        if Set(b.stagedCGIDs) != Set(a.stagedCGIDs) { v.append(.init("staged", "staged set changed \(b.stagedCGIDs) -> \(a.stagedCGIDs)")) }
        if let gb = normGroups(b.axWindowIDGroups), let ga = normGroups(a.axWindowIDGroups), gb != ga {
            v.append(.init("stageGroups", "AXWindowsIDs groups changed \(b.axWindowIDGroups!) -> \(a.axWindowIDGroups!)"))
        }
        switch (b.stripRect, a.stripRect) {
        case let (x?, y?) where !x.approx(y, tol: stripTol): v.append(.init("strip", "strip changed \(x) -> \(y)"))
        case (nil, _?), (_?, nil): v.append(.init("strip", "strip presence changed \(String(describing: b.stripRect)) -> \(String(describing: a.stripRect))"))
        default: break
        }
        if Set(b.activeCGIDs) != Set(a.activeCGIDs) { v.append(.init("activeSet", "active window set changed \(b.activeCGIDs) -> \(a.activeCGIDs)")) }
        else if checkOrder && b.activeCGIDs != a.activeCGIDs { v.append(.init("zOrder", "active window order changed \(b.activeCGIDs) -> \(a.activeCGIDs)")) }
        for (k, r) in b.windowBounds.sorted(by: { $0.key < $1.key }) {
            guard let id = UInt32(k), !expectedChanged.contains(id) else { continue }
            guard let r2 = a.windowBounds[k] else { v.append(.init("windowGone", "window \(k) disappeared")); continue }
            if !r.approx(r2, tol: boundsTol) { v.append(.init("otherWindowMoved", "window \(k) \(r) -> \(r2)")) }
        }
        return v
    }

    /// Target frame must stay out of the protected strip and inside the usable area.
    public static func checkTarget(_ r: YRect, usable: YRect, screen: YRect, stripInset: Double, tol: Double = 0.5) -> [Violation] {
        var v: [Violation] = []
        if r.minX < screen.minX + stripInset - tol { v.append(.init("stripOverlap", "frame \(r) enters protected strip x<\(screen.minX + stripInset)")) }
        if !usable.contains(r, tol: tol) { v.append(.init("outsideUsable", "frame \(r) not inside usable area \(usable)")) }
        return v
    }

    /// After an automatic rollback, the whole observable state must equal the pre-write state again:
    /// same strip, staged set, AXWindowsIDs groups, active set, and every window (INCLUDING the written one) at its pre-write bounds.
    /// Any violation means the rollback is not complete and must be reported (never claimed as restored).
    public static func rollbackResidue(pre: StateSummary, post: StateSummary, boundsTol: Double = 1) -> [Violation] {
        compare(before: pre, after: post, expectedChanged: [], boundsTol: boundsTol)
    }

    public static func overlapping(_ rects: [YRect]) -> [(Int, Int)] {
        var out: [(Int, Int)] = []
        for i in rects.indices { for j in rects.indices where j > i { if let x = rects[i].intersection(rects[j]), x.w > 0.5, x.h > 0.5 { out.append((i, j)) } } }
        return out
    }
}
