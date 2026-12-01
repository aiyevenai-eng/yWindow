import Foundation
import Testing
@testable import YWCore

struct ScreenCase: Sendable, CustomStringConvertible {
    let name: String; let frame: YRect; let visible: YRect
    var description: String { name }
}
// Logical (point) sizes; visible = minus menu bar (and Dock where noted).
let screens: [ScreenCase] = [
    .init(name: "MBP 1512x982@2x (dock bottom)", frame: .init(x: 0, y: 0, w: 1512, h: 982), visible: .init(x: 0, y: 33, w: 1512, h: 879)),
    .init(name: "27in 2560x1440 right of MBP", frame: .init(x: 1512, y: 0, w: 2560, h: 1440), visible: .init(x: 1512, y: 25, w: 2560, h: 1415)),
    .init(name: "34in 3440x1440 left of MBP", frame: .init(x: -3440, y: -200, w: 3440, h: 1440), visible: .init(x: -3440, y: -175, w: 3440, h: 1415)),
    .init(name: "5120x2160 scaled 2560x1080", frame: .init(x: 0, y: -1080, w: 2560, h: 1080), visible: .init(x: 0, y: -1055, w: 2560, h: 1055)),
]

@Suite struct LayoutTests {
    @Test func builtinSplit2ExactFrames() throws {
        let p = LayoutParams(gap: 8, padding: .all(8), stripInset: 186)
        let s = screens[0]
        let r = try LayoutEngine.layout(.split2, screen: s.frame, visible: s.visible, params: p)
        #expect(r == [YRect(x: 194, y: 41, w: 651, h: 863), YRect(x: 853, y: 41, w: 651, h: 863)])
    }

