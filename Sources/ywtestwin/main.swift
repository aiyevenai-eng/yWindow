// ywtestwin — project-owned test windows for yWindow live tests (Phase 03.2+).
// Opens N blank, resizable, persistent windows with unique titles "yWindow-Test-<A|B>-<token>".
// * Regular app (activation policy .regular) so Stage Manager treats it like any app.
// * No close / minimize buttons (titled + resizable only): windows cannot be closed by a stray click
//   (root cause of the 03.2 run 224727 failure: two clicks closed the empty TextEdit documents).
// * Automatic and sudden termination disabled; stays alive until SIGTERM / SIGINT or the quit file appears.
// * Never touches other apps' windows. The app positions ONLY its own windows, once, at creation.
// * Writes a ready file (JSON) with pid, token and each window's CG window number (== NSWindow.windowNumber).
//
// Usage: ywtestwin --token <tok> [--count 2] [--ready-file <path>] [--quit-file <path>] [--control-dir <dir>] [--activate]
//   --control-dir D : touch D/activate -> the app activates ITSELF (brings its own Stage Manager group to the stage);
//                     touch D/quit -> the app quits. Lets the live script switch stages without System Events or AX.
import AppKit
import Foundation

let args = CommandLine.arguments
func val(_ n: String) -> String? { args.firstIndex(of: n).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
let token = val("--token") ?? String(UUID().uuidString.prefix(6))
let count = max(1, min(4, Int(val("--count") ?? "2") ?? 2))
let readyFile = val("--ready-file")
let quitFile = val("--quit-file")
let activate = args.contains("--activate")
let controlDir = val("--control-dir")
let letters = ["A", "B", "C", "D"]

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var windows: [NSWindow] = []
    var timer: Timer?

    func applicationDidFinishLaunching(_ n: Notification) {
        ProcessInfo.processInfo.disableAutomaticTermination("yWindow live test windows")
        ProcessInfo.processInfo.disableSuddenTermination()
        let vis = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 860)
        let w: CGFloat = 520, h: CGFloat = 380
        for i in 0..<count {
            // Own windows only: staggered, centred-ish, never near the left Stage Manager strip.
            let x = vis.midX - w / 2 + CGFloat(i) * 60
            let y = vis.midY - h / 2 - CGFloat(i) * 50
            let win = NSWindow(contentRect: NSRect(x: x, y: y, width: w, height: h),
                               styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            win.title = "yWindow-Test-\(letters[i])-\(token)"
            win.identifier = NSUserInterfaceItemIdentifier("ywindow.test.\(letters[i]).\(token)")
            win.isReleasedWhenClosed = false
            win.collectionBehavior = [.managed, .participatesInCycle, .fullScreenNone]
            let label = NSTextField(labelWithString: "yWindow 测试窗口 \(letters[i])\n空白、可调整大小，仅供自动测试使用。\n测试结束后由脚本自动关闭。")
            label.alignment = .center
            label.frame = NSRect(x: 20, y: h / 2 - 40, width: w - 40, height: 80)
            label.autoresizingMask = [.width, .minYMargin, .maxYMargin]
            win.contentView?.addSubview(label)
            win.makeKeyAndOrderFront(nil)
            windows.append(win)
        }
        if activate { NSApp.activate(ignoringOtherApps: true) }
        writeReady()
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
            MainActor.assumeIsolated { self.poll() }
        }
    }

    func poll() {
        let fm = FileManager.default
        if let q = quitFile, fm.fileExists(atPath: q) { NSApp.terminate(nil) }
        guard let d = controlDir else { return }
        if fm.fileExists(atPath: d + "/quit") { NSApp.terminate(nil) }
        let a = d + "/activate"
        if fm.fileExists(atPath: a) {
            try? fm.removeItem(atPath: a)
            NSApp.activate(ignoringOtherApps: true)
            for w in windows { w.orderFront(nil) }
            try? "activated \(Date())\n".write(toFile: d + "/activated", atomically: true, encoding: .utf8)
        }
    }

    func writeReady() {
        guard let p = readyFile else { return }
        let ws = windows.enumerated().map { (i, w) -> [String: Any] in
            ["letter": letters[i], "title": w.title, "cgWindowID": w.windowNumber]
        }
        let obj: [String: Any] = ["pid": Int(ProcessInfo.processInfo.processIdentifier), "token": token,
                                  "bundlePath": Bundle.main.bundlePath, "windows": ws]
        if let d = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) {
            try? d.write(to: URL(fileURLWithPath: p), options: .atomic)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }
}

signal(SIGTERM, SIG_IGN); signal(SIGINT, SIG_IGN)
let sigs = [SIGTERM, SIGINT].map { s -> DispatchSourceSignal in
    let src = DispatchSource.makeSignalSource(signal: s, queue: .main)
    src.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
    src.resume()
    return src
}
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = AppDelegate()
app.delegate = delegate
_ = sigs
app.run()
