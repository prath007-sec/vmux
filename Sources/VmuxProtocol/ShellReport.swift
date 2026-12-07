import Foundation

/// What a pane's shell tells the app at each prompt and each command start.
public struct ShellReport: Equatable, Sendable {
    public enum Event: String, Sendable {
        /// The shell is back at its prompt.
        case prompt
        /// The shell has started running a command.
        case command
    }

    public static let command = "shell_report"

    public let surfaceID: UUID
    public let event: Event
    public let cwd: String?
    public let tty: String?
    /// Exit status of the command that just finished; only present on `prompt`.
    public let exitCode: Int?

    public init(surfaceID: UUID, event: Event, cwd: String? = nil, tty: String? = nil, exitCode: Int? = nil) {
        self.surfaceID = surfaceID
        self.event = event
        self.cwd = cwd
        self.tty = tty
        self.exitCode = exitCode
    }

    /// Reads a report from request params. The surface is the only identity used: the
    /// workspace and pane a shell was started in go out of date when its tab is moved.
    public init?(params: [String: String]) {
        guard let rawID = params["surface_id"], let id = UUID(uuidString: rawID),
              let rawEvent = params["event"], let event = Event(rawValue: rawEvent) else {
            return nil
        }
        func nonEmpty(_ key: String) -> String? {
            guard let value = params[key], !value.isEmpty else { return nil }
            return value
        }
        self.init(
            surfaceID: id,
            event: event,
            cwd: nonEmpty("cwd"),
            tty: nonEmpty("tty"),
            exitCode: nonEmpty("exit").flatMap { Int($0) }
        )
    }
}
