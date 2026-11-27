// Phase 03 subcommands: move-test, split2, undo, verify. Default = dry-run (no writes).
import AppKit
import ApplicationServices
import Foundation
import YWCore
import YWSystem

@MainActor
enum Phase03CLI {
    static func run(_ args: [String]) -> Int32 {
        func val(_ n: String) -> String? { args.firstIndex(of: n).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
        let apply = args.contains("--apply"), confirm = args.contains("--confirm")
        if apply && !confirm { print("REFUSED: --apply requires --confirm. Nothing was changed."); return 2 }
        if args.contains("--dry-run") && apply { print("REFUSED: --dry-run and --apply are mutually exclusive."); return 2 }

        let cfgPath = val("--config") ?? (FileManager.default.fileExists(atPath: "config/ywindow.json") ? "config/ywindow.json" : nil)
        var config = YWConfig()
        if let p = cfgPath {
            do { config = try YWConfig.load(path: p) } catch { print("config error (\(p)): \(error)"); return 2 }
        }
        let opts = SnapshotOptions(useAXWindowIDs: !args.contains("--no-ax-windowids") && config.resolvedUseAXWindowIDs,
                                   cliStripInset: val("--strip-inset").flatMap(Double.init), config: config)
        let store = UndoStore(directory: val("--undo-dir").map { URL(fileURLWithPath: $0, isDirectory: true) } ?? UndoStore.defaultDirectory())
        print("== ywprobe \(args.joined(separator: " "))")
        print("MODE: \(apply ? "APPLY (real AX writes)" : "DRY-RUN (no window will be modified)")   config: \(cfgPath ?? "defaults")   undo dir: \(store.directory.path)")

        switch args[0] {
        case "move-test":
            let kind = LayoutKind(rawValue: val("--layout") ?? "left-half") ?? .leftHalf
            guard kind.windowCount == 1 else { print("--layout must be left-half or right-half"); return 2 }
            let id = val("--cg-id").flatMap(UInt32.init)
            if apply && id == nil { print("REFUSED: --apply requires an explicit --cg-id"); return 2 }
            return planAndMaybeApply(kind, command: args.joined(separator: " "), ids: id.map { [$0] }, apply: apply, opts: opts, store: store, expect: val("--expect-fingerprint"))
        case "split2":
            let ids = val("--cg-ids").map { $0.split(separator: ",").compactMap { UInt32($0.trimmingCharacters(in: .whitespaces)) } }
            if apply && (ids?.count ?? 0) != 2 { print("REFUSED: split2 --apply requires --cg-ids A,B (exactly two explicit CG ids)"); return 2 }
            return planAndMaybeApply(.split2, command: args.joined(separator: " "), ids: ids, apply: apply, opts: opts, store: store, expect: val("--expect-fingerprint"))
        case "undo":
            let rec: UndoRecord
            do { rec = try val("--id").map { try store.load(id: $0) } ?? store.latest() }
            catch { print("UNDO: \(error)"); return 1 }
            print("record \(rec.id)  created \(rec.createdAt)  command: \(rec.command)  outcome: \(rec.outcome)")
            let s = SnapshotTaker.capture(opts)
            guard s.axTrusted else { print("Accessibility not trusted; cannot inspect windows"); return 1 }
            let pv = Executor.undoPreview(rec, snapshot: s)
            if pv.isEmpty { print("nothing to restore (no entries in written / failed state)") }
            for p in pv {
                let e = rec.entries[p.index]
                print("  #\(e.cgWindowID ?? 0) \(e.app) \"\(e.title ?? "")\"  status=\(e.status.rawValue)  now→original \(e.actual ?? e.target) → \(e.original)  match=\(p.match)")
            }
            guard apply else { print("DRY-RUN: no window was modified. Add --apply --confirm to restore (from Terminal.app)."); return 0 }
            AXWriteGate.enabled = true
            defer { AXWriteGate.enabled = false }
            let out = Executor.undo(rec, store: store, options: opts)
            print("UNDO OUTCOME: \(out.outcome)")
            for e in out.entries { print("  #\(e.cgWindowID ?? 0) \(e.app): \(e.status.rawValue) \(e.note ?? "")") }
            return out.outcome == "restored" ? 0 : 1
        case "diag-app":
            return diagApp(pid: val("--pid").flatMap(Int32.init), bundle: val("--bundle"), name: val("--name"))
        case "verify":
            let s = SnapshotTaker.capture(opts)
            printHeader(s)
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let p = val("--save") {
                do { try enc.encode(s.summary).write(to: URL(fileURLWithPath: p)); print("summary saved to \(p)") } catch { print("save failed: \(error)"); return 1 }
            }
            var bad = false
            if let p = val("--against") {
                do {
                    let before = try JSONDecoder().decode(StateSummary.self, from: Data(contentsOf: URL(fileURLWithPath: p)))
                    let v = Verifier.compare(before: before, after: s.summary, expectedChanged: [])
                    print(v.isEmpty ? "VERIFY: no differences vs \(p)" : "VERIFY: \(v.count) difference(s) vs \(p)")
                    v.forEach { print("  - \($0)") }; bad = !v.isEmpty
                } catch { print("cannot read \(p): \(error)"); return 1 }
            }
            if let rid = val("--record") {
                do {
                    let rec = try rid == "last" ? store.latest() : store.load(id: rid)
                    print("record \(rec.id) outcome: \(rec.outcome)")
                    for e in rec.entries {
                        let cur = e.cgWindowID.flatMap { s.window(cgID: $0) }?.facts.axFrame
                        let dO = cur.map { String(format: "%.2f", $0.maxDelta(e.original)) } ?? "-"
                        let dT = cur.map { String(format: "%.2f", $0.maxDelta(e.target)) } ?? "-"
                        print("  #\(e.cgWindowID ?? 0) \(e.app) status=\(e.status.rawValue) current=\(cur.map { "\($0)" } ?? "not found/not matched") Δoriginal=\(dO)pt Δtarget=\(dT)pt")
                    }
                } catch { print("record: \(error)"); return 1 }
            }
            return bad ? 1 : 0
        default:
            print("unknown subcommand"); return 2
        }
    }

    /// Fingerprint of a valid plan: what the user is asked to approve.
    static func fingerprint(_ p: Plan) -> PlanFingerprint? {
        guard p.errors.isEmpty, !p.items.isEmpty, let ms = p.snapshot.mouseScreen, let pr = p.params, let u = p.usable else { return nil }
        var t: [UInt32: YRect] = [:]
        for it in p.items { guard let id = it.window.facts.cgID else { return nil }; t[id] = it.target }
        return PlanFingerprint(screenID: ms.displayID, stripInset: pr.stripInset, usable: u, targets: t,
                               activeIDs: p.snapshot.summary.activeCGIDs, stagedIDs: p.snapshot.summary.stagedCGIDs)
    }

    static func planAndMaybeApply(_ kind: LayoutKind, command: String, ids: [UInt32]?, apply: Bool, opts: SnapshotOptions, store: UndoStore, expect: String? = nil) -> Int32 {
        let s = SnapshotTaker.capture(opts)
        printHeader(s)
        let plan = Planner.plan(kind, command: command, snapshot: s, options: opts, cgIDs: ids)
        printPlan(plan)
        let live = fingerprint(plan)
        if let f = live { print("PLAN-FINGERPRINT: \(f.encoded)") }
        if let e = expect {
            guard let approved = PlanFingerprint.decode(e) else { print("REFUSED: --expect-fingerprint is malformed. Nothing was changed."); return 2 }
            guard let l = live else { print("PLAN CHANGED: live plan has errors / no targets (approved plan no longer valid). Nothing was changed."); return 3 }
            let d = approved.differences(to: l)
            if !d.isEmpty {
                print("PLAN CHANGED since confirmation (\(d.count) difference(s)); refusing to use new targets silently. Nothing was changed.")
                d.forEach { print("  - \($0)") }
                return 3
            }
            print("EXPECT: live plan matches the approved fingerprint")
        }
        guard apply else {
            print(plan.errors.isEmpty ? "DRY-RUN OK: no window was modified." : "DRY-RUN: plan has errors; nothing would be applied. No window was modified.")
            return plan.errors.isEmpty ? 0 : 1
        }
        guard plan.errors.isEmpty else { print("REFUSED: plan has errors. Nothing was changed."); return 1 }
        AXWriteGate.enabled = true
        defer { AXWriteGate.enabled = false }
        let r = Executor.apply(plan, store: store)
        print("APPLY OUTCOME: \(r.record.outcome)")
        for e in r.record.entries { print("  #\(e.cgWindowID ?? 0) \(e.app): \(e.status.rawValue) original \(e.original) target \(e.target) actual \(e.actual.map { "\($0)" } ?? "-") \(e.note ?? "")") }
        if let u = r.recordURL { print("undo record: \(u.path)\n  undo with: .build/debug/ywprobe undo --id \(r.record.id) --apply --confirm") }
        return r.succeeded ? 0 : 1
    }

    /// READ-ONLY diagnostics for a "target not found" path: process state, the app's AX windows,
    /// its windows in the FULL CG list (kCGWindowListOptionAll, incl. off-screen) and the on-screen visible list.
    /// Never writes, never activates anything.
    static func diagApp(pid: Int32?, bundle: String?, name: String?) -> Int32 {
        let apps = NSWorkspace.shared.runningApplications.filter { a in
            if let p = pid { return a.processIdentifier == p }
            if let b = bundle { return a.bundleIdentifier == b }
            if let n = name { return a.localizedName == n || a.executableURL?.lastPathComponent == n }
            return false
        }
        print("DIAG target: pid=\(pid.map(String.init) ?? "-") bundle=\(bundle ?? "-") name=\(name ?? "-")")
        if apps.isEmpty { print("DIAG process: NOT RUNNING (no NSRunningApplication matches) — app quit or never launched") }
        let onIDs = Set(((CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? [])
            .compactMap { $0[kCGWindowNumber as String] as? Int })
        let all = (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]]) ?? []
        func bounds(_ d: [String: Any]) -> String {
            guard let b = d[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b) else { return "-" }
            return String(format: "(%.0f,%.0f %.0fx%.0f)", r.origin.x, r.origin.y, r.size.width, r.size.height)
        }
        for a in apps {
            print("DIAG process: pid=\(a.processIdentifier) name=\(a.localizedName ?? "-") bundle=\(a.bundleIdentifier ?? "-") hidden=\(a.isHidden) terminated=\(a.isTerminated) active=\(a.isActive) finishedLaunching=\(a.isFinishedLaunching) policy=\(a.activationPolicy.rawValue)")
            let el = AXUIElementCreateApplication(a.processIdentifier)
            var v: CFTypeRef?
            let err = AXUIElementCopyAttributeValue(el, "AXWindows" as CFString, &v)
            let wins = (v as? [AXUIElement]) ?? []
            print("DIAG AX windows: count=\(wins.count) (AXError \(err.rawValue))")
            for w in wins {
                func str(_ k: String) -> String { var x: CFTypeRef?; AXUIElementCopyAttributeValue(w, k as CFString, &x); return (x as? String) ?? (x.map { "\($0)" } ?? "-") }
                var pv: CFTypeRef?, sv: CFTypeRef?
                AXUIElementCopyAttributeValue(w, "AXPosition" as CFString, &pv); AXUIElementCopyAttributeValue(w, "AXSize" as CFString, &sv)
                var p = CGPoint.zero, s = CGSize.zero
                if let pv { AXValueGetValue(pv as! AXValue, .cgPoint, &p) }
                if let sv { AXValueGetValue(sv as! AXValue, .cgSize, &s) }
                print(String(format: "  AX \"%@\" subrole=%@ minimized=%@ frame=(%.0f,%.0f %.0fx%.0f)", str("AXTitle"), str("AXSubrole"), str("AXMinimized"), p.x, p.y, s.width, s.height))
            }
            let mine = all.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == a.processIdentifier }
            print("DIAG CG windows (optionAll) for pid: count=\(mine.count)")
            for d in mine {
                let id = d[kCGWindowNumber as String] as? Int ?? 0
                print("  CG #\(id) layer=\(d[kCGWindowLayer as String] ?? "-") onScreen=\(onIDs.contains(id)) alpha=\(d[kCGWindowAlpha as String] ?? "-") name=\(d[kCGWindowName as String] ?? "-") bounds=\(bounds(d))")
            }
        }
        print("DIAG on-screen visible list (layer 0):")
        for d in all where onIDs.contains(d[kCGWindowNumber as String] as? Int ?? -1) && (d[kCGWindowLayer as String] as? Int) == 0 {
            print("  #\(d[kCGWindowNumber as String] ?? "-") \(d[kCGWindowOwnerName as String] ?? "-") pid=\(d[kCGWindowOwnerPID as String] ?? "-") \(bounds(d))")
        }
        return apps.isEmpty ? 1 : 0
    }

    static func printHeader(_ s: Snapshot) {
        print("taken: \(s.takenAt)  AXIsProcessTrusted: \(s.axTrusted)  StageManager: \(s.stageManagerEnabled) autoHide: \(s.stripAutoHide)")
        print(String(format: "mouse CG (%.0f,%.0f)", s.mouseCG.0, s.mouseCG.1))
        for sc in s.screens {
            print("  screen[\(sc.index)] \(sc.name) id=\(sc.displayID) scale=\(sc.scale) frame=\(sc.frame) visible=\(sc.visible)\(sc.containsMouse ? "  <- mouse" : "") strip=\(s.strips[sc.displayID].map { "\($0)" } ?? "none")")
        }
        if let i = s.stripInset { print("  strip inset: \(i.value)pt [\(i.source)] measured right edge: \(i.measuredRightEdge.map { "\($0)" } ?? "-")") }
        print("  AXWindowsIDs groups: \(s.axWindowIDGroups.map { "\($0)" } ?? "disabled/unavailable")   frontmost pid: \(s.frontmostPID.map { "\($0)" } ?? "-")")
        print("  windows considered (on-screen, layer 0, regular apps):")
        for w in s.windows.sorted(by: { ($0.facts.zIndex ?? 0) < ($1.facts.zIndex ?? 0) }) {
            let f = w.facts
            let flags = "A=\(f.cgRuleA ? "Y" : "n") B=\(f.cgRuleB ? "Y" : "n") IDs=\(f.inAXWindowIDs.map { $0 ? "Y" : "n" } ?? "-") axMatch=\(f.axMatchCount)"
            print("    #\(f.cgID ?? 0) z=\(f.zIndex ?? -1) \(f.app) \"\(f.title ?? "")\" cg=\(f.cgBounds.map { "\($0)" } ?? "-") ax=\(f.axFrame.map { "\($0)" } ?? "-") \(flags) -> \(Planner.reason(w))")
        }
    }

    static func printPlan(_ p: Plan) {
        print("-- PLAN \(p.kind.rawValue)")
        if let pr = p.params { print("  params: gap=\(pr.gap) padding=\(pr.padding.left) stripInset=\(pr.stripInset) min=\(Int(pr.minWindowWidth))x\(Int(pr.minWindowHeight))") }
        if let u = p.usable { print("  usable area: \(u)") }
        for it in p.items {
            print("  MOVE #\(it.window.facts.cgID ?? 0) \(it.window.facts.app) \"\(it.window.facts.title ?? "")\"\n       original \(it.original)\n       target   \(it.target)")
        }
        p.notes.forEach { print("  note: \($0)") }
        p.errors.forEach { print("  ERROR: \($0)") }
    }
}
