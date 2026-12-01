// Planning (read-only), applying (gated writes), rollback and undo.
import ApplicationServices
import Foundation
import YWCore

public struct PlanItem {
    public let window: LiveWindow
    public let original: YRect      // AX frame at planning time
    public let target: YRect
}

public struct Plan {
    public var command: String
    public var kind: LayoutKind
    public var snapshot: Snapshot
    public var options: SnapshotOptions
    public var params: LayoutParams?
    public var usable: YRect?
    public var items: [PlanItem] = []
    public var errors: [String] = []
    public var notes: [String] = []
}

@MainActor
public enum Planner {
    /// ACTIVE (by CG) windows on the mouse screen, front-to-back, split into eligible / skipped.
    public static func activeCandidates(_ s: Snapshot) -> (eligible: [LiveWindow], skipped: [LiveWindow]) {
        let act = s.windows.filter { $0.facts.isActiveByCG }.sorted { ($0.facts.zIndex ?? 0) < ($1.facts.zIndex ?? 0) }
        return (act.filter { $0.decision.isEligible }, act.filter { !$0.decision.isEligible })
    }

    public static func plan(_ kind: LayoutKind, command: String, snapshot s: Snapshot, options o: SnapshotOptions, cgIDs: [UInt32]?) -> Plan {
        var p = Plan(command: command, kind: kind, snapshot: s, options: o)
        guard s.axTrusted else { p.errors.append("Accessibility not trusted for this process"); return p }
        guard let ms = s.mouseScreen else { p.errors.append("mouse screen not found"); return p }
        guard let inset = s.stripInset else { p.errors.append("strip inset unresolved"); return p }
        let params = o.config.layoutParams(stripInset: inset.value)
        p.params = params
        var slots: [YRect]
        do {
            p.usable = try LayoutEngine.usableArea(screen: ms.frame, visible: ms.visible, params: params)
            slots = try LayoutEngine.layout(kind, screen: ms.frame, visible: ms.visible, params: params)
        } catch { p.errors.append("layout: \(error)"); return p }

        let (elig, skipped) = activeCandidates(s)
        if !skipped.isEmpty { p.notes.append("\(skipped.count) ACTIVE window(s) on this screen are not eligible and will NOT be touched") }
        var chosen: [LiveWindow] = []
        if let ids = cgIDs {
            for id in ids {
                guard let w = s.window(cgID: id) else { p.errors.append("cg id \(id) not found on screen"); continue }
                guard w.decision.isEligible else { p.errors.append("cg id \(id) not eligible: \(reason(w))"); continue }
                chosen.append(w)
            }
            if Set(ids).count != ids.count { p.errors.append("duplicate cg ids") }
        } else if kind.windowCount == 1 {
            if let f = elig.first { chosen = [f]; p.notes.append("no --cg-id given: picked the frontmost eligible window (\(f.facts.cgID ?? 0)); --apply requires an explicit --cg-id") }
        } else {
            if elig.count == kind.windowCount { chosen = elig }
            else { p.errors.append("\(kind.rawValue) needs exactly \(kind.windowCount) eligible ACTIVE windows, found \(elig.count); pass --cg-ids to choose") }
        }
        guard p.errors.isEmpty else { return p }
        guard chosen.count == kind.windowCount else { p.errors.append("need \(kind.windowCount) window(s), have \(chosen.count)"); return p }
        // keep spatial order: leftmost window gets leftmost slot
        chosen.sort { ($0.facts.axFrame?.minX ?? 0) < ($1.facts.axFrame?.minX ?? 0) }
        if kind == .split2 || kind == .split3, let area = p.usable {
            let floor = params.minWindowWidth
            let mins = chosen.map { w -> Double in
                guard let el = w.element, let m = AXWindowControl.readMinSize(el) else { return floor }
                return max(floor, m.w)
            }
            let tooNarrow = zip(mins, slots).contains { $0.0 > $0.1.w + 2 }
            if tooNarrow {
                guard let fitted = LayoutEngine.fittedColumns(area, minimums: mins, gap: params.gap, floor: floor) else {
                    let names = chosen.map(\.facts.app).joined(separator: "、")
                    p.errors.append("\(names) 的最小宽度加起来超过了这块屏幕，排不成 \(kind.windowCount) 列。")
                    return p
                }
                slots = fitted
            }
        }
        let floors = chosen.map { w -> Double in
            let reported = w.element.flatMap { AXWindowControl.readMinSize($0)?.h }
            return LayoutEngine.heightFloor(reportedMin: reported, current: w.facts.axFrame?.h ?? 0, visibleHeight: ms.visible.h)
        }
        guard let aligned = LayoutEngine.alignRows(slots, minimums: floors, band: ms.visible) else {
            let names = chosen.map(\.facts.app).joined(separator: "、")
            p.errors.append("\(names) 的高度放不进同一排。加高会超出这块屏幕，或挡住另一排，所以没有排列。")
            return p
        }
        slots = aligned
        for (w, t) in zip(chosen, slots) {
            guard let orig = w.facts.axFrame, w.element != nil else { p.errors.append("window \(w.facts.cgID ?? 0) has no AX frame/element"); continue }
            for v in Verifier.checkTarget(t, usable: p.usable!, screen: ms.frame, stripInset: inset.value, verticalBand: ms.visible) { p.errors.append("target check: \(v)") }
            p.items.append(PlanItem(window: w, original: orig, target: t))
        }
        if !Verifier.overlapping(p.items.map { $0.target }).isEmpty { p.errors.append("planned targets overlap") }
        return p
    }

