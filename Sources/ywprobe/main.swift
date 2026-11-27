// ywprobe — yWindow Phase 02.2 read-only probe.
// STRICTLY READ-ONLY: never calls AXUIElementSetAttributeValue / AXUIElementPerformAction,
// never moves / resizes / minimizes / hides / closes windows, never changes system settings.
// Public API: AppKit, CoreGraphics, ApplicationServices (AXUIElementCopyAttributeValue,
// AXUIElementCopyAttributeNames, AXUIElementIsAttributeSettable, AXIsProcessTrusted).
// Undocumented: the attribute NAME "AXWindowsIDs" on com.apple.WindowManager elements (read through
// the public AXUIElementCopyAttributeValue). Optional enhancement only; disable with --no-ax-windowids.
// Private _AXUIElementGetWindow is NOT used; AX<->CG matching is pid + bounds (±2pt).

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
    var cocoaFrame: Rect; var cocoaVisibleFrame: Rect; var cgBounds: Rect; var cgVisibleFrame: Rect
    var backingScale: Double; var isMain: Bool; var containsMouse: Bool
}
struct CGWin: Codable {
    var id: UInt32; var layer: Int; var owner: String; var pid: Int32
    var bounds: Rect; var alpha: Double; var isOnscreen: Bool; var inOnScreenOnlyList: Bool
    var zIndex: Int?            // index in on-screen list (0 = frontmost)
    var name: String?
}
struct AXWin: Codable {
    var pid: Int32; var app: String; var bundleID: String?
    var title: String?; var role: String?; var subrole: String?
    var frame: Rect?; var minimized: Bool?; var fullScreen: Bool?; var main: Bool?; var focused: Bool?
    var positionSettable: Bool?; var sizeSettable: Bool?
    var matchedCGWindowIDs: [UInt32]; var match: String   // matched / ambiguous / unmatched
}
struct StripNode: Codable {
    var depth: Int; var role: String?; var subrole: String?; var title: String?; var desc: String?
    var frame: Rect?; var attributeNames: [String]; var windowIDs: [UInt32]?
}
struct IDMapping: Codable { var id: UInt32; var cgOwner: String?; var cgBounds: Rect?; var cgOnScreen: Bool?; var kind: String }
struct Signals: Codable {
    var cgRuleA: Bool        // bounds identical to an on-screen WindowManager window (thumbnail)
    var cgRuleB: Bool        // entirely inside left strip region
    var axWindowIDs: Bool?   // nil = not available / disabled
    var axMatch: String?     // matched / ambiguous / unmatched / nil(no AX)
    var axMinimized: Bool?
    var occludedPct: Int?    // approx % of the window covered by layer-0 windows in front (CG z-order)
}
struct Classified: Codable {
    var cgWindowID: UInt32?; var owner: String; var pid: Int32; var title: String?
    var bounds: Rect?; var screenIndex: Int?; var classification: String; var reason: String; var signals: Signals
}
struct StripInset: Codable { var value: Double; var source: String; var measuredRightEdge: Double?; var margin: Double; var fallback: Double }
struct Config: Codable {
    var stripInset: Double?           // fixed value in pt (overrides measurement)
    var stripInsetFallback: Double?   // used when strip cannot be measured (default 190)
    var stripMargin: Double?          // extra gap added to the measured strip edge (default 8)
    var useAXWindowIDs: Bool?         // default true
}
struct Report: Codable {
    var timestamp: String; var osVersion: String
    var processName: String; var pid: Int32; var ppid: Int32; var executablePath: String
    var axTrusted: Bool; var screenCaptureAccess: Bool; var axWindowIDsEnabled: Bool
    var configPath: String?; var config: Config?
    var stageManager: [String: String]
    var mouseCocoa: [Double]; var mouseCG: [Double]; var mouseScreenIndex: Int?
    var screens: [ScreenInfo]; var frontmostApp: String?
    var stripWindowsCG: [CGWin]; var stripMeasuredCG: Rect?; var stripInset: StripInset?
    var stripAXTree: [StripNode]; var axWindowIDsRaw: [UInt32]; var axWindowIDsMapping: [IDMapping]
    var cgOnScreen: [CGWin]; var cgAllCount: Int
    var axWindows: [AXWin]; var axMatchStats: [String: Int]; var axNote: String
    var classified: [Classified]; var comparison: [String: Int]
}

