// Pure layout engine: no AppKit / AX. All rects in global CG coordinates.
import Foundation

public struct LayoutParams: Codable, Equatable, Sendable {
    public var gap: Double
    public var padding: YWInsets
    public var stripInset: Double          // distance from screen.minX that must stay free (Stage Manager strip)
    public var minWindowWidth: Double
    public var minWindowHeight: Double
    public init(gap: Double = 8, padding: YWInsets = .all(8), stripInset: Double = 0, minWindowWidth: Double = 200, minWindowHeight: Double = 150) {
        self.gap = gap; self.padding = padding; self.stripInset = stripInset
        self.minWindowWidth = minWindowWidth; self.minWindowHeight = minWindowHeight
    }
}

public enum LayoutKind: String, Codable, CaseIterable, Sendable {
    case leftHalf = "left-half", rightHalf = "right-half", split2, split3, grid4
    public var windowCount: Int {
        switch self { case .leftHalf, .rightHalf: 1; case .split2: 2; case .split3: 3; case .grid4: 4 }
    }
    public static func auto(forCount n: Int) -> LayoutKind? {
        switch n { case 2: .split2; case 3: .split3; case 4: .grid4; default: nil }
    }
    /// Daily hotkey: 1 window → left half, 2/3/4 → split/grid.
    /// Five or more returns nil so the caller can stop and explain, instead of tiling four and leaving the rest on top.
    public static func forActivityGroup(_ n: Int) -> LayoutKind? {
        switch n {
        case 1: .leftHalf
        case 2: .split2
        case 3: .split3
        case 4: .grid4
        default: nil
        }
    }
}

public enum LayoutError: Error, Equatable, CustomStringConvertible {
    case noUsableArea(String)
    case slotTooSmall(index: Int, slot: YRect, minW: Double, minH: Double)
    case invalidGap(Double)
    case invalidWeights
    public var description: String {
        switch self {
        case .noUsableArea(let s): "no usable area: \(s)"
        case .slotTooSmall(let i, let s, let w, let h): "slot \(i) \(s) smaller than minimum \(Int(w))x\(Int(h))"
        case .invalidGap(let g): "invalid gap \(g)"
        case .invalidWeights: "invalid layout weights"
        }
    }
}

public enum LayoutEngine {
    /// Usable area on one screen: visibleFrame minus left strip protection minus padding.
    public static func usableArea(screen: YRect, visible: YRect, params p: LayoutParams) throws -> YRect {
        let left = max(visible.minX, screen.minX + max(0, p.stripInset)) + p.padding.left
        let top = visible.minY + p.padding.top
        let right = visible.maxX - p.padding.right
        let bottom = visible.maxY - p.padding.bottom
        guard right - left >= 1, bottom - top >= 1 else {
            throw LayoutError.noUsableArea("left=\(left) right=\(right) top=\(top) bottom=\(bottom)")
        }
        return YRect(x: left, y: top, w: right - left, h: bottom - top)
    }

    /// Columns that honor each window's minimum width, then share leftover space equally.
    /// Returns nil when the minimums plus gaps do not fit in `area`.
    public static func fittedColumns(_ area: YRect, minimums: [Double], gap: Double, floor: Double) -> [YRect]? {
        let n = minimums.count
        guard n >= 1, gap >= 0, gap.isFinite, floor >= 0, floor.isFinite else { return nil }
        let mins = minimums.map { max($0, floor) }
        guard mins.allSatisfy({ $0.isFinite && $0 > 0 }) else { return nil }
        let gaps = gap * Double(n - 1)
        guard area.w + 0.5 >= mins.reduce(0, +) + gaps else { return nil }
        let extra = area.w - mins.reduce(0, +) - gaps
        let widths = mins.map { $0 + extra / Double(n) }
        var rects: [YRect] = []
        var x = area.x.rounded(.down)
        let y = area.y.rounded(.down)
        let h = area.maxY.rounded(.down) - y
        let rightEdge = area.maxX.rounded(.down)
        for i in 0..<n {
            let right = i == n - 1 ? rightEdge : (x + widths[i]).rounded(.down)
            let w = right - x
            guard w + 0.5 >= mins[i] else { return nil }
            rects.append(YRect(x: x, y: y, w: w, h: h))
            x = (right + gap).rounded(.down)
        }
        guard rects.allSatisfy({ area.contains($0, tol: 1) }), Verifier.overlapping(rects).isEmpty else { return nil }
        return rects
    }

    /// Height a window will not go below. A window already as tall as the visible screen keeps that height;
    /// a shorter window can still shrink to the padded slot, so its current height is not a floor.
    public static func heightFloor(reportedMin: Double?, current: Double, visibleHeight: Double) -> Double {
        let reported = (reportedMin ?? 0) > 1 ? (reportedMin ?? 0) : 0
        let fillsScreen = visibleHeight > 1 && current + 2 >= visibleHeight
        return max(reported, fillsScreen ? visibleHeight : 0)
    }

    /// One row of columns shares a single height. When a window will not fit the padded slot but will fit
    /// the visible screen, the whole row grows into the vertical padding and stays inside `band`.
    /// Returns nil when a window is taller than the screen, or the taller row would overlap another row.
    public static func alignRows(_ slots: [YRect], minimums: [Double], band: YRect) -> [YRect]? {
        guard slots.count == minimums.count, !slots.isEmpty, band.h > 1, band.w > 1 else { return nil }
        var result = slots
        var used = Set<Int>()
        for i in slots.indices where !used.contains(i) {
            let row = slots.indices.filter { abs(slots[$0].y - slots[i].y) <= 1 }
            row.forEach { used.insert($0) }
            let aligned = alignColumnHeights(row.map { slots[$0] }, minimums: row.map { minimums[$0] }, band: band)
            guard let aligned else { return nil }
            for (k, idx) in row.enumerated() { result[idx] = aligned[k] }
        }
        guard result.allSatisfy({ band.contains($0, tol: 1) }), Verifier.overlapping(result).isEmpty else { return nil }
        return result
    }