    public static func reason(_ w: LiveWindow) -> String {
        if case .skip(let r) = w.decision { return r }
        return "eligible"
    }
}

public struct ApplyResult {
    public var record: UndoRecord
    public var recordURL: URL?
    public var succeeded: Bool
}

@MainActor
public enum Executor {
    static func iso() -> String { let f = ISO8601DateFormatter(); f.timeZone = .current; return f.string(from: Date()) }

    /// Stability-wait parameters used after every real write / rollback / undo (bounded: ≤1.5 s, ≤25 reads).
    public static var stability = StabilityParams.default

    /// READ-ONLY: CG bounds of one window by id (includes off-screen windows so a vanished window reads as nil, not stale).
    static func cgBounds(_ id: UInt32) -> YRect? {
        guard let arr = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(id)) as? [[String: Any]],
              let d = arr.first, let bd = d["kCGWindowBounds"] as? NSDictionary,
              let r = CGRect(dictionaryRepresentation: bd) else { return nil }
        return YRect(x: Double(r.origin.x), y: Double(r.origin.y), w: Double(r.size.width), h: Double(r.size.height))
    }

    /// Bounded read-only poll of AX + CG until they agree and are stable, then compare with `target`.
    /// Every poll is logged. Never writes.
    static func settle(_ el: AXUIElement, cgID: UInt32?, target: YRect, label: String, log: (String) -> Void) -> StabilityResult {
        let start = DispatchTime.now().uptimeNanoseconds
        let r = StabilityWaiter.wait(target: target, params: stability,
            read: { FrameReading(ax: AXWindowControl.readFrame(el), cg: cgID.flatMap { cgBounds($0) }) },
            sleepMs: { usleep(useconds_t($0 * 1000)) },
            nowMs: { Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000) },
            log: { log("\(label) \($0)") })
        log("\(label) stability: \(r.verdict.kind) after \(r.polls.count) read(s), \(r.elapsedMs) ms")
        return r
    }

    /// Apply a plan. Requires AXWriteGate.enabled (set only by `--apply --confirm`).
    public static func apply(_ plan: Plan, store: UndoStore) -> ApplyResult {
        var rec = UndoRecord(id: UndoRecord.newID(), createdAt: iso(), command: plan.command, displayID: plan.snapshot.mouseScreen?.displayID,
                             stripInset: plan.snapshot.stripInset, params: plan.params,
                             entries: plan.items.map { UndoEntry(pid: $0.window.facts.pid, bundleID: $0.window.facts.bundleID, app: $0.window.facts.app,
                                                                 title: $0.window.facts.title, cgWindowID: $0.window.facts.cgID,
                                                                 original: $0.original, target: $0.target) })
        rec.preSummary = plan.snapshot.summary
        func log(_ s: String) { rec.log.append("\(iso()) \(s)"); print("  · \(s)") }
        guard plan.errors.isEmpty, !plan.items.isEmpty else {
            rec.outcome = "not applied (plan has errors)"; return ApplyResult(record: rec, recordURL: nil, succeeded: false)
        }
        guard AXWriteGate.enabled, AXIsProcessTrusted() else {
            rec.outcome = "not applied (write gate closed or not trusted)"; return ApplyResult(record: rec, recordURL: nil, succeeded: false)
        }
        // 1. persist original frames BEFORE any write
        var url: URL
        do { url = try store.save(rec); log("original frames persisted to \(url.path)") }
        catch { rec.outcome = "not applied (could not persist undo record: \(error))"; return ApplyResult(record: rec, recordURL: nil, succeeded: false) }
        func persist() { if let u = try? store.save(rec) { url = u } else { print("  ! WARNING: could not update undo record on disk") } }

        // 2. re-capture and guard against group switch / changed state
        let s2 = SnapshotTaker.capture(plan.options)
        var guardErrs = Verifier.compare(before: plan.snapshot.summary, after: s2.summary, expectedChanged: [], checkOrder: true).map { "\($0)" }
        if let a = plan.snapshot.stripInset?.value, let b = s2.stripInset?.value, abs(a - b) > 2 { guardErrs.append("strip inset changed \(a) -> \(b)") }
        var live: [AXUIElement] = []
        for it in plan.items {
            guard let id = it.window.facts.cgID, let w2 = s2.window(cgID: id) else { guardErrs.append("window \(it.window.facts.cgID ?? 0) gone"); continue }
            guard w2.decision.isEligible else { guardErrs.append("window \(id) no longer eligible: \(Planner.reason(w2))"); continue }
            guard let f2 = w2.facts.axFrame, f2.approx(it.original, tol: 1), let el = w2.element else { guardErrs.append("window \(id) frame changed or element missing"); continue }
            live.append(el)
        }
        if !guardErrs.isEmpty {
            guardErrs.forEach { log("pre-write guard failed: \($0)") }
            rec.outcome = "aborted before writing (pre-write guard)"; persist()
            return ApplyResult(record: rec, recordURL: url, succeeded: false)
        }

        // 3. slide every window toward its slot together, then settle one by one (refit may restage remaining columns).
        var failure: String? = nil
        var targets = plan.items.map(\.target)
        var floors = [Double](repeating: plan.params?.minWindowWidth ?? 200, count: plan.items.count)
        do {
            let steps = zip(live, plan.items).map { (element: $0.0, from: $0.1.original, to: $0.1.target) }
            let frames = try AXWindowControl.animate(steps)
            for i in frames.indices {
                rec.entries[i].actual = frames[i]
                rec.entries[i].status = .written
                log("animated \(plan.items[i].window.facts.app) #\(plan.items[i].window.facts.cgID ?? 0): target \(targets[i]) AX read-back \(frames[i])")
            }
            persist()
        } catch {
            for i in rec.entries.indices where rec.entries[i].status == .pending {
                rec.entries[i].status = .writeFailed
                rec.entries[i].note = "\(error)"
            }
            failure = "write failed: \(error)"
            log("STOP: \(failure!)")
        }
        for (i, it) in plan.items.enumerated() where failure == nil {
            do {
                var didRefit = false
                // Bounded read-only stability wait: judge only once AX and CG agree and are stable.
                var st = settle(live[i], cgID: it.window.facts.cgID, target: targets[i], label: "post-write #\(it.window.facts.cgID ?? 0)", log: log)
                if case .sizeClamped(let clamped) = st.verdict,
                   clamped.w > targets[i].w + 2,
                   abs(clamped.h - targets[i].h) <= 2,
                   let area = plan.usable, let gap = plan.params?.gap,
                   plan.kind == .split2 || plan.kind == .split3 {
                    floors[i] = clamped.w
                    if let fitted = LayoutEngine.fittedColumns(area, minimums: floors, gap: gap, floor: plan.params?.minWindowWidth ?? 200) {
                        targets = fitted
                        didRefit = true
                        for j in i..<plan.items.count { rec.entries[j].target = targets[j] }
                        log("refit columns: #\(it.window.facts.cgID ?? 0) stays \(Int(clamped.w.rounded())) pt wide")
                        var rest: [(element: AXUIElement, from: YRect, to: YRect)] = []
                        for j in i..<plan.items.count {
                            let from = AXWindowControl.readFrame(live[j]) ?? (j == i ? clamped : plan.items[j].original)
                            rest.append((live[j], from, targets[j]))
                        }
                        let restFrames = try AXWindowControl.animate(rest)
                        for (k, frame) in restFrames.enumerated() {
                            rec.entries[i + k].actual = frame
                            rec.entries[i + k].status = .written
                        }
                        log("rewrote after refit from #\(it.window.facts.cgID ?? 0)")
                        st = settle(live[i], cgID: it.window.facts.cgID, target: targets[i], label: "refit #\(it.window.facts.cgID ?? 0)", log: log)
                    } else {
                        let parts = plan.items.enumerated().map { idx, item in
                            "\(item.window.facts.app) \(Int(floors[idx].rounded()))"
                        }.joined(separator: "、")
                        failure = "\(parts) 的最小宽度加起来超过这块屏幕（可用 \(Int(area.w.rounded())) pt），排不成 \(plan.kind.windowCount) 列。窗口已恢复原位。"
                        rec.entries[i].note = failure
                        log("refit refused: \(failure!)")
                    }
                }
                var verdict = st.verdict
                if didRefit, case .sizeClamped(let settled) = verdict,
                   abs(settled.x - targets[i].x) <= 2, abs(settled.y - targets[i].y) <= 2, abs(settled.h - targets[i].h) <= 2,
                   settled.w <= targets[i].w + 2 {
                    verdict = .reached(settled)
                }
                if case .sizeClamped(let settled) = verdict,
                   let pad = plan.params?.padding,
                   LayoutAcceptance.heightFilledPadding(settled: settled, target: targets[i], verticalPadding: pad.top + pad.bottom) {
                    verdict = .reached(settled)
                    targets[i] = settled
                    rec.entries[i].target = settled
                    log("kept layout: #\(it.window.facts.cgID ?? 0) stayed in its column, height \(Int(settled.h.rounded())) fills the screen padding")
                }
                if let sf = verdict.settledFrame { rec.entries[i].actual = sf }
                if failure == nil { switch verdict {
                case .reached: break
                case .positionOff(let r): failure = "positionOff: settled at \(r), target \(targets[i])"
                case .sizeClamped(let r):
                    // A size the app will not accept, other than a padding-sized height fill, is a real miss.
                    rec.entries[i].note = "sizeClamped: settled \(r) vs target \(targets[i])"
                    failure = "sizeClamped: window \(it.window.facts.cgID ?? 0) settled at \(r) (AX==CG) but target is \(targets[i])"
                case .notConverged(let a, let c):
                    failure = "axCgNotConverged: window \(it.window.facts.cgID ?? 0) AX \(a.map { "\($0)" } ?? "-") vs CG \(c.map { "\($0)" } ?? "-") after \(st.polls.count) reads / \(st.elapsedMs) ms"
                case .unreadable: failure = "unreadable: window \(it.window.facts.cgID ?? 0) could not be read back"
                } }
                persist()
            } catch {
                rec.entries[i].status = .writeFailed; rec.entries[i].note = "\(error)"
                failure = "write failed: \(error)"
            }
            if let f = failure { log("STOP: \(f)"); break }
            // Transaction guard between windows: before writing the next target, nothing else may have changed
            // (strip, staged set, groups, active set, non-target windows, not-yet-written targets).
            if i < plan.items.count - 1 {
                let sMid = SnapshotTaker.capture(plan.options)
                let written = Set(plan.items.compactMap { $0.window.facts.cgID })
                let mv = Verifier.compare(before: plan.snapshot.summary, after: sMid.summary, expectedChanged: written, ignoreStagedThumbnailJitter: true)
                if !mv.isEmpty { failure = "mid-transaction guard: " + mv.map { "\($0)" }.joined(separator: "; "); log("STOP: \(failure!)"); break }
                log("mid-transaction guard passed after #\(it.window.facts.cgID ?? 0)")
            }
        }
        if failure == nil {
            let actuals = rec.entries.compactMap { $0.actual }
            if !Verifier.overlapping(actuals).isEmpty { failure = "written frames overlap"; log("STOP: \(failure!)") }
        }
        // 4. post-verify
        if failure == nil {
            let s3 = SnapshotTaker.capture(plan.options)
            rec.postSummary = s3.summary
            var v = Verifier.compare(before: plan.snapshot.summary, after: s3.summary, expectedChanged: Set(plan.items.compactMap { $0.window.facts.cgID }), ignoreStagedThumbnailJitter: true)
            for e in rec.entries { if let id = e.cgWindowID, let a = e.actual, let cgB = s3.summary.windowBounds["\(id)"], !cgB.approx(a, tol: 2) { v.append(Violation("axCgMismatch", "window \(id) AX \(a) vs CG \(cgB)")) } }
            if !v.isEmpty { failure = "post-verify: " + v.map { "\($0)" }.joined(separator: "; "); log("STOP: \(failure!)") }
        }
        if let f = failure {
            rollback(&rec, elements: live)
            var ok = rec.entries.allSatisfy { $0.status == .rolledBack || $0.status == .pending }
            // Rollback completeness: whole observable state must match the pre-write snapshot again.
            let s4 = SnapshotTaker.capture(plan.options)
            rec.postRollbackSummary = s4.summary
            let residue = Verifier.rollbackResidue(pre: plan.snapshot.summary, post: s4.summary)
            if residue.isEmpty { log("post-rollback check: state matches pre-write snapshot (strip, staged, groups, all window bounds)") }
            else { ok = false; residue.forEach { log("post-rollback residue: \($0)") } }
            rec.outcome = ok ? "rolled back (\(f))" : "ROLLBACK INCOMPLETE (\(f)) — see entries / post-rollback residue"
            persist()
            return ApplyResult(record: rec, recordURL: url, succeeded: false)
        }
        rec.outcome = "applied"; log("post-verify passed")
        persist()
        return ApplyResult(record: rec, recordURL: url, succeeded: true)
    }

    /// Restore every entry whose window may have been changed (written / writeFailed).
    static func rollback(_ rec: inout UndoRecord, elements: [AXUIElement]) {
        func log(_ r: inout UndoRecord, _ s: String) { r.log.append("\(iso()) \(s)"); print("  · \(s)") }
        // Reverse order: undo the most recent write first (transactional rollback).
        for i in RollbackOrder.indices(rec.entries.map { $0.status }) {
            let el = elements[i]
            let e = rec.entries[i]
            if e.status == .writeFailed, let cur = AXWindowControl.readFrame(el), cur.approx(e.original, tol: 1) {
                rec.entries[i].status = .rolledBack; rec.entries[i].note = (e.note ?? "") + "; unchanged"; continue
            }
            do {
                let a = try AXWindowControl.setFrame(el, to: e.original)
                log(&rec, "rollback write #\(e.cgWindowID ?? 0): AX read-back (immediate) \(a)")
                let st = settle(el, cgID: e.cgWindowID, target: e.original, label: "rollback #\(e.cgWindowID ?? 0)", log: { log(&rec, $0) })
                if case .reached(let r) = st.verdict { rec.entries[i].status = .rolledBack; log(&rec, "rolled back #\(e.cgWindowID ?? 0) to \(r) (AX==CG, stable)") }
                else { rec.entries[i].status = .rollbackFailed; rec.entries[i].note = "rollback \(st.verdict.kind): last \(st.polls.last.map { "\($0)" } ?? "-"), expected \(e.original)"; log(&rec, "ROLLBACK MISMATCH #\(e.cgWindowID ?? 0): \(st.verdict.kind) vs \(e.original)") }
            } catch {
                rec.entries[i].status = .rollbackFailed; rec.entries[i].note = "rollback error: \(error)"; log(&rec, "ROLLBACK FAILED #\(e.cgWindowID ?? 0): \(error)")
            }
        }
    }

    public struct UndoPreview {
        public var index: Int
        public var match: UndoMatch
        public var window: LiveWindow?
    }

    public static func undoPreview(_ rec: UndoRecord, snapshot s: Snapshot) -> [UndoPreview] {
        let facts = s.windows.map { $0.facts }
        return rec.entries.indices.compactMap { i in
            let e = rec.entries[i]
            guard [.written, .rollbackFailed, .restoreFailed].contains(e.status) else { return nil }
            let m = UndoMatcher.match(e, candidates: facts)
            if case .matched(let idx) = m { return UndoPreview(index: i, match: m, window: s.windows[idx]) }
            return UndoPreview(index: i, match: m, window: nil)
        }
    }

    /// Guarded undo. Only windows that still match by pid + CG id + frame (+ title) and are not staged are restored.
    public static func undo(_ recIn: UndoRecord, store: UndoStore, options: SnapshotOptions) -> UndoRecord {
        var rec = recIn
        func log(_ s: String) { rec.log.append("\(iso()) undo: \(s)"); print("  · \(s)") }
        guard AXWriteGate.enabled, AXIsProcessTrusted() else { log("not applied (write gate closed or not trusted)"); return rec }
        let s = SnapshotTaker.capture(options)
        let pv = undoPreview(rec, snapshot: s)
        if pv.isEmpty { log("nothing to restore") }
        for p in pv.reversed() {
            let e = rec.entries[p.index]
            guard case .matched = p.match, let w = p.window, let el = w.element else {
                rec.entries[p.index].status = .restoreSkipped
                rec.entries[p.index].note = "not restored: \(p.match)"
                log("SKIPPED #\(e.cgWindowID ?? 0) \(e.app): \(p.match)")
                continue
            }
            do {
                let a0 = try AXWindowControl.setFrame(el, to: e.original)
                log("restore write #\(e.cgWindowID ?? 0): AX read-back (immediate) \(a0)")
                let st = settle(el, cgID: e.cgWindowID, target: e.original, label: "restore #\(e.cgWindowID ?? 0)", log: log)
                let a = st.verdict.settledFrame ?? a0
                rec.entries[p.index].actual = a
                if case .reached = st.verdict { rec.entries[p.index].status = .restored; log("restored #\(e.cgWindowID ?? 0) \(e.app) to \(a) (AX==CG, stable, Δ=\(String(format: "%.2f", a.maxDelta(e.original)))pt)") }
                else { rec.entries[p.index].status = .restoreFailed; rec.entries[p.index].note = "restore \(st.verdict.kind): \(st.polls.last.map { "\($0)" } ?? "-"), expected \(e.original)"; log("RESTORE MISMATCH #\(e.cgWindowID ?? 0): \(st.verdict.kind) vs \(e.original)") }
            } catch {
                rec.entries[p.index].status = .restoreFailed; rec.entries[p.index].note = "\(error)"; log("RESTORE FAILED #\(e.cgWindowID ?? 0): \(error)")
            }
            _ = try? store.save(rec)
        }
        let all = rec.entries.allSatisfy { [.restored, .pending, .rolledBack].contains($0.status) }
        rec.outcome = all ? "restored" : "RESTORE INCOMPLETE — see entries (not claimed as restored)"
        if (try? store.save(rec)) == nil { print("  ! WARNING: could not save undo record") }
        return rec
    }
}
