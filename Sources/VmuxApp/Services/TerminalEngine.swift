import AppKit
import Foundation

/// Everything the app needs from the terminal in one pane.
///
/// The rest of the app talks to this, never to a particular terminal library, so a second
/// engine can be added without touching the store, the views or the socket commands.
/// SwiftTerm is the only engine today (`TerminalPaneController`).
@MainActor
protocol TerminalEngine: AnyObject {
    var surfaceID: UUID { get }
    var paneID: UUID { get set }
    var workspaceID: UUID { get set }

    /// The view to place in the pane.
    var hostView: NSView { get }
    var backgroundColor: NSColor { get set }
    /// Repaints the terminal in a theme's colours.
    func applyColors(_ palette: ThemePalette)
    /// The shell's process ID, once it has started.
    var shellPID: pid_t? { get }

    var onTitleChange: ((String) -> Void)? { get set }
    var onDirectoryChange: ((String) -> Void)? { get set }
    /// Title, body, source.
    var onNotification: ((String, String, String) -> Void)? { get set }
    var onProcessExit: ((Int32?) -> Void)? { get set }
    var onFocusRequest: (() -> Void)? { get set }
    var onFilesDropped: (([URL]) -> Void)? { get set }

    /// Replaces the running program with `command`, keeping the pane.
    func respawn(cwd: String?, command: String, extraEnv: [String: String])
    func terminate()

    func sendText(_ text: String)
    /// Sends `text` as a paste: wrapped as a bracketed paste when the program asked for it.
    func pasteText(_ text: String)
    func sendKey(_ key: String)
    func readScreenText(maxLines: Int) -> String
    func latestNonEmptyLine() -> String
    /// What is on screen right now, row by row. Unlike `readScreenText` this is right for
    /// full-screen programs, which redraw in place instead of printing lines.
    func visibleText() -> String

    func focus()
    func setFontSize(_ size: CGFloat)
    func clearScrollback()
    func refreshSizeAndDisplay()

    /// Selects the next or previous match of `query`, scrollback included. `restart` begins
    /// a fresh search from the most recent output.
    func search(_ query: String, forward: Bool, restart: Bool) -> TerminalSearchResult
    func clearSearch()
}

extension TerminalEngine {
    func readScreenText() -> String { readScreenText(maxLines: 200) }

    var isInWindow: Bool { hostView.window != nil }
    var isFirstResponder: Bool {
        guard let window = hostView.window else { return false }
        return window.firstResponder === hostView
    }
}

struct TerminalSearchResult: Equatable, Sendable {
    var found: Bool
    /// 1-based position of the selected match; 0 when nothing was found.
    var current: Int
    var total: Int

    static let none = TerminalSearchResult(found: false, current: 0, total: 0)
}

/// What is needed to start a terminal in a pane, whichever engine runs it.
struct TerminalEngineRequest {
    var surfaceID: UUID
    var surfaceShortNumber: Int
    var paneID: UUID
    var workspaceID: UUID
    var initialCWD: String
    var ghosttyConfig: GhosttyUserConfig
    var customCommand: String?
    var restoredScrollback: String?
    /// Added to the pane's environment (the workspace's ports, for one).
    var extraEnvironment: [String: String] = [:]
}

enum TerminalEngineKind: String, CaseIterable, Sendable {
    case swiftTerm = "swiftterm"

    static let fallback: TerminalEngineKind = .swiftTerm

    /// The engine named in the config file. An unknown name gives the fallback, plus a
    /// message for the event log so the choice is not silently ignored.
    static func resolve(_ raw: String?) -> (kind: TerminalEngineKind, warning: String?) {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces).lowercased(), !raw.isEmpty else {
            return (fallback, nil)
        }
        if let kind = TerminalEngineKind(rawValue: raw) {
            return (kind, nil)
        }
        let known = allCases.map(\.rawValue).joined(separator: ", ")
        return (fallback, "Unknown terminalEngine \"\(raw)\"; using \(fallback.rawValue). Available: \(known).")
    }
}

@MainActor
enum TerminalEngineFactory {
    static func make(_ kind: TerminalEngineKind, _ request: TerminalEngineRequest) -> any TerminalEngine {
        switch kind {
        case .swiftTerm:
            return TerminalPaneController(
                surfaceID: request.surfaceID,
                surfaceShortNumber: request.surfaceShortNumber,
                paneID: request.paneID,
                workspaceID: request.workspaceID,
                initialCWD: request.initialCWD,
                ghosttyConfig: request.ghosttyConfig,
                customCommand: request.customCommand,
                restoredScrollback: request.restoredScrollback,
                extraEnvironment: request.extraEnvironment
            )
        }
    }
}

extension TerminalEngine {
    func applyColors(_ palette: ThemePalette) {}
}
