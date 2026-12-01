import AppKit

/// A key plus modifier combination, stored in the same form NSMenuItem uses for key equivalents.
public struct KeyShortcut: Codable, Hashable {
    public static let relevantModifiers: NSEvent.ModifierFlags = [.command, .shift, .option, .control]

    /// NSMenuItem-style key equivalent: lowercase letters, or a function-key character.
    public var key: String
    public var modifiers: UInt

    public init(_ key: String, _ flags: NSEvent.ModifierFlags = []) {
        self.key = KeyShortcut.normalizedKey(key)
        self.modifiers = flags.intersection(KeyShortcut.relevantModifiers).rawValue
    }

    public var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    /// Shortcuts without Command or Control are "plain" keys (arrows, letters) used by the viewer canvas.
    public var isPlain: Bool { flags.intersection([.command, .control]).isEmpty }

    public var displayString: String {
        KeyShortcut.modifierSymbols(flags) + KeyShortcut.keyName(key)
    }

    static func normalizedKey(_ key: String) -> String {
        key == "\u{7f}" ? "\u{8}" : key.lowercased()
    }

    static func modifierSymbols(_ flags: NSEvent.ModifierFlags) -> String {
        let ordered: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return ordered.filter { flags.contains($0.0) }.map { $0.1 }.joined()
    }

    static let specialKeyNames: [String: String] = {
        var names: [String: String] = [
            "\u{F702}": "←", "\u{F703}": "→", "\u{F700}": "↑", "\u{F701}": "↓",
            "\u{F729}": "Home", "\u{F72B}": "End", "\u{F72C}": "PgUp", "\u{F72D}": "PgDn",
            " ": "Space", "\r": "↩", "\u{3}": "⌤", "\u{1b}": "Esc", "\u{8}": "⌫", "\u{F728}": "⌦", "\t": "Tab ⇥"
        ]
        for n in 1...20 {
            names[String(UnicodeScalar(0xF703 + n)!)] = "F\(n)"
        }
        return names
    }()

    public static func keyName(_ key: String) -> String {
        specialKeyNames[key] ?? key.uppercased()
    }

    /// Builds a shortcut from a key-down event, or nil when the event carries no usable character.
    public static func from(event: NSEvent) -> KeyShortcut? {
        guard let chars = event.charactersIgnoringModifiers, !chars.isEmpty else { return nil }
        return KeyShortcut(chars, event.modifierFlags)
    }

    public func matches(_ event: NSEvent) -> Bool {
        KeyShortcut.from(event: event) == self
    }
}

public extension KeyShortcut {
    static let leftArrow = "\u{F702}"
    static let rightArrow = "\u{F703}"
    static let upArrow = "\u{F700}"
    static let downArrow = "\u{F701}"
    static let home = "\u{F729}"
    static let end = "\u{F72B}"
    static let pageUp = "\u{F72C}"
    static let pageDown = "\u{F72D}"
    static let delete = "\u{8}"
    static let escape = "\u{1b}"
    static let returnKey = "\r"

    static func function(_ n: Int) -> String {
        String(UnicodeScalar(0xF703 + n)!)
    }
}
