// ywprobe — yWindow Phase 02 read-only probe.
// STRICTLY READ-ONLY: no AXUIElementSetAttributeValue, no AXUIElementPerformAction,
// no window moves / resizes / minimize / hide / close, no system setting changes.
// Public API only (AppKit, CoreGraphics, ApplicationServices/Accessibility).
// Note: "AXWindowsIDs" is an undocumented attribute *name* read through the public
// AXUIElementCopyAttributeValue API on com.apple.WindowManager (same approach as Rectangle's StageUtil).

import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

// MARK: - Models

struct Rect: Codable { var x, y, w, h: Double
    init(_ r: CGRect) { x = r.origin.x; y = r.origin.y; w = r.size.width; h = r.size.height }
    var cg: CGRect { CGRect(x: x, y: y, width: w, height: h) }
    var s: String { String(format: "(%.0f,%.0f %.0fx%.0f)", x, y, w, h) }
}

struct ScreenInfo: Codable {
    var index: Int; var name: String; var displayID: UInt32
    var cocoaFrame: Rect; var cocoaVisibleFrame: Rect
    var cgBounds: Rect          // global CG/AX coords (top-left origin of primary display)
    var cgVisibleFrame: Rect    // visibleFrame converted to CG coords
    var backingScale: Double; var isMain: Bool; var containsMouse: Bool
}

struct CGWin: Codable {
    var id: UInt32; var layer: Int; var owner: String; var pid: Int32
    var bounds: Rect; var alpha: Double; var isOnscreen: Bool; var inOnScreenOnlyList: Bool
    var name: String?
}

struct AXWin: Codable {
    var pid: Int32; var app: String; var bundleID: String?
    var title: String?; var role: String?; var subrole: String?
    var position: Rect?; var minimized: Bool?; var fullScreen: Bool?; var main: Bool?; var focused: Bool?
    var matchedCGWindowIDs: [UInt32]
}

struct StripNode: Codable { var depth: Int; var role: String?; var subrole: String?; var title: String?; var desc: String?; var frame: Rect?; var windowIDs: [UInt32]? }

struct Classified: Codable {
    var cgWindowID: UInt32?; var owner: String; var pid: Int32; var title: String?
    var bounds: Rect?; var screenIndex: Int?; var classification: String; var reason: String
}

struct Report: Codable {
    var timestamp: String; var osVersion: String
    var processName: String; var pid: Int32; var ppid: Int32; var executablePath: String
    var axTrusted: Bool; var screenCaptureAccess: Bool
    var stageManager: [String: String]
    var mouseCocoa: [Double]; var mouseCG: [Double]; var mouseScreenIndex: Int?
    var screens: [ScreenInfo]
    var frontmostApp: String?
    var stripWindowsCG: [CGWin]          // windows owned by WindowManager / Dock
    var stripEstimateCG: Rect?           // union of WindowManager windows on mouse screen (left side)
    var stripAXTree: [StripNode]
    var stagedWindowIDsFromAX: [UInt32]
    var cgOnScreen: [CGWin]; var cgAllCount: Int
    var axWindows: [AXWin]; var axNote: String
    var classified: [Classified]
}

// MARK: - Helpers

func ax(_ el: AXUIElement, _ attr: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success ? v : nil
}
func axString(_ el: AXUIElement, _ a: String) -> String? { ax(el, a) as? String }
func axBool(_ el: AXUIElement, _ a: String) -> Bool? { (ax(el, a) as? NSNumber)?.boolValue }
func axPoint(_ el: AXUIElement, _ a: String) -> CGPoint? {
    guard let v = ax(el, a), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
    var p = CGPoint.zero; return AXValueGetValue(v as! AXValue, .cgPoint, &p) ? p : nil
}
func axSize(_ el: AXUIElement, _ a: String) -> CGSize? {
    guard let v = ax(el, a), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
    var s = CGSize.zero; return AXValueGetValue(v as! AXValue, .cgSize, &s) ? s : nil
}
func axFrame(_ el: AXUIElement) -> CGRect? {
    guard let p = axPoint(el, "AXPosition"), let s = axSize(el, "AXSize") else { return nil }
    return CGRect(origin: p, size: s)
}
func axChildren(_ el: AXUIElement) -> [AXUIElement] { (ax(el, "AXChildren") as? [AXUIElement]) ?? [] }