// MARK: - AX helpers (read-only)

func ax(_ el: AXUIElement, _ attr: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success ? v : nil
}
func axString(_ el: AXUIElement, _ a: String) -> String? { ax(el, a) as? String }
func axBool(_ el: AXUIElement, _ a: String) -> Bool? { (ax(el, a) as? NSNumber)?.boolValue }
func axSettable(_ el: AXUIElement, _ a: String) -> Bool? {
    var b: DarwinBoolean = false
    return AXUIElementIsAttributeSettable(el, a as CFString, &b) == .success ? b.boolValue : nil
}
func axNames(_ el: AXUIElement) -> [String] {
    var names: CFArray?
    return AXUIElementCopyAttributeNames(el, &names) == .success ? ((names as? [String]) ?? []) : []
}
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

// MARK: - Args & config

let args = Array(CommandLine.arguments.dropFirst())
func argValue(_ name: String) -> String? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
let wantJSON = args.contains("--json")
let wantPrompt = args.contains("--prompt")
if let sub = args.first, ["move-test", "split2", "undo", "verify", "diag-app"].contains(sub) { exit(Phase03CLI.run(args)) }
guard args.first == "list" else {
    print("""
    usage: ywprobe list [--json] [--prompt] [--strip-inset PT] [--config FILE] [--no-ax-windowids]
      read-only probe.
      --strip-inset PT     fixed left Stage Manager protection width in pt (overrides config + measurement)
      --config FILE        JSON config (default: ./config/ywindow.json if present)
      --no-ax-windowids    disable the undocumented AXWindowsIDs enhancement (CG rules only)
      --prompt             only asks macOS to show its Accessibility prompt (never changes settings)
    """)
    exit(args.isEmpty ? 0 : 2)
}
let configPath: String? = argValue("--config") ?? (FileManager.default.fileExists(atPath: "config/ywindow.json") ? "config/ywindow.json" : nil)
let config: Config? = configPath.flatMap { try? JSONDecoder().decode(Config.self, from: Data(contentsOf: URL(fileURLWithPath: $0))) }
let useAXWindowIDs = !args.contains("--no-ax-windowids") && (config?.useAXWindowIDs ?? true)
let cliInset = argValue("--strip-inset").flatMap(Double.init)
let insetFallback = config?.stripInsetFallback ?? 190
let insetMargin = config?.stripMargin ?? 8

// MARK: - Permissions (read-only)

let axTrusted: Bool = wantPrompt
    ? AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    : AXIsProcessTrusted()
let screenCapture = CGPreflightScreenCaptureAccess()   // never prompts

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

