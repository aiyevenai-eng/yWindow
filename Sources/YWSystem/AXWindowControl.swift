// YWSystem — THE ONLY place in yWindow that calls AXUIElementSetAttributeValue.
// Writes are impossible unless AXWriteGate.enabled was set by the CLI for `--apply --confirm`.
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

    /// Sets the frame and returns the frame actually read back.
    public static func setFrame(_ el: AXUIElement, to r: YRect) throws -> YRect {
        guard AXWriteGate.enabled else { throw AXControlError.gateClosed }
        guard AXIsProcessTrusted() else { throw AXControlError.notTrusted }
        try setSize(el, r)
        try setPosition(el, r)
        try setSize(el, r)
        guard let f = axReadFrame(el) else { throw AXControlError.readBackFailed }
        return f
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