func approx(_ a: CGRect, _ b: CGRect, tol: CGFloat = 2) -> Bool {
    abs(a.minX - b.minX) <= tol && abs(a.minY - b.minY) <= tol && abs(a.width - b.width) <= tol && abs(a.height - b.height) <= tol
}
func area(_ r: CGRect) -> CGFloat { r.isNull || r.isEmpty ? 0 : r.width * r.height }

// MARK: - Args

let args = Array(CommandLine.arguments.dropFirst())
let wantJSON = args.contains("--json")
let wantPrompt = args.contains("--prompt")
guard args.first == "list" else {
    print("usage: ywprobe list [--json] [--prompt]\n  read-only probe; --prompt only asks macOS to show its Accessibility prompt (never changes settings itself)")
    exit(args.isEmpty ? 0 : 2)
}

// MARK: - Permissions (read-only check)

let axTrusted: Bool = wantPrompt
    ? AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    : AXIsProcessTrusted()
let screenCapture = CGPreflightScreenCaptureAccess()   // preflight never prompts

// MARK: - Stage Manager prefs (read-only)

var stage: [String: String] = [:]
if let d = UserDefaults(suiteName: "com.apple.WindowManager") {
    for k in ["GloballyEnabled", "AutoHide", "HideDesktop", "AppWindowGroupingBehavior", "StandardHideWidgets", "StageManagerHideWidgets"] {
        stage[k] = d.object(forKey: k).map { "\($0)" } ?? "nil"
    }
}
stage["dock.orientation"] = UserDefaults(suiteName: "com.apple.dock")?.string(forKey: "orientation") ?? "nil(bottom)"

// MARK: - Screens

let primaryH = NSScreen.screens.first?.frame.height ?? 0
@MainActor func cocoaToCG(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: primaryH - r.maxY, width: r.width, height: r.height) }
let mouseCocoa = NSEvent.mouseLocation
let mouseCG = CGEvent(source: nil)?.location ?? CGPoint(x: mouseCocoa.x, y: primaryH - mouseCocoa.y)

var screens: [ScreenInfo] = []
var mouseScreenIdx: Int? = nil
for (i, s) in NSScreen.screens.enumerated() {
    let did = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    let cgB = CGDisplayBounds(did)
    let contains = NSMouseInRect(mouseCocoa, s.frame, false) || cgB.contains(mouseCG)
    if contains && mouseScreenIdx == nil { mouseScreenIdx = i }
    screens.append(ScreenInfo(index: i, name: s.localizedName, displayID: did,
        cocoaFrame: Rect(s.frame), cocoaVisibleFrame: Rect(s.visibleFrame),
        cgBounds: Rect(cgB), cgVisibleFrame: Rect(cocoaToCG(s.visibleFrame)),
        backingScale: Double(s.backingScaleFactor), isMain: s == NSScreen.main, containsMouse: contains))
}
@MainActor func screenIndex(for r: CGRect) -> Int? {
    var best: (Int, CGFloat)? = nil
    for s in screens { let a = area(s.cgBounds.cg.intersection(r)); if a > 0 && a > (best?.1 ?? 0) { best = (s.index, a) } }
    return best?.0
}

// MARK: - CG windows

