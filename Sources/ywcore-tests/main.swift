// Fallback unit-test runner for YWCore (CLT-only machine: swift-testing compiles but its runner discovers no tests under CLT).
// Mirrors Tests/YWCoreTests. Exit code 1 if any check fails.
import Foundation
import YWCore

nonisolated(unsafe) var passed = 0
nonisolated(unsafe) var failed = 0
nonisolated(unsafe) var current = ""
nonisolated(unsafe) var matrix = 0
func test(_ name: String, _ body: () throws -> Void) {
    current = name
    do { try body() } catch { failed += 1; print("✘ \(name): unexpected error \(error)") }
}
func check(_ c: Bool, _ msg: @autoclosure () -> String = "") {
    if c { passed += 1 } else { failed += 1; print("✘ \(current): \(msg())") }
}
func throwsErr<T>(_ body: () throws -> T) -> Error? { do { _ = try body(); return nil } catch { return error } }

struct SC { let name: String; let frame: YRect; let visible: YRect }
let screens: [SC] = [
    .init(name: "MBP 1512x982@2x", frame: .init(x: 0, y: 0, w: 1512, h: 982), visible: .init(x: 0, y: 33, w: 1512, h: 879)),
    .init(name: "27in 2560x1440", frame: .init(x: 1512, y: 0, w: 2560, h: 1440), visible: .init(x: 1512, y: 25, w: 2560, h: 1415)),
    .init(name: "34in 3440x1440", frame: .init(x: -3440, y: -200, w: 3440, h: 1440), visible: .init(x: -3440, y: -175, w: 3440, h: 1415)),
    .init(name: "5120x2160 scaled 2560x1080", frame: .init(x: 0, y: -1080, w: 2560, h: 1080), visible: .init(x: 0, y: -1055, w: 2560, h: 1055)),
]

