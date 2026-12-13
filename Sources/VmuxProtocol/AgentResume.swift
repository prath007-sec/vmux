import Foundation

/// Works out what, if anything, to type into a restored pane to bring its agent back.
public enum AgentResume {
    /// - Returns: a command line, or nil when nothing should be started.
    ///
    /// A known session is resumed by ID; the ID is only ever used if it is a well-formed
    /// UUID, because the command is typed into a shell. Without one, the agent's own command
    /// is started fresh, as before. Nothing is started when the feature is off, or when the
    /// agent had already been closed when the app last saved.
    /// Set by vmux's `claude` wrapper: the arguments the session was started with, as JSON.
    public static let launchArgsEnvVar = "VMUX_AGENT_ARGS"

    /// Options with a value that a resumed session keeps.
    static let keptWithValue: Set<String> = [
        "--model", "--permission-mode", "--fallback-model", "--add-dir", "--allowedTools", "--allowed-tools",
        "--disallowedTools", "--disallowed-tools", "--mcp-config", "--agent", "--effort", "--settings", "--setting-sources"
    ]
    /// Options without a value that a resumed session keeps.
    static let keptAlone: Set<String> = ["--dangerously-skip-permissions", "--verbose", "--strict-mcp-config"]

    /// The options from `args` worth starting a resumed session with. A prompt, `--print`,
    /// `--continue`, another `--resume` and anything not on the list are dropped, so a resume
    /// never re-sends an old prompt.
    public static func resumeOptions(from args: [String]) -> [String] {
        var out: [String] = []
        var i = 0
        while i < args.count {
            let arg = args[i]
            let name = arg.split(separator: "=", maxSplits: 1).first.map(String.init) ?? arg
            if keptAlone.contains(arg) {
                out.append(arg)
            } else if keptWithValue.contains(name) {
                if arg.contains("=") { out.append(arg) }
                else if i + 1 < args.count { out += [arg, args[i + 1]]; i += 1 }
            }
            i += 1
        }
        return out
    }

    /// `arg` made safe to type into a shell.
    static func shellQuoted(_ arg: String) -> String {
        let plain = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_=./:,@%+"))
        if !arg.isEmpty, arg.unicodeScalars.allSatisfy({ plain.contains($0) }) { return arg }
        return "'" + arg.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    public static func command(provider: String?, sessionID: String?, wasActive: Bool?, autoResume: Bool, launchArgs: [String]? = nil) -> String? {
        guard autoResume, let provider, !provider.isEmpty else { return nil }
        // `wasActive` is nil for state saved before it was recorded; that keeps the old behaviour.
        if wasActive == false { return nil }
        let program = provider.split(separator: " ").first.map(String.init) ?? provider
        if (program as NSString).lastPathComponent == "claude",
           let sessionID, let uuid = UUID(uuidString: sessionID) {
            let options = resumeOptions(from: launchArgs ?? []).map(shellQuoted)
            return (["claude"] + options + ["--resume", uuid.uuidString.lowercased()]).joined(separator: " ")
        }
        return provider
    }
}
