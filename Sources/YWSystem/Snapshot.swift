// YWSystem — read side: capture CG + AX state. Read-only (no AX writes here).
import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import YWCore

public struct ScreenDesc {
    public var index: Int
    public var displayID: UInt32
    public var name: String
    public var frame: YRect      // CG global
    public var visible: YRect    // CG global
    public var scale: Double
    public var containsMouse: Bool
}

public final class LiveWindow {
    public var facts: WindowFacts
    public let element: AXUIElement?       // set only when identity is unique
    public var decision: Decision
    public var screenIndex: Int?
    init(facts: WindowFacts, element: AXUIElement?, screenIndex: Int?) {
        self.facts = facts; self.element = element; self.screenIndex = screenIndex
        self.decision = Eligibility.decide(facts)
    }
}

public struct SnapshotOptions {
    public var useAXWindowIDs: Bool
    public var cliStripInset: Double?
    public var config: YWConfig
    /// When set, this display is treated as the target even if the cursor is on another screen (yWindow itself).
    public var preferDisplayID: UInt32?
    public init(useAXWindowIDs: Bool, cliStripInset: Double?, config: YWConfig, preferDisplayID: UInt32? = nil) {
        self.useAXWindowIDs = useAXWindowIDs; self.cliStripInset = cliStripInset; self.config = config
        self.preferDisplayID = preferDisplayID
    }
}

public struct Snapshot {
    public var takenAt: String
    public var axTrusted: Bool
    public var screens: [ScreenDesc]
    public var mouseScreen: ScreenDesc?
    public var mouseCG: (Double, Double)
    public var strips: [UInt32: YRect]          // displayID -> measured strip rect
    public var stripInset: StripInsetResolution?
    public var stageManagerEnabled: Bool
    public var stripAutoHide: Bool
    public var frontmostPID: Int32?
    public var windows: [LiveWindow]
    public var axWindowIDGroups: [[UInt32]]?
    public var summary: StateSummary
    public func window(cgID: UInt32) -> LiveWindow? { windows.first { $0.facts.cgID == cgID } }
}

// MARK: - read-only AX helpers (internal)

func axValue(_ el: AXUIElement, _ a: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(el, a as CFString, &v) == .success ? v : nil
}
func axStr(_ el: AXUIElement, _ a: String) -> String? { axValue(el, a) as? String }
func axBoolValue(_ el: AXUIElement, _ a: String) -> Bool? { (axValue(el, a) as? NSNumber)?.boolValue }
func axIsSettable(_ el: AXUIElement, _ a: String) -> Bool? {
    var b: DarwinBoolean = false
    return AXUIElementIsAttributeSettable(el, a as CFString, &b) == .success ? b.boolValue : nil
}
func axReadFrame(_ el: AXUIElement) -> YRect? {
    guard let pv = axValue(el, "AXPosition"), CFGetTypeID(pv) == AXValueGetTypeID(),
          let sv = axValue(el, "AXSize"), CFGetTypeID(sv) == AXValueGetTypeID() else { return nil }
    var p = CGPoint.zero, s = CGSize.zero
    guard AXValueGetValue(pv as! AXValue, .cgPoint, &p), AXValueGetValue(sv as! AXValue, .cgSize, &s) else { return nil }
    return YRect(x: Double(p.x), y: Double(p.y), w: Double(s.width), h: Double(s.height))
}

private struct CGW { var id: UInt32; var layer: Int; var owner: String; var pid: Int32; var bounds: YRect; var alpha: Double; var z: Int }
private struct AXW { var pid: Int32; var el: AXUIElement; var frame: YRect?; var title: String?; var subrole: String?
    var minimized: Bool?; var fullScreen: Bool?; var posSet: Bool?; var sizeSet: Bool? }