test("builtin split2 exact frames") {
    let r = try LayoutEngine.layout(.split2, screen: screens[0].frame, visible: screens[0].visible, params: .init(gap: 8, padding: .all(8), stripInset: 186))
    check(r == [YRect(x: 194, y: 41, w: 651, h: 863), YRect(x: 853, y: 41, w: 651, h: 863)], "got \(r)")
}
for s in screens { for kind in LayoutKind.allCases { for inset in [0.0, 140, 186, 190, 260] { for gap in [0.0, 8, 16] {
    test("matrix \(s.name) \(kind.rawValue) inset=\(inset) gap=\(gap)") {
        matrix += 1
        let p = LayoutParams(gap: gap, padding: .all(8), stripInset: inset, minWindowWidth: 100, minWindowHeight: 100)
        let area = try LayoutEngine.usableArea(screen: s.frame, visible: s.visible, params: p)
        let r = try LayoutEngine.layout(kind, screen: s.frame, visible: s.visible, params: p)
        check(r.count == kind.windowCount, "count")
        for x in r {
            check(area.contains(x, tol: 1), "slot \(x) outside \(area)")
            check(x.minX >= s.frame.minX + inset, "slot \(x) enters strip")
            check(x.x == x.x.rounded() && x.y == x.y.rounded() && x.w == x.w.rounded() && x.h == x.h.rounded(), "not integral \(x)")
        }
        check(Verifier.overlapping(r).isEmpty, "overlap \(r)")
        if kind == .split2 || kind == .split3 {
            for i in 1..<r.count { check(abs((r[i].minX - r[i - 1].maxX) - gap) <= 1, "gap \(r)") }
            let ws = r.map(\.w); check(ws.max()! - ws.min()! <= 1, "widths \(ws)")
        }
    }
} } } }
test("grid4 2x2") {
    let r = try LayoutEngine.layout(.grid4, screen: .init(x: 0, y: 0, w: 1000, h: 800), visible: .init(x: 0, y: 0, w: 1000, h: 800),
                                    params: .init(gap: 10, padding: .zero, stripInset: 0, minWindowWidth: 10, minWindowHeight: 10))
    check(r.count == 4 && r[0].minY == r[1].minY && r[2].minY == r[3].minY && r[0].minX == r[2].minX && r[2].minY - r[0].maxY == 10, "\(r)")
}
test("strip inset moves left edge, relative to screen") {
    let s = screens[0]
    let a0 = try LayoutEngine.usableArea(screen: s.frame, visible: s.visible, params: .init(stripInset: 0))
    let a1 = try LayoutEngine.usableArea(screen: s.frame, visible: s.visible, params: .init(stripInset: 186))
    check(a0.minX == 8 && a1.minX == 194 && a0.maxX == a1.maxX, "\(a0) \(a1)")
    let a2 = try LayoutEngine.usableArea(screen: screens[1].frame, visible: screens[1].visible, params: .init(stripInset: 140))
    check(a2.minX == 1512 + 148, "\(a2)")
}
test("min size") {
    let s = screens[0]
    check(throwsErr { try LayoutEngine.layout(.split3, screen: s.frame, visible: s.visible, params: .init(stripInset: 186, minWindowWidth: 500)) } is LayoutError, "split3 min 500")
    check(throwsErr { try LayoutEngine.layout(.grid4, screen: s.frame, visible: s.visible, params: .init(stripInset: 186, minWindowHeight: 500)) } is LayoutError, "grid4 minH 500")
    check(throwsErr { try LayoutEngine.layout(.split2, screen: s.frame, visible: s.visible, params: .init(stripInset: 186, minWindowWidth: 600)) } == nil, "split2 min 600 fits")
}
test("no usable area / bad gap") {
    let s = screens[0]
    check(throwsErr { try LayoutEngine.usableArea(screen: s.frame, visible: s.visible, params: .init(stripInset: 1600)) } is LayoutError)
    check((throwsErr { try LayoutEngine.layout(.split2, screen: s.frame, visible: s.visible, params: .init(gap: -1)) } as? LayoutError) == .invalidGap(-1))
}
test("auto kind") {
    check(LayoutKind.auto(forCount: 2) == .split2 && LayoutKind.auto(forCount: 3) == .split3 && LayoutKind.auto(forCount: 4) == .grid4)
    check(LayoutKind.auto(forCount: 1) == nil && LayoutKind.auto(forCount: 7) == nil)
}
test("cocoa to CG") { check(Coordinates.cocoaToCG(.init(x: 0, y: 70, w: 1512, h: 879), primaryHeight: 982) == .init(x: 0, y: 33, w: 1512, h: 879)) }
test("strip inset precedence") {
    func r(_ cli: Double?, _ cfg: Double?, _ sm: Bool, _ ah: Bool, _ m: Double?, fb: Double = 190) -> Double {
        StripInsetResolver.resolve(cli: cli, configFixed: cfg, stageManagerEnabled: sm, stripAutoHide: ah, measuredRightEdge: m, margin: 8, fallback: fb).value
    }
    check(r(200, 150, true, false, 178) == 200); check(r(nil, 150, true, false, 178) == 150); check(r(nil, nil, true, false, 178) == 186)
    check(r(nil, nil, true, false, nil) == 190); check(r(nil, nil, true, false, nil, fb: 220) == 220); check(r(nil, nil, false, false, 178) == 0)
    check(r(nil, nil, true, true, nil) == 190); check(r(-5, nil, true, false, 178) == 0)
}

