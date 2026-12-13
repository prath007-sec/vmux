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
        case .userPromptSubmit, .preToolUse, .postToolUse: return .working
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
        /// A tool is about to run. Teammates get their task without a prompt event, so this
        /// is the first sign they are working.
        case preToolUse = "PreToolUse"
        case postToolUse = "PostToolUse"
    }

    public static let command = "agent_event"

    public let surfaceID: UUID
    public let kind: Kind
    public let provider: String
    /// Only ever a well-formed UUID: it is later typed into a shell to resume the session.
    public let sessionID: String?
    public let message: String?
    /// What kind of Notification this is, when the agent says (`permission_prompt`, `idle_prompt`…).
    public let notificationType: String?
    /// On a Stop: Claude is already carrying on because a hook asked it to. It must not be
    /// asked again, or it would never stop.
    public let stopHookActive: Bool
    /// On a Stop: when the agent last heard from each of its teammates, by name.
    public let teammateReports: [String: Date]
    /// On a SessionStart: the options the session was started with, when vmux's wrapper knows.
    public let launchArgs: [String]?

    /// A Notification that only says the agent is sitting at its prompt. Claude sends one
    /// after a minute of quiet; nothing is being asked, so it must not count as needing input.
    public var isIdlePrompt: Bool {
        guard kind == .notification else { return false }
        if let type = notificationType { return type == "idle_prompt" }
        return (message ?? "").lowercased().contains("waiting for your input")
    }

    public init(surfaceID: UUID, kind: Kind, provider: String = "claude", sessionID: String? = nil, message: String? = nil, notificationType: String? = nil, stopHookActive: Bool = false,
                teammateReports: [String: Date] = [:], launchArgs: [String]? = nil) {
        self.launchArgs = launchArgs
        self.stopHookActive = stopHookActive
        self.teammateReports = teammateReports
        self.notificationType = notificationType.flatMap { $0.isEmpty ? nil : $0 }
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
        self.init(surfaceID: id, kind: kind, provider: provider, sessionID: params["session_id"], message: message,
                  notificationType: params["notification_type"], stopHookActive: params["stop_hook_active"] == "true",
                  teammateReports: TeammateReports.decode(params["teammate_reports"] ?? ""),
                  launchArgs: params["launch_args"].flatMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String] })
    }

    /// The pane number a hook is really running in, when that differs from the pane its
    /// environment names. Claude starts a teammate with a copy of the lead's environment, so
    /// the teammate's hooks carry the lead's surface ID; only TMUX_PANE, which Claude sets to
    /// the teammate's own pane, tells the two apart.
    public static func paneNumberOverride(env: [String: String]) -> Int? {
        // Real tmux running inside a pane numbers its own panes; those numbers mean nothing here.
        guard let socket = env[VmuxDefaults.socketEnvVar], !socket.isEmpty,
              let tmux = env["TMUX"], tmux.hasPrefix(socket + ","),
              let pane = env["TMUX_PANE"], pane.hasPrefix("%"),
              let number = Int(pane.dropFirst()), number > 0,
              let own = env[VmuxDefaults.surfaceNumEnvVar], Int(own) != number else { return nil }
        return number
    }

    /// What a Stop hook prints to make Claude carry on instead of stopping, with `reason`
    /// given to it as the thing to do. (Claude Code hooks reference, "Stop decision control".)
    public static func stopBlockOutput(reason: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: ["decision": "block", "reason": reason], options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// Builds the request params from the hook's own JSON payload (its stdin).
    public static func params(event: String, surfaceID: String, payload: Data) -> [String: String] {
        var params = ["surface_id": surfaceID, "event": event, "provider": "claude"]
        if let obj = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any] {
            if let session = obj["session_id"] as? String { params["session_id"] = session }
            if let message = obj["message"] as? String { params["message"] = message }
            // When a turn ends the agent's closing words come under another name.
            else if let last = obj["last_assistant_message"] as? String { params["message"] = last }
            if let type = obj["notification_type"] as? String { params["notification_type"] = type }
            if obj["stop_hook_active"] as? Bool == true { params["stop_hook_active"] = "true" }
            if event == Kind.stop.rawValue, let path = obj["transcript_path"] as? String { params["transcript_path"] = path }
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
        guard shouldInject(args: args, env: env) else { return args }
        var result = teamArguments(args: args, env: env)
        if let cliPath, !cliPath.isEmpty {
            result = ["--settings", settingsJSON(cliPath: cliPath)] + result
        }
        return result
    }

    // MARK: - Subagents in panes

    /// What Claude is told so that "use subagents" opens panes. Claude has two ways to run
    /// helpers: in-process subagents, which stay inside its own session, and teammates,
    /// which each get a terminal pane. Left alone it picks the first.
    public static let teamGuidance = """
    You are running inside vmux, a terminal multiplexer. Agent teams are enabled, and a \
    teammate that is spawned with a name opens in its own visible vmux split pane. \
    Whenever the user asks for subagents, sub-agents, agents, helpers, a team, or for work \
    to be done in parallel, run them as named teammates rather than in-process subagents: \
    create a team if one is needed (TeamCreate, when that tool exists), then make one Agent \
    tool call per teammate, each with a distinct short `name` (and the `team_name` when there \
    is a team), all in a single message so they start together in their own panes. \
    Use plain in-process subagents only when the user asks for hidden or background \
    subagents, or when there is a single quick lookup. Do not ask for confirmation first. \
    End every teammate's prompt by asking it to finish with a short summary of what it did \
    and what it found or changed (one line is enough for a small task). When you report to \
    the user, give each teammate's summary under its name.
    """

    /// Added unless the user keeps finished subagents open. Claude's own instructions tell
    /// it not to shut a teammate down unless asked, so a finished teammate otherwise stays
    /// alive, in its pane and in the lead's list, for good.
    public static let teamShutdownGuidance = """
     The user wants finished teammates closed. As soon as a teammate has reported its result \
    and you have nothing more for it, shut it down (stop its task, or send it a shutdown \
    request and wait for it to approve), so that its pane closes and it leaves your teammate \
    list. Do this before you give the user your final answer; no finished teammate may still \
    be running when your turn ends. Keep a teammate only while it still has work to do, or \
    when the user asks you to keep it.
    """

    /// Set in a pane's environment when the user has switched closing off.
    public static let keepSubagentsEnvVar = "VMUX_KEEP_SUBAGENTS"

    /// Everything Claude is told about teams in this pane.
    public static func teamGuidance(env: [String: String]) -> String {
        env[keepSubagentsEnvVar] == "1" ? teamGuidance : teamGuidance + teamShutdownGuidance
    }

    /// Environment that makes Claude treat the pane as a tmux pane, so its teammates are
    /// opened through the `tmux` shim, which turns them into vmux splits.
    public static func teamEnvironment(env: [String: String], shimDirectory: String) -> [String: String] {
        guard teamsEnabled(env) else { return [:] }
        var out: [String: String] = [:]
        let socket = env[VmuxDefaults.socketEnvVar] ?? VmuxDefaults.socketPath
        if (env["TMUX"] ?? "").isEmpty { out["TMUX"] = "\(socket),\(getpid()),0" }
        if (env["TMUX_PANE"] ?? "").isEmpty { out["TMUX_PANE"] = "%\(env[VmuxDefaults.surfaceNumEnvVar] ?? "1")" }
        if env["CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS"] == nil { out["CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS"] = "1" }
        // Without this Claude takes the pane for real tmux and drops to 256 colours.
        if env["CLAUDE_CODE_TMUX_TRUECOLOR"] == nil { out["CLAUDE_CODE_TMUX_TRUECOLOR"] = "1" }
        let path = env["PATH"] ?? "/usr/bin:/bin"
        if !path.split(separator: ":").contains(Substring(shimDirectory)) {
            out["PATH"] = shimDirectory + ":" + path
        }
        return out
    }

    static func teamsEnabled(_ env: [String: String]) -> Bool {
        env[disableTeamsEnvVar] != "1" && env["VMUX_SUBAGENT_PANES"] != "0"
    }

    /// Set to 1 to keep Claude's subagents in-process (`VMUX_SUBAGENT_PANES=0` also works).
    public static let disableTeamsEnvVar = "VMUX_DISABLE_AGENT_TEAMS"

    /// Adds teammate mode and the guidance, unless the user chose their own or this run is
    /// itself a teammate that Claude started.
    public static func teamArguments(args: [String], env: [String: String]) -> [String] {
        guard teamsEnabled(env) else { return args }
        func has(_ names: [String]) -> Bool {
            args.contains { arg in names.contains { arg == $0 || arg.hasPrefix($0 + "=") } }
        }
        // Claude starts each teammate as another `claude` with these; leave those alone.
        if has(["--agent-id", "--agent-name", "--team-name", "--parent-session-id"]) { return args }
        var added: [String] = []
        if !has(["--teammate-mode"]) { added += ["--teammate-mode", "auto"] }
        if !has(["--system-prompt", "--system-prompt-file", "--append-system-prompt", "--append-system-prompt-file"]) {
            added += ["--append-system-prompt", teamGuidance(env: env)]
        }
        return added + args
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