@MainActor
public enum SnapshotTaker {
    public static func capture(_ o: SnapshotOptions) -> Snapshot {
        let trusted = AXIsProcessTrusted()
        let primaryH = Double(NSScreen.screens.first?.frame.height ?? 0)
        let mouseCocoa = NSEvent.mouseLocation
        let mouseCGPt = CGEvent(source: nil)?.location ?? CGPoint(x: mouseCocoa.x, y: CGFloat(primaryH) - mouseCocoa.y)

        var screens: [ScreenDesc] = []
        for (i, s) in NSScreen.screens.enumerated() {
            let did = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            let b = CGDisplayBounds(did)
            let vf = s.visibleFrame
            let contains = NSMouseInRect(mouseCocoa, s.frame, false)
            screens.append(ScreenDesc(index: i, displayID: did, name: s.localizedName,
                frame: YRect(x: Double(b.minX), y: Double(b.minY), w: Double(b.width), h: Double(b.height)),
                visible: Coordinates.cocoaToCG(YRect(x: Double(vf.minX), y: Double(vf.minY), w: Double(vf.width), h: Double(vf.height)), primaryHeight: primaryH),
                scale: Double(s.backingScaleFactor), containsMouse: contains))
        }
        let mouseScreen = screens.first { o.preferDisplayID != nil && $0.displayID == o.preferDisplayID }
            ?? screens.first { $0.containsMouse }
        func screenIndex(_ r: YRect) -> Int? {
            screens.map { ($0.index, $0.frame.intersection(r)?.area ?? 0) }.filter { $0.1 > 0 }.max { $0.1 < $1.1 }?.0
        }

        // CG on-screen windows, front to back
        let raw = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        var cg: [CGW] = []
        for (z, d) in raw.enumerated() {
            guard let id = (d["kCGWindowNumber"] as? NSNumber)?.uint32Value,
                  let bd = d["kCGWindowBounds"] as? NSDictionary,
                  let b = CGRect(dictionaryRepresentation: bd as CFDictionary) else { continue }
            cg.append(CGW(id: id, layer: (d["kCGWindowLayer"] as? NSNumber)?.intValue ?? -1, owner: d["kCGWindowOwnerName"] as? String ?? "?",
                          pid: (d["kCGWindowOwnerPID"] as? NSNumber)?.int32Value ?? -1,
                          bounds: YRect(x: Double(b.minX), y: Double(b.minY), w: Double(b.width), h: Double(b.height)),
                          alpha: (d["kCGWindowAlpha"] as? NSNumber)?.doubleValue ?? 1, z: z))
        }
        let wm = cg.filter { $0.owner == "WindowManager" && $0.layer == 0 }

        // strip per screen (re-measured every capture)
        var strips: [UInt32: YRect] = [:]
        for s in screens {
            for w in wm where w.bounds.intersects(s.frame) && w.bounds.minX < s.frame.minX + s.frame.w * 0.25 && w.bounds.w < s.frame.w * 0.5 {
                strips[s.displayID] = strips[s.displayID].map { $0.union(w.bounds) } ?? w.bounds
            }
        }
        let wmd = UserDefaults(suiteName: "com.apple.WindowManager")
        let smEnabled = (wmd?.object(forKey: "GloballyEnabled") as? NSNumber)?.boolValue ?? false
        let autoHide = (wmd?.object(forKey: "AutoHide") as? NSNumber)?.boolValue ?? false
        var inset: StripInsetResolution? = nil
        if let ms = mouseScreen {
            let edge = strips[ms.displayID].map { $0.maxX - ms.frame.minX }
            inset = StripInsetResolver.resolve(cli: o.cliStripInset, configFixed: o.config.stripInset, stageManagerEnabled: smEnabled,
                                               stripAutoHide: autoHide, measuredRightEdge: edge, margin: o.config.resolvedMargin, fallback: o.config.resolvedFallback)
        }

        // AXWindowsIDs (undocumented attribute name, read via public API) — optional extra signal
        var groups: [[UInt32]]? = nil
        if trusted && o.useAXWindowIDs, let wmApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.WindowManager").first {
            var g: [[UInt32]] = []
            let app = AXUIElementCreateApplication(wmApp.processIdentifier)
            AXUIElementSetMessagingTimeout(app, 1.0)
            var count = 0
            func walk(_ el: AXUIElement, _ depth: Int) {
                guard depth <= 7, count < 500 else { return }
                count += 1
                if let ids = (axValue(el, "AXWindowsIDs") as? [NSNumber])?.map({ $0.uint32Value }) { g.append(ids) }
                for c in (axValue(el, "AXChildren") as? [AXUIElement]) ?? [] { walk(c, depth + 1) }
            }
            walk(app, 0)
            groups = g
        }
        let groupIDs = groups.map { Set($0.flatMap { $0 }) }

