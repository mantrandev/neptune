import AppKit
import Carbon.HIToolbox

enum KeyNames {
    private static let special: [UInt32: String] = [
        36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "⎋", 76: "⌤", 117: "⌦",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"
    ]

    static func isFunctionKey(_ keyCode: UInt32) -> Bool {
        special[keyCode]?.hasPrefix("F") ?? false
    }

    static func character(_ keyCode: UInt32) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = data.withUnsafeBytes { raw -> OSStatus in
            guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return -1 }
            return UCKeyTranslate(
                layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, 4, &length, &chars
            )
        }
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: chars, count: length)
    }

    static func name(_ keyCode: UInt32) -> String {
        if let name = special[keyCode] { return name }
        return character(keyCode)?.uppercased() ?? "Key \(keyCode)"
    }
}

struct Hotkey: Equatable {
    var keyCode: UInt32
    var modifiers: UInt32

    static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var value: UInt32 = 0
        if flags.contains(.command) { value |= UInt32(cmdKey) }
        if flags.contains(.shift) { value |= UInt32(shiftKey) }
        if flags.contains(.option) { value |= UInt32(optionKey) }
        if flags.contains(.control) { value |= UInt32(controlKey) }
        return value
    }

    var cocoaModifiers: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers & UInt32(cmdKey) != 0 { flags.insert(.command) }
        if modifiers & UInt32(shiftKey) != 0 { flags.insert(.shift) }
        if modifiers & UInt32(optionKey) != 0 { flags.insert(.option) }
        if modifiers & UInt32(controlKey) != 0 { flags.insert(.control) }
        return flags
    }

    var display: String {
        var text = ""
        if modifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        return text + KeyNames.name(keyCode)
    }

    var menuEquivalent: String? {
        guard let character = KeyNames.character(keyCode), character.count == 1 else { return nil }
        return character.lowercased()
    }
}

enum HotkeyAction: String, CaseIterable {
    case captureScreen, captureArea, scrollingCapture, recognizeText
    case repeatArea, activeWindow, anyWindow, delayed, scrollingUp
    case loadClipboard, reopen

    var title: String {
        switch self {
        case .captureScreen: return "Capture Screen"
        case .captureArea: return "Capture Area"
        case .scrollingCapture: return "Scrolling Capture"
        case .recognizeText: return "Recognize Text/QR"
        case .repeatArea: return "Repeat Area Capture"
        case .activeWindow: return "Capture Active Window"
        case .anyWindow: return "Capture Any Window"
        case .delayed: return "Delayed Screenshot (3s)"
        case .scrollingUp: return "Scrolling (Up)"
        case .loadClipboard: return "Load From Clipboard"
        case .reopen: return "Reopen Neptune"
        }
    }

    var symbol: String {
        switch self {
        case .captureScreen: return "display"
        case .captureArea: return "rectangle.dashed"
        case .scrollingCapture: return "chevron.down.2"
        case .recognizeText: return "text.viewfinder"
        case .repeatArea: return "rectangle.dashed"
        case .activeWindow: return "macwindow"
        case .anyWindow: return "macwindow.on.rectangle"
        case .delayed: return "timer"
        case .scrollingUp: return "chevron.up.2"
        case .loadClipboard: return "clipboard"
        case .reopen: return "arrow.up.left.and.arrow.down.right"
        }
    }

    var defaultHotkey: Hotkey? {
        switch self {
        case .captureScreen:
            return Hotkey(keyCode: UInt32(kVK_ANSI_1), modifiers: UInt32(cmdKey | shiftKey))
        case .captureArea:
            return Hotkey(keyCode: UInt32(kVK_ANSI_2), modifiers: UInt32(cmdKey | shiftKey))
        case .recognizeText:
            return Hotkey(keyCode: UInt32(kVK_ANSI_O), modifiers: UInt32(cmdKey | optionKey | controlKey))
        default:
            return nil
        }
    }

    private var storageKey: String { "hotkey." + rawValue }

    var hotkey: Hotkey? {
        guard let stored = UserDefaults.standard.dictionary(forKey: storageKey) else { return defaultHotkey }
        guard let code = stored["keyCode"] as? Int, code >= 0, let mods = stored["modifiers"] as? Int else { return nil }
        return Hotkey(keyCode: UInt32(code), modifiers: UInt32(mods))
    }

    func setHotkey(_ hotkey: Hotkey?) {
        let value: [String: Int] = hotkey.map { ["keyCode": Int($0.keyCode), "modifiers": Int($0.modifiers)] }
            ?? ["keyCode": -1, "modifiers": 0]
        UserDefaults.standard.set(value, forKey: storageKey)
    }
}

@MainActor
final class HotkeyManager {
    static let shared = HotkeyManager()

    var onAction: ((HotkeyAction) -> Void)?

    private let signature: OSType = 0x4E455054
    private var actionRefs: [EventHotKeyRef] = []
    private var temporaryRefs: [Int: EventHotKeyRef] = [:]
    private var temporaryHandlers: [Int: () -> Void] = [:]
    private var nextTemporary = 1000
    private var handlerInstalled = false

    func reload() {
        suspend()
        installHandler()
        for (index, action) in HotkeyAction.allCases.enumerated() {
            guard let hotkey = action.hotkey else { continue }
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: signature, id: UInt32(index + 1))
            let status = RegisterEventHotKey(hotkey.keyCode, hotkey.modifiers, id, GetEventDispatcherTarget(), 0, &ref)
            if status == noErr, let ref { actionRefs.append(ref) }
        }
    }

    func suspend() {
        for ref in actionRefs { UnregisterEventHotKey(ref) }
        actionRefs.removeAll()
    }

    func registerTemporary(keyCode: UInt32, modifiers: UInt32 = 0, handler: @escaping () -> Void) -> Int {
        installHandler()
        let token = nextTemporary
        nextTemporary += 1
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: signature, id: UInt32(token))
        if RegisterEventHotKey(keyCode, modifiers, id, GetEventDispatcherTarget(), 0, &ref) == noErr, let ref {
            temporaryRefs[token] = ref
        }
        temporaryHandlers[token] = handler
        return token
    }

    func unregisterTemporary(_ token: Int) {
        if let ref = temporaryRefs.removeValue(forKey: token) { UnregisterEventHotKey(ref) }
        temporaryHandlers.removeValue(forKey: token)
    }

    fileprivate func fire(_ id: UInt32) {
        let value = Int(id)
        if value >= 1000 {
            temporaryHandlers[value]?()
            return
        }
        let actions = HotkeyAction.allCases
        guard value >= 1, value <= actions.count else { return }
        onAction?(actions[value - 1])
    }

    private func installHandler() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var id = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &id
            )
            guard status == noErr else { return status }
            let value = id.id
            Task { @MainActor in HotkeyManager.shared.fire(value) }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
