// Phase 03.2: what the user approved with YES, as a stable, comparable string (pure).
// The script shows a plan, the user types YES, and every later --apply passes the approved
// fingerprint back (`--expect-fingerprint`). If the live plan no longer matches (active group,
// target set, screen, strip inset, usable area, staged set or computed targets changed), ywprobe
// refuses to write (exit 3) instead of silently using new targets.
// Lesson from 03.1 run 20261127-222752: the plan shown before YES was (195,41 650x870) with inset 187,
// but after YES ChatGPT joined the stage, the strip shrank (inset 150) and (158,41 669x870) was written.
import Foundation

public struct PlanFingerprint: Equatable, Sendable {
    public var screenID: UInt32
    public var stripInset: Double
    public var usable: YRect
    public var targets: [UInt32: YRect]
    public var activeIDs: [UInt32]   // sorted
    public var stagedIDs: [UInt32]   // sorted

    public init(screenID: UInt32, stripInset: Double, usable: YRect, targets: [UInt32: YRect], activeIDs: [UInt32], stagedIDs: [UInt32]) {
        self.screenID = screenID; self.stripInset = stripInset; self.usable = usable; self.targets = targets
        self.activeIDs = activeIDs.sorted(); self.stagedIDs = stagedIDs.sorted()
    }

    static func r(_ v: Double) -> String { String(format: "%.1f", v) }
    static func rect(_ x: YRect) -> String { "\(r(x.x)),\(r(x.y)),\(r(x.w)),\(r(x.h))" }
    static func ids(_ a: [UInt32]) -> String { a.map(String.init).joined(separator: ",") }

    /// Single-line, whitespace-free encoding (safe to pass as one shell argument).
    public var encoded: String {
        let t = targets.keys.sorted().map { "\($0):\(Self.rect(targets[$0]!))" }.joined(separator: ";")
        return "v1|screen=\(screenID)|inset=\(Self.r(stripInset))|usable=\(Self.rect(usable))|active=\(Self.ids(activeIDs))|staged=\(Self.ids(stagedIDs))|targets=\(t)"
    }

    static func parseRect(_ s: Substring) -> YRect? {
        let p = s.split(separator: ",").compactMap { Double($0) }
        return p.count == 4 ? YRect(x: p[0], y: p[1], w: p[2], h: p[3]) : nil
    }
    static func parseIDs(_ s: Substring) -> [UInt32]? {
        if s.isEmpty { return [] }
        let p = s.split(separator: ",").map { UInt32($0) }
        return p.contains(nil) ? nil : p.compactMap { $0 }
    }

    public static func decode(_ s: String) -> PlanFingerprint? {
        let parts = s.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.first == "v1" else { return nil }
        var kv: [String: Substring] = [:]
        for p in parts.dropFirst() {
            guard let eq = p.firstIndex(of: "=") else { return nil }
            kv[String(p[..<eq])] = p[p.index(after: eq)...]
        }
        guard let sc = kv["screen"].flatMap({ UInt32($0) }), let ins = kv["inset"].flatMap({ Double($0) }),
              let u = kv["usable"].flatMap(parseRect), let a = kv["active"].flatMap(parseIDs),
              let st = kv["staged"].flatMap(parseIDs), let ts = kv["targets"] else { return nil }
        var targets: [UInt32: YRect] = [:]
        for item in ts.split(separator: ";") {
            guard let c = item.firstIndex(of: ":"), let id = UInt32(item[..<c]), let rc = parseRect(item[item.index(after: c)...]) else { return nil }
            targets[id] = rc
        }
        guard !targets.isEmpty else { return nil }
        return PlanFingerprint(screenID: sc, stripInset: ins, usable: u, targets: targets, activeIDs: a, stagedIDs: st)
    }

    /// Differences between the approved fingerprint (self) and the live one. Empty = same plan.
    public func differences(to live: PlanFingerprint, tol: Double = 0.5) -> [Violation] {
        var v: [Violation] = []
        if screenID != live.screenID { v.append(.init("screen", "screen \(screenID) -> \(live.screenID)")) }
        if abs(stripInset - live.stripInset) > tol { v.append(.init("stripInset", "strip inset \(Self.r(stripInset)) -> \(Self.r(live.stripInset))")) }
        if !usable.approx(live.usable, tol: tol) { v.append(.init("usable", "usable area \(usable) -> \(live.usable)")) }
        if Set(targets.keys) != Set(live.targets.keys) {
            v.append(.init("targetSet", "target windows \(targets.keys.sorted()) -> \(live.targets.keys.sorted())"))
        } else {
            for id in targets.keys.sorted() where !targets[id]!.approx(live.targets[id]!, tol: tol) {
                v.append(.init("target", "window \(id) target \(targets[id]!) -> \(live.targets[id]!)"))
            }
        }
        if activeIDs != live.activeIDs { v.append(.init("activeGroup", "active windows \(activeIDs) -> \(live.activeIDs)")) }
        if stagedIDs != live.stagedIDs { v.append(.init("staged", "staged windows \(stagedIDs) -> \(live.stagedIDs)")) }
        return v
    }
}
