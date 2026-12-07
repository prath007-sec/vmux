import Foundation

/// What an agent in a pane is doing, as far as its hooks have told us.
public enum AgentState: String, Sendable, Equatable {
    /// The agent is open and waiting for the user's next message.
    case idle
    /// The agent is working on a turn.
    case working
    /// The agent has stopped to ask for something (a permission, an answer).
    case needsInput

    /// The state after `event`; nil means the agent is gone.
    public static func after(_ event: AgentHookEvent.Kind) -> AgentState? {
        switch event {
        case .sessionStart, .stop: return .idle
        case .userPromptSubmit, .postToolUse: return .working
        case .notification: return .needsInput
        case .sessionEnd: return nil
        }
    }
}

/// One hook firing, relayed to the app by `vmux hook <event>`.
public struct AgentHookEvent: Equatable, Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        case sessionStart = "SessionStart"
        case sessionEnd = "SessionEnd"
        case userPromptSubmit = "UserPromptSubmit"
        case stop = "Stop"
        case notification = "Notification"
        case postToolUse = "PostToolUse"
    }

    public static let command = "agent_event"

    public let surfaceID: UUID
    public let kind: Kind
    public let provider: String
    /// Only ever a well-formed UUID: it is later typed into a shell to resume the session.
    public let sessionID: String?
    public let message: String?

    public init(surfaceID: UUID, kind: Kind, provider: String = "claude", sessionID: String? = nil, message: String? = nil) {
        self.surfaceID = surfaceID
        self.kind = kind
        self.provider = provider
        self.sessionID = sessionID.flatMap { UUID(uuidString: $0)?.uuidString.lowercased() }
        self.message = message
    }

    public init?(params: [String: String]) {
        guard let rawID = params["surface_id"], let id = UUID(uuidString: rawID),
              let rawKind = params["event"], let kind = Kind(rawValue: rawKind) else {
            return nil
        }
        let message = params["message"].flatMap { $0.isEmpty ? nil : String($0.prefix(300)) }
        let provider = params["provider"].flatMap { $0.isEmpty ? nil : $0 } ?? "claude"
        self.init(surfaceID: id, kind: kind, provider: provider, sessionID: params["session_id"], message: message)
    }

    /// Builds the request params from the hook's own JSON payload (its stdin).
    public static func params(event: String, surfaceID: String, payload: Data) -> [String: String] {
        var params = ["surface_id": surfaceID, "event": event, "provider": "claude"]
        if let obj = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any] {
            if let session = obj["session_id"] as? String { params["session_id"] = session }
            if let message = obj["message"] as? String { params["message"] = message }
        }
        return params
    }
}

/// Decides how the `claude` shim starts the real program.
public enum AgentWrapper {
    static let subcommands: Set<String> = [
        "mcp", "config", "update", "doctor", "install", "plugin", "plugins", "setup-token",
        "migrate-installer", "agents", "auth", "api-key", "upgrade", "completion"
    ]
    static let passThroughFlags: Set<String> = ["--settings", "-p", "--print", "-v", "--version", "-h", "--help"]

    /// True when hooks should be added to this run: inside a vmux pane, an interactive
    /// session, and the user has not supplied settings of their own.
    public static func shouldInject(args: [String], env: [String: String]) -> Bool {
        guard let surface = env[VmuxDefaults.surfaceEnvVar], UUID(uuidString: surface) != nil,
              let socket = env[VmuxDefaults.socketEnvVar], !socket.isEmpty else {
            return false
        }
        if let first = args.first, !first.hasPrefix("-"), subcommands.contains(first) { return false }
        for arg in args {
            if arg == "--" { break }
            if passThroughFlags.contains(arg) || arg.hasPrefix("--settings=") { return false }
        }
        return true
    }

    /// The arguments to start the real program with.
    public static func arguments(args: [String], env: [String: String], cliPath: String?) -> [String] {
        guard let cliPath, !cliPath.isEmpty, shouldInject(args: args, env: env) else { return args }
        return ["--settings", settingsJSON(cliPath: cliPath)] + args
    }

    /// Settings that add one hook per event; they are merged with the user's own.
    public static func settingsJSON(cliPath: String) -> String {
        let quoted = "'" + cliPath.replacingOccurrences(of: "'", with: "'\\''") + "'"
        var hooks: [String: Any] = [:]
        for kind in AgentHookEvent.Kind.allCases {
            let entry: [String: Any] = ["type": "command", "command": "\(quoted) hook \(kind.rawValue)", "timeout": 5]
            hooks[kind.rawValue] = [["hooks": [entry]]]
        }
        let data = (try? JSONSerialization.data(withJSONObject: ["hooks": hooks], options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// The first `name` on `path` that is not the shim itself.
    public static func realExecutable(named name: String, path: String, excluding selfPath: String) -> String? {
        let fm = FileManager.default
        let selfResolved = (selfPath as NSString).resolvingSymlinksInPath
        let selfDir = (selfResolved as NSString).deletingLastPathComponent
        for dir in path.split(separator: ":").map(String.init) where !dir.isEmpty {
            let resolvedDir = (dir as NSString).resolvingSymlinksInPath
            if resolvedDir == selfDir { continue }
            let candidate = (dir as NSString).appendingPathComponent(name)
            guard fm.isExecutableFile(atPath: candidate) else { continue }
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: candidate, isDirectory: &isDir), isDir.boolValue { continue }
            if (candidate as NSString).resolvingSymlinksInPath == selfResolved { continue }
            return candidate
        }
        return nil
    }
}
