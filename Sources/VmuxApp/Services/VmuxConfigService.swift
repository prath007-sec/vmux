import Foundation

struct VmuxProjectCommand: Codable, Identifiable, Equatable, Sendable {
    var id: String { name + "::" + command }
    let name: String
    let command: String
    let target: String? // "current" | "tab" | "right" | "down"
}

struct VmuxUserConfigFile: Codable, Equatable, Sendable {
    var themePreset: String?
    var agentCommand: String?
    var autoResumeAgents: Bool?
    var notifyMinSeconds: Int?
    /// Shell command run for each notification that raises a banner. It receives
    /// VMUX_NOTIFICATION_TITLE, _BODY and _SOURCE in its environment.
    var notificationCommand: String?
    /// "sameUser" (default) or "descendants": who may use the control socket.
    var socketAccess: String?
    /// Menu shortcuts by action id, e.g. {"new-terminal-tab": "cmd+shift+t", "toggle-sidebar": ""}.
    /// An empty value removes the shortcut. `vmux shortcuts` lists the ids.
    var shortcuts: [String: String]?
    /// Which terminal engine new panes use. Only "swiftterm" exists today.
    var terminalEngine: String?
    var defaultBrowserURL: String?
    var defaultSSHTransport: String?
    /// Points added to the terminal font size (the base size comes from the Ghostty config).
    var fontSizeOffset: Double?
    /// Whether to save a checkpoint of the project's files around each agent turn (default on).
    var autoCheckpoints: Bool?
    /// Whether panes an agent opened for its subagents close once the work is done (default on).
    var closeFinishedSubagents: Bool?
    /// Whether an agent's subagents open in a sub-workspace under its workspace instead of
    /// as split panes beside it (default off).
    var subagentWorkspaces: Bool?
    /// Project files only. `setup` runs once in a new worktree workspace (install
    /// dependencies, say) and `run` after it (a dev server). `usePort` also sets PORT to the
    /// workspace's own port, which `VMUX_PORT` always holds.
    var setup: String?
    var run: String?
    var usePort: Bool?
    var commands: [VmuxProjectCommand]?
}

struct BrowserBookmarkItem: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let title: String
    let url: String

    init(id: UUID = UUID(), title: String, url: String) {
        self.id = id
        self.title = title
        self.url = url
    }
}

enum VmuxThemePreset: String, CaseIterable, Codable, Sendable {
    /// The default: an even dark grey from edge to edge.
    case charcoal = "Charcoal"
    case matteDark = "Matte Dark"
    case midnightOLED = "Midnight OLED"
    case tokyoNight = "Tokyo Night"
    case catppuccinMocha = "Catppuccin Mocha"
    case daylight = "Daylight"
    case paper = "Paper"

    var canvasHex: String {
        switch self {
        case .charcoal: return "#1E1E1E"
        case .matteDark: return "#141414"
        case .midnightOLED: return "#0A0A0C"
        case .tokyoNight: return "#1A1B26"
        case .catppuccinMocha: return "#1E1E2E"
        case .daylight: return "#FFFFFF"
        case .paper: return "#FBF7EF"
        }
    }

    var isLight: Bool { self == .daylight || self == .paper }

    /// The preset a config file names; matching ignores case, and the name Matte Dark had
    /// in earlier versions still works.
    static func named(_ name: String) -> VmuxThemePreset? {
        let wanted = name.trimmingCharacters(in: .whitespaces).lowercased()
        if wanted == "cmux matte dark" { return .matteDark }
        return allCases.first { $0.rawValue.lowercased() == wanted }
    }
}

enum VmuxConfigService {
    static var globalConfigURL: URL {
        VmuxPaths.globalConfigFile
    }

    static func loadGlobalConfig() -> VmuxUserConfigFile {
        guard let data = try? Data(contentsOf: globalConfigURL),
              let cfg = try? JSONDecoder().decode(VmuxUserConfigFile.self, from: data) else {
            return VmuxUserConfigFile()
        }
        return cfg
    }