func good(_ id: UInt32 = 1, pid: Int32 = 100, frame: YRect = .init(x: 300, y: 100, w: 800, h: 600)) -> WindowFacts {
    WindowFacts(cgID: id, pid: pid, app: "T", title: "w\(id)", cgBounds: frame, axFrame: frame, inAXWindowIDs: false)
}
test("eligibility (five conditions)") {
    check(Eligibility.decide(good()) == .eligible)
    let muts: [(String, (inout WindowFacts) -> Void)] = [
        ("layer", { $0.layer = 3 }), ("offscreen", { $0.onScreen = false }), ("hidden", { $0.hiddenApp = true }), ("other screen", { $0.onMouseScreen = false }),
        ("rule A", { $0.cgRuleA = true }), ("rule B", { $0.cgRuleB = true }), ("no match", { $0.axMatchCount = 0 }), ("ambiguous", { $0.axMatchCount = 2 }),
        ("AXWindowsIDs", { $0.inAXWindowIDs = true }), ("dialog", { $0.subrole = "AXDialog" }), ("minimized", { $0.minimized = true }),
        ("minimized unknown", { $0.minimized = nil }), ("fullscreen", { $0.fullScreen = true }), ("pos", { $0.positionSettable = false }),
        ("size unknown", { $0.sizeSettable = nil }), ("excluded", { $0.excluded = true })]
    for (n, m) in muts { var f = good(); m(&f); check(!Eligibility.decide(f).isEligible, "\(n) should skip") }
    var f = good(); f.cgRuleA = true; f.inAXWindowIDs = false; check(!Eligibility.decide(f).isEligible, "AXWindowsIDs must not rescue staged")
    f = good(); f.inAXWindowIDs = nil; check(Eligibility.decide(f).isEligible, "CG alone decides when enhancement off")
}
func base() -> StateSummary {
    StateSummary(takenAt: "t", mouseDisplayID: 1, frontmostPID: 10, stripRect: .init(x: -6, y: 209, w: 184, h: 618), stagedCGIDs: [459, 672],
                 axWindowIDGroups: [[459, 1630], [672]], activeCGIDs: [1, 2],
                 windowBounds: ["1": .init(x: 300, y: 100, w: 800, h: 600), "2": .init(x: 400, y: 120, w: 800, h: 600), "459": .init(x: 16, y: 372, w: 114, h: 136)])
}
test("verifier") {
    check(Verifier.compare(before: base(), after: base(), expectedChanged: []).isEmpty)
    var a = base(); a.windowBounds["1"] = .init(x: 194, y: 41, w: 651, h: 863)
    check(Verifier.compare(before: base(), after: a, expectedChanged: [1]).isEmpty)
    check(Verifier.compare(before: base(), after: a, expectedChanged: []).map(\.kind) == ["otherWindowMoved"])
    a = base(); a.stagedCGIDs = [672]; a.axWindowIDGroups = [[672]]; a.stripRect = .init(x: -6, y: 209, w: 150, h: 618); a.windowBounds["2"] = nil
    check(Set(Verifier.compare(before: base(), after: a, expectedChanged: []).map(\.kind)) == ["staged", "stageGroups", "strip", "windowGone"])
    a = base(); a.axWindowIDGroups = [[672], [1630, 459]]; check(Verifier.compare(before: base(), after: a, expectedChanged: []).isEmpty, "group order")
    a = base(); a.activeCGIDs = [2, 1]
    check(Verifier.compare(before: base(), after: a, expectedChanged: []).isEmpty)
    check(Verifier.compare(before: base(), after: a, expectedChanged: [], checkOrder: true).map(\.kind) == ["zOrder"])
    a.frontmostPID = 11; check(Verifier.compare(before: base(), after: a, expectedChanged: [], checkOrder: true).map(\.kind).contains("frontmost"))
    let scr = YRect(x: 0, y: 0, w: 1512, h: 982), u = YRect(x: 194, y: 41, w: 1310, h: 863)
    check(Verifier.checkTarget(.init(x: 194, y: 41, w: 651, h: 863), usable: u, screen: scr, stripInset: 186).isEmpty)
    check(Verifier.checkTarget(.init(x: 100, y: 41, w: 651, h: 863), usable: u, screen: scr, stripInset: 186).map(\.kind).contains("stripOverlap"))
}
func tmp() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("yw-tests-\(UUID().uuidString)", isDirectory: true) }
func record(_ id: String) -> UndoRecord {
    UndoRecord(id: id, createdAt: "now", command: "move-test", displayID: 1, stripInset: .init(value: 186, source: "measured", measuredRightEdge: 178),
               params: .init(stripInset: 186), entries: [UndoEntry(pid: 100, bundleID: "com.apple.TextEdit", app: "文本编辑", title: "无标题", cgWindowID: 1,
               original: .init(x: 300, y: 100, w: 800, h: 600), target: .init(x: 194, y: 41, w: 651, h: 863), actual: .init(x: 194, y: 41, w: 651, h: 863), status: .written)])
}
test("undo store round trip / latest") {
    let st = UndoStore(directory: tmp())
    try st.save(record("20261127-110000-000")); try st.save(record("20261127-120000-000"))
    check(try st.latest().id == "20261127-120000-000"); check(try st.load(id: "20261127-110000-000") == record("20261127-110000-000")); check(st.ids().count == 2)
}
test("undo store errors (missing / corrupt / version)") {
    let st = UndoStore(directory: tmp())
    check(throwsErr { try st.latest() } is UndoStoreError, "no records")
    check((throwsErr { try st.load(id: "x") } as? UndoStoreError) == .notFound("x"))
    let d = tmp(); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    try Data("{not json".utf8).write(to: d.appendingPathComponent("bad.json"))
    if case .corrupt? = throwsErr({ try UndoStore(directory: d).load(id: "bad") }) as? UndoStoreError { check(true) } else { check(false, "corrupt") }
    let st2 = UndoStore(directory: tmp()); var r = record("v2"); r.version = 2; try st2.save(r)
    check((throwsErr { try st2.load(id: "v2") } as? UndoStoreError) == .unsupportedVersion(2))
    check(UndoRecord.newID(Date(timeIntervalSince1970: 1_000_000)) < UndoRecord.newID(Date(timeIntervalSince1970: 1_000_001)))
}
let entry = UndoEntry(pid: 100, bundleID: nil, app: "T", title: "w1", cgWindowID: 1, original: .init(x: 300, y: 100, w: 800, h: 600),
                      target: .init(x: 194, y: 41, w: 651, h: 863), actual: .init(x: 194, y: 41, w: 651, h: 863), status: .written)
