import AppKit
import ApplicationServices
import Foundation
import SwiftUI
import YWCore
import YWSystem

enum AppIdentity {
    static let bundleID = "app.ywindow.desktop"
    static let version = "0.5.0"
}

enum AppPage: String, CaseIterable, Identifiable {
    case layout, custom, displays, hotkey, general, permissions
    var id: String { rawValue }
    var title: String {
        switch self {
        case .layout: "窗口布局"
        case .custom: "自定义布局"
        case .displays: "显示器"
        case .hotkey: "快捷键"
        case .general: "通用"
        case .permissions: "权限与诊断"
        }
    }
    var symbol: String {
        switch self {
        case .layout: "rectangle.split.2x1"
        case .custom: "square.grid.2x2"
        case .displays: "display.2"
        case .hotkey: "keyboard"
        case .general: "gearshape"
        case .permissions: "checkmark.shield"
        }
    }
}

struct HotkeySpec: Codable, Equatable, Sendable {
    var keyCode: UInt32
    var modifiers: UInt32
    var display: String
}

struct CustomLayoutPreset: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var columnWeights: [Double]
    var rowWeights: [Double]
}

struct AppSettings: Codable, Equatable {
    var engine: YWConfig
    var hotkey: HotkeySpec?
    var undoHotkey: HotkeySpec?
    /// displayID string -> manual strip inset in points. Absent means measure automatically.
    var manualStripByDisplay: [String: Double]
    var customLayouts: [CustomLayoutPreset]
    var selectedLayout: String

    static func seeded() -> AppSettings {
        var engine = YWConfig()
        let repo = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Projects/yWindow/config/ywindow.json")
        if let loaded = try? YWConfig.load(path: repo.path) { engine = loaded }
        return AppSettings(
            engine: engine,
            hotkey: .defaultArrange,
            undoHotkey: .defaultUndo,
            manualStripByDisplay: [:],
            customLayouts: [
                CustomLayoutPreset(id: "golden", name: "黄金分割", columnWeights: [1.618, 1], rowWeights: [1]),
                CustomLayoutPreset(id: "main-side", name: "主次三列", columnWeights: [2, 1, 1], rowWeights: [1]),
                CustomLayoutPreset(id: "top-heavy", name: "上下主次", columnWeights: [1], rowWeights: [2, 1]),
            ],
            selectedLayout: LayoutKind.leftHalf.rawValue
        )
    }
}

struct ConfirmRequest: Identifiable {
    enum Action {
        case apply(LayoutKind, [UInt32], PlanFingerprint)
        case undo(String)
    }
    let id = UUID()
    var action: Action
    var title: String
    var lines: [String]
    var detail: String
}

