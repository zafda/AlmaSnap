import AppKit
import Carbon.HIToolbox
import Foundation

/// Minimal Carbon global hotkey wrapper. Does NOT require Accessibility permission.
public final class HotKey {
    public typealias Handler = () -> Void

    private struct WeakBox {
        weak var value: HotKey?
    }

    private static let signature: OSType = 0x414C4D41 // 'ALMA'
    private static var table: [UInt32: WeakBox] = [:]
    private static var nextID: UInt32 = 1
    private static var installed = false

    private var ref: EventHotKeyRef?
    private let id: UInt32
    private let handler: Handler

    /// - Parameters:
    ///   - keyCode: virtual key code (e.g. kVK_ANSI_A)
    ///   - modifiers: Carbon modifier mask (e.g. optionKey | shiftKey)
    public convenience init?(combo: HotKeyCombo, handler: @escaping Handler) {
        self.init(keyCode: combo.keyCode, modifiers: combo.modifiers, handler: handler)
    }

    public init?(keyCode: UInt32, modifiers: UInt32, handler: @escaping Handler) {
        Self.installHandlerIfNeeded()
        self.id = Self.nextID
        Self.nextID += 1
        self.handler = handler
        let hkID = EventHotKeyID(signature: Self.signature, id: id)
        var r: EventHotKeyRef?
        let status = RegisterEventHotKey(keyCode, modifiers, hkID, GetApplicationEventTarget(), 0, &r)
        guard status == noErr, let r else { return nil }
        self.ref = r
        Self.table[id] = WeakBox(value: self)
    }

    public func invalidate() {
        if let ref {
            UnregisterEventHotKey(ref)
            self.ref = nil
        }
        Self.table.removeValue(forKey: id)
    }

    deinit {
        invalidate()
    }

    private static func installHandlerIfNeeded() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            guard let event else { return noErr }
            var hkID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hkID
            )
            if status == noErr, hkID.signature == HotKey.signature {
                if let hk = HotKey.table[hkID.id]?.value {
                    DispatchQueue.main.async { hk.handler() }
                } else {
                    HotKey.table.removeValue(forKey: hkID.id)
                }
            }
            return noErr
        }, 1, &spec, nil, nil)
    }
}

/// Modifier shortcuts expressed in Carbon terms.
public enum HotKeyModifiers {
    public static let controlCommand: UInt32 = UInt32(controlKey | cmdKey)
    public static let controlShiftCommand: UInt32 = UInt32(controlKey | shiftKey | cmdKey)
    public static let optionCommand: UInt32 = UInt32(optionKey | cmdKey)
    public static let optionShift: UInt32 = UInt32(optionKey | shiftKey)
    public static let optionShiftCommand: UInt32 = UInt32(optionKey | shiftKey | cmdKey)

    public static func from(eventFlags: NSEvent.ModifierFlags) -> UInt32 {
        var mask: UInt32 = 0
        if eventFlags.contains(.control) { mask |= UInt32(controlKey) }
        if eventFlags.contains(.option) { mask |= UInt32(optionKey) }
        if eventFlags.contains(.shift) { mask |= UInt32(shiftKey) }
        if eventFlags.contains(.command) { mask |= UInt32(cmdKey) }
        return mask
    }
}

/// Persistable global keyboard shortcut (Carbon keyCode + Carbon modifier mask).
public struct HotKeyCombo: Codable, Equatable, Hashable {
    public let keyCode: UInt32
    public let modifiers: UInt32

    public init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Default region capture combo: ⌥⇧A (avoids common system screenshot shortcuts ⌘⇧3/4/5).
    public static let defaultRegion = HotKeyCombo(
        keyCode: UInt32(kVK_ANSI_A),
        modifiers: HotKeyModifiers.optionShift
    )

    /// Default full-screen capture combo: ⌥⇧⌘A.
    public static let defaultFullScreen = HotKeyCombo(
        keyCode: UInt32(kVK_ANSI_A),
        modifiers: HotKeyModifiers.optionShiftCommand
    )

    /// Default pin-from-clipboard combo: ⌥⌘V.
    public static let defaultPinClipboard = HotKeyCombo(
        keyCode: UInt32(kVK_ANSI_V),
        modifiers: HotKeyModifiers.optionCommand
    )

    /// Default overlay color-copy combo: bare `S`. This is local to the capture overlay.
    public static let defaultCopyColor = HotKeyCombo(
        keyCode: UInt32(kVK_ANSI_S),
        modifiers: 0
    )

    /// Build a combo from a keyDown NSEvent. Rejects bare regular keys without modifiers,
    /// while allowing standalone function keys (F1–F20).
    public init?(event: NSEvent) {
        self.init(event: event, allowingUnmodifiedKeys: false)
    }

    /// Overlay-local shortcuts may use a bare letter key such as `S`.
    public init?(event: NSEvent, allowingUnmodifiedKeys: Bool) {
        let code = UInt32(event.keyCode)
        if Self.isModifierKeyCode(code) { return nil }
        if allowingUnmodifiedKeys && Self.isReservedOverlayKeyCode(code) { return nil }
        let mods = HotKeyModifiers.from(eventFlags: event.modifierFlags)
        if mods == 0 && !Self.isFunctionKeyCode(code) && !allowingUnmodifiedKeys {
            return nil
        }
        self.keyCode = code
        self.modifiers = mods
    }

    public func matches(_ event: NSEvent) -> Bool {
        UInt32(event.keyCode) == keyCode
            && HotKeyModifiers.from(eventFlags: event.modifierFlags) == modifiers
    }

