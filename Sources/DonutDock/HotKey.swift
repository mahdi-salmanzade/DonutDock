import AppKit
import Carbon.HIToolbox

/// A key with its modifiers, such as ⌥Space.
nonisolated struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    /// In Carbon's terms, which is what macOS wants for system-wide shortcuts.
    var modifiers: UInt32
    /// What's printed on the key.
    var key: String

    static let escape = Shortcut(keyCode: UInt32(kVK_Escape), modifiers: 0, key: "esc")

    var label: String {
        let symbols = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
        return symbols.filter { modifiers & UInt32($0.0) != 0 }.map(\.1).joined() + (keyCode == UInt32(kVK_Space) ? String(localized: "Space") : key)
    }
}

extension Shortcut {
    /// Nil unless the keys make a sensible system-wide shortcut: a function key, or anything held with ⌃, ⌥ or ⌘.
    init?(_ event: NSEvent) {
        let flags = event.modifierFlags
        let pairs: [(NSEvent.ModifierFlags, Int)] = [(.control, controlKey), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey)]
        let modifiers = pairs.filter { flags.contains($0.0) }.reduce(0) { $0 | UInt32($1.1) }
        let isFunctionKey = Self.functionKeys.contains(Int(event.keyCode))
        guard isFunctionKey || !flags.isDisjoint(with: [.control, .option, .command]) else { return nil }
        let name = Self.names[Int(event.keyCode)] ?? event.characters(byApplyingModifiers: [])?.uppercased() ?? ""
        guard !name.isEmpty else { return nil }
        self.init(keyCode: UInt32(event.keyCode), modifiers: modifiers, key: name)
    }

    private static let functionKeys = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
        kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]
    private static let names: [Int: String] = {
        var names = [
            kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_LeftArrow: "←",
            kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        ]
        for (index, code) in functionKeys.enumerated() { names[code] = "F\(index + 1)" }
        return names
    }()
}

/// A shortcut that works in every app for as long as this object is around. It needs no permission from the user.
final class HotKey {
    private static var actions: [UInt32: () -> Void] = [:]
    private static var lastID: UInt32 = 0
    private static var isListening = false

    private let id: UInt32
    private var reference: EventHotKeyRef?

    /// Nil if macOS refuses, for instance because another app has the same shortcut to itself.
    init?(_ shortcut: Shortcut, action: @escaping () -> Void) {
        Self.listen()
        Self.lastID += 1
        id = Self.lastID
        let signature = EventHotKeyID(signature: 0x444F_4E54, id: id)  // "DONT"
        guard RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, signature, GetApplicationEventTarget(), 0, &reference) == noErr
        else { return nil }
        Self.actions[id] = action
    }

    isolated deinit {
        if let reference { UnregisterEventHotKey(reference) }
        Self.actions[id] = nil
    }

    private static func listen() {
        guard !isListening else { return }
        isListening = true
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let pressed = id.id
            MainActor.assumeIsolated { HotKey.actions[pressed]?() }
            return noErr
        }, 1, &type, nil, nil)
    }
}
