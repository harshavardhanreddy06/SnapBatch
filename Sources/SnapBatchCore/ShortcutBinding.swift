import Foundation

/// Carbon modifier bits, independent of AppKit for unit testing.
public struct ShortcutBinding: Codable, Equatable {
    public static let command = 1 << 8
    public static let shift = 1 << 9
    public static let option = 1 << 11
    public static let control = 1 << 12
    private static let supported = command | shift | option | control
    public let keyCode: Int
    public let modifiers: Int
    public let keyName: String

    public init(keyCode: Int, modifiers: Int, keyName: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.keyName = keyName
    }
    public var isAllowed: Bool {
        guard (0...127).contains(keyCode), !keyName.isEmpty,
              modifiers & ~Self.supported == 0,
              modifiers & (Self.command | Self.option | Self.control) != 0 else { return false }
        // ANSI V (9) with Command alone is the app's own generated paste event.
        return !(keyCode == 9 && modifiers == Self.command)
    }
    public func matches(_ other: Self) -> Bool {
        keyCode == other.keyCode && modifiers == other.modifiers
    }
    public var display: String {
        var result = ""
        if modifiers & Self.control != 0 { result += "⌃" }
        if modifiers & Self.option != 0 { result += "⌥" }
        if modifiers & Self.shift != 0 { result += "⇧" }
        if modifiers & Self.command != 0 { result += "⌘" }
        return result + keyName
    }
}
