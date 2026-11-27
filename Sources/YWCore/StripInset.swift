import Foundation

public struct StripInsetResolution: Codable, Equatable, Sendable {
    public var value: Double
    public var source: String
    public var measuredRightEdge: Double?
    public init(value: Double, source: String, measuredRightEdge: Double?) { self.value = value; self.source = source; self.measuredRightEdge = measuredRightEdge }
}

public enum StripInsetResolver {
    /// Precedence: CLI > config fixed value > Stage Manager off (0) > measured edge + margin > fallback.
    /// With AutoHide on (strip not visible), the conservative fallback is used.
    /// measuredRightEdge is relative to screen.minX.
    public static func resolve(cli: Double?, configFixed: Double?, stageManagerEnabled: Bool, stripAutoHide: Bool,
                               measuredRightEdge: Double?, margin: Double, fallback: Double) -> StripInsetResolution {
        if let cli { return .init(value: max(0, cli), source: "cli --strip-inset", measuredRightEdge: measuredRightEdge) }
        if let configFixed { return .init(value: max(0, configFixed), source: "config stripInset", measuredRightEdge: measuredRightEdge) }
        if !stageManagerEnabled { return .init(value: 0, source: "Stage Manager disabled", measuredRightEdge: measuredRightEdge) }
        if stripAutoHide { return .init(value: fallback, source: "fallback (strip auto-hidden)", measuredRightEdge: measuredRightEdge) }
        if let m = measuredRightEdge, m > 0 { return .init(value: m + margin, source: "measured + margin(\(Int(margin)))", measuredRightEdge: m) }
        return .init(value: fallback, source: "fallback (strip not measurable)", measuredRightEdge: nil)
    }
}