func cgList(_ opt: CGWindowListOption) -> [[String: Any]] {
    (CGWindowListCopyWindowInfo(opt, kCGNullWindowID) as? [[String: Any]]) ?? []
}
let onRaw = cgList([.optionOnScreenOnly, .excludeDesktopElements])
let allRaw = cgList([.optionAll, .excludeDesktopElements])
let onIDs = Set(onRaw.compactMap { ($0["kCGWindowNumber"] as? NSNumber)?.uint32Value })
@MainActor func toWin(_ d: [String: Any]) -> CGWin {
    let b = (d["kCGWindowBounds"] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) } ?? .null
    let id = (d["kCGWindowNumber"] as? NSNumber)?.uint32Value ?? 0
    return CGWin(id: id, layer: (d["kCGWindowLayer"] as? NSNumber)?.intValue ?? -999,
                 owner: d["kCGWindowOwnerName"] as? String ?? "?", pid: (d["kCGWindowOwnerPID"] as? NSNumber)?.int32Value ?? -1,
                 bounds: Rect(b), alpha: (d["kCGWindowAlpha"] as? NSNumber)?.doubleValue ?? -1,
                 isOnscreen: (d["kCGWindowIsOnscreen"] as? NSNumber)?.boolValue ?? false,
                 inOnScreenOnlyList: onIDs.contains(id), name: d["kCGWindowName"] as? String)
}
let cgOn = onRaw.map(toWin)
let cgAll = allRaw.map(toWin)
let stripWins = cgAll.filter { $0.owner == "WindowManager" || $0.owner == "Dock" }

// Strip estimate: on-screen WindowManager windows on the mouse screen, starting in the left 25% and narrower than half the screen.
var stripEstimate: CGRect? = nil
if let mi = mouseScreenIdx {
    let sb = screens[mi].cgBounds.cg
    for w in cgOn where w.owner == "WindowManager" {
        let b = w.bounds.cg
        guard sb.intersects(b), b.minX < sb.minX + sb.width * 0.25, b.width < sb.width * 0.5 else { continue }
        stripEstimate = stripEstimate.map { $0.union(b) } ?? b
    }
}

// MARK: - Stage Manager strip via AX on com.apple.WindowManager (read-only)

var stripNodes: [StripNode] = []
var stagedIDs: [UInt32] = []
@MainActor func walk(_ el: AXUIElement, depth: Int) {
    guard depth <= 6, stripNodes.count < 400 else { return }
    let ids = (ax(el, "AXWindowsIDs") as? [NSNumber])?.map { $0.uint32Value }
    if let ids { stagedIDs.append(contentsOf: ids) }
    stripNodes.append(StripNode(depth: depth, role: axString(el, "AXRole"), subrole: axString(el, "AXSubrole"),
        title: axString(el, "AXTitle"), desc: axString(el, "AXDescription"), frame: axFrame(el).map(Rect.init), windowIDs: ids))
    for c in axChildren(el) { walk(c, depth: depth + 1) }
}
if axTrusted, let wm = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.WindowManager").first {
    let app = AXUIElementCreateApplication(wm.processIdentifier)
    AXUIElementSetMessagingTimeout(app, 1.0) // client-side IPC timeout only; not a window attribute
    walk(app, depth: 0)
}
let stagedSet = Set(stagedIDs)

// MARK: - AX windows of regular apps (read-only)

var axWins: [AXWin] = []
let regularApps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
if axTrusted {
    for app in regularApps {
        let el = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(el, 1.0)
        let wins = (ax(el, "AXWindows") as? [AXUIElement]) ?? []
        for w in wins {
            let f = axFrame(w)
            let matches = f.map { fr in cgAll.filter { $0.pid == app.processIdentifier && $0.layer == 0 && approx($0.bounds.cg, fr) }.map { $0.id } } ?? []
            axWins.append(AXWin(pid: app.processIdentifier, app: app.localizedName ?? "?", bundleID: app.bundleIdentifier,
                title: axString(w, "AXTitle"), role: axString(w, "AXRole"), subrole: axString(w, "AXSubrole"),
                position: f.map(Rect.init), minimized: axBool(w, "AXMinimized"), fullScreen: axBool(w, "AXFullScreen"),
                main: axBool(w, "AXMain"), focused: axBool(w, "AXFocused"), matchedCGWindowIDs: matches))
        }
    }
}
let axNote = axTrusted
    ? "AX trusted. CG<->AX matching uses pid+bounds (±2pt) only; public API has no AXUIElement->CGWindowID mapping (_AXUIElementGetWindow is private and deliberately NOT used), so windows with identical bounds in the same app are ambiguous."
    : "AX NOT trusted: AX window enumeration and Stage Manager strip AX tree skipped. Classification below relies on CoreGraphics only."