    /// The config file's contents with `settings` written in. Keys the app does not know and
    /// keys absent from `settings` are kept as they were; a nil value removes its key.
    static func merged(existing: Data?, settings: [String: Any?]) -> Data {
        var object = (existing.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
        for (key, value) in settings {
            if let value { object[key] = value } else { object.removeValue(forKey: key) }
        }
        let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return (data ?? Data("{}".utf8)) + Data("\n".utf8)
    }

    /// Writes settings into the global config file. Returns false, leaving the file alone,
    /// when it exists but is not a JSON object, so a hand-edited file with a typo is not lost.
    @discardableResult
    static func saveGlobalSettings(_ settings: [String: Any?], to url: URL = globalConfigURL) -> Bool {
        let existing = try? Data(contentsOf: url)
        if let existing, !existing.isEmpty,
           (try? JSONSerialization.jsonObject(with: existing)) as? [String: Any] == nil {
            return false
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? merged(existing: existing, settings: settings).write(to: url, options: .atomic)) != nil
    }

    static func loadProjectCommands(in cwd: String) -> [VmuxProjectCommand] {
        loadProjectConfig(in: cwd)?.commands ?? []
    }

    /// The project's `vmux.json` (or `.vmux.json`): the nearest one in `cwd` or a folder
    /// above it, stopping at the home folder. The global config file is never taken for one.
    static func loadProjectConfig(in cwd: String, home: String = NSHomeDirectory()) -> VmuxUserConfigFile? {
        var dir = URL(fileURLWithPath: cwd).standardizedFileURL
        let stop = URL(fileURLWithPath: home).standardizedFileURL.path
        for _ in 0..<24 {
            guard dir.path != stop, dir.path != "/" else { return nil }
            for name in ["vmux.json", ".vmux.json"] {
                let url = dir.appendingPathComponent(name)
                guard url.standardizedFileURL.path != globalConfigURL.standardizedFileURL.path,
                      let data = try? Data(contentsOf: url),
                      let cfg = try? JSONDecoder().decode(VmuxUserConfigFile.self, from: data) else { continue }
                return cfg
            }
            dir.deleteLastPathComponent()
        }
        return nil
    }

    static func createStarterConfig(at url: URL, isProject: Bool) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let starter = VmuxUserConfigFile(
            themePreset: isProject ? nil : VmuxThemePreset.charcoal.rawValue,
            agentCommand: isProject ? nil : "agy",
            autoResumeAgents: isProject ? nil : false,
            notifyMinSeconds: isProject ? nil : 10,
            defaultBrowserURL: isProject ? nil : "https://www.google.com",
            defaultSSHTransport: isProject ? nil : "ssh",
            setup: isProject ? "npm install" : nil,
            run: isProject ? "npm run dev" : nil,
            usePort: isProject ? true : nil,
            commands: isProject
                ? [
                    VmuxProjectCommand(name: "Start Dev Server", command: "npm run dev", target: "tab"),
                    VmuxProjectCommand(name: "Run Tests", command: "npm test", target: "right"),
                    VmuxProjectCommand(name: "Launch Agent CLI", command: "agy", target: "current")
                ]
                : [
                    VmuxProjectCommand(name: "Git Status", command: "git status -sb", target: "current"),
                    VmuxProjectCommand(name: "Listening Ports", command: "lsof -iTCP -sTCP:LISTEN -nP", target: "tab")
                ]
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(starter)
        try data.write(to: url, options: .atomic)
    }

    static func parseHTMLBookmarks(from url: URL) -> [BrowserBookmarkItem] {
        guard let html = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let pattern = #"<a\s+[^>]*href="([^"]+)"[^>]*>(.*?)</a>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return []
        }
        let ns = html as NSString
        let matches = regex.matches(in: html, options: [], range: NSRange(location: 0, length: ns.length))
        var results: [BrowserBookmarkItem] = []
        var seen: Set<String> = []
        for m in matches.prefix(200) {
            guard m.numberOfRanges >= 3 else { continue }
            let href = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard href.hasPrefix("http://") || href.hasPrefix("https://"), !seen.contains(href) else { continue }
            seen.insert(href)
            let rawTitle = ns.substring(with: m.range(at: 2))
                .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let title = rawTitle.isEmpty ? href : rawTitle
            results.append(BrowserBookmarkItem(title: title, url: href))
        }
        return results
    }
}
