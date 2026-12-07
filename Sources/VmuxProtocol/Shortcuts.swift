import Foundation

/// A key combination written as text, such as `cmd+shift+n` or `ctrl+opt+left`.
public struct ShortcutSpec: Equatable, Hashable, Sendable {
    public enum Modifier: String, CaseIterable, Sendable {
        case cmd, ctrl, opt, shift
    }

    /// One character (`n`, `,`, `]`) or a named key (`left`, `return`, `space`, ...).
    public let key: String
    public let modifiers: Set<Modifier>

    public static let namedKeys: Set<String> = [
        "left", "right", "up", "down", "return", "tab", "space", "escape", "delete", "home", "end", "pageup", "pagedown"
    ]

    public init(key: String, modifiers: Set<Modifier>) {
        self.key = key
        self.modifiers = modifiers
    }

    /// Reads `cmd+shift+n`. Modifier names are forgiving (`command`, `⌘`, `option`, `alt`,
    /// `control`). Returns nil for anything that is not exactly one key plus modifiers.
    public static func parse(_ text: String) -> ShortcutSpec? {
        var raw = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !raw.isEmpty else { return nil }
        // A trailing "+" means the key itself is "+".
        var key: String?
        if raw.hasSuffix("++") || raw == "+" {
            key = "+"
            raw = String(raw.dropLast(raw == "+" ? 1 : 2))
        }
        var modifiers: Set<Modifier> = []
        for part in raw.split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces) }) where !part.isEmpty {
            switch part {
            case "cmd", "command", "⌘", "super", "meta": modifiers.insert(.cmd)
            case "ctrl", "control", "⌃": modifiers.insert(.ctrl)
            case "opt", "option", "alt", "⌥": modifiers.insert(.opt)
            case "shift", "⇧": modifiers.insert(.shift)
            default:
                guard key == nil else { return nil }
                let named = ["enter": "return", "esc": "escape", "backspace": "delete", "del": "delete"][part] ?? part
                guard named.count == 1 || namedKeys.contains(named) else { return nil }
                key = named
            }
        }
        guard let key else { return nil }
        return ShortcutSpec(key: key, modifiers: modifiers)
    }

    /// How the shortcut is shown to people, e.g. `⇧⌘N`.
    public var glyphs: String {
        let marks: [(Modifier, String)] = [(.ctrl, "⌃"), (.opt, "⌥"), (.shift, "⇧"), (.cmd, "⌘")]
        let names = ["left": "←", "right": "→", "up": "↑", "down": "↓", "return": "↩", "tab": "⇥", "space": "Space",
                     "escape": "⎋", "delete": "⌫", "home": "↖", "end": "↘", "pageup": "⇞", "pagedown": "⇟"]
        return marks.filter { modifiers.contains($0.0) }.map(\.1).joined() + (names[key] ?? key.uppercased())
    }

    /// The canonical text form, e.g. `cmd+shift+n`.
    public var text: String {
        let order: [Modifier] = [.ctrl, .opt, .shift, .cmd]
        return (order.filter(modifiers.contains).map(\.rawValue) + [key]).joined(separator: "+")
    }
}

public enum WorkspaceOrder {
    public static let stockGroups = ["Development", "Agents", "Review"]

    /// Group names to offer: those already in use, in first-use order, then the stock names
    /// not yet used. Names differing only in case count as one.
    public static func groupChoices(inUse: [String]) -> [String] {
        var seen: Set<String> = []
        var out: [String] = []
        for name in inUse + stockGroups {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { continue }
            out.append(trimmed)
        }
        return out
    }

    /// A position inside a list of `count` items.
    public static func clamped(_ index: Int, count: Int) -> Int {
        min(max(index, 0), max(count - 1, 0))
    }

    /// Where `to` points: a 1-based position, `first`/`top`, `last`/`bottom`, `up` or `down`.
    public static func targetIndex(for to: String, current: Int, count: Int) -> Int? {
        switch to.lowercased() {
        case "first", "top": return 0
        case "last", "bottom": return max(count - 1, 0)
        case "up": return clamped(current - 1, count: count)
        case "down": return clamped(current + 1, count: count)
        default:
            guard let n = Int(to) else { return nil }
            return clamped(n - 1, count: count)
        }
    }
}

public enum ShortcutResolver {
    /// The shortcut an action ends up with. An override of `""`, `none` or `off` removes the
    /// shortcut; one that cannot be read is ignored and the default kept.
    public static func resolve(id: String, defaultText: String, overrides: [String: String]) -> ShortcutSpec? {
        guard let override = overrides[id] else { return ShortcutSpec.parse(defaultText) }
        let trimmed = override.trimmingCharacters(in: .whitespaces).lowercased()
        if trimmed.isEmpty || trimmed == "none" || trimmed == "off" { return nil }
        return ShortcutSpec.parse(override) ?? ShortcutSpec.parse(defaultText)
    }

    /// Combinations claimed by more than one action, with the actions that claim them.
    public static func conflicts(defaults: [(id: String, text: String)], overrides: [String: String]) -> [String: [String]] {
        var byCombo: [String: [String]] = [:]
        for entry in defaults {
            if let spec = resolve(id: entry.id, defaultText: entry.text, overrides: overrides) {
                byCombo[spec.text, default: []].append(entry.id)
            }
        }
        return byCombo.filter { $0.value.count > 1 }
    }

    /// Override keys that name no known action.
    public static func unknownIDs(defaults: [(id: String, text: String)], overrides: [String: String]) -> [String] {
        let known = Set(defaults.map(\.id))
        return overrides.keys.filter { !known.contains($0) }.sorted()
    }
}