    public var displayString: String {
        var result = ""
        if modifiers & UInt32(controlKey) != 0 { result += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { result += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { result += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { result += "⌘" }
        result += Self.keyName(for: keyCode)
        return result
    }

    public static func isModifierKeyCode(_ keyCode: UInt32) -> Bool {
        switch Int(keyCode) {
        case kVK_Command, kVK_RightCommand,
             kVK_Shift, kVK_RightShift,
             kVK_Option, kVK_RightOption,
             kVK_Control, kVK_RightControl,
             kVK_CapsLock, kVK_Function:
            return true
        default:
            return false
        }
    }

    public static func isReservedOverlayKeyCode(_ keyCode: UInt32) -> Bool {
        switch Int(keyCode) {
        case kVK_Escape, kVK_Return, kVK_ANSI_KeypadEnter, kVK_Delete, kVK_ForwardDelete:
            return true
        default:
            return false
        }
    }

    public static func isFunctionKeyCode(_ keyCode: UInt32) -> Bool {
        switch Int(keyCode) {
        case kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6,
             kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
             kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18,
             kVK_F19, kVK_F20:
            return true
        default:
            return false
        }
    }

    public static func keyName(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_Grave: return "`"
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_Escape: return "⎋"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        case kVK_F13: return "F13"
        case kVK_F14: return "F14"
        case kVK_F15: return "F15"
        case kVK_F16: return "F16"
        case kVK_F17: return "F17"
        case kVK_F18: return "F18"
        case kVK_F19: return "F19"
        case kVK_F20: return "F20"
        default: return "Key\(keyCode)"
        }
    }
}

/// User-configurable trigger settings backed by UserDefaults.
public struct TriggerSettings: Codable, Equatable {
    public var doubleTapKey: DoubleTapKey
    public var regionHotKey: HotKeyCombo?
    public var fullScreenHotKey: HotKeyCombo?
    public var pinClipboardHotKey: HotKeyCombo?
    public var copyColorHotKey: HotKeyCombo?

    public static let defaults = TriggerSettings(
        doubleTapKey: .command,
        regionHotKey: .defaultRegion,
        fullScreenHotKey: .defaultFullScreen,
        pinClipboardHotKey: .defaultPinClipboard,
        copyColorHotKey: .defaultCopyColor
    )

    private static let storageKey = "com.almasnap.triggerSettings.v1"

    private enum CodingKeys: String, CodingKey {
        case doubleTapKey
        case regionHotKey
        case fullScreenHotKey
        case pinClipboardHotKey
        case copyColorHotKey
    }

    public init(
        doubleTapKey: DoubleTapKey = .command,
        regionHotKey: HotKeyCombo? = .defaultRegion,
        fullScreenHotKey: HotKeyCombo? = .defaultFullScreen,
        pinClipboardHotKey: HotKeyCombo? = .defaultPinClipboard,
        copyColorHotKey: HotKeyCombo? = .defaultCopyColor
    ) {
        self.doubleTapKey = doubleTapKey
        self.regionHotKey = regionHotKey
        self.fullScreenHotKey = fullScreenHotKey
        self.pinClipboardHotKey = pinClipboardHotKey
        self.copyColorHotKey = copyColorHotKey
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.doubleTapKey = try container.decode(DoubleTapKey.self, forKey: .doubleTapKey)
        self.regionHotKey = try container.decodeIfPresent(HotKeyCombo.self, forKey: .regionHotKey)
        self.fullScreenHotKey = try container.decodeIfPresent(HotKeyCombo.self, forKey: .fullScreenHotKey)
        // Upgrade older v0.1.1 payloads (which predate pinClipboardHotKey) to the default ⌥⌘V,
        // while preserving an explicit `null` when the user cleared the shortcut.
        if container.contains(.pinClipboardHotKey) {
            self.pinClipboardHotKey = try container.decodeIfPresent(HotKeyCombo.self, forKey: .pinClipboardHotKey)
        } else {
            self.pinClipboardHotKey = .defaultPinClipboard
        }
        // Older payloads predate overlay color copy; missing key upgrades to default `S`.
        if container.contains(.copyColorHotKey) {
            self.copyColorHotKey = try container.decodeIfPresent(HotKeyCombo.self, forKey: .copyColorHotKey)
        } else {
            self.copyColorHotKey = .defaultCopyColor
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(doubleTapKey, forKey: .doubleTapKey)
        try container.encode(regionHotKey, forKey: .regionHotKey)
        try container.encode(fullScreenHotKey, forKey: .fullScreenHotKey)
        try container.encode(pinClipboardHotKey, forKey: .pinClipboardHotKey)
        try container.encode(copyColorHotKey, forKey: .copyColorHotKey)
    }

    public static func load(from userDefaults: UserDefaults = .standard) -> TriggerSettings {
        guard let data = userDefaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(TriggerSettings.self, from: data) else {
            return .defaults
        }
        return decoded
    }

    public func save(to userDefaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            userDefaults.set(data, forKey: Self.storageKey)
        }
    }

    public var regionTriggerSummary: String {
        var parts: [String] = []
        if doubleTapKey != .off {
            parts.append(doubleTapKey.shortLabel)
        }
        if let regionHotKey {
            parts.append(regionHotKey.displayString)
        }
        return parts.isEmpty ? "未设置" : parts.joined(separator: " / ")
    }
}
