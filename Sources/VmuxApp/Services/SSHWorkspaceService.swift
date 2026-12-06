import Foundation

struct SSHHostEntry: Identifiable, Equatable, Sendable {
    var id: String { alias }
    let alias: String
    let hostName: String?
    let user: String?
    let port: Int?
}

@MainActor
final class SSHTunnelManager {
    private var tunnelsByWorkspace: [UUID: [Int: Process]] = [:]

    @discardableResult
    func startTunnel(workspaceID: UUID, host: String, remotePort: Int, sshPort: Int? = nil) -> Bool {
        guard remotePort > 0 && remotePort <= 65535 else { return false }
        if tunnelsByWorkspace[workspaceID]?[remotePort]?.isRunning == true {
            return true
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        var args = [
            "-o", "ExitOnForwardFailure=yes",
            "-o", "ServerAliveInterval=15",
            "-o", "ServerAliveCountMax=3",
            "-N",
            "-L", "\(remotePort):127.0.0.1:\(remotePort)"
        ]
        if let sshPort {
            args.append(contentsOf: ["-p", "\(sshPort)"])
        }
        args.append(host)
        proc.arguments = args
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        do {
            try proc.run()
            var map = tunnelsByWorkspace[workspaceID] ?? [:]
            map[remotePort] = proc
            tunnelsByWorkspace[workspaceID] = map
            return true
        } catch {
            return false
        }
    }

    func stopTunnels(for workspaceID: UUID) {
        guard let map = tunnelsByWorkspace.removeValue(forKey: workspaceID) else { return }
        for proc in map.values where proc.isRunning {
            proc.terminate()
        }
    }

    func stopAll() {
        for map in tunnelsByWorkspace.values {
            for proc in map.values where proc.isRunning {
                proc.terminate()
            }
        }
        tunnelsByWorkspace.removeAll()
    }
}

enum SSHWorkspaceService {
    static var moshBinaryPath: String? {
        ["/opt/homebrew/bin/mosh", "/usr/local/bin/mosh"].first {
            FileManager.default.isExecutableFile(atPath: $0)
        }
    }

    static var systemTmuxPath: String? {
        ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux"].first {
            FileManager.default.isExecutableFile(atPath: $0)
        }
    }

    static func parseSSHConfig() -> [SSHHostEntry] {
        let path = NSHomeDirectory() + "/.ssh/config"
        guard let raw = try? String(contentsOfFile: path, encoding: .utf8) else {
            return []
        }

        var entries: [SSHHostEntry] = []
        var currentAliases: [String] = []
        var currentHostName: String?
        var currentUser: String?
        var currentPort: Int?

        func flush() {
            for alias in currentAliases where !alias.contains("*") && !alias.contains("?") && !alias.isEmpty {
                entries.append(SSHHostEntry(alias: alias, hostName: currentHostName, user: currentUser, port: currentPort))
            }
            currentAliases = []
            currentHostName = nil
            currentUser = nil
            currentPort = nil
        }

        for rawLine in raw.split(separator: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let parts = trimmed.split(maxSplits: 1, whereSeparator: { $0.isWhitespace || $0 == "=" })
            guard parts.count == 2 else { continue }
            let key = parts[0].lowercased()
            let val = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            switch key {
            case "host":
                flush()
                currentAliases = val.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            case "hostname":
                currentHostName = val
            case "user":
                currentUser = val
            case "port":
                currentPort = Int(val)
            default:
                break
            }
        }
        flush()
        return entries
    }

    static func shellEscape(_ input: String) -> String {
        let escaped = input.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(escaped)'"
    }

    static func uploadViaSCP(localURL: URL, sshHost: String, sshPort: Int? = nil) async -> Result<String, Error> {
        await Task.detached(priority: .utility) {
            let rawName = localURL.lastPathComponent.replacingOccurrences(of: " ", with: "_")
            let remotePath = "/tmp/\(rawName)"
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/scp")
            var args: [String] = ["-q", "-o", "BatchMode=yes"]
            if let sshPort {
                args.append(contentsOf: ["-P", "\(sshPort)"])
            }
            args.append(localURL.path)
            args.append("\(sshHost):\(remotePath)")
            proc.arguments = args
            let errPipe = Pipe()
            proc.standardOutput = Pipe()
            proc.standardError = errPipe
            do {
                try proc.run()
                proc.waitUntilExit()
                if proc.terminationStatus == 0 {
                    return .success(remotePath)
                }
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                let msg = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "scp exit \(proc.terminationStatus)"
                return .failure(NSError(domain: "VmuxSCP", code: Int(proc.terminationStatus), userInfo: [NSLocalizedDescriptionKey: msg]))
            } catch {
                return .failure(error)
            }
        }.value
    }
}
