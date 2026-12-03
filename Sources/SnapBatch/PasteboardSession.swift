import AppKit
import CoreGraphics
import Carbon

/// Owns the pasteboard only while a paste sequence runs. Never restores over a
/// clipboard update made by the user or another application.
@MainActor final class PasteboardSession {
    private let board = NSPasteboard.general
    private var expectedChange: Int
    private var snapshot: [[(NSPasteboard.PasteboardType, Data)]] = []
    private var ownsBoard = false
    private let maxBackupBytes = 32 * 1024 * 1024
    init?() {
        let board = NSPasteboard.general
        expectedChange = board.changeCount
        var remaining = maxBackupBytes
        for item in board.pasteboardItems ?? [] {
            var copy: [(NSPasteboard.PasteboardType, Data)] = []
            for type in item.types {
                guard let data = item.data(forType: type), data.count <= remaining else { return nil }
                remaining -= data.count
                copy.append((type, data))
            }
            if !copy.isEmpty { snapshot.append(copy) }
        }
        guard board.changeCount == expectedChange else { return nil }
    }

    var unchanged: Bool { board.changeCount == expectedChange }

    func publish(_ png: Data) -> Bool {
        guard unchanged else { return false }
        let item = NSPasteboardItem()
        guard item.setData(png, forType: .png) else { return false }
        // Advisory conventions understood by some clipboard history utilities.
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        guard unchanged else { return false }
        board.clearContents()
        ownsBoard = true
        let written = board.writeObjects([item])
        expectedChange = board.changeCount
        return written
    }

    func restore() {
        defer { snapshot.removeAll(); ownsBoard = false }
        guard ownsBoard, unchanged else { return }
        board.clearContents()
        let items: [NSPasteboardItem] = snapshot.map { entries in
            let item = NSPasteboardItem()
            for (type, data) in entries { item.setData(data, forType: type) }
            return item
        }
        if !items.isEmpty { _ = board.writeObjects(items) }
        expectedChange = board.changeCount
    }

    static func sendPaste() -> Bool {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else { return false }
        down.flags = .maskCommand; up.flags = .maskCommand
        down.post(tap: .cghidEventTap); up.post(tap: .cghidEventTap)
        return true
    }
}
