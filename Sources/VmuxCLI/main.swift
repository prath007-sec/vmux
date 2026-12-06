import Foundation
import Darwin
import VmuxProtocol

@main
struct VmuxCLI {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let subcommand = args.first else {
            printUsage()
            exit(0)
        }

        if subcommand == "-h" || subcommand == "--help" || subcommand == "help" {
            printUsage()
            exit(0)
        }

        let rest = Array(args.dropFirst())
        let (flags, positionals) = parseFlags(rest)
        var params = defaultEnvParams()
        for (k, v) in flags {
            params[k] = v
        }

        let command: String
        switch subcommand {
        case "ping":
            command = "ping"
        case "status":
            command = "status"
        case "current-workspace":
            command = "current_workspace"
        case "list", "list-workspaces", "ls":
            command = "list_workspaces"
        case "new", "new-workspace":
            command = "new_workspace"
            if params["name"] == nil, let first = positionals.first {
                params["name"] = first
            }
            if params["cwd"] == nil {
                params["cwd"] = FileManager.default.currentDirectoryPath
            }
        case "ssh":
            command = "ssh_workspace"
            if params["host"] == nil, let first = positionals.first {
                params["host"] = first
            }
        case "select", "select-workspace":
            command = "select_workspace"
            if params["workspace"] == nil, let first = positionals.first {
                params["workspace"] = first
            }
        case "rename", "rename-workspace":
            command = "rename_workspace"
            if params["name"] == nil, let first = positionals.first {
                params["name"] = first
            }
        case "close-workspace":
            command = "close_workspace"
            if params["workspace"] == nil, let first = positionals.first {
                params["workspace"] = first
            }
        case "new-surface", "new-tab":
            command = "new_surface"
            if params["type"] == nil, let first = positionals.first {
                params["type"] = first
            }
        case "close-surface", "close-tab":
            command = "close_surface"
            if params["surface"] == nil, let first = positionals.first {
                params["surface"] = first
            }
        case "split":
            command = "split"
            if params["direction"] == nil, let first = positionals.first {
                params["direction"] = first
            }
        case "dock", "move-surface":
            command = "dock_surface"
            if params["zone"] == nil, let first = positionals.first {
                params["zone"] = first
            }
        case "send":
            command = "send"
            if params["text"] == nil {
                params["text"] = positionals.joined(separator: " ")
            }
        case "send-key":
            command = "send_key"
            if params["key"] == nil, let first = positionals.first {
                params["key"] = first
            }
        case "read-screen", "read":
            command = "read_screen"
        case "notify":
            command = "notify"
            if params["body"] == nil && !positionals.isEmpty {
                params["body"] = positionals.joined(separator: " ")
            }
        case "clear-notifications":
            command = "clear_notifications"
        case "reopen-closed":
            command = "reopen_closed"
        case "diff":
            command = "git_diff"
            if params["path"] == nil, let first = positionals.first {
                params["path"] = first
            }
        case "restore-session":
            command = "restore_session"
        case "report-tokens":
            command = "report_tokens"
        case "screenshot":
            command = "screenshot"
            if params["path"] == nil, let first = positionals.first {
                params["path"] = first
            }
        case "browser":
            let action = positionals.first ?? "open"
            switch action {
            case "open":
                command = "browser_open"
                if params["url"] == nil, positionals.count >= 2 {
                    params["url"] = positionals[1]
                }
            case "reload":
                command = "browser_reload"
            case "url":
                command = "browser_url"
            case "eval":
                command = "browser_eval"
                if params["js"] == nil, positionals.count >= 2 {
                    params["js"] = positionals.dropFirst().joined(separator: " ")
                }
            default:
                command = "browser_open"
                params["url"] = action
            }
        default:
            fputs("Unknown command: \(subcommand)\n", stderr)
            printUsage()
            exit(1)
        }

