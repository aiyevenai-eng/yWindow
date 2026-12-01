// Bounded, read-only post-write stability wait (pure; I/O injected so it is unit-testable).
//
// Why: Phase 03.1 live run 20261127-220920 wrote TextEdit #4988 and the very next CG read
// (~166 ms after the write began) still showed h=634 while AX already said h=870. 634 ≈ the height
// the first AXSize write gets clamped to at the ORIGINAL origin (visible maxY 919 − y 284 = 635),
// i.e. CG had not yet caught up with the final size write. Verification was a single immediate read.
//
// Contract:
//  * Only READS are performed (the `read` closure). Nothing here ever writes.
//  * Polls every `intervalMs` up to `maxPolls` reads AND `timeoutMs` wall time (whichever comes first).
//  * "Settled" = AX and CG agree within `axCgTol` (existing post-verify tolerance, 2 pt) AND the frame
//    is unchanged (within `stableTol`) for `requiredStableReads` consecutive reads.
//  * Settled frame is then compared to the target within `targetTol` (existing 1 pt):
//      reached      -> success
//      positionOff  -> real failure
//      sizeClamped  -> real failure (app / system kept a different size); reported, never silently accepted
//  * Never settles -> notConverged (real failure, caller rolls back). Tolerances are NOT widened.
import Foundation

public struct FrameReading: Equatable, Sendable {
    public var ax: YRect?
    public var cg: YRect?
    public init(ax: YRect?, cg: YRect?) { self.ax = ax; self.cg = cg }
}

public struct StabilityParams: Equatable, Sendable {
    public var intervalMs: Int
    public var maxPolls: Int
    public var timeoutMs: Int
    public var requiredStableReads: Int
    public var axCgTol: Double
    public var stableTol: Double
    public var targetTol: Double
    public init(intervalMs: Int = 60, maxPolls: Int = 25, timeoutMs: Int = 1500, requiredStableReads: Int = 2,
                axCgTol: Double = 2, stableTol: Double = 0.5, targetTol: Double = 1) {
        self.intervalMs = intervalMs; self.maxPolls = maxPolls; self.timeoutMs = timeoutMs
        self.requiredStableReads = requiredStableReads; self.axCgTol = axCgTol; self.stableTol = stableTol; self.targetTol = targetTol
    }
    /// Hard upper bounds; anything larger is clamped down (the wait must stay bounded).
    public var bounded: StabilityParams {
        var p = self
        p.intervalMs = min(max(p.intervalMs, 10), 250)
        p.maxPolls = min(max(p.maxPolls, 1), 40)
        p.timeoutMs = min(max(p.timeoutMs, 50), 2000)
        p.requiredStableReads = min(max(p.requiredStableReads, 1), 5)
        return p
    }
    public static let `default` = StabilityParams()
}

public struct PollRecord: Equatable, Sendable, CustomStringConvertible {
    public var index: Int
    public var elapsedMs: Int
    public var reading: FrameReading
    public var agree: Bool
    public var description: String {
        "poll \(index) t+\(elapsedMs)ms AX \(reading.ax.map { "\($0)" } ?? "-") CG \(reading.cg.map { "\($0)" } ?? "-") \(agree ? "agree" : "MISMATCH")"
    }
}

public enum StabilityVerdict: Equatable, Sendable {
    case reached(YRect)                       // AX==CG, stable, == target
    case positionOff(YRect)                   // AX==CG, stable, origin differs from target
    case sizeClamped(YRect)                   // AX==CG, stable, origin ok, size differs from target
    case notConverged(lastAX: YRect?, lastCG: YRect?)   // never settled within bounds
    case unreadable                           // could not read AX and/or CG at all

    public var isSuccess: Bool { if case .reached = self { return true }; return false }
    public var kind: String {
        switch self {
        case .reached: "reached"; case .positionOff: "positionOff"; case .sizeClamped: "sizeClamped"
        case .notConverged: "notConverged"; case .unreadable: "unreadable"
        }
    }
    public var settledFrame: YRect? {
        switch self { case .reached(let r), .positionOff(let r), .sizeClamped(let r): r; default: nil }
    }
}

public struct StabilityResult: Equatable, Sendable {
    public var verdict: StabilityVerdict
    public var polls: [PollRecord]
    public var elapsedMs: Int
}

public enum StabilityWaiter {
    /// - read:    read-only probe of the window (AX frame, CG bounds). Never writes.
    /// - sleepMs: sleep hook (real: usleep; tests: advance a fake clock).
    /// - nowMs:   monotonic clock in ms.
    public static func wait(target: YRect, params p0: StabilityParams = .default,
                            read: () -> FrameReading, sleepMs: (Int) -> Void, nowMs: () -> Int,
                            log: (String) -> Void = { _ in }) -> StabilityResult {
        let p = p0.bounded
        let t0 = nowMs()
        var polls: [PollRecord] = []
        var streak = 0
        var prev: YRect? = nil
        var last = FrameReading(ax: nil, cg: nil)
        var settled: YRect? = nil
        var unreadableCount = 0
        for i in 0..<p.maxPolls {
            if i > 0 {
                if nowMs() - t0 + p.intervalMs > p.timeoutMs { break }
                sleepMs(p.intervalMs)
            }
            let r = read(); last = r
            let agree: Bool
            if let a = r.ax, let c = r.cg { agree = a.approx(c, tol: p.axCgTol) } else { agree = false; unreadableCount += 1 }
            let rec = PollRecord(index: i + 1, elapsedMs: nowMs() - t0, reading: r, agree: agree)
            polls.append(rec); log(rec.description)
            if agree, let c = r.cg {
                if let pv = prev, pv.approx(c, tol: p.stableTol) { streak += 1 } else { streak = 1 }
                prev = c
                if streak >= p.requiredStableReads { settled = c; break }
            } else { streak = 0; prev = nil }
            if nowMs() - t0 >= p.timeoutMs { break }
        }
        let el = nowMs() - t0
        guard let s = settled else {
            if unreadableCount == polls.count { return StabilityResult(verdict: .unreadable, polls: polls, elapsedMs: el) }
            return StabilityResult(verdict: .notConverged(lastAX: last.ax, lastCG: last.cg), polls: polls, elapsedMs: el)
        }
        let v: StabilityVerdict
        if abs(s.x - target.x) > p.targetTol || abs(s.y - target.y) > p.targetTol { v = .positionOff(s) }
        else if s.maxDelta(target) > p.targetTol { v = .sizeClamped(s) }
        else { v = .reached(s) }
        return StabilityResult(verdict: v, polls: polls, elapsedMs: el)
    }
}

public enum LayoutAcceptance {
    /// The column is in place (x, y, width) and the window is taller only by the vertical padding
    /// the slot subtracted from the screen. Some apps refuse that shorter height and keep the full
    /// visible height. That finished layout must stay; it is not a failed write.
    public static func heightFilledPadding(settled: YRect, target: YRect, verticalPadding: Double, tol: Double = 2) -> Bool {
        guard verticalPadding >= 0, verticalPadding.isFinite, tol >= 0, tol.isFinite else { return false }
        guard abs(settled.x - target.x) <= tol, abs(settled.y - target.y) <= tol, abs(settled.w - target.w) <= tol else { return false }
        let extra = settled.h - target.h
        return extra >= -tol && extra <= verticalPadding + tol
    }
}