// MARK: - Classification

let regularPIDs = Set(regularApps.map { $0.processIdentifier })
let hiddenPIDs = Set(regularApps.filter { $0.isHidden }.map { $0.processIdentifier })
var out: [Classified] = []
let stripRight: CGFloat? = stripEstimate?.maxX

for w in cgAll where regularPIDs.contains(w.pid) && w.layer == 0 {
    let b = w.bounds.cg
    let si = screenIndex(for: b)
    let axw = axWins.first { $0.matchedCGWindowIDs.contains(w.id) }
    let title = axw?.title ?? w.name
    func add(_ c: String, _ r: String) { out.append(Classified(cgWindowID: w.id, owner: w.owner, pid: w.pid, title: title, bounds: w.bounds, screenIndex: si, classification: c, reason: r)) }
    if b.width < 80 || b.height < 60 { add("UNKNOWN", "tiny window (<80x60), helper/utility; skip"); continue }
    if w.alpha == 0 { add("UNKNOWN", "alpha=0; skip"); continue }
    if axw?.minimized == true { add("MINIMIZED", "AXMinimized=true"); continue }
    if stagedSet.contains(w.id) { add("STAGED", "id listed in WindowManager strip AXWindowsIDs"); continue }
    if hiddenPIDs.contains(w.pid) { add("HIDDEN_APP", "NSRunningApplication.isHidden"); continue }
    if !w.inOnScreenOnlyList {
        if axTrusted && axw != nil { add("STAGED?", "in AX window list but NOT in CG on-screen list -> likely shelved by Stage Manager") }
        else if axTrusted { add("OFF_SCREEN", "not on screen, no AX match -> other Space / shelved / internal; skip") }
        else { add("OFF_SCREEN", "not in CG on-screen list (shelved / other Space / internal); undecidable without AX") }
        continue
    }
    guard let si, let ms = mouseScreenIdx else { add("UNKNOWN", "no screen intersects bounds"); continue }
    if si != ms { add("OTHER_SCREEN", "mostly on screen \(si), mouse on screen \(ms)"); continue }
    if let sr = stripRight, b.maxX <= sr + 4 { add("STAGED?", "on-screen but entirely inside estimated left strip"); continue }
    var reason = "layer0, on-screen, on mouse screen"
    if axTrusted && axw == nil { reason += "; no AX match" }
    if let sr = stripRight, b.minX < sr { reason += "; overlaps strip (x<\(Int(sr)))" }
    add("ACTIVE", reason)
}
for a in axWins where a.matchedCGWindowIDs.isEmpty {
    out.append(Classified(cgWindowID: nil, owner: a.app, pid: a.pid, title: a.title, bounds: a.position,
        screenIndex: a.position.flatMap { screenIndex(for: $0.cg) },
        classification: a.minimized == true ? "MINIMIZED" : "UNKNOWN", reason: "AX window with no CG bounds match"))
}

let iso = ISO8601DateFormatter(); iso.timeZone = .current
let report = Report(timestamp: iso.string(from: Date()), osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
    processName: ProcessInfo.processInfo.processName, pid: getpid(), ppid: getppid(), executablePath: CommandLine.arguments[0],
    axTrusted: axTrusted, screenCaptureAccess: screenCapture, stageManager: stage,
    mouseCocoa: [mouseCocoa.x, mouseCocoa.y], mouseCG: [mouseCG.x, mouseCG.y], mouseScreenIndex: mouseScreenIdx,
    screens: screens, frontmostApp: NSWorkspace.shared.frontmostApplication?.localizedName,
    stripWindowsCG: stripWins, stripEstimateCG: stripEstimate.map(Rect.init), stripAXTree: stripNodes,
    stagedWindowIDsFromAX: stagedIDs, cgOnScreen: cgOn, cgAllCount: cgAll.count,
    axWindows: axWins, axNote: axNote, classified: out)

// MARK: - Output

