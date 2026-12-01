// YWCore — pure geometry. Coordinates are global CG/AX coordinates (origin = top-left of primary display).
import Foundation

public struct YRect: Codable, Equatable, Hashable, Sendable, CustomStringConvertible {
    public var x: Double, y: Double, w: Double, h: Double
    public init(x: Double, y: Double, w: Double, h: Double) { self.x = x; self.y = y; self.w = w; self.h = h }
    public var minX: Double { x }
    public var maxX: Double { x + w }
    public var minY: Double { y }
    public var maxY: Double { y + h }
    public var isEmpty: Bool { w <= 0 || h <= 0 }
    public var area: Double { isEmpty ? 0 : w * h }

    public func intersects(_ o: YRect) -> Bool {
        !isEmpty && !o.isEmpty && minX < o.maxX && o.minX < maxX && minY < o.maxY && o.minY < maxY
    }
    public func intersection(_ o: YRect) -> YRect? {
        let l = max(minX, o.minX), r = min(maxX, o.maxX), t = max(minY, o.minY), b = min(maxY, o.maxY)
        return (r > l && b > t) ? YRect(x: l, y: t, w: r - l, h: b - t) : nil
    }
    /// true if `o` lies entirely inside self (with tolerance)
    public func contains(_ o: YRect, tol: Double = 0.5) -> Bool {
        o.minX >= minX - tol && o.maxX <= maxX + tol && o.minY >= minY - tol && o.maxY <= maxY + tol
    }
    public func union(_ o: YRect) -> YRect {
        let l = min(minX, o.minX), r = max(maxX, o.maxX), t = min(minY, o.minY), b = max(maxY, o.maxY)
        return YRect(x: l, y: t, w: r - l, h: b - t)
    }
    /// max absolute difference of x, y, w, h
    public func maxDelta(_ o: YRect) -> Double { max(abs(x - o.x), abs(y - o.y), abs(w - o.w), abs(h - o.h)) }
    public func approx(_ o: YRect, tol: Double) -> Bool { maxDelta(o) <= tol }
    public func lerp(to o: YRect, t: Double) -> YRect {
        let u = min(1, max(0, t))
        return YRect(x: x + (o.x - x) * u, y: y + (o.y - y) * u, w: w + (o.w - w) * u, h: h + (o.h - h) * u)
    }
    public var description: String { String(format: "(%.1f,%.1f %.1fx%.1f)", x, y, w, h) }
}

public enum Motion {
    public static func easeInOutCubic(_ t: Double) -> Double {
        let x = min(1, max(0, t))
        return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
    }
}

public enum Coordinates {
    /// Cocoa (bottom-left origin of primary screen) -> CG/AX (top-left origin).
    public static func cocoaToCG(_ r: YRect, primaryHeight: Double) -> YRect {
        YRect(x: r.x, y: primaryHeight - r.maxY, w: r.w, h: r.h)
    }
}
