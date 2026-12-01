import AppKit
import SwiftUI
import YWCore
import YWSystem

struct CustomLayoutPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 0) {
            List(selection: $model.selectedCustomID) {
                ForEach(model.settings.customLayouts) { preset in
                    Text(preset.name).tag(Optional(preset.id))
                }
            }
            .listStyle(.inset)
            .frame(width: 220)
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Button {
                        model.addCustomLayout()
                    } label: { Image(systemName: "plus") }
                    Button {
                        if let id = model.selectedCustomID { model.deleteCustom(id) }
                    } label: { Image(systemName: "trash") }
                    .disabled(model.selectedCustomID == nil)
                    Spacer()
                }
                .padding(8)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let preset = bindingPreset() {
                        editor(preset)
                    } else {
                        Text("选择或新建一个布局。保存后只用于预览。")
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func bindingPreset() -> Binding<CustomLayoutPreset>? {
        guard let id = model.selectedCustomID,
              model.settings.customLayouts.contains(where: { $0.id == id }) else { return nil }
        return Binding(
            get: { model.settings.customLayouts.first { $0.id == id }! },
            set: { model.updateCustom($0) }
        )
    }

    @ViewBuilder
    private func editor(_ preset: Binding<CustomLayoutPreset>) -> some View {
        TextField("名称", text: preset.name)
            .textFieldStyle(.roundedBorder)
            .frame(maxWidth: 320)
        Stepper("列数  \(preset.wrappedValue.columnWeights.count)", value: columnCount(preset), in: 1...4)
        Stepper("行数  \(preset.wrappedValue.rowWeights.count)", value: rowCount(preset), in: 1...3)
        Text("比例").font(.headline)
        ForEach(preset.wrappedValue.columnWeights.indices, id: \.self) { index in
            weightSlider(title: "第 \(index + 1) 列", value: columnWeight(preset, index))
        }
        ForEach(preset.wrappedValue.rowWeights.indices, id: \.self) { index in
            weightSlider(title: "第 \(index + 1) 行", value: rowWeight(preset, index))
        }
        preview
        Text("自定义比例可以保存和预览。真实窗口写入还没有验收，应用保持关闭。")
            .font(.callout)
            .foregroundStyle(.secondary)
        Button("应用此布局") {}
            .disabled(true)
            .help("自定义比例的真实写入尚未验收。")
    }

    private var preview: some View {
        let result = model.customPreviewSlots()
        return GroupBox("预览") {
            VStack(alignment: .leading, spacing: 8) {
                if let snap = model.snapshot, let screen = snap.mouseScreen, !result.slots.isEmpty {
                    ScreenMap(screen: screen.frame, strip: snap.strips[screen.displayID], slots: result.slots, accent: .teal)
                        .frame(height: 180)
                    ForEach(Array(result.slots.enumerated()), id: \.offset) { index, slot in
                        Text("\(index + 1)   \(AppModel.frame(slot))").font(.caption.monospacedDigit())
                    }
                } else {
                    Text("刷新之后，这里会按鼠标所在显示器的可用区域计算格子。")
                        .foregroundStyle(.secondary)
                }
                if let error = result.error {
                    Text(error).foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func weightSlider(title: String, value: Binding<Double>) -> some View {
        LabeledContent(title) {
            Slider(value: value, in: 0.2...4)
            Text(String(format: "%.2f", value.wrappedValue))
                .monospacedDigit()
                .frame(width: 44, alignment: .trailing)
        }
    }

    private func columnCount(_ preset: Binding<CustomLayoutPreset>) -> Binding<Int> {
        Binding(get: { preset.wrappedValue.columnWeights.count }, set: { count in
            var copy = preset.wrappedValue
            copy.columnWeights = Self.resized(copy.columnWeights, count: count)
            preset.wrappedValue = copy
        })
    }

    private func rowCount(_ preset: Binding<CustomLayoutPreset>) -> Binding<Int> {
        Binding(get: { preset.wrappedValue.rowWeights.count }, set: { count in
            var copy = preset.wrappedValue
            copy.rowWeights = Self.resized(copy.rowWeights, count: count)
            preset.wrappedValue = copy
        })
    }

    private func columnWeight(_ preset: Binding<CustomLayoutPreset>, _ index: Int) -> Binding<Double> {
        Binding(get: { preset.wrappedValue.columnWeights[index] }, set: { value in
            var copy = preset.wrappedValue
            copy.columnWeights[index] = value
            preset.wrappedValue = copy
        })
    }

    private func rowWeight(_ preset: Binding<CustomLayoutPreset>, _ index: Int) -> Binding<Double> {
        Binding(get: { preset.wrappedValue.rowWeights[index] }, set: { value in
            var copy = preset.wrappedValue
            copy.rowWeights[index] = value
            preset.wrappedValue = copy
        })
    }

    private static func resized(_ weights: [Double], count: Int) -> [Double] {
        if weights.count == count { return weights }
        if weights.count > count { return Array(weights.prefix(count)) }
        return weights + Array(repeating: 1, count: count - weights.count)
    }
}

struct DisplaysPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("保护宽度是从屏幕左缘算起、排列时不能进入的区域。每个显示器可以沿用自动检测，也可以手动指定。当前有鼠标的那块屏幕会使用这里的设置。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let snap = model.snapshot {
                    ForEach(snap.screens, id: \.displayID) { screen in
                        displayCard(screen, snap: snap)
                    }
                } else {
                    Text("点按刷新以检测显示器。").foregroundStyle(.secondary)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func displayCard(_ screen: ScreenDesc, snap: Snapshot) -> some View {
        let key = String(screen.displayID)
        let manual = model.settings.manualStripByDisplay[key]
        let measured = snap.strips[screen.displayID]
        return GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(screen.name).font(.headline)
                    if screen.containsMouse {
                        Text("鼠标在这里")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.15), in: Capsule())
                    }
                    Spacer()
                    Text("\(AppModel.pt(screen.frame.w))×\(AppModel.pt(screen.frame.h)) @\(String(format: "%.0f", screen.scale))x")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text("检测到的左侧区域  \(measured.map { AppModel.frame($0) } ?? "没有")")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Toggle("手动指定保护宽度", isOn: Binding(
                    get: { manual != nil },
                    set: { model.setManualStrip(displayID: screen.displayID, enabled: $0, value: manual ?? measured.map { $0.maxX - screen.frame.minX + (model.settings.engine.stripMargin ?? 8) } ?? model.settings.engine.resolvedFallback) }
                ))
                if let manual {
                    HStack {
                        Slider(value: Binding(
                            get: { manual },
                            set: { model.setManualStrip(displayID: screen.displayID, enabled: true, value: $0, refreshAfter: false) }
                        ), in: 0...400, step: 1) { editing in
                            if !editing { model.refresh() }
                        }
                        Text("\(AppModel.pt(manual)) pt")
                            .monospacedDigit()
                            .frame(width: 64, alignment: .trailing)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct HotkeyPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section("排列当前组") {
                LabeledContent("当前") {
                    Text(model.recordingSlot == .arrange ? "请按下组合键…" : (model.settings.hotkey?.display ?? "未设置"))
                        .font(.title3.monospaced())
                }
                HStack {
                    Button(model.recordingSlot == .arrange ? "正在录制" : "录制") { model.startHotkeyRecording(.arrange) }
                        .disabled(model.recordingHotkey)
                    Button("清除") { model.clearHotkey(.arrange) }
                        .disabled(model.settings.hotkey == nil)
                }
                Text("1 个窗口左半屏，2 个左右分屏，3 个三列，4 个及以上四宫格。直接写入，不弹确认。")
                    .foregroundStyle(.secondary)
            }
            Section("撤销上次") {
                LabeledContent("当前") {
                    Text(model.recordingSlot == .undo ? "请按下组合键…" : (model.settings.undoHotkey?.display ?? "未设置"))
                        .font(.title3.monospaced())
                }
                HStack {
                    Button(model.recordingSlot == .undo ? "正在录制" : "录制") { model.startHotkeyRecording(.undo) }
                        .disabled(model.recordingHotkey)
                    Button("清除") { model.clearHotkey(.undo) }
                        .disabled(model.settings.undoHotkey == nil)
                }
            }
            if model.recordingHotkey {
                Button("取消录制") { model.cancelHotkeyRecording() }
            }
            if let error = model.hotkeyError {
                Section {
                    Text(error).foregroundStyle(.orange)
                }
            }
            Section("说明") {
                Text("快捷键不会打开 yWindow，也不会抢当前台前调度活动组。自定义比例仍然只预览。")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct GeneralPage: View {
    @Environment(AppModel.self) private var model
    @State private var excludedText = ""

    var body: some View {
        Form {
            Section("间距与边距") {
                slider("窗口间距", value: optional(\.gap, 8), range: 0...48, commit: true)
                slider("屏幕边距", value: optional(\.padding, 8), range: 0...64, commit: true)
                slider("保护区域额外边距", value: optional(\.stripMargin, 8), range: 0...40, commit: true)
                slider("测不到保护区域时的宽度", value: optional(\.stripInsetFallback, 190), range: 0...400, commit: true)
            }
            Section("最小窗口") {
                slider("最小宽度", value: optional(\.minWindowWidth, 200), range: 80...800, commit: true)
                slider("最小高度", value: optional(\.minWindowHeight, 150), range: 60...800, commit: true)
            }
            Section("固定保护宽度") {
                Toggle("未单独设置的显示器使用固定宽度", isOn: Binding(
                    get: { model.settings.engine.stripInset != nil },
                    set: { on in
                        model.settings.engine.stripInset = on ? (model.settings.engine.stripInset ?? 190) : nil
                        model.saveEngine()
                    }
                ))
                if model.settings.engine.stripInset != nil {
                    slider("固定宽度", value: Binding(
                        get: { model.settings.engine.stripInset ?? 190 },
                        set: { model.settings.engine.stripInset = $0 }
                    ), range: 0...400, commit: true)
                }
                Text("某一块显示器如果在「显示器」页打开了手动宽度，那块屏幕以手动值为准。")
                    .foregroundStyle(.secondary)
            }
            Section("识别") {
                Toggle("使用台前调度分组信号", isOn: Binding(
                    get: { model.settings.engine.useAXWindowIDs ?? true },
                    set: { model.settings.engine.useAXWindowIDs = $0; model.saveEngine() }
                ))
                Text("这个信号只会多一个跳过原因，不会把已经判定为收纳的窗口变成可移动。")
                    .foregroundStyle(.secondary)
            }
            Section("永不触碰的应用") {
                TextField("Bundle ID，每行一个", text: $excludedText, axis: .vertical)
                    .lineLimit(3...6)
                    .font(.body.monospaced())
                Text("yWindow 自己始终排除，不需要写在这里。")
                    .foregroundStyle(.secondary)
            }
            Section("配置文件") {
                Text(settingsPath)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                Text("界面配置写在上面的文件里，不会改仓库中的 config/ywindow.json。")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { excludedText = (model.settings.engine.excludedBundleIDs ?? []).joined(separator: "\n") }
        .onDisappear {
            commitExcluded()
            model.saveEngine()
        }
        .onChange(of: excludedText) { _, _ in commitExcluded(refresh: false) }
    }

    private var settingsPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/yWindow/settings.json").path
    }

    private func commitExcluded(refresh: Bool = false) {
        let ids = excludedText.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard ids != (model.settings.engine.excludedBundleIDs ?? []) else { return }
        model.settings.engine.excludedBundleIDs = ids
        if refresh { model.saveEngine() } else { model.saveSettings() }
    }

    private func optional(_ key: WritableKeyPath<YWConfig, Double?>, _ fallback: Double) -> Binding<Double> {
        Binding(
            get: { model.settings.engine[keyPath: key] ?? fallback },
            set: { model.settings.engine[keyPath: key] = $0 }
        )
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, commit: Bool) -> some View {
        LabeledContent(title) {
            Slider(value: value, in: range, step: 1) { editing in
                if commit && !editing { model.saveEngine() }
            }
            Text("\(Int(value.wrappedValue.rounded()))")
                .monospacedDigit()
                .frame(width: 48, alignment: .trailing)
        }
    }
}

struct PermissionsPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image(systemName: model.snapshot?.axTrusted == true ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.title2)
                        .foregroundStyle(model.snapshot?.axTrusted == true ? Color.green : Color.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.snapshot?.axTrusted == true ? "辅助功能已授权" : "还没有辅助功能权限")
                            .font(.headline)
                        Text("授权之后，快捷键会直接排列当前活动组。排错了用撤销快捷键恢复。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("请求授权") { model.requestAccessibilityPrompt() }
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))

                GroupBox("本机状态") {
                    VStack(alignment: .leading, spacing: 6) {
                        row("台前调度", model.snapshot?.stageManagerEnabled == true ? "开启" : "关闭或尚未读取")
                        row("左侧条自动隐藏", model.snapshot?.stripAutoHide == true ? "是，测不到时使用备用宽度" : "否")
                        row("保护宽度", model.snapshot?.stripInset.map { "\(AppModel.pt($0.value)) pt · \($0.source)" } ?? "尚未读取")
                        row("最近的撤销记录", model.undoHeadline)
                        row("最近一次操作", model.lastOutcome ?? "这次打开后还没有写入")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                GroupBox("验收范围") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("排列当前组按窗口数自动选布局并直接写入。自定义比例仍然只预览。")
                        Text("单窗口移动、缩放和撤销已在 2026-11-27 的三轮真机测试中通过。")
                        Text("安全检查仍在写入路径上：身份校验、收纳组保护、只处理当前显示器、写前计划比对、写后稳定性检测、失败回滚。")
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                GroupBox("诊断") {
                    VStack(alignment: .leading, spacing: 8) {
                        Button("复制诊断") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(model.diagnostic, forType: .string)
                        }
                        .disabled(model.diagnostic.isEmpty)
                        Text(model.diagnostic.isEmpty ? "刷新后会显示只读诊断。" : model.diagnostic)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if !model.lastLog.isEmpty {
                            Text(model.lastLog.suffix(12).joined(separator: "\n"))
                                .font(.system(.caption2, design: .monospaced))
                                .textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func row(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name).frame(width: 140, alignment: .leading).foregroundStyle(.secondary)
            Text(value).textSelection(.enabled)
            Spacer()
        }
        .font(.callout)
    }
}