if wantJSON {
    let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    print(String(data: try! enc.encode(report), encoding: .utf8)!)
    exit(0)
}
func pad(_ s: String, _ n: Int) -> String { s.count >= n ? String(s.prefix(n - 1)) + " " : s + String(repeating: " ", count: n - s.count) }
print("== ywprobe list (READ-ONLY) \(report.timestamp)")
print("OS: \(report.osVersion)")
print("AXIsProcessTrusted: \(axTrusted)   ScreenCaptureAccess(preflight): \(screenCapture)")
print("Process: \(report.processName) pid=\(report.pid) ppid=\(report.ppid) path=\(report.executablePath)")
print("Stage Manager prefs: \(stage.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))")
print("Frontmost app: \(report.frontmostApp ?? "?")")
print(String(format: "Mouse: cocoa(%.0f,%.0f) cg(%.0f,%.0f) -> screen ", mouseCocoa.x, mouseCocoa.y, mouseCG.x, mouseCG.y) + (mouseScreenIdx.map { "\($0)" } ?? "none"))
print("\n-- Screens")
for s in screens { print("[\(s.index)] \(s.name) id=\(s.displayID) scale=\(s.backingScale) main=\(s.isMain) mouse=\(s.containsMouse)\n     cocoa frame=\(s.cocoaFrame.s) visible=\(s.cocoaVisibleFrame.s)\n     cg bounds=\(s.cgBounds.s) cgVisible=\(s.cgVisibleFrame.s)") }
print("\n-- WindowManager / Dock windows (CG, all)  strip estimate on mouse screen: \(stripEstimate.map { Rect($0).s } ?? "none")")
for w in stripWins { print("  #\(w.id) \(pad(w.owner, 14)) L=\(w.layer) onscreen=\(w.inOnScreenOnlyList) a=\(w.alpha) \(w.bounds.s) name=\(w.name ?? "nil")") }
print("\n-- Stage Manager strip AX tree (com.apple.WindowManager): \(stripNodes.count) nodes, staged IDs=\(stagedIDs)")
for n in stripNodes.prefix(80) { print("  " + String(repeating: "  ", count: n.depth) + "\(n.role ?? "?")/\(n.subrole ?? "-") title=\(n.title ?? "nil") desc=\(n.desc ?? "nil") frame=\(n.frame?.s ?? "nil") ids=\(n.windowIDs.map { "\($0)" } ?? "-")") }
print("\n-- CG on-screen windows, layer 0 (total on-screen \(cgOn.count), all \(cgAll.count))")
for w in cgOn where w.layer == 0 { print("  #\(w.id) \(pad(w.owner, 20)) pid=\(w.pid) a=\(w.alpha) \(w.bounds.s) name=\(w.name.map { "\"\($0)\"" } ?? "nil")") }
print("\n-- AX windows (\(axWins.count)) — \(axNote)")
for a in axWins { print("  \(pad(a.app, 18)) \(pad(a.title ?? "nil", 30)) \(a.subrole ?? "-") \(a.position?.s ?? "nil") min=\(a.minimized.map { "\($0)" } ?? "?") fs=\(a.fullScreen.map { "\($0)" } ?? "?") main=\(a.main.map { "\($0)" } ?? "?") focus=\(a.focused.map { "\($0)" } ?? "?") cg=\(a.matchedCGWindowIDs)") }
print("\n-- CLASSIFICATION (regular apps, layer 0)")
print(pad("CLASS", 13) + pad("WID", 7) + pad("OWNER", 20) + pad("TITLE", 28) + pad("SCR", 4) + pad("BOUNDS(cg)", 24) + "REASON")
for c in out.sorted(by: { ($0.classification, $0.owner) < ($1.classification, $1.owner) }) {
    print(pad(c.classification, 13) + pad(c.cgWindowID.map { "\($0)" } ?? "-", 7) + pad(c.owner, 20) + pad(c.title ?? "nil", 28) + pad(c.screenIndex.map { "\($0)" } ?? "-", 4) + pad(c.bounds?.s ?? "nil", 24) + c.reason)
}