let moved = YRect(x: 194, y: 41, w: 651, h: 863)
test("undo matcher (window gone / moved / staged / ambiguous)") {
    check(UndoMatcher.match(entry, candidates: [good(2, frame: .init(x: 853, y: 41, w: 651, h: 863)), good(1, frame: moved)]) == .matched(index: 1), "matched")
    check(UndoMatcher.match(entry, candidates: [good(5, pid: 999)]) == .gone, "gone")
    if case .moved = UndoMatcher.match(entry, candidates: [good(1, frame: .init(x: 500, y: 41, w: 651, h: 863))]) { check(true) } else { check(false, "moved") }
    var f = good(1, frame: moved); f.cgRuleA = true; check(UndoMatcher.match(entry, candidates: [f]) == .nowStaged, "staged A")
    f = good(1, frame: moved); f.inAXWindowIDs = true; check(UndoMatcher.match(entry, candidates: [f]) == .nowStaged, "staged IDs")
    f = good(1, frame: moved); f.axMatchCount = 2; check(UndoMatcher.match(entry, candidates: [f]) == .ambiguous(2), "ambiguous")
    check(UndoMatcher.match(entry, candidates: [good(9, frame: moved)]) == .gone, "different CG id must not be restored")
    f = good(1, frame: moved); f.sizeSettable = false
    if case .notControllable = UndoMatcher.match(entry, candidates: [f]) { check(true) } else { check(false, "not controllable") }
}
print("ywcore-tests: \(passed) checks passed, \(failed) failed (layout matrix cases: \(matrix))")
exit(failed == 0 ? 0 : 1)