@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    var page: AppPage = .layout
    var settings: AppSettings
    var snapshot: Snapshot?
    var plan: Plan?
    var status: String = "就绪。⌃⌥⌘A 排列当前组，⌃⌥⌘Z 撤销。不会弹出确认。"
    var busy = false
    var confirm: ConfirmRequest?
    var selectedCGID: UInt32?
    /// Windows the user tapped for a multi-window layout, in the order they were added.
    var selectedMultiIDs: [UInt32] = []
    var manualMultiPick = false
    var fitWarning: String?
    var selectedCustomID: String?
    var recordingHotkey = false
    var recordingSlot: HotkeySlot?
    var hotkeyError: String?
    var lastOutcome: String?
    var lastLog: [String] = []
    var diagnostic: String = ""
    var openMain: (() -> Void)?
    /// Display to arrange. Stays on the screen that has the activity group, not the screen yWindow is sitting on.
    var pinnedDisplayID: UInt32?

    let undoStore = UndoStore(directory: UndoStore.defaultDirectory())
    private(set) var undoHeadline: String = "还没有撤销记录。"

    private var keyMonitor: Any?
    private let settingsURL: URL

    private init() {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/yWindow", isDirectory: true)
        settingsURL = dir.appendingPathComponent("settings.json")
        settings = AppSettings.seeded()
        loadSettings()
        seedDefaultHotkeysIfNeeded()
        if selectedCustomID == nil { selectedCustomID = settings.customLayouts.first?.id }
        HotkeyCenter.shared.onArrange = { [weak self] in self?.arrangeCurrentGroup() }
        HotkeyCenter.shared.onUndo = { [weak self] in self?.undoLast() }
    }

    var selectedKind: LayoutKind {
        get { LayoutKind(rawValue: settings.selectedLayout) ?? .leftHalf }
        set { settings.selectedLayout = newValue.rawValue; saveSettings() }
    }

    func installHotkey() {
        hotkeyError = HotkeyCenter.shared.register(arrange: settings.hotkey, undo: settings.undoHotkey)
    }

    func refresh() {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let (snap, opts) = captureTargetedSnapshot()
        snapshot = snap
        let kind = selectedKind
        pruneSelection(in: snap, kind: kind)
        plan = Planner.plan(kind, command: "yWindow.app preview \(kind.rawValue)", snapshot: snap, options: opts, cgIDs: chosenIDs(in: snap, kind: kind))
        fitWarning = plan.flatMap(windowsThatCannotFit)
        reloadUndoHeadline()
        diagnostic = Self.describe(snap, settings: settings, undo: undoHeadline, outcome: lastOutcome)
    }

    func beginApply() {
        let kind = selectedKind
        refresh()
        guard let snap = snapshot, snap.axTrusted else {
            status = "需要辅助功能权限之后才能排列窗口。请到「权限与诊断」授权。"
            page = .permissions
            return
        }
        let ids = chosenIDs(in: snap, kind: kind) ?? []
        guard ids.count == kind.windowCount else {
            let found = Planner.activeCandidates(snap).eligible.count
            let name = snap.mouseScreen?.name ?? "这块屏幕"
            if found > kind.windowCount {
                refuse("当前活动组有 \(found) 个可排列窗口。这个布局只要 \(kind.windowCount) 个，多出来的会挡住格子，所以没有移动。先收起多余的窗口，或点选正好 \(kind.windowCount) 个。")
            } else {
                status = "这个布局需要 \(kind.windowCount) 个可排列窗口。「\(name)」当前活动组里现在有 \(found) 个。"
            }
            return
        }
        let opts = makeOptions()
        let live = Planner.plan(kind, command: "yWindow.app \(kind.rawValue)", snapshot: snap, options: opts, cgIDs: ids)
        if let warning = windowsThatCannotFit(live) {
            status = warning
            fitWarning = warning
            plan = live
            return
        }
        guard live.errors.isEmpty, live.items.count == kind.windowCount else {
            status = live.errors.isEmpty ? "无法生成计划。" : live.errors.joined(separator: " ")
            plan = live
            return
        }
        applyLive(live)
        refresh()
    }

    /// One-shot arrange: pick a layout from how many eligible windows are in the current group, then write.
    func arrangeCurrentGroup() {
        guard !busy else { return }
        refresh()
        guard let snap = snapshot else { return }
        if !snap.axTrusted {
            status = "需要辅助功能权限之后才能排列窗口。请到「权限与诊断」授权。"
            page = .permissions
            openMain?()
            return
        }
        let eligible = Planner.activeCandidates(snap).eligible
        if eligible.count > 4 {
            refuse("当前活动组有 \(eligible.count) 个可排列窗口，一次最多排 4 个。多出来的会挡住四宫格，所以这次没有移动。先收起多余的窗口，再按快捷键。")
            return
        }
        guard let kind = LayoutKind.forActivityGroup(eligible.count) else {
            refuse(eligible.isEmpty ? "当前活动组没有可排列窗口。" : "当前有 \(eligible.count) 个窗口，一次最多排 4 个。")
            return
        }
        selectedKind = kind
        manualMultiPick = false
        selectedMultiIDs = []
        let ids = Array(eligible.prefix(kind.windowCount).compactMap(\.facts.cgID))
        let opts = makeOptions()
        let live = Planner.plan(kind, command: "yWindow.app \(kind.rawValue)", snapshot: snap, options: opts, cgIDs: ids)
        plan = live
        if let warning = windowsThatCannotFit(live) {
            status = warning
            fitWarning = warning
            NSSound.beep()
            noteAction(status)
            return
        }
        guard live.errors.isEmpty, live.items.count == kind.windowCount else {
            status = live.errors.isEmpty ? "无法生成计划。" : live.errors.joined(separator: " ")
            NSSound.beep()
            noteAction(status)
            return
        }
        applyLive(live)
        refresh()
    }

    private func applyRequest(kind: LayoutKind, ids: [UInt32], plan: Plan, fingerprint: PlanFingerprint, detail: String) -> ConfirmRequest {
        var lines: [String] = []
        for item in plan.items {
            let f = item.window.facts
            lines.append("\(f.app)  \(f.title ?? "")")
            lines.append("窗口 #\(f.cgID ?? 0)    现在 \(Self.frame(item.original))")
            lines.append("目标 \(Self.frame(item.target))")
        }
        lines.append("保护宽度 \(Self.pt(fingerprint.stripInset)) pt（\(plan.snapshot.stripInset?.source ?? "")）")
        lines.append("显示器 \(plan.snapshot.mouseScreen?.name ?? "")")
        return ConfirmRequest(
            action: .apply(kind, ids, fingerprint),
            title: "确认排列 \(plan.items.count) 个窗口",
            lines: lines,
            detail: detail
        )
    }

    func beginUndo() {
        guard !busy else { return }
        refresh()
        let rec: UndoRecord
        do { rec = try undoStore.latest() } catch {
            status = "没有可撤销的记录。"
            NSSound.beep()
            return
        }
        guard let snap = snapshot else { return }
        let preview = Executor.undoPreview(rec, snapshot: snap)
        guard !preview.isEmpty else {
            status = "最近一条记录没有需要恢复的窗口（\(rec.outcome)）。"
            undoHeadline = "\(rec.createdAt) · \(rec.outcome)"
            return
        }
        commitUndo(id: rec.id)
        refresh()
    }

    func undoLast() {
        beginUndo()
    }

    func commitConfirm() {
        guard let request = confirm else { return }
        switch request.action {
        case .apply(let kind, let ids, let approved):
            if let again = commitApply(kind: kind, ids: ids, approved: approved) {
                confirm = again
            } else {
                confirm = nil
            }
        case .undo(let id):
            confirm = nil
            commitUndo(id: id)
        }
        refresh()
    }

    func hotkeyPressed() {
        arrangeCurrentGroup()
    }

    func setManualStrip(displayID: UInt32, enabled: Bool, value: Double, refreshAfter: Bool = true) {
        let key = String(displayID)
        if enabled {
            settings.manualStripByDisplay[key] = min(600, max(0, value))
        } else {
            settings.manualStripByDisplay.removeValue(forKey: key)
        }
        saveSettings()
        if refreshAfter { refresh() }
    }

    func saveEngine() {
        saveSettings()
        refresh()
    }

    func updateCustom(_ preset: CustomLayoutPreset) {
        if let i = settings.customLayouts.firstIndex(where: { $0.id == preset.id }) {
            settings.customLayouts[i] = preset
        } else {
            settings.customLayouts.append(preset)
        }
        selectedCustomID = preset.id
        saveSettings()
    }

    func addCustomLayout() {
        let preset = CustomLayoutPreset(id: UUID().uuidString, name: "未命名布局", columnWeights: [1, 1], rowWeights: [1])
        settings.customLayouts.append(preset)
        selectedCustomID = preset.id
        saveSettings()
    }

    func deleteCustom(_ id: String) {
        settings.customLayouts.removeAll { $0.id == id }
        if selectedCustomID == id { selectedCustomID = settings.customLayouts.first?.id }
        saveSettings()
    }

    func startHotkeyRecording(_ slot: HotkeySlot = .arrange) {
        recordingSlot = slot
        recordingHotkey = true
        hotkeyError = nil
        stopHotkeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if !self.recordingHotkey { return event }
            Task { @MainActor in self.consumeHotkeyEvent(event) }
            return nil
        }
    }

    func cancelHotkeyRecording() {
        recordingHotkey = false
        recordingSlot = nil
        stopHotkeyMonitor()
    }

    func clearHotkey(_ slot: HotkeySlot = .arrange) {
        switch slot {
        case .arrange: settings.hotkey = nil
        case .undo: settings.undoHotkey = nil
        }
        hotkeyError = HotkeyCenter.shared.register(arrange: settings.hotkey, undo: settings.undoHotkey)
        saveSettings()
        status = slot == .arrange ? "已清除排列快捷键。" : "已清除撤销快捷键。"
    }

    func requestAccessibilityPrompt() {
        let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        refresh()
    }

    var canApplySelected: Bool {
        let need = selectedKind.windowCount
        return (snapshot?.axTrusted ?? false) && !busy && fitWarning == nil && (plan?.errors.isEmpty ?? false) && plan?.items.count == need
    }

    var applyDisabledReason: String? {
        if snapshot?.axTrusted != true {
            return "尚未获得辅助功能权限。"
        }
        if let snap = snapshot, selectedKind.windowCount > 1 {
            let found = Planner.activeCandidates(snap).eligible.count
            let need = selectedKind.windowCount
            let picked = includedIDs(in: snap).count
            if found < need {
                let name = snap.mouseScreen?.name ?? "这块屏幕"
                return "这个布局需要 \(need) 个可排列窗口，「\(name)」当前活动组里只有 \(found) 个。"
            }
            if manualMultiPick && picked != need {
                return "已选 \(picked) 个，这个布局需要 \(need) 个。在列表里点选或取消。"
            }
        } else if let snap = snapshot, Planner.activeCandidates(snap).eligible.isEmpty {
            return "当前对着的显示器上，活动组里没有可排列窗口。"
        }
        if let fitWarning { return fitWarning }
        if let errors = plan?.errors, !errors.isEmpty {
            return errors.joined(separator: " ")
        }
        return nil
    }

    func selectLayout(_ kind: LayoutKind) {
        selectedKind = kind
        manualMultiPick = false
        selectedMultiIDs = []
        refresh()
    }

    func toggleSelected(_ id: UInt32) {
        guard let snap = snapshot else { return }
        if selectedKind.windowCount == 1 {
            selectedCGID = id
            refresh()
            return
        }
        var ids = includedIDs(in: snap)
        if let index = ids.firstIndex(of: id) {
            ids.remove(at: index)
        } else if ids.count >= selectedKind.windowCount {
            status = "这个布局只能选 \(selectedKind.windowCount) 个窗口。先再点一次已选中的，取消它。"
            return
        } else {
            ids.append(id)
        }
        manualMultiPick = true
        selectedMultiIDs = ids
        refresh()
    }

    func includedIDs(in snap: Snapshot) -> [UInt32] {
        chosenIDs(in: snap, kind: selectedKind) ?? []
    }

    func customPreviewSlots() -> (slots: [YRect], error: String?) {
        guard let preset = settings.customLayouts.first(where: { $0.id == selectedCustomID }) else {
            return ([], "还没有自定义布局。")
        }
        guard let snap = snapshot, let ms = snap.mouseScreen, let inset = snap.stripInset else {
            return ([], nil)
        }
        let params = makeEngine().layoutParams(stripInset: inset.value)
        do {
            let area = try LayoutEngine.usableArea(screen: ms.frame, visible: ms.visible, params: params)
            let slots = try LayoutEngine.weightedGrid(area, columnWeights: preset.columnWeights, rowWeights: preset.rowWeights, gap: params.gap)
            for (i, r) in slots.enumerated() where r.w < params.minWindowWidth || r.h < params.minWindowHeight {
                return (slots, "第 \(i + 1) 格小于最小尺寸 \(Int(params.minWindowWidth))×\(Int(params.minWindowHeight))。")
            }
            if !Verifier.overlapping(slots).isEmpty { return (slots, "格子重叠。") }
            return (slots, nil)
        } catch {
            return ([], "\(error)")
        }
    }

    // MARK: - private

    /// Returns a replacement confirmation when the desktop changed and nothing was written.
    private func commitApply(kind: LayoutKind, ids: [UInt32], approved: PlanFingerprint) -> ConfirmRequest? {
        guard ids.count == kind.windowCount else {
            status = "已拒绝写入：窗口数量和布局不一致。"
            noteAction(status)
            return nil
        }
        let opts = makeOptions()
        let snap = SnapshotTaker.capture(opts)
        let live = Planner.plan(kind, command: "yWindow.app \(kind.rawValue)", snapshot: snap, options: opts, cgIDs: ids)
        guard live.errors.isEmpty, let fp = Self.fingerprint(live), live.items.count == ids.count else {
            status = live.errors.isEmpty ? "没有移动。确认时这些窗口已经不能排列。" : "没有移动。\(live.errors.joined(separator: " "))"
            noteAction(status)
            return nil
        }
        let diffs = approved.differences(to: fp, tol: 2)
        if !diffs.isEmpty {
            let why = diffs.map(\.description).joined(separator: "；")
            status = "还没有移动。桌面和刚才确认的不一样：\(why)"
            noteAction(status)
            let liveIDs = live.items.compactMap { $0.window.facts.cgID }
            return applyRequest(kind: kind, ids: liveIDs, plan: live, fingerprint: fp, detail: "上一次没有写入。\(why)。这是现在的位置，再点确认才会移动。")
        }
        applyLive(live)
        return nil
    }

    private func applyLive(_ live: Plan) {
        if let blocked = extraCoveringSlots(live) {
            refuse(blocked)
            return
        }
        busy = true
        AXWriteGate.enabled = true
        defer { busy = false; AXWriteGate.enabled = false }
        let result = Executor.apply(live, store: undoStore)
        lastOutcome = result.record.outcome
        lastLog = result.record.log
        if result.succeeded {
            status = "已排列 \(live.items.count) 个窗口。" + (settings.undoHotkey.map { "\($0.display) 可以撤销。" } ?? "")
        } else if let reason = Self.userFacingFailure(result.record.outcome) {
            status = reason
            NSSound.beep()
        } else {
            status = "没有完成：\(result.record.outcome)"
            NSSound.beep()
        }
        noteAction(status + "\n" + result.record.log.suffix(8).joined(separator: "\n"))
    }

    private func extraCoveringSlots(_ live: Plan) -> String? {
        let used = Set(live.items.compactMap { $0.window.facts.cgID })
        let slots = live.items.map(\.target)
        let names = Planner.activeCandidates(live.snapshot).eligible.compactMap { w -> String? in
            guard let id = w.facts.cgID, !used.contains(id), let frame = w.facts.axFrame else { return nil }
            guard slots.contains(where: { $0.intersects(frame) }) else { return nil }
            return w.facts.app
        }
        guard !names.isEmpty else { return nil }
        return "\(names.joined(separator: "、")) 还在这块屏上，会挡住要排的格子，所以没有移动。先把多出来的窗口收起，再排这一组。"
    }

    private func refuse(_ text: String) {
        status = text
        fitWarning = text
        NSSound.beep()
        noteAction(text)
        ArrangeNotice.show(text)
    }

    private func noteAction(_ text: String) {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/yWindow/last-action.log")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date())
        try? "\(stamp)\n\(text)\n".write(to: url, atomically: true, encoding: .utf8)
    }

    private func commitUndo(id: String) {
        let rec: UndoRecord
        do { rec = try undoStore.load(id: id) } catch {
            status = "撤销记录读不出来：\(error)"
            return
        }
        busy = true
        AXWriteGate.enabled = true
        defer { busy = false; AXWriteGate.enabled = false }
        let opts = makeOptions()
        let out = Executor.undo(rec, store: undoStore, options: opts)
        lastOutcome = out.outcome
        lastLog = out.log
        status = out.outcome == "restored" ? "已恢复到排列前的位置。" : "撤销没有完整完成：\(out.outcome)"
    }

    private func consumeHotkeyEvent(_ event: NSEvent) {
        if event.keyCode == 53 {
            cancelHotkeyRecording()
            return
        }
        if HotkeyFormatting.bareModifierCodes.contains(event.keyCode) { return }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard HotkeyFormatting.hasChordModifier(flags) else {
            hotkeyError = "请同时按住 ⌘、⌥ 或 ⌃。"
            return
        }
        let spec = HotkeySpec(
            keyCode: UInt32(event.keyCode),
            modifiers: HotkeyFormatting.carbonModifiers(flags),
            display: HotkeyFormatting.display(keyCode: UInt32(event.keyCode), modifiers: HotkeyFormatting.carbonModifiers(flags), fallback: HotkeyFormatting.label(for: event))
        )
        let slot = recordingSlot ?? .arrange
        let other = slot == .arrange ? settings.undoHotkey : settings.hotkey
        if let other, other.keyCode == spec.keyCode, other.modifiers == spec.modifiers {
            hotkeyError = "排列和撤销不能用同一个组合键。"
            cancelHotkeyRecording()
            return
        }
        switch slot {
        case .arrange: settings.hotkey = spec
        case .undo: settings.undoHotkey = spec
        }
        recordingHotkey = false
        recordingSlot = nil
        stopHotkeyMonitor()
        hotkeyError = HotkeyCenter.shared.register(arrange: settings.hotkey, undo: settings.undoHotkey)
        saveSettings()
        let name = slot == .arrange ? "排列" : "撤销"
        status = hotkeyError == nil ? "\(name)快捷键已保存为 \(spec.display)。按下后直接执行，不再确认。" : (hotkeyError ?? "")
    }

    private func seedDefaultHotkeysIfNeeded() {
        var changed = false
        if settings.hotkey == nil { settings.hotkey = .defaultArrange; changed = true }
        if settings.undoHotkey == nil { settings.undoHotkey = .defaultUndo; changed = true }
        if changed { saveSettings() }
    }

    private func stopHotkeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    private func preferredID(in snap: Snapshot) -> UInt32? {
        let (eligible, _) = Planner.activeCandidates(snap)
        if let selectedCGID, eligible.contains(where: { $0.facts.cgID == selectedCGID }) { return selectedCGID }
        let id = eligible.first?.facts.cgID
        selectedCGID = id
        return id
    }

    /// One layout uses the selected window. Wider layouts use the windows the user tapped.
    /// When they have not tapped yet and the eligible count matches the layout, all of them are used.
    private func chosenIDs(in snap: Snapshot, kind: LayoutKind) -> [UInt32]? {
        if kind.windowCount == 1 { return preferredID(in: snap).map { [$0] } }
        let eligible = Planner.activeCandidates(snap).eligible.compactMap(\.facts.cgID)
        if manualMultiPick {
            let picked = selectedMultiIDs.filter { eligible.contains($0) }
            if !picked.isEmpty { return picked }
        }
        if eligible.count == kind.windowCount { return Array(eligible.prefix(kind.windowCount)) }
        return eligible
    }

    private func pruneSelection(in snap: Snapshot, kind: LayoutKind) {
        let eligible = Set(Planner.activeCandidates(snap).eligible.compactMap(\.facts.cgID))
        selectedMultiIDs = selectedMultiIDs.filter { eligible.contains($0) }
        if selectedMultiIDs.count > kind.windowCount {
            selectedMultiIDs = Array(selectedMultiIDs.prefix(kind.windowCount))
        }
    }

    private func windowsThatCannotFit(_ plan: Plan) -> String? {
        var notes: [String] = []
        for item in plan.items {
            guard let element = item.window.element, let min = AXWindowControl.readMinSize(element) else { continue }
            if min.w > item.target.w + 2 || min.h > item.target.h + 2 {
                let name = item.window.facts.app
                notes.append("\(name) 最小约 \(Int(min.w.rounded()))×\(Int(min.h.rounded()))，格子是 \(Int(item.target.w.rounded()))×\(Int(item.target.h.rounded()))")
            }
        }
        guard !notes.isEmpty else { return nil }
        return "这些窗口缩不到格子里，所以不会移动：" + notes.joined(separator: "；") + "。点掉放不下的，改选别的窗口。"
    }

    private func makeEngine() -> YWConfig {
        var cfg = settings.engine
        var excluded = Set(cfg.excludedBundleIDs ?? [])
        excluded.insert(AppIdentity.bundleID)
        cfg.excludedBundleIDs = excluded.sorted()
        return cfg
    }

    private func makeOptions() -> SnapshotOptions {
        let cfg = makeEngine()
        return SnapshotOptions(useAXWindowIDs: cfg.resolvedUseAXWindowIDs, cliStripInset: manualInsetForMouse(), config: cfg, preferDisplayID: pinnedDisplayID)
    }

    /// Follow the cursor when that screen has an activity group; otherwise keep the last screen that did, or the screen that still has one.
    private func captureTargetedSnapshot() -> (Snapshot, SnapshotOptions) {
        let mouseOpts = SnapshotOptions(useAXWindowIDs: makeEngine().resolvedUseAXWindowIDs, cliStripInset: manualInsetForMouse(), config: makeEngine(), preferDisplayID: nil)
        var snap = SnapshotTaker.capture(mouseOpts)
        var opts = mouseOpts
        if Self.activeWindowCount(snap, displayID: snap.mouseScreen?.displayID) == 0 {
            let follow = (pinnedDisplayID.flatMap { id in Self.activeWindowCount(snap, displayID: id) > 0 ? id : nil })
                ?? Self.displayWithMostActive(snap)
            if let follow, follow != snap.mouseScreen?.displayID {
                pinnedDisplayID = follow
                opts = makeOptions()
                snap = SnapshotTaker.capture(opts)
            }
        } else {
            pinnedDisplayID = snap.mouseScreen?.displayID
        }
        return (snap, opts)
    }

    static func activeWindowCount(_ snap: Snapshot, displayID: UInt32?) -> Int {
        guard let displayID, let index = snap.screens.first(where: { $0.displayID == displayID })?.index else { return 0 }
        return snap.windows.filter { w in
            w.screenIndex == index
                && !w.facts.excluded
                && w.facts.onScreen
                && !w.facts.hiddenApp
                && !w.facts.cgRuleA
                && !w.facts.cgRuleB
        }.count
    }

    static func displayWithMostActive(_ snap: Snapshot) -> UInt32? {
        snap.screens.max {
            activeWindowCount(snap, displayID: $0.displayID) < activeWindowCount(snap, displayID: $1.displayID)
        }.flatMap { screen in
            activeWindowCount(snap, displayID: screen.displayID) > 0 ? screen.displayID : nil
        }
    }

    private func manualInsetForMouse() -> Double? {
        let mouse = NSEvent.mouseLocation
        for screen in NSScreen.screens where NSMouseInRect(mouse, screen.frame, false) {
            let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            return settings.manualStripByDisplay[String(id)]
        }
        return nil
    }

    private func reloadUndoHeadline() {
        do {
            let rec = try undoStore.latest()
            undoHeadline = "\(rec.createdAt) · \(rec.command) · \(rec.outcome)"
        } catch {
            undoHeadline = "还没有撤销记录。"
        }
    }

    private func loadSettings() {
        guard FileManager.default.fileExists(atPath: settingsURL.path) else { return }
        do {
            let data = try Data(contentsOf: settingsURL)
            settings = try JSONDecoder().decode(AppSettings.self, from: data)
        } catch {
            let bad = settingsURL.deletingLastPathComponent().appendingPathComponent("settings.unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: settingsURL, to: bad)
            settings = AppSettings.seeded()
            status = "原来的设置文件无法读取，已改用默认值，并保留了一份副本。"
        }
    }

    func saveSettings() {
        do {
            try FileManager.default.createDirectory(at: settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(settings).write(to: settingsURL, options: .atomic)
        } catch {
            status = "设置没有保存：\(error)"
        }
    }

    static func fingerprint(_ p: Plan) -> PlanFingerprint? {
        guard p.errors.isEmpty, !p.items.isEmpty, let ms = p.snapshot.mouseScreen, let pr = p.params, let u = p.usable else { return nil }
        var targets: [UInt32: YRect] = [:]
        for item in p.items {
            guard let id = item.window.facts.cgID else { return nil }
            targets[id] = item.target
        }
        return PlanFingerprint(screenID: ms.displayID, stripInset: pr.stripInset, usable: u, targets: targets,
                               activeIDs: p.snapshot.summary.activeCGIDs, stagedIDs: p.snapshot.summary.stagedCGIDs)
    }

    static func pt(_ v: Double) -> String { String(format: "%.0f", v) }
    static func frame(_ r: YRect) -> String { String(format: "%.0f, %.0f   %.0f×%.0f", r.x, r.y, r.w, r.h) }

    /// Pull the Chinese sentence out of `rolled back (…排不成…)` so the banner is readable.
    static func userFacingFailure(_ outcome: String) -> String? {
        guard outcome.contains("排不成"),
              let open = outcome.firstIndex(of: "（"),
              let close = outcome.lastIndex(of: "）"),
              open < close else { return nil }
        return String(outcome[outcome.index(after: open)..<close])
    }

    static func describe(_ s: Snapshot, settings: AppSettings, undo: String, outcome: String?) -> String {
        var lines: [String] = []
        lines.append("yWindow \(AppIdentity.version)")
        lines.append("AXIsProcessTrusted: \(s.axTrusted)")
        lines.append("Stage Manager: \(s.stageManagerEnabled)  autoHide: \(s.stripAutoHide)")
        lines.append(String(format: "mouse CG %.0f, %.0f", s.mouseCG.0, s.mouseCG.1))
        if let i = s.stripInset {
            lines.append("strip inset \(pt(i.value)) pt [\(i.source)] measured \(i.measuredRightEdge.map { pt($0) } ?? "-")")
        }
        for sc in s.screens {
            let strip = s.strips[sc.displayID].map { frame($0) } ?? "none"
            lines.append("screen \(sc.name) id=\(sc.displayID) \(pt(sc.frame.w))×\(pt(sc.frame.h)) @\(sc.scale)x mouse=\(sc.containsMouse) strip=\(strip)")
        }
        lines.append("AXWindowsIDs: \(s.axWindowIDGroups.map { "\($0)" } ?? "unavailable")")
        for w in s.windows.sorted(by: { ($0.facts.zIndex ?? 0) < ($1.facts.zIndex ?? 0) }) {
            let f = w.facts
            lines.append("#\(f.cgID ?? 0) \(f.app) \"\(f.title ?? "")\" \(f.cgBounds.map { frame($0) } ?? "-") \(Planner.reason(w))")
        }
        lines.append("undo: \(undo)")
        if let outcome { lines.append("last outcome: \(outcome)") }
        lines.append("settings: \(settingsURLPath())")
        return lines.joined(separator: "\n")
    }

    private static func settingsURLPath() -> String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/yWindow/settings.json").path
    }
}
