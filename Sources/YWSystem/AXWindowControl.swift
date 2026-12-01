// YWSystem — THE ONLY place in yWindow that calls AXUIElementSetAttributeValue.
// Writes are impossible unless AXWriteGate.enabled was set for this call.
// The CLI sets it only together with `--apply --confirm`. The app sets it only for the duration of a confirmed single-window apply or undo.
// No AXRaise / AXPerformAction / NSRunningApplication.activate anywhere: windows are never activated or raised.
// Order size -> position -> size follows the approach described in Rectangle (MIT); own implementation.
import ApplicationServices
import CoreGraphics
import Foundation
import YWCore

@MainActor
public enum AXWriteGate {
    public static var enabled = false
}

public enum AXControlError: Error, CustomStringConvertible {
    case gateClosed, notTrusted, valueCreation(String), setFailed(String, Int32), readBackFailed
    public var description: String {
        switch self {
        case .gateClosed: "AX write gate closed (dry-run)"
        case .notTrusted: "process not trusted for Accessibility"
        case .valueCreation(let a): "could not create AXValue for \(a)"
        case .setFailed(let a, let e): "AXUIElementSetAttributeValue(\(a)) failed, AXError \(e)"
        case .readBackFailed: "could not read frame back"
        }
    }
}

@MainActor
public enum AXWindowControl {
    public static func readFrame(_ el: AXUIElement) -> YRect? { axReadFrame(el) }

    /// Read-only. Nil when the window does not publish a minimum size.
    public static func readMinSize(_ el: AXUIElement) -> (w: Double, h: Double)? {
        guard let raw = axValue(el, "AXMinSize"), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        guard AXValueGetValue(raw as! AXValue, .cgSize, &size), size.width > 1, size.height > 1 else { return nil }
        return (Double(size.width), Double(size.height))
    }

    public enum Animation {
        public static let duration: Double = 0.34
        public static let stagger: Double = 0.04
        public static let frameMs: UInt32 = 16
    }

    /// Sets the frame and returns the frame actually read back. Interpolates with ease-in-out.
    public static func setFrame(_ el: AXUIElement, to r: YRect) throws -> YRect {
        let from = axReadFrame(el) ?? r
        return try animate([(element: el, from: from, to: r)], stagger: 0)[0]
    }

    /// Move several windows together. Left-to-right stagger; time-based so a slow tick still finishes on time.
    public static func animate(_ steps: [(element: AXUIElement, from: YRect, to: YRect)], duration: Double = Animation.duration, stagger: Double = Animation.stagger) throws -> [YRect] {
        guard AXWriteGate.enabled else { throw AXControlError.gateClosed }
        guard AXIsProcessTrusted() else { throw AXControlError.notTrusted }
        guard !steps.isEmpty else { return [] }
        let start = DispatchTime.now().uptimeNanoseconds
        func elapsed() -> Double { Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000 }
        let delays = steps.indices.map { Double($0) * stagger }
        let total = duration + (delays.last ?? 0)
        while elapsed() < total {
            let t = elapsed()
            for (i, step) in steps.enumerated() {
                if step.from.approx(step.to, tol: 2) { continue }
                let local = min(1, max(0, (t - delays[i]) / duration))
                let frame = step.from.lerp(to: step.to, t: Motion.easeInOutCubic(local))
                try setSize(step.element, frame)
                try setPosition(step.element, frame)
            }
            usleep(Animation.frameMs * 1000)
        }
        var out: [YRect] = []
        out.reserveCapacity(steps.count)
        for step in steps {
            try setSize(step.element, step.to)
            try setPosition(step.element, step.to)
            try setSize(step.element, step.to)
            guard let f = axReadFrame(step.element) else { throw AXControlError.readBackFailed }
            out.append(f)
        }
        return out
    }

    private static func setSize(_ el: AXUIElement, _ r: YRect) throws {
        var s = CGSize(width: r.w, height: r.h)
        guard let v = AXValueCreate(.cgSize, &s) else { throw AXControlError.valueCreation("AXSize") }
        let e = AXUIElementSetAttributeValue(el, "AXSize" as CFString, v)
        guard e == .success else { throw AXControlError.setFailed("AXSize", e.rawValue) }
    }
    private static func setPosition(_ el: AXUIElement, _ r: YRect) throws {
        var p = CGPoint(x: r.x, y: r.y)
        guard let v = AXValueCreate(.cgPoint, &p) else { throw AXControlError.valueCreation("AXPosition") }
        let e = AXUIElementSetAttributeValue(el, "AXPosition" as CFString, v)
        guard e == .success else { throw AXControlError.setFailed("AXPosition", e.rawValue) }
    }
}
