import SwiftUI
import YWCore
import YWSystem

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $model.page) {
                Section("排列") {
                    pageRow(.layout)
                    pageRow(.custom)
                }
                Section("系统") {
                    pageRow(.displays)
                    pageRow(.hotkey)
                    pageRow(.general)
                    pageRow(.permissions)
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 188, ideal: 210, max: 250)
        } detail: {
            detail(model.page)
                .navigationTitle(model.page.title)
                .toolbar {
                    ToolbarItem(placement: .automatic) {
                        Button {
                            model.refresh()
                        } label: {
                            Label("刷新", systemImage: "arrow.clockwise")
                        }
                        .disabled(model.busy)
                        .help("重新读取显示器、保护区域和窗口。不会移动任何窗口。")
                    }
                }
        }
        .frame(minWidth: 920, minHeight: 600)
        .overlay {
            if let request = model.confirm {
                ZStack {
                    Color.black.opacity(0.28)
                        .ignoresSafeArea()
                    ConfirmSheet(request: request)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08))
                        )
                        .shadow(color: .black.opacity(0.2), radius: 24, y: 10)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Text(model.status)
                .font(.callout)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.bar)
        }
        .onAppear {
            model.openMain = {
                NSApp.setActivationPolicy(.regular)
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    private func pageRow(_ page: AppPage) -> some View {
        Label(page.title, systemImage: page.symbol).tag(page)
    }

    @ViewBuilder
    private func detail(_ page: AppPage) -> some View {
        switch page {
        case .layout: LayoutPage()
        case .custom: CustomLayoutPage()
        case .displays: DisplaysPage()
        case .hotkey: HotkeyPage()
        case .general: GeneralPage()
        case .permissions: PermissionsPage()
        }
    }
}

struct ConfirmSheet: View {
    @Environment(AppModel.self) private var model
    let request: ConfirmRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(request.title).font(.title2.weight(.semibold))
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(request.lines.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.body.monospacedDigit())
                }
            }
            Text(request.detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("取消") { model.confirm = nil }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("cancel-apply")
                Button("确认") { model.commitConfirm() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("confirm-apply")
            }
        }
        .padding(24)
        .frame(width: 520)
    }
}

struct LayoutPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                safetyBanner
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 12)], spacing: 12) {
                    ForEach(LayoutKind.allCases, id: \.rawValue) { kind in
                        LayoutCard(kind: kind, selected: model.selectedKind == kind)
                            .onTapGesture { model.selectLayout(kind) }
                    }
                }
                preview
                windows
                applyBar
                Text(model.status)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .padding(24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var safetyBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.shield")
                .foregroundStyle(.secondary)
            Text("⌃⌥⌘A 排列当前活动组，⌃⌥⌘Z 撤销。只动当前对着的那块屏。左侧收纳组和其他显示器上的窗口会跳过。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var preview: some View {
        GroupBox("当前显示器上的目标") {
            if let snap = model.snapshot, let screen = snap.mouseScreen {
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(screen.name)  ·  \(AppModel.pt(screen.frame.w))×\(AppModel.pt(screen.frame.h))  ·  保护宽度 \(snap.stripInset.map { AppModel.pt($0.value) + " pt" } ?? "未知")")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    ScreenMap(
                        screen: screen.frame,
                        strip: snap.strips[screen.displayID],
                        slots: previewSlots(screen: screen, snap: snap)
                    )
                    .frame(height: 180)
                    if let plan = model.plan {
                        if plan.errors.isEmpty {
                            ForEach(Array(plan.items.enumerated()), id: \.offset) { _, item in
                                let f = item.window.facts
                                Text("\(f.app)  \(f.title ?? "")   \(AppModel.frame(item.original))  →  \(AppModel.frame(item.target))")
                                    .font(.caption.monospacedDigit())
                            }
                        } else {
                            ForEach(plan.errors, id: \.self) { error in
                                Text(error).font(.callout).foregroundStyle(.orange)
                            }
                        }
                        ForEach(plan.notes, id: \.self) { note in
                            Text(note).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(model.busy ? "正在读取窗口…" : "还没有显示器信息。")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func previewSlots(screen: ScreenDesc, snap: Snapshot) -> [YRect] {
        guard let inset = snap.stripInset else { return [] }
        let params = model.settings.engine.layoutParams(stripInset: inset.value)
        return (try? LayoutEngine.layout(model.selectedKind, screen: screen.frame, visible: screen.visible, params: params)) ?? []
    }

    private var windows: some View {
        GroupBox("窗口") {
            if let snap = model.snapshot {
                let rows = snap.windows.sorted { ($0.facts.zIndex ?? 0) < ($1.facts.zIndex ?? 0) }
                if rows.isEmpty {
                    Text("没有读到普通应用窗口。").foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { _, window in
                            windowRow(window)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Text("点按工具栏的刷新。").foregroundStyle(.secondary)
            }
        }
    }

    private func windowRow(_ window: LiveWindow) -> some View {
        let facts = window.facts
        let eligible = window.decision.isEligible
        let staged = facts.cgRuleA || facts.cgRuleB
        let otherScreen = !facts.onMouseScreen
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            if eligible {
                let included = model.snapshot.map { snap in
                    facts.cgID.map { model.includedIDs(in: snap).contains($0) } ?? false
                } ?? false
                Image(systemName: included ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(included ? Color.accentColor : Color.secondary)
            } else {
                Image(systemName: staged ? "lock.fill" : "minus.circle")
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("\(facts.app)  \(facts.title ?? "")")
                Text(Planner.reason(window))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(label(eligible: eligible, staged: staged, other: otherScreen))
                .font(.caption.weight(.medium))
                .foregroundStyle(eligible ? Color.accentColor : .secondary)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard eligible, let id = facts.cgID else { return }
            model.toggleSelected(id)
        }
    }

    private func label(eligible: Bool, staged: Bool, other: Bool) -> String {
        if eligible { return "可排列" }
        if staged { return "收纳组，受保护" }
        if other { return "其他显示器" }
        return "跳过"
    }

    private var applyBar: some View {
        HStack(spacing: 12) {
            Button("排列当前组") { model.arrangeCurrentGroup() }
                .buttonStyle(.borderedProminent)
                .disabled(model.busy)
                .help("按活动组窗口数自动选布局，直接写入。")
                .accessibilityIdentifier("arrange-group")
            Button("应用此布局") { model.beginApply() }
                .disabled(!model.canApplySelected)
                .accessibilityIdentifier("apply-layout")
            Button("撤销上次") { model.undoLast() }
                .disabled(model.busy)
            if let reason = model.applyDisabledReason, !model.canApplySelected {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
    }
}