func cgList(_ opt: CGWindowListOption) -> [[String: Any]] { (CGWindowListCopyWindowInfo(opt, kCGNullWindowID) as? [[String: Any]]) ?? [] }
let onRaw = cgList([.optionOnScreenOnly, .excludeDesktopElements])
let allRaw = cgList([.optionAll, .excludeDesktopElements])
var onZ: [UInt32: Int] = [:]
for (i, d) in onRaw.enumerated() { if let n = (d["kCGWindowNumber"] as? NSNumber)?.uint32Value { onZ[n] = i } }
@MainActor func toWin(_ d: [String: Any]) -> CGWin {
    let b = (d["kCGWindowBounds"] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) } ?? .null
    let id = (d["kCGWindowNumber"] as? NSNumber)?.uint32Value ?? 0
    return CGWin(id: id, layer: (d["kCGWindowLayer"] as? NSNumber)?.intValue ?? -999,
                 owner: d["kCGWindowOwnerName"] as? String ?? "?", pid: (d["kCGWindowOwnerPID"] as? NSNumber)?.int32Value ?? -1,
                 bounds: Rect(b), alpha: (d["kCGWindowAlpha"] as? NSNumber)?.doubleValue ?? -1,
                 isOnscreen: (d["kCGWindowIsOnscreen"] as? NSNumber)?.boolValue ?? false,
                 inOnScreenOnlyList: onZ[id] != nil, zIndex: onZ[id], name: d["kCGWindowName"] as? String)
}
let cgOn = onRaw.map(toWin)
let cgAll = allRaw.map(toWin)
let cgByID = Dictionary(cgAll.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
let stripWins = cgAll.filter { $0.owner == "WindowManager" || $0.owner == "Dock" }
let wmOnScreen = cgOn.filter { $0.owner == "WindowManager" && $0.layer == 0 }

// MARK: - Left strip measurement & inset (configurable)

var stripMeasured: CGRect? = nil
var stripInset: StripInset? = nil
if let mi = mouseScreenIdx {
    let sb = screens[mi].cgBounds.cg
    for w in wmOnScreen {
        let b = w.bounds.cg
        guard sb.intersects(b), b.minX < sb.minX + sb.width * 0.25, b.width < sb.width * 0.5 else { continue }
        stripMeasured = stripMeasured.map { $0.union(b) } ?? b
    }
    let measuredEdge = stripMeasured.map { Double($0.maxX - sb.minX) }
    if let v = cliInset { stripInset = StripInset(value: v, source: "cli --strip-inset", measuredRightEdge: measuredEdge, margin: 0, fallback: insetFallback) }
    else if let v = config?.stripInset { stripInset = StripInset(value: v, source: "config stripInset (\(configPath ?? ""))", measuredRightEdge: measuredEdge, margin: 0, fallback: insetFallback) }
    else if let e = measuredEdge { stripInset = StripInset(value: e + insetMargin, source: "measured (WindowManager on-screen windows) + margin", measuredRightEdge: e, margin: insetMargin, fallback: insetFallback) }
    else if stage["GloballyEnabled"] == "1" && stage["AutoHide"] == "0" { stripInset = StripInset(value: insetFallback, source: "fallback (strip not measurable)", measuredRightEdge: nil, margin: 0, fallback: insetFallback) }
    else { stripInset = StripInset(value: 0, source: "Stage Manager off or strip auto-hidden", measuredRightEdge: nil, margin: 0, fallback: insetFallback) }
}
// region used by rule B: actual measured strip (not the protective inset) when available, else inset
let ruleBRightEdge: CGFloat? = {
    guard let mi = mouseScreenIdx else { return nil }
    let sb = screens[mi].cgBounds.cg
    if let m = stripMeasured { return m.maxX }
    if let i = stripInset, i.value > 0 { return sb.minX + CGFloat(i.value) }
    return nil
}()

// MARK: - WindowManager AX tree & AXWindowsIDs (undocumented attribute, optional)

var stripNodes: [StripNode] = []
var axWindowIDsRaw: [UInt32] = []
@MainActor func walk(_ el: AXUIElement, depth: Int) {
    guard depth <= 7, stripNodes.count < 500 else { return }
    let ids = useAXWindowIDs ? (ax(el, "AXWindowsIDs") as? [NSNumber])?.map { $0.uint32Value } : nil
    if let ids { axWindowIDsRaw.append(contentsOf: ids) }
    stripNodes.append(StripNode(depth: depth, role: axString(el, "AXRole"), subrole: axString(el, "AXSubrole"),
        title: axString(el, "AXTitle"), desc: axString(el, "AXDescription"), frame: axFrame(el).map(Rect.init),
        attributeNames: axNames(el), windowIDs: ids))
    for c in axChildren(el) { walk(c, depth: depth + 1) }
}
if axTrusted, let wm = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.WindowManager").first {
    let app = AXUIElementCreateApplication(wm.processIdentifier)
    AXUIElementSetMessagingTimeout(app, 1.0)   // client-side IPC timeout; not a window attribute
    walk(app, depth: 0)
}
let axIDSet = Set(axWindowIDsRaw)
let wmIDs = Set(wmOnScreen.map { $0.id })
let idMapping: [IDMapping] = axWindowIDsRaw.map { id in
    let w = cgByID[id]
    let kind = w == nil ? "not in CG list" : (w!.owner == "WindowManager" ? "WindowManager thumbnail" : (w!.layer == 0 ? "app window (layer 0)" : "app window (layer \(w!.layer))"))
    return IDMapping(id: id, cgOwner: w?.owner, cgBounds: w?.bounds, cgOnScreen: w?.inOnScreenOnlyList, kind: kind)
}

