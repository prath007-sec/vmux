import Foundation

/// Works out what, if anything, to type into a restored pane to bring its agent back.
public enum AgentResume {
    /// - Returns: a command line, or nil when nothing should be started.
    ///
    /// A known session is resumed by ID; the ID is only ever used if it is a well-formed
    /// UUID, because the command is typed into a shell. Without one, the agent's own command
    /// is started fresh, as before. Nothing is started when the feature is off, or when the
    /// agent had already been closed when the app last saved.
    public static func command(provider: String?, sessionID: String?, wasActive: Bool?, autoResume: Bool) -> String? {
        guard autoResume, let provider, !provider.isEmpty else { return nil }
        // `wasActive` is nil for state saved before it was recorded; that keeps the old behaviour.
        if wasActive == false { return nil }
        let program = provider.split(separator: " ").first.map(String.init) ?? provider
        if (program as NSString).lastPathComponent == "claude",
           let sessionID, let uuid = UUID(uuidString: sessionID) {
            return "claude --resume \(uuid.uuidString.lowercased())"
        }
        return provider
    }
}
