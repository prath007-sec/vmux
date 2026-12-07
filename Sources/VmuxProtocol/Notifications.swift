import Foundation

/// Reads the three escape sequences programs use to ask a terminal for a notification.
public enum OSCNotification {
    public struct Parsed: Equatable, Sendable {
        public let title: String?
        public let body: String
    }

    /// - OSC 9: `9;<body>` (and `9;4;…` is a progress report, not a notification)
    /// - OSC 777: `777;notify;<title>;<body>`
    /// - OSC 99: `99;<metadata>;<text>`; metadata `p=title` marks the text as a title
    public static func parse(code: Int, payload: String) -> Parsed? {
        let text = payload.trimmingCharacters(in: .controlCharacters)
        guard !text.isEmpty else { return nil }
        switch code {
        case 9:
            // ConEmu-style sub-commands (progress, cwd, ...) start with a number.
            if let first = text.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false).first,
               text.contains(";"), Int(first) != nil {
                return nil
            }
            return Parsed(title: nil, body: text)
        case 777:
            let parts = text.split(separator: ";", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 2, parts[0] == "notify" else { return nil }
            let title = parts[1]
            let body = parts.count > 2 ? parts[2] : ""
            if body.isEmpty {
                return title.isEmpty ? nil : Parsed(title: nil, body: title)
            }
            return Parsed(title: title.isEmpty ? nil : title, body: body)
        case 99:
            let parts = text.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2 else { return Parsed(title: nil, body: text) }
            guard !parts[1].isEmpty else { return nil }
            let metadata = parts[0].split(separator: ":").map(String.init)
            if metadata.contains("p=title") {
                return Parsed(title: parts[1], body: "")
            }
            return Parsed(title: nil, body: parts[1])
        default:
            return nil
        }
    }
}

/// Decides what a new notification does, given where the user is looking.
public enum NotificationPolicy {
    public struct Context: Sendable {
        /// "osc", "shell-hook", "agent", "cli" or "manual".
        public var source: String
        /// The pane is the selected one and the app is frontmost.
        public var isFocused: Bool
        public var appIsActive: Bool
        /// An agent in the pane is reporting through hooks.
        public var agentIsReporting: Bool
        /// The same text was raised for the same pane moments ago.
        public var isRepeat: Bool

        public init(source: String, isFocused: Bool, appIsActive: Bool, agentIsReporting: Bool, isRepeat: Bool) {
            self.source = source
            self.isFocused = isFocused
            self.appIsActive = appIsActive
            self.agentIsReporting = agentIsReporting
            self.isRepeat = isRepeat
        }
    }

    public struct Effects: Equatable, Sendable {
        /// Add to the notification list.
        public var record: Bool
        /// Show as unread and mark the tab.
        public var markUnread: Bool
        /// Post a system banner (and run the user's command, if set).
        public var banner: Bool
        /// Bounce the Dock icon.
        public var requestAttention: Bool

        public static let none = Effects(record: false, markUnread: false, banner: false, requestAttention: false)
    }

    public static func effects(for context: Context) -> Effects {
        if context.isRepeat { return .none }
        // An agent that reports through hooks already raises better-worded notifications;
        // the ones it also prints as escape sequences would be duplicates.
        if context.source.hasPrefix("osc") && context.agentIsReporting { return .none }
        // "Your command finished" is noise when you watched it finish.
        if context.source == "shell-hook" && context.isFocused { return .none }
        // Sent on purpose from a script: always shown.
        if context.source == "cli" {
            return Effects(record: true, markUnread: true, banner: true, requestAttention: !context.appIsActive)
        }
        if context.isFocused {
            return Effects(record: true, markUnread: false, banner: false, requestAttention: false)
        }
        return Effects(record: true, markUnread: true, banner: true, requestAttention: !context.appIsActive)
    }
}