// MARK: - AX windows of regular apps (read-only)

var axWins: [AXWin] = []
let regularApps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
if axTrusted {
    for app in regularApps {
        let el = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(el, 1.0)
        for w in (ax(el, "AXWindows") as? [AXUIElement]) ?? [] {
            let f = axFrame(w)
            let m = f.map { fr in cgAll.filter { $0.pid == app.processIdentifier && $0.layer == 0 && approx($0.bounds.cg, fr) }.map { $0.id } } ?? []
            axWins.append(AXWin(pid: app.processIdentifier, app: app.localizedName ?? "?", bundleID: app.bundleIdentifier,
                title: axString(w, "AXTitle"), role: axString(w, "AXRole"), subrole: axString(w, "AXSubrole"),
                frame: f.map(Rect.init), minimized: axBool(w, "AXMinimized"), fullScreen: axBool(w, "AXFullScreen"),
                main: axBool(w, "AXMain"), focused: axBool(w, "AXFocused"),
                positionSettable: axSettable(w, "AXPosition"), sizeSettable: axSettable(w, "AXSize"),
                matchedCGWindowIDs: m, match: m.isEmpty ? "unmatched" : (m.count == 1 ? "matched" : "ambiguous")))
        }
    }
}
// a CG window claimed by more than one AX window is also ambiguous
var cgClaims: [UInt32: Int] = [:]
for a in axWins { for id in a.matchedCGWindowIDs { cgClaims[id, default: 0] += 1 } }
var axMatchStats: [String: Int] = ["matched": 0, "ambiguous": 0, "unmatched": 0, "cgClaimedByMultipleAX": cgClaims.values.filter { $0 > 1 }.count]
for a in axWins { axMatchStats[a.match, default: 0] += 1 }
let axNote = axTrusted
    ? "AX trusted. AX<->CG matching = pid + bounds (±2pt), no private _AXUIElementGetWindow."
    : "AX NOT trusted: AX windows, settable checks and WindowManager AX tree/AXWindowsIDs NOT tested. CG-only classification."

// MARK: - Occlusion (CG z-order, sampled)

@MainActor func occlusionPct(_ w: CGWin) -> Int? {
    guard let z = w.zIndex else { return nil }
    let r = w.bounds.cg
    let front = cgOn.filter { ($0.zIndex ?? Int.max) < z && $0.layer == 0 && $0.alpha > 0 && $0.bounds.cg.intersects(r) }.map { $0.bounds.cg }
    if front.isEmpty { return 0 }
    var covered = 0; let n = 20
    for i in 0..<n { for j in 0..<n {
        let p = CGPoint(x: r.minX + (CGFloat(i) + 0.5) * r.width / CGFloat(n), y: r.minY + (CGFloat(j) + 0.5) * r.height / CGFloat(n))
        if front.contains(where: { $0.contains(p) }) { covered += 1 }
    } }
    return covered * 100 / (n * n)
}

// MARK: - Classification

