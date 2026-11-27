// Pure write-eligibility decision ("five write conditions").
import Foundation

public struct WindowFacts: Codable, Equatable, Sendable {
    public var cgID: UInt32?
    public var pid: Int32
    public var app: String
    public var bundleID: String?
    public var title: String?
    public var cgBounds: YRect?
    public var axFrame: YRect?
    public var layer: Int
    public var onScreen: Bool
    public var onMouseScreen: Bool
    public var hiddenApp: Bool
    public var cgRuleA: Bool            // bounds == a WindowManager thumbnail
    public var cgRuleB: Bool            // entirely inside the measured left strip
    public var inAXWindowIDs: Bool?     // nil = enhancement unavailable/disabled
    public var axMatchCount: Int        // unique-identity count (pid + bounds ±2pt, both directions)
    public var subrole: String?
    public var minimized: Bool?
    public var fullScreen: Bool?
    public var positionSettable: Bool?
    public var sizeSettable: Bool?
    public var excluded: Bool
    public var zIndex: Int?
    public init(cgID: UInt32?, pid: Int32, app: String, bundleID: String? = nil, title: String? = nil, cgBounds: YRect? = nil, axFrame: YRect? = nil,
                layer: Int = 0, onScreen: Bool = true, onMouseScreen: Bool = true, hiddenApp: Bool = false, cgRuleA: Bool = false, cgRuleB: Bool = false,
                inAXWindowIDs: Bool? = nil, axMatchCount: Int = 1, subrole: String? = "AXStandardWindow", minimized: Bool? = false, fullScreen: Bool? = false,
                positionSettable: Bool? = true, sizeSettable: Bool? = true, excluded: Bool = false, zIndex: Int? = nil) {
        self.cgID = cgID; self.pid = pid; self.app = app; self.bundleID = bundleID; self.title = title; self.cgBounds = cgBounds; self.axFrame = axFrame
        self.layer = layer; self.onScreen = onScreen; self.onMouseScreen = onMouseScreen; self.hiddenApp = hiddenApp; self.cgRuleA = cgRuleA; self.cgRuleB = cgRuleB
        self.inAXWindowIDs = inAXWindowIDs; self.axMatchCount = axMatchCount; self.subrole = subrole; self.minimized = minimized; self.fullScreen = fullScreen
        self.positionSettable = positionSettable; self.sizeSettable = sizeSettable; self.excluded = excluded; self.zIndex = zIndex
    }
    /// ACTIVE in the Phase 02 sense (public CG signals only).
    public var isActiveByCG: Bool { layer == 0 && onScreen && onMouseScreen && !hiddenApp && !cgRuleA && !cgRuleB }
}

public enum Decision: Equatable, Sendable {
    case eligible
    case skip(String)
    public var isEligible: Bool { self == .eligible }
}

public enum Eligibility {
    /// AXWindowsIDs can only ADD a reason to skip; it can never make a window eligible on its own.
    public static func decide(_ f: WindowFacts) -> Decision {
        // C1: ACTIVE by public CG signals
        if f.layer != 0 { return .skip("C1: layer \(f.layer) != 0") }
        if !f.onScreen { return .skip("C1: not on screen") }
        if f.hiddenApp { return .skip("C1: app hidden") }
        if !f.onMouseScreen { return .skip("C1: not on the mouse screen") }
        if f.cgRuleA || f.cgRuleB { return .skip("C1: staged (rule \(f.cgRuleA ? "A" : "")\(f.cgRuleB ? "B" : ""))") }
        // C2: unique identity
        if f.axMatchCount == 0 { return .skip("C2: no AX window matches (pid+bounds ±2pt)") }
        if f.axMatchCount > 1 { return .skip("C2: ambiguous identity (\(f.axMatchCount) candidates)") }
        // C3: undocumented enhancement as an extra veto
        if f.inAXWindowIDs == true { return .skip("C3: listed in WindowManager AXWindowsIDs (staged)") }
        // C4: window properties
        if f.subrole != "AXStandardWindow" { return .skip("C4: subrole \(f.subrole ?? "nil") is not AXStandardWindow") }
        if f.minimized != false { return .skip("C4: minimized or unknown") }
        if f.fullScreen == true { return .skip("C4: full screen") }
        if f.positionSettable != true || f.sizeSettable != true { return .skip("C4: AXPosition/AXSize not settable") }
        // C5: user exclusion list
        if f.excluded { return .skip("C5: excluded bundle id \(f.bundleID ?? "?")") }
        return .eligible
    }
}
