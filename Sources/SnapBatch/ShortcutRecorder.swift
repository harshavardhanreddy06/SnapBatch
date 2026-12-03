import AppKit
import Carbon
import SnapBatchCore

enum ShortcutAction: UInt32, CaseIterable {
    case capture = 1, paste = 2, clear = 3
    var title: String {
        switch self {
        case .capture: return "Capture Area"
        case .paste: return "Paste All"
        case .clear: return "Clear All"
        }
    }
    var preferenceKey: String { "shortcut.\(rawValue)" }
    var factoryBinding: ShortcutBinding {
        switch self {
        case .capture: return .init(keyCode: kVK_ANSI_4, modifiers: controlKey | shiftKey, keyName: "4")
        case .paste: return .init(keyCode: kVK_ANSI_V, modifiers: cmdKey | shiftKey, keyName: "V")
        case .clear: return .init(keyCode: kVK_ANSI_X, modifiers: cmdKey | shiftKey, keyName: "X")
        }
    }
}

@MainActor enum ShortcutRecorder {
    static func record(action: ShortcutAction, current: ShortcutBinding, others: [ShortcutAction: ShortcutBinding]) -> ShortcutBinding? {
        let alert = NSAlert()
        alert.messageText = "Customize \(action.title)"
        alert.informativeText = "Press a key combination with Command, Control or Option. Shift is optional. Click Save to apply."
        let save = alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Use Default")
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 72))
        let label = NSTextField(labelWithString: current.display)
        label.frame = NSRect(x: 0, y: 38, width: 300, height: 30)
        label.font = .systemFont(ofSize: 23, weight: .semibold)
        label.alignment = .center
        let hint = NSTextField(wrappingLabelWithString: "Waiting for a key combination…")
        hint.frame = NSRect(x: 0, y: 0, width: 300, height: 36)
        hint.alignment = .center
        hint.textColor = .secondaryLabelColor
        view.addSubview(label); view.addSubview(hint)
        alert.accessoryView = view
        var candidate = current
        func validate(_ binding: ShortcutBinding) {
            label.stringValue = binding.display
            if !binding.isAllowed {
                hint.stringValue = "Use ⌘, ⌃ or ⌥. Standard ⌘V is reserved."
                save.isEnabled = false
            } else if let duplicate = others.first(where: { $0.value.matches(binding) }) {
                hint.stringValue = "Already assigned to \(duplicate.key.title)."
                save.isEnabled = false
            } else {
                hint.stringValue = "Click Save to apply this shortcut."
                save.isEnabled = true
            }
        }
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if flags.isEmpty && [kVK_Return, kVK_Escape, kVK_Tab].contains(Int(event.keyCode)) { return event }
            guard !event.isARepeat else { return nil }
            guard let binding = Self.binding(from: event) else {
                hint.stringValue = "That key is not supported. Try another key."
                save.isEnabled = false
                return nil
            }
            candidate = binding
            validate(binding)
            return nil
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        validate(current)
        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn: return save.isEnabled ? candidate : nil
        case .alertThirdButtonReturn: return action.factoryBinding
        default: return nil
        }
    }

    private static func binding(from event: NSEvent) -> ShortcutBinding? {
        let code = Int(event.keyCode)
        var modifiers = 0
        let flags = event.modifierFlags
        if flags.contains(.command) { modifiers |= cmdKey }
        if flags.contains(.control) { modifiers |= controlKey }
        if flags.contains(.option) { modifiers |= optionKey }
        if flags.contains(.shift) { modifiers |= shiftKey }
        let names: [Int: String] = [
            kVK_Return: "↩", kVK_Tab: "⇥", kVK_Space: "Space", kVK_Delete: "⌫",
            kVK_ForwardDelete: "⌦", kVK_Escape: "Esc", kVK_Home: "Home", kVK_End: "End",
            kVK_PageUp: "Page Up", kVK_PageDown: "Page Down", kVK_LeftArrow: "←",
            kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5",
            kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10",
            kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15",
            kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
            kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4",
            kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
            kVK_ANSI_KeypadEnter: "Keypad Enter"
        ]
        let name: String
        if let special = names[code] { name = special }
        else if let chars = event.charactersIgnoringModifiers, !chars.isEmpty,
                chars.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && !(0xF700...0xF8FF).contains($0.value) }) {
            name = chars.uppercased()
        } else { return nil }
        return ShortcutBinding(keyCode: code, modifiers: modifiers, keyName: name)
    }
}