    static func alignColumnHeights(_ columns: [YRect], minimums: [Double], band: YRect) -> [YRect]? {
        guard columns.count == minimums.count, !columns.isEmpty else { return nil }
        let slotH = columns[0].h
        guard columns.allSatisfy({ abs($0.h - slotH) <= 1 }) else { return nil }
        let needed = max(slotH, minimums.max() ?? slotH)
        if needed <= slotH + 2 { return columns }
        guard needed <= band.h + 2 else { return nil }
        let h = min(needed, band.h).rounded(.down)
        var y = columns[0].y.rounded(.down)
        if y + h > band.maxY + 0.5 { y = (band.maxY - h).rounded(.down) }
        guard y + 0.5 >= band.minY, y + h <= band.maxY + 0.5 else { return nil }
        return columns.map { YRect(x: $0.x, y: y, w: $0.w, h: h) }
    }

    /// Split `area` into `count` equal columns separated by `gap`; edges snapped to whole points.
    public static func columns(_ area: YRect, count: Int, gap: Double) -> [YRect] {
        precondition(count >= 1)
        let colW = (area.w - gap * Double(count - 1)) / Double(count)
        return (0..<count).map { i in
            let x0 = (area.x + Double(i) * (colW + gap)).rounded(.down)
            let x1 = i == count - 1 ? area.maxX.rounded(.down) : (area.x + Double(i) * (colW + gap) + colW).rounded(.down)
            return YRect(x: x0, y: area.y.rounded(.down), w: x1 - x0, h: area.maxY.rounded(.down) - area.y.rounded(.down))
        }
    }

    public static func rows(_ area: YRect, count: Int, gap: Double) -> [YRect] {
        let t = YRect(x: area.y, y: area.x, w: area.h, h: area.w)   // transpose, reuse columns
        return columns(t, count: count, gap: gap).map { YRect(x: $0.y, y: $0.x, w: $0.h, h: $0.w) }
    }

    public static func grid(_ area: YRect, rows r: Int, cols c: Int, gap: Double) -> [YRect] {
        rows(area, count: r, gap: gap).flatMap { columns($0, count: c, gap: gap) }
    }

    public static func slots(_ kind: LayoutKind, in area: YRect, gap: Double) -> [YRect] {
        switch kind {
        case .leftHalf: [columns(area, count: 2, gap: gap)[0]]
        case .rightHalf: [columns(area, count: 2, gap: gap)[1]]
        case .split2: columns(area, count: 2, gap: gap)
        case .split3: columns(area, count: 3, gap: gap)
        case .grid4: grid(area, rows: 2, cols: 2, gap: gap)
        }
    }

    /// Full layout with validation (gap, min size). Throws instead of producing unusable frames.
    public static func layout(_ kind: LayoutKind, screen: YRect, visible: YRect, params p: LayoutParams) throws -> [YRect] {
        guard p.gap >= 0, p.gap.isFinite else { throw LayoutError.invalidGap(p.gap) }
        let area = try usableArea(screen: screen, visible: visible, params: p)
        let s = slots(kind, in: area, gap: p.gap)
        for (i, r) in s.enumerated() where r.w < p.minWindowWidth || r.h < p.minWindowHeight {
            throw LayoutError.slotTooSmall(index: i, slot: r, minW: p.minWindowWidth, minH: p.minWindowHeight)
        }
        return s
    }

    /// Columns sized by positive weights. Equal weights match `columns` (whole-point edges, last column absorbs rounding).
    public static func weightedColumns(_ area: YRect, weights: [Double], gap: Double) throws -> [YRect] {
        guard gap >= 0, gap.isFinite else { throw LayoutError.invalidGap(gap) }
        guard !weights.isEmpty, weights.allSatisfy({ $0 > 0 && $0.isFinite }) else { throw LayoutError.invalidWeights }
        let sum = weights.reduce(0, +)
        let inner = area.w - gap * Double(weights.count - 1)
        guard inner > 0, sum > 0 else { throw LayoutError.invalidWeights }
        var cursor = area.x
        var rects: [YRect] = []
        for (i, w) in weights.enumerated() {
            let x0 = cursor.rounded(.down)
            let x1: Double
            if i == weights.count - 1 {
                x1 = area.maxX.rounded(.down)
            } else {
                let width = inner * (w / sum)
                x1 = (cursor + width).rounded(.down)
                cursor += width + gap
            }
            let y0 = area.y.rounded(.down)
            let y1 = area.maxY.rounded(.down)
            guard x1 > x0 else { throw LayoutError.invalidWeights }
            rects.append(YRect(x: x0, y: y0, w: x1 - x0, h: y1 - y0))
        }
        return rects
    }

    public static func weightedRows(_ area: YRect, weights: [Double], gap: Double) throws -> [YRect] {
        let t = YRect(x: area.y, y: area.x, w: area.h, h: area.w)
        return try weightedColumns(t, weights: weights, gap: gap).map { YRect(x: $0.y, y: $0.x, w: $0.h, h: $0.w) }
    }

    /// Row-major grid. `rowWeights` of `[1]` is a single row. Preview-only until a live write of custom ratios is accepted.
    public static func weightedGrid(_ area: YRect, columnWeights: [Double], rowWeights: [Double], gap: Double) throws -> [YRect] {
        try weightedRows(area, weights: rowWeights, gap: gap).flatMap { try weightedColumns($0, weights: columnWeights, gap: gap) }
    }
}