        let request = VmuxRequest(command: command, params: params)
        do {
            let response = try sendRequest(request, socketPath: VmuxDefaults.socketPath)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(response), let str = String(data: data, encoding: .utf8) {
                print(str)
            }
            exit(response.ok ? 0 : 1)
        } catch {
            fputs("vmux error: \(error.localizedDescription)\n", stderr)
            fputs("Is Vmux running? (Socket: \(VmuxDefaults.socketPath))\n", stderr)
            exit(1)
        }
    }

    private static func defaultEnvParams() -> [String: String] {
        var params: [String: String] = [:]
        let env = ProcessInfo.processInfo.environment
        if let ws = env[VmuxDefaults.workspaceEnvVar], !ws.isEmpty {
            params["workspace_id"] = ws
        }
        if let pane = env[VmuxDefaults.paneEnvVar], !pane.isEmpty {
            params["pane_id"] = pane
        }
        if let surface = env[VmuxDefaults.surfaceEnvVar], !surface.isEmpty {
            params["surface_id"] = surface
        }
        return params
    }

    private static func parseFlags(_ args: [String]) -> ([String: String], [String]) {
        var flags: [String: String] = [:]
        var positionals: [String] = []
        var i = 0
        while i < args.count {
            let arg = args[i]
            if arg.hasPrefix("--") {
                let key = String(arg.dropFirst(2))
                if let eq = key.firstIndex(of: "=") {
                    let k = String(key[..<eq])
                    let v = String(key[key.index(after: eq)...])
                    flags[k] = v
                    flags[k.replacingOccurrences(of: "-", with: "_")] = v
                } else if key == "json" {
                    flags["json"] = "true"
                } else if i + 1 < args.count && !args[i + 1].hasPrefix("--") {
                    flags[key] = args[i + 1]
                    flags[key.replacingOccurrences(of: "-", with: "_")] = args[i + 1]
                    i += 1
                } else {
                    flags[key] = "true"
                    flags[key.replacingOccurrences(of: "-", with: "_")] = "true"
                }
            } else {
                positionals.append(arg)
            }
            i += 1
        }
        return (flags, positionals)
    }

    private static func sendRequest(_ request: VmuxRequest, socketPath: String) throws -> VmuxResponse {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        defer { close(fd) }

        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = socketPath.utf8CString
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { dest in
                for i in 0..<min(pathBytes.count, maxLen) {
                    dest[i] = pathBytes[i]
                }
            }
        }

        let connectRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connectRes == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .ECONNREFUSED)
        }

        var payload = try JSONEncoder().encode(request)
        payload.append(UInt8(ascii: "\n"))
        payload.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var sent = 0
            while sent < payload.count {
                let n = write(fd, base.advanced(by: sent), payload.count - sent)
                if n <= 0 { break }
                sent += n
            }
        }

        var responseData = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = read(fd, &chunk, chunk.count)
            if n > 0 {
                responseData.append(contentsOf: chunk[0..<n])
                if responseData.contains(UInt8(ascii: "\n")) {
                    break
                }
            } else {
                break
            }
        }

        return try JSONDecoder().decode(VmuxResponse.self, from: responseData)
    }

    private static func printUsage() {
        print("""
        vmux — Scriptable CLI for Vmux macOS terminal & agent multiplexer

        Usage:
          vmux list-workspaces [--json]
          vmux current-workspace [--json]
          vmux new-workspace [--name <name>] [--cwd <path>] [--command <cmd>]
          vmux select-workspace <workspace:N | index | uuid>
          vmux rename-workspace <name> [--workspace <ref>]
          vmux close-workspace [--workspace <ref>]
          vmux ssh <user@host> [--command <cmd>]
          vmux new-surface [--type terminal|browser] [--pane <pane:N>] [--url <url>]
          vmux close-surface [<surface:N>] [--workspace <ref>]
          vmux split [right|down] [--type terminal|browser] [--url <url>] [--command <cmd>]
          vmux dock [left|right|top|bottom|center] [--surface <surface:N>] [--target-pane <pane:N>] [--target-workspace <ws>]
          vmux send <text> [--surface <surface:N>] [--newline false]
          vmux send-key <enter|ctrl-c|esc|tab|up|down> [--surface <surface:N>]
          vmux read-screen [--lines 120] [--surface <surface:N>]
          vmux notify [--title <title>] [--body <body>]
          vmux clear-notifications
          vmux reopen-closed
          vmux diff [<path>] [--workspace <ref>]
          vmux restore-session --export <path> | --from <path>
          vmux report-tokens --tokens <int> [--context <pct>] [--model <str>]
          vmux browser open <url>
          vmux browser reload
          vmux browser url
          vmux browser eval <javascript>
        """)
    }
}
