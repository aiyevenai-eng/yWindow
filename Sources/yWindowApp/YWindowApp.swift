import AppKit
import ApplicationServices
import SwiftUI
import YWCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        AppModel.shared.installHotkey()
        if AXIsProcessTrusted() {
            AppModel.shared.refresh()
        } else {
            AppModel.shared.requestAccessibilityPrompt()
        }
        for window in NSApp.windows where window.title == "yWindow" || window.identifier?.rawValue == "main" {
            window.close()
        }
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                let visible = NSApp.windows.contains { $0.isVisible && $0.canBecomeKey }
                if !visible { NSApp.setActivationPolicy(.accessory) }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            AppModel.shared.openMain?()
        }
        return true
    }
}

@main
struct YWindowApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("yWindow", id: "main") {
            RootView()
                .environment(AppModel.shared)
        }
        .defaultSize(width: 1080, height: 720)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }

        MenuBarExtra {
            MenuBarCommands()
                .environment(AppModel.shared)
        } label: {
            Image(systemName: "rectangle.split.2x1")
        }
    }
}

struct MenuBarCommands: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(model.status)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(6)
            .frame(maxWidth: 280)
        Divider()
        Button("排列当前组") { model.arrangeCurrentGroup() }
        Button("撤销上次") { model.undoLast() }
        Divider()
        Button("打开 yWindow") { show() }
        Divider()
        Button("刷新状态") { model.refresh() }
        Divider()
        Button("退出 yWindow") { NSApp.terminate(nil) }
    }

    private func show() {
        NSApp.setActivationPolicy(.regular)
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}

@MainActor
enum ArrangeNotice {
    private static var panel: NSPanel?
    private static var generation = 0

    static func show(_ text: String) {
        generation += 1
        let token = generation
        let panel = makePanel()
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 120))
        let label = NSTextField(wrappingLabelWithString: text)
        label.frame = NSRect(x: 16, y: 16, width: 408, height: 88)
        label.font = .systemFont(ofSize: 13)
        host.addSubview(label)
        panel.contentView = host
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        if let screen {
            let vf = screen.visibleFrame
            panel.setFrame(NSRect(x: vf.midX - 220, y: vf.maxY - 140, width: 440, height: 120), display: true)
        }
        panel.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
            guard token == generation else { return }
            panel.orderOut(nil)
        }
    }

    private static func makePanel() -> NSPanel {
        if let panel { return panel }
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 120),
            styleMask: [.nonactivatingPanel, .titled, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = "yWindow"
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        self.panel = panel
        return panel
    }
}
