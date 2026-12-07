import SwiftUI
import VmuxProtocol

/// Every menu action that has a keyboard shortcut, with its default. The `id` is what the
/// `shortcuts` section of the config file refers to.
enum ShortcutCatalog {
    static let all: [(id: String, title: String, defaultText: String)] = [
        ("new-workspace", "New Workspace", "cmd+n"),
        ("new-workspace-in-folder", "New Workspace in Folder…", "shift+cmd+o"),
        ("new-terminal-tab", "New Terminal Tab", "cmd+t"),
        ("new-gemini-agy-tab", "New Gemini (agy) Tab", "shift+cmd+g"),
        ("connect-ssh-workspace", "Connect SSH Workspace…", "shift+cmd+s"),
        ("settings", "Settings…", "cmd+,"),
        ("reload-configuration", "Reload Configuration", "shift+cmd+,"),
        ("command-palette", "Command Palette…", "shift+cmd+p"),
        ("saved-snippets-commands", "Saved Snippets & Commands…", "shift+cmd+k"),
        ("go-to-workspace", "Go to Workspace…", "cmd+p"),
        ("close-tab-pane", "Close Tab / Pane", "cmd+w"),
        ("close-workspace", "Close Workspace", "shift+cmd+w"),
        ("toggle-left-sidebar", "Toggle Left Sidebar", "cmd+b"),
        ("toggle-right-diff-inspector-sidebar", "Toggle Right Diff & Inspector Sidebar", "opt+cmd+b"),
        ("workspace-notes-todos", "Workspace Notes & Todos", "opt+cmd+e"),
        ("agent-inbox-subagents", "Agent Inbox & Subagents", "opt+cmd+a"),
        ("reopen-closed-tab-workspace", "Reopen Closed Tab / Workspace", "shift+cmd+t"),
        ("rename-workspace", "Rename Workspace…", "shift+cmd+r"),
        ("toggle-mark-workspace-done", "Toggle Mark Workspace Done", "cmd+;"),
        ("new-window", "New Window", "ctrl+cmd+n"),
        ("move-workspace-to-new-window", "Move Workspace to New Window", "ctrl+shift+cmd+n"),
        ("move-workspace-up", "Move Workspace Up", "ctrl+cmd+up"),
        ("move-workspace-down", "Move Workspace Down", "ctrl+cmd+down"),
        ("back-in-focus-history", "Back in Focus History", "ctrl+cmd+["),
        ("forward-in-focus-history", "Forward in Focus History", "ctrl+cmd+]"),
        ("split-right", "Split Right", "cmd+d"),
        ("split-down", "Split Down", "shift+cmd+d"),
        ("open-browser-in-split", "Open Browser in Split", "shift+cmd+l"),
        ("focus-browser-address-bar", "Focus Browser Address Bar", "cmd+l"),
        ("browser-back", "Browser Back", "cmd+["),
        ("browser-forward", "Browser Forward", "cmd+]"),
        ("next-tab", "Next Tab", "shift+cmd+]"),
        ("previous-tab", "Previous Tab", "shift+cmd+["),
        ("rename-tab", "Rename Tab…", "cmd+r"),
        ("focus-pane-left", "Focus Pane Left", "opt+cmd+left"),
        ("focus-pane-right", "Focus Pane Right", "opt+cmd+right"),
        ("focus-pane-up", "Focus Pane Up", "opt+cmd+up"),
        ("focus-pane-down", "Focus Pane Down", "opt+cmd+down"),
        ("resize-pane-left", "Resize Pane Left", "ctrl+shift+h"),
        ("resize-pane-right", "Resize Pane Right", "ctrl+shift+l"),
        ("resize-pane-up", "Resize Pane Up", "ctrl+shift+k"),
        ("resize-pane-down", "Resize Pane Down", "ctrl+shift+j"),
        ("toggle-pane-zoom", "Toggle Pane Zoom", "shift+cmd+return"),
        ("equalize-splits", "Equalize Splits", "ctrl+cmd+="),
        ("flash-focused-panel", "Flash Focused Panel", "shift+cmd+h"),
        ("find-in-terminal-browser", "Find in Terminal / Browser", "cmd+f"),
        ("search-all-panes", "Search All Panes…", "shift+cmd+f"),
        ("find-next", "Find Next", "cmd+g"),
        ("find-previous", "Find Previous", "opt+cmd+g"),
        ("clear-scrollback", "Clear Scrollback", "cmd+k"),
        ("increase-font-size", "Increase Font Size", "cmd+="),
        ("decrease-font-size", "Decrease Font Size", "cmd+-"),
        ("reset-font-size", "Reset Font Size", "cmd+0"),
        ("show-notifications", "Show Notifications", "shift+cmd+i"),
        ("jump-to-latest-unread", "Jump to Latest Unread", "shift+cmd+u"),
        ("jump-to-next-agent-needing-input", "Jump to Next Agent Needing Input", "ctrl+cmd+u"),
        ("toggle-read-unread", "Toggle Read / Unread", "opt+cmd+u"),
    ]

    static let defaults: [(id: String, text: String)] = all.map { ($0.id, $0.defaultText) }

    static func defaultText(for id: String) -> String? {
        all.first { $0.id == id }?.defaultText
    }
}

extension ShortcutSpec {
    /// The SwiftUI form of this shortcut.
    var keyboardShortcut: KeyboardShortcut? {
        let equivalent: KeyEquivalent
        switch key {
        case "left": equivalent = .leftArrow
        case "right": equivalent = .rightArrow
        case "up": equivalent = .upArrow
        case "down": equivalent = .downArrow
        case "return": equivalent = .return
        case "tab": equivalent = .tab
        case "space": equivalent = .space
        case "escape": equivalent = .escape
        case "delete": equivalent = .delete
        case "home": equivalent = .home
        case "end": equivalent = .end
        case "pageup": equivalent = .pageUp
        case "pagedown": equivalent = .pageDown
        default:
            guard let character = key.first, key.count == 1 else { return nil }
            equivalent = KeyEquivalent(character)
        }
        var flags: EventModifiers = []
        if modifiers.contains(.cmd) { flags.insert(.command) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        if modifiers.contains(.opt) { flags.insert(.option) }
        if modifiers.contains(.ctrl) { flags.insert(.control) }
        return KeyboardShortcut(equivalent, modifiers: flags)
    }
}

extension AppStore {
    /// The shortcut for a menu action, after the user's overrides; nil when it has none.
    func keyboardShortcut(_ id: String) -> KeyboardShortcut? {
        guard let defaultText = ShortcutCatalog.defaultText(for: id) else { return nil }
        return ShortcutResolver.resolve(id: id, defaultText: defaultText, overrides: shortcutOverrides)?.keyboardShortcut
    }
}
