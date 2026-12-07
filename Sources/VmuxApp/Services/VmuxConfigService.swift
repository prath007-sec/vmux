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
    case matteDark = "cmux Matte Dark"
    case midnightOLED = "Midnight OLED"
    case tokyoNight = "Tokyo Night"
    case catppuccinMocha = "Catppuccin Mocha"

    var canvasHex: String {
        switch self {
        case .matteDark: return "#141414"
        case .midnightOLED: return "#0A0A0C"
        case .tokyoNight: return "#1A1B26"
        case .catppuccinMocha: return "#1E1E2E"
        }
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

    static func loadProjectCommands(in cwd: String) -> [VmuxProjectCommand] {
        let base = URL(fileURLWithPath: cwd)
        let candidates = [
            base.appendingPathComponent("vmux.json"),
            base.appendingPathComponent(".vmux.json")
        ]
        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            if let data = try? Data(contentsOf: url),
               let cfg = try? JSONDecoder().decode(VmuxUserConfigFile.self, from: data),
               let cmds = cfg.commands {
                return cmds
            }
        }
        return []
    }

    static func createStarterConfig(at url: URL, isProject: Bool) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let starter = VmuxUserConfigFile(
            themePreset: isProject ? nil : VmuxThemePreset.matteDark.rawValue,
            agentCommand: isProject ? nil : "agy",
            autoResumeAgents: isProject ? nil : false,
            notifyMinSeconds: isProject ? nil : 10,
            defaultBrowserURL: isProject ? nil : "https://www.google.com",
            defaultSSHTransport: isProject ? nil : "ssh",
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