    @Test(arguments: screens, [LayoutKind.leftHalf, .rightHalf, .split2, .split3, .grid4])
    func slotsInsideUsableAndDisjoint(screen s: ScreenCase, kind: LayoutKind) throws {
        for inset in [0.0, 140, 186, 190, 260] {
            for gap in [0.0, 8, 16] {
                let p = LayoutParams(gap: gap, padding: .all(8), stripInset: inset, minWindowWidth: 100, minWindowHeight: 100)
                let area = try LayoutEngine.usableArea(screen: s.frame, visible: s.visible, params: p)
                let r = try LayoutEngine.layout(kind, screen: s.frame, visible: s.visible, params: p)
                #expect(r.count == kind.windowCount)
                for x in r {
                    #expect(area.contains(x, tol: 1), "slot \(x) outside \(area)")
                    #expect(x.minX >= s.frame.minX + inset, "slot enters strip")
                    #expect(x.x == x.x.rounded() && x.y == x.y.rounded() && x.w == x.w.rounded() && x.h == x.h.rounded())
                }
                #expect(Verifier.overlapping(r).isEmpty)
                if kind == .split2 || kind == .split3 {
                    for i in 1..<r.count { #expect(abs((r[i].minX - r[i - 1].maxX) - gap) <= 1, "gap") }
                    let ws = r.map(\.w); #expect((ws.max()! - ws.min()!) <= 1, "equal widths")
                }
            }
        }
    }

    @Test func gridHasTwoRowsTwoCols() throws {
        let p = LayoutParams(gap: 10, padding: .zero, stripInset: 0, minWindowWidth: 10, minWindowHeight: 10)
        let r = try LayoutEngine.layout(.grid4, screen: .init(x: 0, y: 0, w: 1000, h: 800), visible: .init(x: 0, y: 0, w: 1000, h: 800), params: p)
        #expect(r.count == 4)
        #expect(r[0].minY == r[1].minY && r[2].minY == r[3].minY && r[0].minX == r[2].minX)
        #expect(r[2].minY - r[0].maxY == 10)
    }

    @Test func stripInsetMovesLeftEdge() throws {
        let s = screens[0]
        let a0 = try LayoutEngine.usableArea(screen: s.frame, visible: s.visible, params: .init(stripInset: 0))
        let a1 = try LayoutEngine.usableArea(screen: s.frame, visible: s.visible, params: .init(stripInset: 186))
        #expect(a0.minX == 8 && a1.minX == 194 && a0.maxX == a1.maxX)
        // inset on a secondary screen is relative to that screen's minX
        let s2 = screens[1]
        let a2 = try LayoutEngine.usableArea(screen: s2.frame, visible: s2.visible, params: .init(stripInset: 140))
        #expect(a2.minX == 1512 + 140 + 8)
    }

    @Test func minSizeRejected() {
        let s = screens[0]
        #expect(throws: LayoutError.self) {
            try LayoutEngine.layout(.split3, screen: s.frame, visible: s.visible, params: .init(stripInset: 186, minWindowWidth: 500))
        }
        #expect(throws: LayoutError.self) {
            try LayoutEngine.layout(.grid4, screen: s.frame, visible: s.visible, params: .init(stripInset: 186, minWindowHeight: 500))
        }
        // split2 on the built-in screen fits a 600pt minimum (651 wide)
        #expect(throws: Never.self) {
            try LayoutEngine.layout(.split2, screen: s.frame, visible: s.visible, params: .init(stripInset: 186, minWindowWidth: 600))
        }
    }

    @Test func hugeInsetMeansNoUsableArea() {
        let s = screens[0]
        #expect(throws: LayoutError.self) { try LayoutEngine.usableArea(screen: s.frame, visible: s.visible, params: .init(stripInset: 1600)) }
    }

    @Test func negativeGapRejected() {
        let s = screens[0]
        #expect(throws: LayoutError.invalidGap(-1)) { try LayoutEngine.layout(.split2, screen: s.frame, visible: s.visible, params: .init(gap: -1)) }
    }

    @Test(arguments: [(2, LayoutKind.split2), (3, .split3), (4, .grid4)])
    func autoKind(n: Int, k: LayoutKind) { #expect(LayoutKind.auto(forCount: n) == k) }

    @Test func autoKindUnsupported() { #expect(LayoutKind.auto(forCount: 1) == nil); #expect(LayoutKind.auto(forCount: 7) == nil) }

    @Test func cocoaToCG() {
        #expect(Coordinates.cocoaToCG(.init(x: 0, y: 70, w: 1512, h: 879), primaryHeight: 982) == .init(x: 0, y: 33, w: 1512, h: 879))
    }

    @Test func weightedColumnsMatchEqualSplitAndRatios() throws {
        let s = screens[0]
        let p = LayoutParams(gap: 8, padding: .all(8), stripInset: 186)
        let area = try LayoutEngine.usableArea(screen: s.frame, visible: s.visible, params: p)
        let weighted = try LayoutEngine.weightedColumns(area, weights: [1, 1], gap: 8)
        #expect(weighted == LayoutEngine.slots(.split2, in: area, gap: 8))
        let ratio = try LayoutEngine.weightedColumns(.init(x: 0, y: 10, w: 300, h: 100), weights: [1, 2], gap: 0)
        #expect(ratio.map(\.w) == [100, 200])
        #expect(throws: LayoutError.invalidWeights) { try LayoutEngine.weightedColumns(area, weights: [], gap: 8) }
    }
}

@Suite struct StripInsetTests {
    @Test func precedence() {
        let m = 178.0
        #expect(StripInsetResolver.resolve(cli: 200, configFixed: 150, stageManagerEnabled: true, stripAutoHide: false, measuredRightEdge: m, margin: 8, fallback: 190).value == 200)
        #expect(StripInsetResolver.resolve(cli: nil, configFixed: 150, stageManagerEnabled: true, stripAutoHide: false, measuredRightEdge: m, margin: 8, fallback: 190).value == 150)
        let r = StripInsetResolver.resolve(cli: nil, configFixed: nil, stageManagerEnabled: true, stripAutoHide: false, measuredRightEdge: m, margin: 8, fallback: 190)
        #expect(r.value == 186 && r.source.hasPrefix("measured"))
        #expect(StripInsetResolver.resolve(cli: nil, configFixed: nil, stageManagerEnabled: true, stripAutoHide: false, measuredRightEdge: nil, margin: 8, fallback: 190).value == 190)
        #expect(StripInsetResolver.resolve(cli: nil, configFixed: nil, stageManagerEnabled: true, stripAutoHide: false, measuredRightEdge: nil, margin: 8, fallback: 220).value == 220)
        #expect(StripInsetResolver.resolve(cli: nil, configFixed: nil, stageManagerEnabled: false, stripAutoHide: false, measuredRightEdge: m, margin: 8, fallback: 190).value == 0)
        #expect(StripInsetResolver.resolve(cli: nil, configFixed: nil, stageManagerEnabled: true, stripAutoHide: true, measuredRightEdge: nil, margin: 8, fallback: 190).value == 190)
        #expect(StripInsetResolver.resolve(cli: -5, configFixed: nil, stageManagerEnabled: true, stripAutoHide: false, measuredRightEdge: m, margin: 8, fallback: 190).value == 0)
    }
}
