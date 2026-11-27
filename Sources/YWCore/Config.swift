import Foundation

public struct YWInsets: Codable, Equatable, Sendable {
    public var top: Double, left: Double, bottom: Double, right: Double
    public init(top: Double, left: Double, bottom: Double, right: Double) { self.top = top; self.left = left; self.bottom = bottom; self.right = right }
    public static func all(_ v: Double) -> YWInsets { YWInsets(top: v, left: v, bottom: v, right: v) }
    public static let zero = YWInsets.all(0)
}

/// config/ywindow.json — every field optional; missing fields use defaults.
public struct YWConfig: Codable, Equatable, Sendable {
    public var stripInset: Double?            // fixed left protection width (pt); overrides measurement
    public var stripInsetFallback: Double?    // used only when the strip cannot be measured (default 190)
    public var stripMargin: Double?           // added to the measured strip right edge (default 8)
    public var useAXWindowIDs: Bool?          // undocumented-attribute enhancement (default true)
    public var gap: Double?                   // gap between windows (default 8)
    public var padding: Double?               // outer padding on all sides (default 8)
    public var minWindowWidth: Double?        // refuse layouts producing narrower slots (default 200)
    public var minWindowHeight: Double?       // (default 150)
    public var excludedBundleIDs: [String]?   // never touched
    public init() {}

    public static func load(path: String) throws -> YWConfig {
        try JSONDecoder().decode(YWConfig.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
    }
    public var resolvedFallback: Double { stripInsetFallback ?? 190 }
    public var resolvedMargin: Double { stripMargin ?? 8 }
    public var resolvedUseAXWindowIDs: Bool { useAXWindowIDs ?? true }
    public var resolvedExcluded: Set<String> { Set(excludedBundleIDs ?? []) }
    public func layoutParams(stripInset: Double) -> LayoutParams {
        LayoutParams(gap: gap ?? 8, padding: .all(padding ?? 8), stripInset: stripInset,
                     minWindowWidth: minWindowWidth ?? 200, minWindowHeight: minWindowHeight ?? 150)
    }
}