let regularPIDs = Set(regularApps.map { $0.processIdentifier })
let hiddenPIDs = Set(regularApps.filter { $0.isHidden }.map { $0.processIdentifier })
var out: [Classified] = []
var cmp: [String: Int] = [:]
for w in cgAll where regularPIDs.contains(w.pid) && w.layer == 0 {
    let b = w.bounds.cg
    let si = screenIndex(for: b)
    let axw = axWins.first { $0.matchedCGWindowIDs.contains(w.id) }
    let ambiguous = axw?.match == "ambiguous" || (cgClaims[w.id] ?? 0) > 1
    let ruleA = w.inOnScreenOnlyList && wmOnScreen.contains { approx($0.bounds.cg, b, tol: 1) }
    let ruleB: Bool = {
        guard w.inOnScreenOnlyList, let e = ruleBRightEdge, let mi = mouseScreenIdx, si == mi else { return false }
        return b.maxX <= e + 4
    }()
    let axIDs: Bool? = (axTrusted && useAXWindowIDs && !stripNodes.isEmpty) ? axIDSet.contains(w.id) : nil
    let sig = Signals(cgRuleA: ruleA, cgRuleB: ruleB, axWindowIDs: axIDs, axMatch: axTrusted ? (axw?.match ?? "unmatched") : nil,
                      axMinimized: axw?.minimized, occludedPct: w.inOnScreenOnlyList ? occlusionPct(w) : nil)
    let title = axw?.title ?? w.name
    func add(_ c: String, _ r: String) {
        out.append(Classified(cgWindowID: w.id, owner: w.owner, pid: w.pid, title: title, bounds: w.bounds, screenIndex: si, classification: c, reason: r, signals: sig))
    }
    if (b.width < 80 || b.height < 60) && !(ruleA || ruleB || axIDs == true) { add("IGNORED", "tiny / menu-bar-sized helper (<80x60)"); continue }
    if w.alpha == 0 { add("IGNORED", "alpha=0"); continue }
    // comparison of staged signals (only meaningful for on-screen windows when AXWindowsIDs available)
    if let axIDs, w.inOnScreenOnlyList {
        let cgStaged = ruleA || ruleB
        let key = cgStaged == axIDs ? (axIDs ? "agree_staged" : "agree_not_staged") : (cgStaged ? "cg_only_staged" : "axids_only_staged")
        cmp[key, default: 0] += 1
    }
    if axw?.minimized == true { add("MINIMIZED", "AXMinimized=true"); continue }
    if hiddenPIDs.contains(w.pid) { add("HIDDEN_APP", "NSRunningApplication.isHidden"); continue }
    if ruleA || ruleB {
        var r = [ruleA ? "A: bounds == WindowManager thumbnail" : nil, ruleB ? "B: inside left strip" : nil].compactMap { $0 }.joined(separator: " + ")
        if let axIDs { r += axIDs ? "; AXWindowsIDs agrees" : "; AXWindowsIDs does NOT list it" }
        add("STAGED", r); continue
    }
    if axIDs == true {
        add("UNCERTAIN", w.inOnScreenOnlyList ? "AXWindowsIDs lists it but CG rules see a normal window -> conflict, skip" : "AXWindowsIDs lists it (off-screen) -> staged, skip")
        continue
    }
    if !w.inOnScreenOnlyList {
        if axTrusted && axw != nil { add("UNCERTAIN", "in AX list (current Space?) but not on-screen; staged overflow or other state -> skip") }
        else { add("OFF_SCREEN", "not in CG on-screen list (shelved / other Space / internal)") }
        continue
    }
    guard let si, let ms = mouseScreenIdx else { add("UNCERTAIN", "no screen intersects bounds"); continue }
    if si != ms { add("OTHER_SCREEN", "mostly on screen \(si), mouse on screen \(ms)"); continue }
    if ambiguous { add("UNCERTAIN", "AX<->CG match ambiguous (same pid + same bounds)"); continue }
    if axTrusted && axw == nil { add("UNCERTAIN", "on-screen but no AX window matches (cannot be controlled safely)"); continue }
    if axw?.fullScreen == true { add("UNCERTAIN", "AXFullScreen=true -> skip"); continue }
    var r = "on-screen layer0 on mouse screen, not in strip"
    if let o = sig.occludedPct, o > 0 { r += ", \(o)% occluded" }
    if let e = ruleBRightEdge, b.minX < e { r += ", overlaps strip edge x<\(Int(e))" }
    if !axTrusted { r += " [CG-only; needs AX to move]" }
    else if axw?.positionSettable != true || axw?.sizeSettable != true { add("UNCERTAIN", r + "; AXPosition/AXSize not settable"); continue }
    add("ACTIVE", r)
}
for a in axWins where a.matchedCGWindowIDs.isEmpty {
    out.append(Classified(cgWindowID: nil, owner: a.app, pid: a.pid, title: a.title, bounds: a.frame,
        screenIndex: a.frame.flatMap { screenIndex(for: $0.cg) }, classification: a.minimized == true ? "MINIMIZED" : "UNCERTAIN",
        reason: "AX window with no CG bounds match", signals: Signals(cgRuleA: false, cgRuleB: false, axWindowIDs: nil, axMatch: "unmatched", axMinimized: a.minimized, occludedPct: nil)))
}