        // regular apps & AX windows
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        let regular = Dictionary(apps.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
        var axw: [AXW] = []
        if trusted {
            for app in apps {
                let el = AXUIElementCreateApplication(app.processIdentifier)
                AXUIElementSetMessagingTimeout(el, 1.0)
                for w in (axValue(el, "AXWindows") as? [AXUIElement]) ?? [] {
                    axw.append(AXW(pid: app.processIdentifier, el: w, frame: axReadFrame(w), title: axStr(w, "AXTitle"), subrole: axStr(w, "AXSubrole"),
                                   minimized: axBoolValue(w, "AXMinimized"), fullScreen: axBoolValue(w, "AXFullScreen"),
                                   posSet: axIsSettable(w, "AXPosition"), sizeSet: axIsSettable(w, "AXSize")))
                }
            }
        }
        let excluded = o.config.resolvedExcluded
        var windows: [LiveWindow] = []
        for w in cg where w.layer == 0 && regular[w.pid] != nil && w.alpha > 0 {
            let si = screenIndex(w.bounds)
            let scr = si.map { screens[$0] }
            let ruleA = wm.contains { $0.bounds.approx(w.bounds, tol: 1) }
            let ruleB: Bool = {
                guard let scr, let strip = strips[scr.displayID] else { return false }
                return w.bounds.maxX <= strip.maxX + 4
            }()
            if (w.bounds.w < 80 || w.bounds.h < 60) && !ruleA && !ruleB { continue }   // helper / menu-bar sized
            let matches = axw.filter { $0.pid == w.pid && ($0.frame?.approx(w.bounds, tol: 2) ?? false) }
            var count = matches.count
            if count == 1, let f = matches[0].frame {
                let reverse = cg.filter { $0.pid == w.pid && $0.layer == 0 && $0.bounds.approx(f, tol: 2) }.count
                if reverse > 1 { count = reverse }
            }
            let m = count == 1 ? matches.first : nil
            let app = regular[w.pid]
            let facts = WindowFacts(cgID: w.id, pid: w.pid, app: app?.localizedName ?? w.owner, bundleID: app?.bundleIdentifier,
                title: m?.title ?? matches.first?.title, cgBounds: w.bounds, axFrame: m?.frame, layer: w.layer, onScreen: true,
                onMouseScreen: si != nil && si == mouseScreen?.index, hiddenApp: app?.isHidden ?? false, cgRuleA: ruleA, cgRuleB: ruleB,
                inAXWindowIDs: groupIDs.map { $0.contains(w.id) }, axMatchCount: count, subrole: m?.subrole, minimized: m?.minimized,
                fullScreen: m?.fullScreen, positionSettable: m?.posSet, sizeSettable: m?.sizeSet,
                excluded: app?.bundleIdentifier.map { excluded.contains($0) } ?? false, zIndex: w.z)
            windows.append(LiveWindow(facts: facts, element: m?.el, screenIndex: si))
        }

        let iso = ISO8601DateFormatter(); iso.timeZone = .current; iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let now = iso.string(from: Date())
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let summary = StateSummary(takenAt: now, mouseDisplayID: mouseScreen?.displayID, frontmostPID: frontPID,
            stripRect: mouseScreen.flatMap { strips[$0.displayID] },
            stagedCGIDs: windows.filter { $0.facts.cgRuleA || $0.facts.cgRuleB }.compactMap { $0.facts.cgID }.sorted(),
            axWindowIDGroups: groups,
            activeCGIDs: windows.filter { $0.facts.isActiveByCG }.sorted { ($0.facts.zIndex ?? 0) < ($1.facts.zIndex ?? 0) }.compactMap { $0.facts.cgID },
            windowBounds: Dictionary(windows.compactMap { w in w.facts.cgID.flatMap { id in w.facts.cgBounds.map { ("\(id)", $0) } } }, uniquingKeysWith: { a, _ in a }))
        return Snapshot(takenAt: now, axTrusted: trusted, screens: screens, mouseScreen: mouseScreen, mouseCG: (Double(mouseCGPt.x), Double(mouseCGPt.y)),
                        strips: strips, stripInset: inset, stageManagerEnabled: smEnabled, stripAutoHide: autoHide, frontmostPID: frontPID,
                        windows: windows, axWindowIDGroups: groups, summary: summary)
    }
}
