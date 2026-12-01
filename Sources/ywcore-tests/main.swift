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
    check(LayoutKind.forActivityGroup(1) == .leftHalf)
    check(LayoutKind.forActivityGroup(2) == .split2)
    check(LayoutKind.forActivityGroup(3) == .split3)
    check(LayoutKind.forActivityGroup(4) == .grid4)
    check(LayoutKind.forActivityGroup(5) == nil && LayoutKind.forActivityGroup(6) == nil, "5+ must not silently tile 4")
    check(LayoutKind.forActivityGroup(0) == nil)
}
test("row height: a window already as tall as the screen lifts the whole row into the visible band") {
    let band = YRect(x: -2500, y: -1410, w: 6000, h: 1410)
    let slots = [YRect(x: -339, y: -1402, w: 1211, h: 1394), YRect(x: 880, y: -1402, w: 1211, h: 1394)]
    let floors = [
        LayoutEngine.heightFloor(reportedMin: nil, current: 1410, visibleHeight: 1410),
        LayoutEngine.heightFloor(reportedMin: nil, current: 1328, visibleHeight: 1410),
    ]
    check(floors == [1410, 0], "floors \(floors)")
    let aligned = LayoutEngine.alignRows(slots, minimums: floors, band: band)
    check(aligned?.count == 2)
    check(aligned?.allSatisfy { $0.y == -1410 && $0.h == 1410 } == true, "aligned \(String(describing: aligned))")
    check(aligned?[0].x == -339 && aligned?[0].w == 1211)
    check(aligned?[1].x == 880 && aligned?[1].w == 1211)
    let padded = LayoutEngine.alignRows(slots, minimums: [0, 0], band: band)
    check(padded == slots, "short windows keep the padded slots")
    check(LayoutEngine.alignRows(slots, minimums: [1600, 0], band: band) == nil, "taller than the screen")
    let top = YRect(x: 0, y: 0, w: 500, h: 400)
    let bottom = YRect(x: 0, y: 408, w: 500, h: 400)
    let gridBand = YRect(x: 0, y: 0, w: 1000, h: 816)
    check(LayoutEngine.alignRows([top, bottom], minimums: [800, 0], band: gridBand) == nil, "growing one row must not cover the other")
}
test("rollback residue: staged thumbnail slide of 16pt is not an incomplete restore") {
    var pre = base()
    pre.stagedCGIDs = [459, 672]
    pre.windowBounds["459"] = YRect(x: -618, y: -693, w: 96, h: 155)
    var post = pre
    post.takenAt = "later"
    post.windowBounds["459"] = YRect(x: -602, y: -693, w: 96, h: 155)
    check(Verifier.rollbackResidue(pre: pre, post: post).isEmpty, "16pt thumbnail slide")
    post.windowBounds["1"] = YRect(x: 320, y: 100, w: 800, h: 600)
    check(!Verifier.rollbackResidue(pre: pre, post: post).isEmpty, "a real window still counts")
    post = pre
    post.windowBounds["459"] = YRect(x: 400, y: 100, w: 96, h: 155)
    check(!Verifier.rollbackResidue(pre: pre, post: post).isEmpty, "a thumbnail that jumps still counts")
}
test("motion lerp and easing") {
    let a = YRect(x: 0, y: 0, w: 100, h: 100)
    let b = YRect(x: 10, y: 20, w: 200, h: 80)
    check(a.lerp(to: b, t: 0).approx(a, tol: 0.001))
    check(a.lerp(to: b, t: 1).approx(b, tol: 0.001))
    let mid = a.lerp(to: b, t: 0.5)
    check(abs(mid.x - 5) < 0.001 && abs(mid.w - 150) < 0.001)
    check(Motion.easeInOutCubic(0) == 0 && Motion.easeInOutCubic(1) == 1)
    check(Motion.easeInOutCubic(0.5) == 0.5)
    check(Motion.easeInOutCubic(0.25) < 0.25 && Motion.easeInOutCubic(0.75) > 0.75)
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

// ---- Phase 03.1 stability wait (fixtures from live run 20261127-220920, TextEdit #4988) ----
struct FakeClock { var t = 0 }
func runWait(_ seq: [FrameReading], target: YRect, params: StabilityParams = .default) -> (StabilityResult, Int, Int) {
    var clock = FakeClock(); var i = 0; var reads = 0
    let r = StabilityWaiter.wait(target: target, params: params,
        read: { reads += 1; let v = seq[min(i, seq.count - 1)]; i += 1; clock.t += 5; return v },
        sleepMs: { clock.t += $0 }, nowMs: { clock.t })
    return (r, reads, clock.t)
}
let t220920 = YRect(x: 194, y: 41, w: 651, h: 870)
let orig220920 = YRect(x: 143, y: 284, w: 586, h: 488)
let lag220920 = FrameReading(ax: t220920, cg: YRect(x: 194, y: 41, w: 651, h: 634))   // exact post-verify reading
let ok220920 = FrameReading(ax: t220920, cg: t220920)

test("stability: 220920 transient AX/CG mismatch that converges -> reached") {
    let (r, reads, _) = runWait([lag220920, lag220920, ok220920, ok220920, ok220920], target: t220920)
    check(r.verdict == .reached(t220920), "verdict \(r.verdict)")
    check(reads == 4, "reads \(reads)")          // 2 mismatch + 2 consecutive agreeing reads
    check(r.polls.filter { !$0.agree }.count == 2, "mismatch polls logged")
}
test("stability: never converges -> notConverged (caller must roll back), bounded") {
    let (r, reads, t) = runWait([lag220920], target: t220920)
    if case .notConverged(let a, let c) = r.verdict { check(a == t220920 && c?.h == 634) } else { check(false, "verdict \(r.verdict)") }
    check(reads <= StabilityParams.default.maxPolls, "reads \(reads)")
    check(t <= StabilityParams.default.timeoutMs + StabilityParams.default.intervalMs + 10, "elapsed \(t)")
}
test("stability: single agreeing read is not enough (needs consecutive stable reads)") {
    let (r, _, _) = runWait([ok220920, lag220920, lag220920, lag220920], target: t220920, params: .init(maxPolls: 4))
    if case .notConverged = r.verdict { check(true) } else { check(false, "verdict \(r.verdict)") }
}
test("height fill: live 20261201 Cursor column kept, +16pt equals vertical padding") {
    let target = YRect(x: -339, y: -1402, w: 1211, h: 1394)
    let settled = YRect(x: -339, y: -1402, w: 1211, h: 1410)
    check(LayoutAcceptance.heightFilledPadding(settled: settled, target: target, verticalPadding: 16), "16pt padding fill")
}
test("height fill: width, origin, or a larger height miss still fails") {
    let target = YRect(x: -339, y: -1402, w: 1211, h: 1394)
    let wider = YRect(x: -339, y: -1402, w: 1280, h: 1410)
    let lower = YRect(x: -339, y: -1380, w: 1211, h: 1410)
    let muchTaller = YRect(x: -339, y: -1402, w: 1211, h: 1600)
    let shorter = YRect(x: 194, y: 41, w: 651, h: 634)
    let full = YRect(x: 194, y: 41, w: 651, h: 870)
    check(!LayoutAcceptance.heightFilledPadding(settled: wider, target: target, verticalPadding: 16), "wider")
    check(!LayoutAcceptance.heightFilledPadding(settled: lower, target: target, verticalPadding: 16), "origin")
    check(!LayoutAcceptance.heightFilledPadding(settled: muchTaller, target: target, verticalPadding: 16), "far too tall")
    check(!LayoutAcceptance.heightFilledPadding(settled: shorter, target: full, verticalPadding: 16), "old height clamp")
}
test("stability: app/Stage Manager clamps size (AX==CG==634, stable) -> sizeClamped, not success") {
    let clamped = YRect(x: 194, y: 41, w: 651, h: 634)
    let (r, _, _) = runWait([lag220920, FrameReading(ax: clamped, cg: clamped)], target: t220920)
    check(r.verdict == .sizeClamped(clamped), "verdict \(r.verdict)"); check(!r.verdict.isSuccess)
}
test("stability: settled at wrong origin -> positionOff") {
    let off = YRect(x: 200, y: 41, w: 651, h: 870)
    let (r, _, _) = runWait([FrameReading(ax: off, cg: off)], target: t220920)
    check(r.verdict == .positionOff(off), "verdict \(r.verdict)")
}
test("stability: tolerance not widened (CG 3pt off AX never agrees)") {
    let near = YRect(x: 194, y: 41, w: 651, h: 867)
    let (r, _, _) = runWait([FrameReading(ax: t220920, cg: near)], target: t220920)
    if case .notConverged = r.verdict { check(true) } else { check(false, "verdict \(r.verdict)") }
    check(StabilityParams.default.axCgTol == 2 && StabilityParams.default.targetTol == 1)
}
test("stability: 1pt rounding difference AX vs CG still agrees (existing tol 2)") {
    let cg1 = YRect(x: 194, y: 41, w: 651, h: 869)
    let (r, _, _) = runWait([FrameReading(ax: t220920, cg: cg1)], target: t220920)
    check(r.verdict.isSuccess, "verdict \(r.verdict)")
}
test("stability: unreadable window -> unreadable") {
    let (r, _, _) = runWait([FrameReading(ax: nil, cg: nil)], target: t220920, params: .init(maxPolls: 3))
    check(r.verdict == .unreadable, "verdict \(r.verdict)")
}
test("stability: absurd params are clamped to hard bounds (≤2000ms, ≤40 polls)") {
    let b = StabilityParams(intervalMs: 10_000, maxPolls: 10_000, timeoutMs: 60_000).bounded
    check(b.timeoutMs == 2000 && b.maxPolls == 40 && b.intervalMs == 250)
    let (_, reads, t) = runWait([lag220920], target: t220920, params: .init(intervalMs: 10_000, maxPolls: 10_000, timeoutMs: 60_000))
    check(reads <= 40 && t <= 2000 + 250 + 10, "reads \(reads) t \(t)")
}
test("stability: rollback completeness — restore converges to original") {
    let (r, _, _) = runWait([FrameReading(ax: orig220920, cg: t220920), FrameReading(ax: orig220920, cg: orig220920), FrameReading(ax: orig220920, cg: orig220920)], target: orig220920)
    check(r.verdict == .reached(orig220920), "verdict \(r.verdict)")
}
test("stability: rollback completeness — restore stuck (CG keeps written frame) -> not complete") {
    let (r, _, _) = runWait([FrameReading(ax: orig220920, cg: YRect(x: 194, y: 41, w: 651, h: 634))], target: orig220920)
    check(!r.verdict.isSuccess, "verdict \(r.verdict)")
}
test("rollback completeness: 220920 pre vs post-rollback summary (strip/others unchanged) -> no violations") {
    let pre = base(); var post = pre; post.takenAt = "later"
    check(Verifier.rollbackResidue(pre: pre, post: post).isEmpty)
    var moved = pre; if let k = moved.windowBounds.keys.sorted().first { moved.windowBounds[k] = YRect(x: 999, y: 999, w: 10, h: 10) }
    check(!Verifier.rollbackResidue(pre: pre, post: moved).isEmpty, "moved window must be reported")
}

// ---- Phase 03.2: plan fingerprint (approved-vs-live) + transactional rollback order ----
// Fixture: 03.1 run 20261127-222752 — plan shown before YES vs plan after YES (ChatGPT joined stage, strip shrank).
let fpBefore = PlanFingerprint(screenID: 1, stripInset: 187, usable: YRect(x: 195, y: 41, w: 1309, h: 870),
    targets: [4988: YRect(x: 195, y: 41, w: 650, h: 870)], activeIDs: [5747, 4924, 4094, 4054, 4047, 4988], stagedIDs: [4190, 4369, 83, 459, 1630])
let fpAfter = PlanFingerprint(screenID: 1, stripInset: 150, usable: YRect(x: 158, y: 41, w: 1346, h: 870),
    targets: [4988: YRect(x: 158, y: 41, w: 669, h: 870)], activeIDs: [5747, 459, 4924, 4094, 4054, 4047, 4988], stagedIDs: [4190, 4369, 83, 1630])
test("fingerprint: encode/decode round-trip, whitespace-free") {
    let e = fpBefore.encoded
    check(!e.contains(" "), "no spaces: \(e)")
    check(PlanFingerprint.decode(e) == fpBefore, "round trip \(e)")
    let two = PlanFingerprint(screenID: 1, stripInset: 150, usable: YRect(x: 158, y: 41, w: 1346, h: 870),
        targets: [5001: YRect(x: 158, y: 41, w: 669, h: 870), 5002: YRect(x: 835, y: 41, w: 669, h: 870)], activeIDs: [3, 1, 2], stagedIDs: [])
    check(PlanFingerprint.decode(two.encoded) == two, "two-window round trip")
    check(two.encoded.contains("staged=|"), "empty staged encodes")
}
test("fingerprint: 222752 drift after YES is detected (inset, usable, target, active group, staged)") {
    let k = Set(fpBefore.differences(to: fpAfter).map(\.kind))
    check(k == ["stripInset", "usable", "target", "activeGroup", "staged"], "kinds \(k)")
}
test("fingerprint: identical live plan -> no differences; sub-tolerance jitter ignored") {
    check(fpBefore.differences(to: fpBefore).isEmpty)
    var j = fpBefore; j.targets[4988] = YRect(x: 195.4, y: 41, w: 650, h: 870)
    check(fpBefore.differences(to: j).isEmpty)
    j.targets[4988] = YRect(x: 196, y: 41, w: 650, h: 870)
    check(fpBefore.differences(to: j).map(\.kind) == ["target"])
}
test("fingerprint: target set / screen change detected") {
    var o = fpBefore; o.targets = [4999: YRect(x: 195, y: 41, w: 650, h: 870)]
    check(fpBefore.differences(to: o).map(\.kind) == ["targetSet"])
    o = fpBefore; o.screenID = 2
    check(fpBefore.differences(to: o).map(\.kind) == ["screen"])
}
test("fingerprint: malformed strings rejected") {
    for bad in ["", "v2|screen=1", "v1|screen=x|inset=1|usable=1,2,3,4|active=|staged=|targets=1:1,2,3,4",
                "v1|screen=1|inset=1|usable=1,2,3|active=|staged=|targets=1:1,2,3,4", "v1|screen=1|inset=1|usable=1,2,3,4|active=|staged=|targets="] {
        check(PlanFingerprint.decode(bad) == nil, "should reject [\(bad)]")
    }
}
test("transaction: rollback order is reverse, only touched entries") {
    check(RollbackOrder.indices([.written, .written]) == [1, 0])
    check(RollbackOrder.indices([.written, .writeFailed]) == [1, 0], "second failed -> roll back second then first")
    check(RollbackOrder.indices([.written, .pending]) == [0], "second never written -> only first")
    check(RollbackOrder.indices([.pending, .pending]).isEmpty)
    check(RollbackOrder.indices([.rolledBack, .written]) == [1])
}
test("transaction: split2 targets for live 222752 strip (inset 150) stay right of strip, no overlap, within visible") {
    let scr = YRect(x: 0, y: 0, w: 1512, h: 982), vis = YRect(x: 0, y: 33, w: 1512, h: 886)
    for inset in [150.0, 187.0] {
        let p = YWConfig().layoutParams(stripInset: inset)
        guard let sl = try? LayoutEngine.layout(.split2, screen: scr, visible: vis, params: p), sl.count == 2 else { check(false, "layout"); continue }
        check(sl[0].minX >= inset - 0.5, "left slot x \(sl[0].minX) inset \(inset)")
        check(Verifier.overlapping(sl).isEmpty, "no overlap")
        check(sl.allSatisfy { $0.maxY <= vis.maxY + 0.5 && $0.minY >= vis.minY - 0.5 }, "inside visible vertically")
        check(abs((sl[1].minX - sl[0].maxX) - p.gap) < 0.6, "gap")
    }
}
test("weighted columns: equal weights match split2 slots") {
    let s = screens[0]
    let p = LayoutParams(gap: 8, padding: .all(8), stripInset: 186)
    let area = try LayoutEngine.usableArea(screen: s.frame, visible: s.visible, params: p)
    let weighted = try LayoutEngine.weightedColumns(area, weights: [1, 1], gap: 8)
    check(weighted == LayoutEngine.slots(.split2, in: area, gap: 8), "got \(weighted)")
    let grid = try LayoutEngine.weightedGrid(area, columnWeights: [1, 1], rowWeights: [1], gap: 8)
    check(grid == weighted, "single row grid \(grid)")
}
test("weighted columns: 1:2 ratio and rejection of bad weights") {
    let area = YRect(x: 0, y: 10, w: 300, h: 100)
    let r = try LayoutEngine.weightedColumns(area, weights: [1, 2], gap: 0)
    check(r.count == 2, "count")
    check(r[0].w == 100 && r[1].w == 200, "widths \(r)")
    check(r[0].minX == 0 && r[1].maxX == 300, "edges \(r)")
    check(throwsErr { try LayoutEngine.weightedColumns(area, weights: [], gap: 0) } is LayoutError)
    check(throwsErr { try LayoutEngine.weightedColumns(area, weights: [0, 1], gap: 0) } is LayoutError)
    check((throwsErr { try LayoutEngine.weightedColumns(area, weights: [1, 1], gap: -1) } as? LayoutError) == .invalidGap(-1))
    let rows = try LayoutEngine.weightedGrid(area, columnWeights: [1], rowWeights: [1, 1], gap: 0)
    check(rows.count == 2 && rows.allSatisfy { $0.w == 300 }, "rows \(rows)")
    check(Verifier.overlapping(rows).isEmpty, "row overlap")
}
test("fitted columns keep a wide window and do not overlap") {
    let area = YRect(x: 170, y: 41, w: 1334, h: 871)
    let r = LayoutEngine.fittedColumns(area, minimums: [600, 200, 200], gap: 8, floor: 200)
    check(r?.count == 3, "count \(String(describing: r))")
    if let r {
        check(r[0].w >= 600, "wide \(r[0])")
        check(r[0].maxX <= r[1].minX + 0.5, "gap1 \(r)")
        check(r[1].maxX <= r[2].minX + 0.5, "gap2 \(r)")
        check(abs(r[2].maxX - area.maxX) < 1, "right \(r[2])")
        check(Verifier.overlapping(r).isEmpty, "overlap")
        check(r[1].w > 250 && r[2].w > 250, "others \(r)")
    }
}
test("fitted columns refuse when minimums exceed the area") {
    let area = YRect(x: 170, y: 41, w: 1334, h: 871)
    check(LayoutEngine.fittedColumns(area, minimums: [600, 600, 600], gap: 8, floor: 200) == nil, "too wide")
}
print("ywcore-tests: \(passed) checks passed, \(failed) failed (layout matrix cases: \(matrix))")
exit(failed == 0 ? 0 : 1)