let iso = ISO8601DateFormatter(); iso.timeZone = .current
let report = Report(timestamp: iso.string(from: Date()), osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
    processName: ProcessInfo.processInfo.processName, pid: getpid(), ppid: getppid(), executablePath: CommandLine.arguments[0],
    axTrusted: axTrusted, screenCaptureAccess: screenCapture, axWindowIDsEnabled: useAXWindowIDs,
    configPath: configPath, config: config, stageManager: stage,
    mouseCocoa: [mouseCocoa.x, mouseCocoa.y], mouseCG: [mouseCG.x, mouseCG.y], mouseScreenIndex: mouseScreenIdx,
    screens: screens, frontmostApp: NSWorkspace.shared.frontmostApplication?.localizedName,
    stripWindowsCG: stripWins, stripMeasuredCG: stripMeasured.map(Rect.init), stripInset: stripInset,
    stripAXTree: stripNodes, axWindowIDsRaw: axWindowIDsRaw, axWindowIDsMapping: idMapping,
    cgOnScreen: cgOn, cgAllCount: cgAll.count, axWindows: axWins, axMatchStats: axMatchStats, axNote: axNote,
    classified: out, comparison: cmp)

// MARK: - Output

if wantJSON {
    let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    print(String(data: try! enc.encode(report), encoding: .utf8)!)
    exit(0)
}
func pad(_ s: String, _ n: Int) -> String { s.count >= n ? String(s.prefix(n - 1)) + " " : s + String(repeating: " ", count: n - s.count) }
func b(_ v: Bool?) -> String { v.map { $0 ? "Y" : "n" } ?? "-" }
print("== ywprobe list (READ-ONLY) \(report.timestamp)")
print("OS: \(report.osVersion)")
print("AXIsProcessTrusted: \(axTrusted)   ScreenCaptureAccess(preflight): \(screenCapture)   AXWindowsIDs enhancement: \(useAXWindowIDs ? "on" : "off")")
print("Process: \(report.processName) pid=\(report.pid) ppid=\(report.ppid) path=\(report.executablePath)")
print("Config: \(configPath ?? "none")")
print("Stage Manager prefs: \(stage.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))")
print("Frontmost app: \(report.frontmostApp ?? "?")")
print(String(format: "Mouse: cocoa(%.0f,%.0f) cg(%.0f,%.0f) -> screen ", mouseCocoa.x, mouseCocoa.y, mouseCG.x, mouseCG.y) + (mouseScreenIdx.map { "\($0)" } ?? "none"))
print("\n-- Screens")
for s in screens { print("[\(s.index)] \(s.name) id=\(s.displayID) scale=\(s.backingScale) main=\(s.isMain) mouse=\(s.containsMouse)\n     cocoa frame=\(s.cocoaFrame.s) visible=\(s.cocoaVisibleFrame.s)\n     cg bounds=\(s.cgBounds.s) cgVisible=\(s.cgVisibleFrame.s)") }
print("\n-- Left strip: measured=\(stripMeasured.map { Rect($0).s } ?? "none")  inset=\(stripInset.map { String(format: "%.0fpt [%@]", $0.value, $0.source) } ?? "none")  ruleB edge x=\(ruleBRightEdge.map { "\(Int($0))" } ?? "-")")
print("-- WindowManager on-screen windows:")
for w in wmOnScreen { print("  #\(w.id) z=\(w.zIndex ?? -1) \(w.bounds.s)") }
print("\n-- WindowManager AX tree: \(stripNodes.count) nodes; AXWindowsIDs raw=\(axWindowIDsRaw)")
for n in stripNodes.prefix(120) {
    print("  " + String(repeating: "  ", count: n.depth) + "\(n.role ?? "?")/\(n.subrole ?? "-") title=\(n.title ?? "nil") desc=\(n.desc ?? "nil") frame=\(n.frame?.s ?? "nil") ids=\(n.windowIDs.map { "\($0)" } ?? "-")")
    print("  " + String(repeating: "  ", count: n.depth) + "   attrs=\(n.attributeNames.joined(separator: ","))")
}
print("-- AXWindowsIDs -> CG mapping")
for m in idMapping { print("  \(m.id): \(m.kind) owner=\(m.cgOwner ?? "-") bounds=\(m.cgBounds?.s ?? "-") onscreen=\(b(m.cgOnScreen))") }
print("\n-- CG on-screen layer 0 (front to back)")
for w in cgOn where w.layer == 0 { print("  z=\(w.zIndex ?? -1) #\(w.id) \(pad(w.owner, 20)) pid=\(w.pid) \(w.bounds.s)") }
print("\n-- AX windows (\(axWins.count)) — \(axNote)\n   match stats: \(axMatchStats.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))")
for a in axWins { print("  \(pad(a.app, 16)) \(pad(a.title ?? "nil", 30)) \(a.subrole ?? "-") \(a.frame?.s ?? "nil") min=\(b(a.minimized)) fs=\(b(a.fullScreen)) main=\(b(a.main)) focus=\(b(a.focused)) posSet=\(b(a.positionSettable)) sizeSet=\(b(a.sizeSettable)) \(a.match) cg=\(a.matchedCGWindowIDs)") }
print("\n-- CLASSIFICATION (regular apps, layer 0; IGNORED rows omitted, see JSON)")
print(pad("CLASS", 13) + pad("WID", 7) + pad("OWNER", 16) + pad("TITLE", 26) + pad("SCR", 4) + pad("BOUNDS(cg)", 22) + pad("A B IDs AX occ", 22) + "REASON")
for c in out.sorted(by: { ($0.classification, $0.owner) < ($1.classification, $1.owner) }) where c.classification != "IGNORED" {
    let s = c.signals
    let sg = "\(b(s.cgRuleA)) \(b(s.cgRuleB)) \(b(s.axWindowIDs))   \(pad(s.axMatch ?? "-", 9))\(s.occludedPct.map { "\($0)%" } ?? "-")"
    print(pad(c.classification, 13) + pad(c.cgWindowID.map { "\($0)" } ?? "-", 7) + pad(c.owner, 16) + pad(c.title ?? "nil", 26) + pad(c.screenIndex.map { "\($0)" } ?? "-", 4) + pad(c.bounds?.s ?? "nil", 22) + pad(sg, 22) + c.reason)
}
print("IGNORED rows: \(out.filter { $0.classification == "IGNORED" }.count)")
print("Counts: " + Dictionary(grouping: out, by: { $0.classification }).map { "\($0.key)=\($0.value.count)" }.sorted().joined(separator: " "))
print("CG rules vs AXWindowsIDs (on-screen, non-ignored): " + (cmp.isEmpty ? "not available" : cmp.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")))
