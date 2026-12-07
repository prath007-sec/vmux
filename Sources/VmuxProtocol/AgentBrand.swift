import Foundation

/// A coding agent that runs in a terminal, recognised from the command that started it.
public enum AgentBrand: String, CaseIterable, Sendable {
    case claude, antigravity, gemini, codex, cursor, opencode, aider, copilot, amp

    /// The name to show people.
    public var title: String {
        switch self {
        case .claude: return "Claude Code"
        case .antigravity: return "Antigravity"
        case .gemini: return "Gemini"
        case .codex: return "Codex"
        case .cursor: return "Cursor"
        case .opencode: return "opencode"
        case .aider: return "Aider"
        case .copilot: return "GitHub Copilot"
        case .amp: return "Amp"
        }
    }

    /// The names its command goes by.
    var commands: [String] {
        switch self {
        case .claude: return ["claude"]
        case .antigravity: return ["agy", "antigravity"]
        case .gemini: return ["gemini"]
        case .codex: return ["codex"]
        case .cursor: return ["cursor-agent"]
        case .opencode: return ["opencode"]
        case .aider: return ["aider"]
        case .copilot: return ["copilot"]
        case .amp: return ["amp"]
        }
    }

    /// Apps whose icon stands for the agent, most fitting first. The icon is read from the
    /// copy installed on this Mac; none is shipped with vmux.
    public var appNames: [String] {
        switch self {
        case .claude: return ["Claude"]
        case .antigravity: return ["Antigravity", "Antigravity IDE"]
        case .gemini: return ["Gemini"]
        case .codex: return ["Codex", "ChatGPT"]
        case .cursor: return ["Cursor"]
        case .opencode: return ["OpenCode"]
        case .aider: return []
        case .copilot: return ["GitHub Copilot"]
        case .amp: return ["Amp"]
        }
    }

    /// The agent a command line starts, if any. Looks at the program and, for the likes of
    /// `node /opt/bin/claude` or `npx codex`, the word after it; never at later arguments,
    /// so `vim claude.md` is not an agent.
    public static func identify(commandLine: String) -> AgentBrand? {
        var words = commandLine.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        // Leading `NAME=value` settings and `env` are not the program.
        while let first = words.first, first == "env" || (first.contains("=") && !first.hasPrefix("/")) { words.removeFirst() }
        let launchers: Set<String> = ["node", "bun", "deno", "npx", "bunx", "python", "python3", "uv", "uvx", "sh", "bash", "zsh"]
        for (index, word) in words.prefix(2).enumerated() {
            var name = (word as NSString).lastPathComponent.lowercased()
            if name.hasPrefix("-") { name.removeFirst() }
            for suffix in [".js", ".mjs", ".py", ".sh"] where name.hasSuffix(suffix) { name.removeLast(suffix.count) }
            if let brand = allCases.first(where: { $0.commands.contains(name) }) { return brand }
            if index == 0, !launchers.contains(name) { return nil }
        }
        return nil
    }

    /// The agent among the programs running on a terminal (one command line per line, as
    /// `ps -o args=` prints them).
    public static func identify(processList: String) -> AgentBrand? {
        for line in processList.split(separator: "\n") {
            if let brand = identify(commandLine: String(line)) { return brand }
        }
        return nil
    }
}
