import Foundation
import Testing
@testable import YWCore

func good(_ id: UInt32 = 1, pid: Int32 = 100, frame: YRect = .init(x: 300, y: 100, w: 800, h: 600)) -> WindowFacts {
    WindowFacts(cgID: id, pid: pid, app: "T", title: "w\(id)", cgBounds: frame, axFrame: frame, inAXWindowIDs: false)
}

@Suite struct EligibilityTests {
    @Test func eligibleBaseline() { #expect(Eligibility.decide(good()) == .eligible) }

    @Test func eachConditionSkips() {
        var cases: [(String, WindowFacts)] = []
        var f = good(); f.layer = 3; cases.append(("layer", f))
        f = good(); f.onScreen = false; cases.append(("offscreen", f))
        f = good(); f.hiddenApp = true; cases.append(("hidden", f))
        f = good(); f.onMouseScreen = false; cases.append(("other screen", f))
        f = good(); f.cgRuleA = true; cases.append(("rule A", f))
        f = good(); f.cgRuleB = true; cases.append(("rule B", f))
        f = good(); f.axMatchCount = 0; cases.append(("no match", f))
        f = good(); f.axMatchCount = 2; cases.append(("ambiguous", f))
        f = good(); f.inAXWindowIDs = true; cases.append(("AXWindowsIDs", f))
        f = good(); f.subrole = "AXDialog"; cases.append(("dialog", f))
        f = good(); f.minimized = true; cases.append(("minimized", f))
        f = good(); f.minimized = nil; cases.append(("minimized unknown", f))
        f = good(); f.fullScreen = true; cases.append(("fullscreen", f))
        f = good(); f.positionSettable = false; cases.append(("pos not settable", f))
        f = good(); f.sizeSettable = nil; cases.append(("size unknown", f))
        f = good(); f.excluded = true; cases.append(("excluded", f))
        for (name, c) in cases { #expect(!Eligibility.decide(c).isEligible, "\(name) should skip") }
    }

    @Test func axWindowIDsNeverSoleBasis() {
        // AXWindowsIDs saying "not staged" must not rescue a CG-staged window
        var f = good(); f.cgRuleA = true; f.inAXWindowIDs = false
        #expect(!Eligibility.decide(f).isEligible)
        // enhancement unavailable: CG rules alone decide
        f = good(); f.inAXWindowIDs = nil
        #expect(Eligibility.decide(f).isEligible)
    }
}

@Suite struct VerifierTests {
    func base() -> StateSummary {
        StateSummary(takenAt: "t", mouseDisplayID: 1, frontmostPID: 10, stripRect: .init(x: -6, y: 209, w: 184, h: 618), stagedCGIDs: [459, 672],
                     axWindowIDGroups: [[459, 1630], [672]], activeCGIDs: [1, 2], windowBounds: ["1": .init(x: 300, y: 100, w: 800, h: 600), "2": .init(x: 400, y: 120, w: 800, h: 600), "459": .init(x: 16, y: 372, w: 114, h: 136)])
    }
    @Test func identicalIsClean() { #expect(Verifier.compare(before: base(), after: base(), expectedChanged: []).isEmpty) }
    @Test func targetMayMove() {
        var a = base(); a.windowBounds["1"] = .init(x: 194, y: 41, w: 651, h: 863)
        #expect(Verifier.compare(before: base(), after: a, expectedChanged: [1]).isEmpty)
        #expect(Verifier.compare(before: base(), after: a, expectedChanged: []).map(\.kind) == ["otherWindowMoved"])
    }
    @Test func stagedAndGroupsAndStripAndGone() {
        var a = base(); a.stagedCGIDs = [672]; a.axWindowIDGroups = [[672]]; a.stripRect = .init(x: -6, y: 209, w: 150, h: 618); a.windowBounds["2"] = nil
        let kinds = Set(Verifier.compare(before: base(), after: a, expectedChanged: []).map(\.kind))
        #expect(kinds == ["staged", "stageGroups", "strip", "windowGone"])
    }
    @Test func groupOrderInsensitive() {
        var a = base(); a.axWindowIDGroups = [[672], [1630, 459]]
        #expect(Verifier.compare(before: base(), after: a, expectedChanged: []).isEmpty)
    }
    @Test func zOrderOnlyWhenRequested() {
        var a = base(); a.activeCGIDs = [2, 1]
        #expect(Verifier.compare(before: base(), after: a, expectedChanged: []).isEmpty)
        #expect(Verifier.compare(before: base(), after: a, expectedChanged: [], checkOrder: true).map(\.kind) == ["zOrder"])
        a.frontmostPID = 11
        #expect(Verifier.compare(before: base(), after: a, expectedChanged: [], checkOrder: true).map(\.kind).contains("frontmost"))
    }
    @Test func checkTargetStrip() {
        let scr = YRect(x: 0, y: 0, w: 1512, h: 982), usable = YRect(x: 194, y: 41, w: 1310, h: 863)
        #expect(Verifier.checkTarget(.init(x: 194, y: 41, w: 651, h: 863), usable: usable, screen: scr, stripInset: 186).isEmpty)
        #expect(Verifier.checkTarget(.init(x: 100, y: 41, w: 651, h: 863), usable: usable, screen: scr, stripInset: 186).map(\.kind).contains("stripOverlap"))
    }
}

@Suite struct UndoTests {
    func tmp() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("yw-tests-\(UUID().uuidString)", isDirectory: true) }
    func record(_ id: String) -> UndoRecord {
        UndoRecord(id: id, createdAt: "now", command: "move-test", displayID: 1,
                   stripInset: .init(value: 186, source: "measured", measuredRightEdge: 178), params: .init(stripInset: 186),
                   entries: [UndoEntry(pid: 100, bundleID: "com.apple.TextEdit", app: "文本编辑", title: "无标题", cgWindowID: 1,
                                       original: .init(x: 300, y: 100, w: 800, h: 600), target: .init(x: 194, y: 41, w: 651, h: 863),
                                       actual: .init(x: 194, y: 41, w: 651, h: 863), status: .written)])
    }

    @Test func roundTripAndLatest() throws {
        let st = UndoStore(directory: tmp())
        try st.save(record("20261127-110000-000"))
        try st.save(record("20261127-120000-000"))
        #expect(try st.latest().id == "20261127-120000-000")
        #expect(try st.load(id: "20261127-110000-000") == record("20261127-110000-000"))
        #expect(st.ids().count == 2)
    }
    @Test func missingDirectoryAndRecord() {
        let st = UndoStore(directory: tmp())
        #expect(throws: UndoStoreError.self) { try st.latest() }
        #expect(throws: UndoStoreError.notFound("x")) { try st.load(id: "x") }
    }
    @Test func corruptFile() throws {
        let d = tmp(); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try Data("{not json".utf8).write(to: d.appendingPathComponent("bad.json"))
        let st = UndoStore(directory: d)
        do { _ = try st.load(id: "bad"); Issue.record("expected corrupt error") }
        catch let e as UndoStoreError { if case .corrupt = e {} else { Issue.record("wrong error \(e)") } }
    }
    @Test func unsupportedVersion() throws {
        let st = UndoStore(directory: tmp())
        var r = record("v2"); r.version = 2
        try st.save(r)
        #expect(throws: UndoStoreError.unsupportedVersion(2)) { try st.load(id: "v2") }
    }
    @Test func newIDSortsChronologically() {
        let a = UndoRecord.newID(Date(timeIntervalSince1970: 1_000_000)), b = UndoRecord.newID(Date(timeIntervalSince1970: 1_000_001))
        #expect(a < b)
    }

    // re-identification before undo
    let entry = UndoEntry(pid: 100, bundleID: nil, app: "T", title: "w1", cgWindowID: 1, original: .init(x: 300, y: 100, w: 800, h: 600),
                          target: .init(x: 194, y: 41, w: 651, h: 863), actual: .init(x: 194, y: 41, w: 651, h: 863), status: .written)
    @Test func matchOK() { #expect(UndoMatcher.match(entry, candidates: [good(2, frame: .init(x: 853, y: 41, w: 651, h: 863)), good(1, frame: .init(x: 194, y: 41, w: 651, h: 863))]) == .matched(index: 1)) }
    @Test func windowGone() { #expect(UndoMatcher.match(entry, candidates: [good(5, pid: 999)]) == .gone) }
    @Test func windowMoved() {
        if case .moved = UndoMatcher.match(entry, candidates: [good(1, frame: .init(x: 500, y: 41, w: 651, h: 863))]) {} else { Issue.record("expected moved") }
    }
    @Test func windowNowStaged() {
        var f = good(1, frame: .init(x: 194, y: 41, w: 651, h: 863)); f.cgRuleA = true
        #expect(UndoMatcher.match(entry, candidates: [f]) == .nowStaged)
        var g = good(1, frame: .init(x: 194, y: 41, w: 651, h: 863)); g.inAXWindowIDs = true
        #expect(UndoMatcher.match(entry, candidates: [g]) == .nowStaged)
    }
    @Test func ambiguousIdentity() {
        var f = good(1, frame: .init(x: 194, y: 41, w: 651, h: 863)); f.axMatchCount = 2
        #expect(UndoMatcher.match(entry, candidates: [f]) == .ambiguous(2))
    }
    @Test func pidReusedButDifferentWindowID() {
        // same pid and same frame but a different CG id: must NOT restore some other window
        #expect(UndoMatcher.match(entry, candidates: [good(9, frame: .init(x: 194, y: 41, w: 651, h: 863))]) == .gone)
    }
}
