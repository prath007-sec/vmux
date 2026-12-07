import AppKit
import VmuxProtocol

/// Icons for agents, taken from the matching app installed on this Mac.
@MainActor
enum AgentIcons {
    private static var cache: [AgentBrand: NSImage?] = [:]

    /// The app icon standing for `brand`, or nil when no such app is installed.
    static func image(for brand: AgentBrand) -> NSImage? {
        if let known = cache[brand] { return known }
        let folders = ["/Applications", NSHomeDirectory() + "/Applications", "/System/Applications"]
        var found: NSImage?
        search: for name in brand.appNames {
            for folder in folders {
                let path = "\(folder)/\(name).app"
                if FileManager.default.fileExists(atPath: path) {
                    let icon = NSWorkspace.shared.icon(forFile: path)
                    icon.size = NSSize(width: 32, height: 32)
                    found = icon
                    break search
                }
            }
        }
        cache[brand] = .some(found)
        return found
    }

    /// The programs running on a terminal, one command line each.
    nonisolated static func processList(onTTY tty: String) -> String {
        let name = tty.hasPrefix("/dev/") ? String(tty.dropFirst(5)) : tty
        guard !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber }) else { return "" }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-o", "args=", "-t", name]
        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = Pipe()
        do { try proc.run() } catch { return "" }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
