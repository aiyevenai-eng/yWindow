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
}

public enum LayoutError: Error, Equatable, CustomStringConvertible {
    case noUsableArea(String)
    case slotTooSmall(index: Int, slot: YRect, minW: Double, minH: Double)
    case invalidGap(Double)
    public var description: String {
        switch self {
        case .noUsableArea(let s): "no usable area: \(s)"
        case .slotTooSmall(let i, let s, let w, let h): "slot \(i) \(s) smaller than minimum \(Int(w))x\(Int(h))"
        case .invalidGap(let g): "invalid gap \(g)"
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
}
