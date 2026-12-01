// Global hotkeys via Carbon RegisterEventHotKey.
// Arrange (id 1) and undo (id 2) write immediately. They never open a confirm sheet,
// and they never enable AXWriteGate by themselves — AppModel does that around Executor.
import AppKit
import Carbon
import Foundation

fileprivate let arrangeHotKeyID: UInt32 = 1
fileprivate let undoHotKeyID: UInt32 = 2
fileprivate let hotKeySignature = OSType(0x7957_494E)

fileprivate func yWindowHotkeyHandler(_ call: EventHandlerCallRef?, _ event: EventRef?, _ userData: UnsafeMutableRawPointer?) -> OSStatus {
    var hkID = EventHotKeyID()
    if let event {
        _ = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hkID
        )
    }
    Task { @MainActor in
        switch hkID.id {
        case arrangeHotKeyID: HotkeyCenter.shared.onArrange?()
        case undoHotKeyID: HotkeyCenter.shared.onUndo?()
        default: break
        }
    }
    return noErr
}

enum HotkeySlot: String {
    case arrange, undo
}

@MainActor
final class HotkeyCenter {
    static let shared = HotkeyCenter()
    var onArrange: (() -> Void)?
    var onUndo: (() -> Void)?
    private var arrangeRef: EventHotKeyRef?
    private var undoRef: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var installed = false

    func installHandlerIfNeeded() {
        guard !installed else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), yWindowHotkeyHandler, 1, &spec, nil, &handler)
        installed = status == noErr
    }

    func register(arrange: HotkeySpec?, undo: HotkeySpec?) -> String? {
        installHandlerIfNeeded()
        if let arrangeRef { UnregisterEventHotKey(arrangeRef); self.arrangeRef = nil }
        if let undoRef { UnregisterEventHotKey(undoRef); self.undoRef = nil }
        if let arrange, let undo, arrange.keyCode == undo.keyCode, arrange.modifiers == undo.modifiers {
            return "排列和撤销不能用同一个组合键。"
        }
        guard installed else { return "快捷键事件处理器没有安装成功。" }
        if let arrange, let err = bind(keyCode: arrange.keyCode, modifiers: arrange.modifiers, id: arrangeHotKeyID, into: &arrangeRef) {
            return err
        }
        if let undo, let err = bind(keyCode: undo.keyCode, modifiers: undo.modifiers, id: undoHotKeyID, into: &undoRef) {
            return err
        }
        return nil
    }

    private func bind(keyCode: UInt32, modifiers: UInt32, id: UInt32, into slot: inout EventHotKeyRef?) -> String? {
        var ref: EventHotKeyRef?
        let hid = EventHotKeyID(signature: hotKeySignature, id: id)
        let status = RegisterEventHotKey(keyCode, modifiers, hid, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return "系统拒绝了这个快捷键（OSStatus \(status)）。请换一个组合。" }
        slot = ref
        return nil
    }
}

extension HotkeySpec {
    static var defaultArrange: HotkeySpec {
        let mods = UInt32(controlKey | optionKey | cmdKey)
        return HotkeySpec(keyCode: 0, modifiers: mods, display: "⌃⌥⌘A")
    }
    static var defaultUndo: HotkeySpec {
        let mods = UInt32(controlKey | optionKey | cmdKey)
        return HotkeySpec(keyCode: 6, modifiers: mods, display: "⌃⌥⌘Z")
    }
}

enum HotkeyFormatting {
    static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if flags.contains(.command) { m |= UInt32(cmdKey) }
        if flags.contains(.option) { m |= UInt32(optionKey) }
        if flags.contains(.control) { m |= UInt32(controlKey) }
        if flags.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }

    static func hasChordModifier(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.contains(.command) || flags.contains(.option) || flags.contains(.control)
    }

    static func display(keyCode: UInt32, modifiers: UInt32, fallback: String) -> String {
        var parts: [String] = []
        if modifiers & UInt32(controlKey) != 0 { parts.append("⌃") }
        if modifiers & UInt32(optionKey) != 0 { parts.append("⌥") }
        if modifiers & UInt32(shiftKey) != 0 { parts.append("⇧") }
        if modifiers & UInt32(cmdKey) != 0 { parts.append("⌘") }
        parts.append(fallback)
        return parts.joined()
    }

    static func label(for event: NSEvent) -> String {
        let special: [UInt16: String] = [
            36: "↩", 48: "⇥", 49: "Space", 51: "⌫",
            123: "←", 124: "→", 125: "↓", 126: "↑",
            122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
            101: "F9", 109: "F10", 103: "F11", 111: "F12",
        ]
        if let s = special[event.keyCode] { return s }
        let raw = event.charactersIgnoringModifiers?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if raw.isEmpty { return "Key \(event.keyCode)" }
        return raw.uppercased()
    }

    static let bareModifierCodes: Set<UInt16> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]
}
