import Foundation
import Darwin
import VmuxProtocol

@main
struct VmuxCLI {
    static func main() {
        let invokedName = URL(fileURLWithPath: CommandLine.arguments[0]).lastPathComponent
        if invokedName == "tmux" {
            runTmuxCompatShim(Array(CommandLine.arguments.dropFirst()))
            return
        }
        if invokedName == "claude" {
            runAgentWrapper(name: invokedName, args: Array(CommandLine.arguments.dropFirst()))
        }

        let args = Array(CommandLine.arguments.dropFirst())
        guard let subcommand = args.first else {
            printUsage()
            exit(0)
        }

        if subcommand == "hook" {
            runHook(Array(args.dropFirst()))
        }
        if subcommand == "shell-report" {
            runShellReport(Array(args.dropFirst()))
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
        case "ssh-forward":
            command = "ssh_forward"
            if params["port"] == nil, let first = positionals.first {
                params["port"] = first
            }
        case "local-tmux":
            command = "local_tmux"
            if params["session"] == nil, let first = positionals.first {
                params["session"] = first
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
            case "snapshot":
                command = "browser_snapshot"
            case "click":
                command = "browser_click"
                if params["target"] == nil, positionals.count >= 2 {
                    params["target"] = positionals[1]
                }
            case "fill", "type":
                command = "browser_fill"
                if params["target"] == nil, positionals.count >= 2 {
                    params["target"] = positionals[1]
                }
                if params["value"] == nil, positionals.count >= 3 {
                    params["value"] = positionals.dropFirst(2).joined(separator: " ")
                }
            case "wait":
                command = "browser_wait"
                if flags["load"] != nil { params["load"] = "true" }
            case "text", "get-text":
                command = "browser_text"
                if params["target"] == nil, positionals.count >= 2 { params["target"] = positionals[1] }
            case "html":
                command = "browser_html"
                if params["target"] == nil, positionals.count >= 2 { params["target"] = positionals[1] }
            case "press":
                command = "browser_press"
                if params["key"] == nil, positionals.count >= 2 { params["key"] = positionals[1] }
            case "select":
                command = "browser_select"
                if params["target"] == nil, positionals.count >= 2 { params["target"] = positionals[1] }
                if params["value"] == nil, positionals.count >= 3 { params["value"] = positionals.dropFirst(2).joined(separator: " ") }
            case "check", "uncheck":
                command = "browser_check"
                params["checked"] = action == "check" ? "true" : "false"
                if params["target"] == nil, positionals.count >= 2 { params["target"] = positionals[1] }
            case "hover":
                command = "browser_hover"
                if params["target"] == nil, positionals.count >= 2 { params["target"] = positionals[1] }
            case "scroll":
                command = "browser_scroll"
                if params["target"] == nil, positionals.count >= 2 { params["target"] = positionals[1] }
            case "title":
                command = "browser_title"
            case "dialog":
                command = "browser_dialog"
                if params["action"] == nil, positionals.count >= 2 { params["action"] = positionals[1] }
            case "console":
                command = "browser_console"
            case "network":
                command = "browser_network"
            case "screenshot":
                command = "browser_screenshot"
                if params["path"] == nil, positionals.count >= 2 {
                    params["path"] = positionals[1]
                }
            case "back":
                command = "browser_back"
            case "forward":
                command = "browser_forward"
            default:
                command = "browser_open"
                params["url"] = action
            }
        case "completion":
            let shell = positionals.first ?? "zsh"
            printCompletion(shell: shell)
            exit(0)
        case "spawn-agent":
            command = "spawn_agent"
            if params["role"] == nil, let first = positionals.first {
                params["role"] = first
            }
        case "agents":
            command = "list_agents"
        case "msg":
            command = "agent_msg"
            let action = positionals.first ?? "inbox"
            params["action"] = action
            if action == "send" && params["body"] == nil && positionals.count >= 2 {
                params["body"] = positionals.dropFirst().joined(separator: " ")
            }
        case "events":
            if flags["follow"] != nil || rest.contains("--follow") || rest.contains("-f") {
                followEvents(names: flags["names"], afterSeq: flags["after-seq"] ?? flags["after_seq"])
            }
            command = positionals.first == "clear" ? "clear_events" : "list_events"
        case "clear-events":
            command = "clear_events"
        case "drop":
            // Paths as given, made absolute from the folder the command runs in.
            command = "drop_files"
            let cwd = FileManager.default.currentDirectoryPath
            params["paths"] = positionals.map { $0.hasPrefix("/") ? $0 : (cwd as NSString).appendingPathComponent($0) }
                .map { ($0 as NSString).standardizingPath }.joined(separator: "\n")
        case "merge-workspace":
            command = "merge_workspace"
            if params["workspace"] == nil, let first = positionals.first { params["workspace"] = first }
        case "capabilities":
            command = "capabilities"
        case "shortcuts":
            command = "list_shortcuts"
        case "theme":
            command = "theme"
            if params["name"] == nil, !positionals.isEmpty { params["name"] = positionals.joined(separator: " ") }
        case "checkpoint", "checkpoints":
            command = "checkpoint"
            params["action"] = positionals.first ?? "list"
            if params["id"] == nil, positionals.count >= 2 { params["id"] = positionals[1] }
            // With nothing else to go on, the checkpoints of the folder the command runs in.
            if params["cwd"] == nil, params["workspace"] == nil {
                params["cwd"] = FileManager.default.currentDirectoryPath
            }
        case "setup":
            command = "setup"
        case "inspector":
            command = "inspector"
            if params["tab"] == nil, let tab = positionals.first { params["tab"] = tab }
        case "review":
            command = "review"
            params["action"] = positionals.first ?? "list"
        case "search":
            command = "search_panes"
            if params["query"] == nil, !positionals.isEmpty { params["query"] = positionals.joined(separator: " ") }
            if flags["jump"] != nil { params["jump"] = "true" }
        case "agent-status":
            command = "agent_overview"
        case "next-agent":
            command = "next_agent"
        case "windows", "list-windows":
            command = "list_windows"
        case "new-window":
            command = "new_window"
        case "move-to-window":
            command = "move_workspace_to_window"
            if params["window"] == nil, let to = positionals.first { params["window"] = to }
        case "focus-window":
            command = "focus_window"
            if params["window"] == nil, let to = positionals.first { params["window"] = to }
        case "close-window":
            command = "close_window"
            if params["window"] == nil, let to = positionals.first { params["window"] = to }
        case "find":
            command = "find"
            if params["query"] == nil, !positionals.isEmpty { params["query"] = positionals.joined(separator: " ") }
            if flags["previous"] != nil { params["direction"] = "previous" }
            if flags["close"] != nil { params["close"] = "true" }
        case "move-workspace":
            command = "move_workspace"
            if params["to"] == nil, params["onto"] == nil, let to = positionals.first { params["to"] = to }
        case "group":
            command = "set_group"
            if params["name"] == nil, !positionals.isEmpty { params["name"] = positionals.joined(separator: " ") }
            if flags["clear"] != nil { params["name"] = "" }
        case "set-status":
            command = "set_status"
            if positionals.count >= 1 { params["key"] = positionals[0] }
            if positionals.count >= 2 { params["value"] = positionals.dropFirst().joined(separator: " ") }
        case "clear-status":
            command = "clear_status"
            if let key = positionals.first { params["key"] = key }
        case "set-progress":
            command = "set_progress"
            if let value = positionals.first { params["value"] = value }
        case "clear-progress":
            command = "clear_progress"
        case "log":
            command = "log"
            if !positionals.isEmpty { params["message"] = positionals.joined(separator: " ") }
        case "fork":
            command = "fork_workspace"
        case "hooks":
            command = "hooks_setup"
        case "agent-teams":
            runAgentTeamsExec(rest)
            exit(0)
        default:
            fputs("Unknown command: \(subcommand)\n", stderr)
            printUsage()
            exit(1)
        }

        let request = VmuxRequest(command: command, params: params)
        do {
            let response = try sendRequest(request, socketPath: VmuxDefaults.clientSocketPath)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(response), let str = String(data: data, encoding: .utf8) {
                print(str)
            }
            exit(response.ok ? 0 : 1)
        } catch {
            fputs("vmux error: \(error.localizedDescription)\n", stderr)
            fputs("Is Vmux running? (Socket: \(VmuxDefaults.clientSocketPath))\n", stderr)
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
                } else if key == "json" || key == "follow" || key == "load" || key == "clear" || key == "previous" || key == "close" || key == "visible" {
                    flags[key] = "true"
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

    /// Prints events as they happen, one JSON object per line, until interrupted or the
    /// app goes away.
    private static func followEvents(names: String?, afterSeq: String?) -> Never {
        var params: [String: String] = [:]
        if let names, names != "true" { params["names"] = names }
        if let afterSeq { params["after_seq"] = afterSeq }
        guard let fd = try? openConnection(socketPath: VmuxDefaults.clientSocketPath),
              var payload = try? JSONEncoder().encode(VmuxRequest(command: "subscribe", params: params)) else {
            fputs("vmux error: could not connect. Is Vmux running? (Socket: \(VmuxDefaults.clientSocketPath))\n", stderr)
            exit(1)
        }
        payload.append(UInt8(ascii: "\n"))
        _ = payload.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        setvbuf(stdout, nil, _IOLBF, 0)
        var chunk = [UInt8](repeating: 0, count: 8192)
        while true {
            let n = read(fd, &chunk, chunk.count)
            if n > 0 {
                fwrite(chunk, 1, n, stdout)
                fflush(stdout)
            } else if n < 0, errno == EINTR {
                continue
            } else {
                break
            }
        }
        exit(0)
    }

    /// Relays one agent hook to the app. It must never disturb the agent: it prints nothing
    /// (some hooks feed their output to the model), gives up quickly, and always exits 0.
    /// `vmux shell-report <prompt|command> [exit-status]`: what shells that cannot open a
    /// socket themselves (bash) run at each prompt and command start. Silent, always exits 0.
    private static func runShellReport(_ args: [String]) -> Never {
        let env = ProcessInfo.processInfo.environment
        guard let event = args.first,
              let surface = env[VmuxDefaults.surfaceEnvVar], !surface.isEmpty,
              let socket = env[VmuxDefaults.socketEnvVar], !socket.isEmpty else {
            exit(0)
        }
        var params = ["surface_id": surface, "event": event, "cwd": FileManager.default.currentDirectoryPath]
        if args.count > 1 { params["exit"] = args[1] }
        for fd in [STDIN_FILENO, STDOUT_FILENO, STDERR_FILENO] {
            if let name = ttyname(fd) { params["tty"] = String(cString: name); break }
        }
        _ = try? sendRequest(VmuxRequest(command: ShellReport.command, params: params), socketPath: socket, timeout: 1)
        exit(0)
    }

    private static func runHook(_ args: [String]) -> Never {
        let env = ProcessInfo.processInfo.environment
        guard let event = args.first,
              let surface = env[VmuxDefaults.surfaceEnvVar], !surface.isEmpty,
              let socket = env[VmuxDefaults.socketEnvVar], !socket.isEmpty else {
            exit(0)
        }
        let payload = isatty(STDIN_FILENO) == 0 ? FileHandle.standardInput.readDataToEndOfFile() : Data()
        var params = AgentHookEvent.params(event: event, surfaceID: surface, payload: payload)
        if let number = AgentHookEvent.paneNumberOverride(env: env) { params["surface_number"] = String(number) }
        if event == AgentHookEvent.Kind.sessionStart.rawValue, let launch = env[AgentResume.launchArgsEnvVar] {
            params["launch_args"] = launch
        }
        // On a stop, say which teammates this agent has heard back from. The end of the
        // session log is enough: reports arrive after the teammates were started.
        if let path = params.removeValue(forKey: "transcript_path"), let handle = FileHandle(forReadingAtPath: path) {
            let size = (try? handle.seekToEnd()) ?? 0
            let span: UInt64 = 6_000_000
            try? handle.seek(toOffset: size > span ? size - span : 0)
            let text = String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
            let reports = TeammateReports.latest(inTranscript: text)
            if !reports.isEmpty { params["teammate_reports"] = TeammateReports.encode(reports) }
        }
        let response = try? sendRequest(VmuxRequest(command: AgentHookEvent.command, params: params), socketPath: socket, timeout: 1)
        // The app may ask Claude to carry on (to shut finished teammates down).
        if event == AgentHookEvent.Kind.stop.rawValue,
           let reason = response?.data?.objectValue?["block_reason"]?.stringValue, !reason.isEmpty {
            print(AgentHookEvent.stopBlockOutput(reason: reason))
        }
        exit(0)
    }

    /// Runs as `claude` from the agent-shims directory: starts the real program, adding the
    /// hooks that report to this pane. Anything it cannot handle is passed through untouched.
    private static func runAgentWrapper(name: String, args: [String]) -> Never {
        let env = ProcessInfo.processInfo.environment
        let selfPath = Bundle.main.executablePath ?? CommandLine.arguments[0]
        guard let real = AgentWrapper.realExecutable(named: name, path: env["PATH"] ?? "", excluding: selfPath) else {
            fputs("vmux: \(name) not found on PATH\n", stderr)
            exit(127)
        }
        var cliPath = env["VMUX_CLI_PATH"]
        if cliPath == nil || !FileManager.default.isExecutableFile(atPath: cliPath!) {
            let sibling = ((selfPath as NSString).resolvingSymlinksInPath as NSString)
                .deletingLastPathComponent + "/../bin/vmux"
            cliPath = FileManager.default.isExecutableFile(atPath: sibling) ? (sibling as NSString).standardizingPath : nil
        }
        if AgentWrapper.shouldInject(args: args, env: env) {
            let shimDirectory = ((selfPath as NSString).resolvingSymlinksInPath as NSString).deletingLastPathComponent
            for (key, value) in AgentWrapper.teamEnvironment(env: env, shimDirectory: shimDirectory) {
                setenv(key, value, 1)
            }
        }
        // The hooks report these, so that a session resumed after a restart keeps its options.
        if let data = try? JSONSerialization.data(withJSONObject: args), let json = String(data: data, encoding: .utf8) {
            setenv(AgentResume.launchArgsEnvVar, json, 1)
        }
        let finalArgs = [real] + AgentWrapper.arguments(args: args, env: env, cliPath: cliPath)
        var cArgs: [UnsafeMutablePointer<CChar>?] = finalArgs.map { strdup($0) }
        cArgs.append(nil)
        execv(real, &cArgs)
        fputs("vmux: could not start \(real): \(String(cString: strerror(errno)))\n", stderr)
        exit(126)
    }

    private static func openConnection(socketPath: String, timeout: TimeInterval? = nil) throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }

        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        if let timeout {
            let whole = Int(timeout)
            var tv = timeval(tv_sec: whole, tv_usec: Int32((timeout - TimeInterval(whole)) * 1_000_000))
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        }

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
            let err = errno
            close(fd)
            throw POSIXError(POSIXErrorCode(rawValue: err) ?? .ECONNREFUSED)
        }
        return fd
    }

    private static func sendRequest(_ request: VmuxRequest, socketPath: String, timeout: TimeInterval? = nil) throws -> VmuxResponse {
        let fd = try openConnection(socketPath: socketPath, timeout: timeout)
        defer { close(fd) }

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
          vmux ssh <user@host> [--command <cmd>] [--transport ssh|mosh] [--forward <port>]
          vmux ssh-forward <port> [--workspace <ref>]
          vmux local-tmux [<session-name>]
          vmux new-surface [--type terminal|browser] [--pane <pane:N>] [--url <url>]
          vmux close-surface [<surface:N>] [--workspace <ref>]
          vmux split [right|down] [--type terminal|browser] [--url <url>] [--command <cmd>]
          vmux dock [left|right|top|bottom|center] [--surface <surface:N>] [--target-pane <pane:N>] [--target-workspace <ws>]
          vmux send <text> [--surface <surface:N>] [--newline false]
          vmux send-key <enter|ctrl-c|esc|tab|up|down> [--surface <surface:N>]
          vmux read-screen [--lines 120 | --visible] [--surface <surface:N>]
          vmux notify [--title <title>] [--body <body>]
          vmux clear-notifications
          vmux reopen-closed
          vmux diff [<path>] [--workspace <ref>]
          vmux restore-session --export <path> | --from <path>
          vmux report-tokens --tokens <int> [--context <pct>] [--model <str>]
          vmux browser open <url>
          vmux browser snapshot
          vmux browser click <@ref|selector>
          vmux browser fill <@ref|selector> <value>
          vmux browser console [--clear]
          vmux browser network [--clear]
          vmux browser screenshot [<path>]
          vmux browser back | forward | reload | url | eval <javascript>
          vmux spawn-agent <role> [--direction right|down|tab|workspace] [--command <cmd>]
          vmux agents
          vmux checkpoint [list|create|changed <id>|restore <id>]
                                            Copies of the project's files, saved around each agent turn;
                                            restore puts them back (the current state is saved first)
          vmux setup                        Run the project's setup and run commands (vmux.json) in a new tab
          vmux inspector <changes|files|notes|agents|hide>   Show a tab of the right sidebar
          vmux review add --file <path> [--line N] --comment <text>
          vmux review [list|send|clear|ci]  Comments on a diff, sent to the agent as one message;
                                            ci asks the agent to fix failing pull request checks
          vmux search <text> [--jump]       Find text in every terminal's recent output
          vmux theme [name]                 Show or switch the theme (e.g. vmux theme Daylight)
          vmux agent-status                 Every agent in every window, waiting ones first
          vmux next-agent                   Jump to the next agent waiting for input
          vmux msg send --to <role> <body> [--deliver true]
          vmux msg inbox [--to <role>]
          vmux events
          vmux drop <file>... [--surface <surface:N>]
                                            Hand files to a pane as if dragged in (Claude attaches images)
          vmux merge-workspace <workspace> --into <workspace> [--pane pane:N]
                                            Move every tab of a workspace into another one
          vmux dock --surface <surface:N> --target-workspace new
                                            Give a tab a workspace of its own
          vmux events clear                 Empty the event list (also the Clear button in the Agents tab)
          vmux browser wait --selector <css|@ref> | --gone <css> | --text <t> | --url-contains <s> | --load [--timeout ms]
          vmux browser text|html [target] | title | press <key> | select <target> <value>
          vmux browser check|uncheck|hover|scroll <target> | dialog accept|dismiss|status [--text t]
          vmux browser open <url> --profile <name>
          vmux events --follow [--names agent,surface] [--after-seq N]
          vmux capabilities | shortcuts
          vmux windows | new-window [--cwd dir] | focus-window <window:N> | close-window [window:N]
          vmux move-to-window <window:N|new> [--workspace ref]
          vmux find <text> [--previous] | find --close
          vmux move-workspace <position|first|last|up|down> [--workspace ref]
          vmux group <name> | --clear [--workspace ref]
          vmux set-status <key> <value> | clear-status [key]
          vmux set-progress <0..1> [--label text] | clear-progress
          vmux log <message> [--level info|warn|error]
          vmux fork [--worktree] [--name <name>]
          vmux hooks setup
          vmux agent-teams [<agent-cmd...>]
          vmux completion zsh|bash|fish
        """)
    }

    private static func runAgentTeamsExec(_ args: [String]) {
        let cliDir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        let shimDir1 = cliDir.deletingLastPathComponent().appendingPathComponent("agent-shims").path
        let shimDir2 = "/Applications/Vmux.app/Contents/Resources/agent-shims"
        let shimDir = FileManager.default.fileExists(atPath: shimDir1) ? shimDir1 : shimDir2
        let existingPath = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
        setenv("PATH", "\(shimDir):\(existingPath)", 1)
        setenv("TMUX", "\(VmuxDefaults.socketPath),\(getpid()),0", 1)
        let surfNum = ProcessInfo.processInfo.environment[VmuxDefaults.surfaceNumEnvVar] ?? "1"
        setenv("TMUX_PANE", "%\(surfNum)", 1)
        setenv("CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS", "1", 0)
        var cmdArgs = args
        if cmdArgs.isEmpty {
            let pathDirs = existingPath.split(separator: ":").map(String.init)
            let hasAgy = pathDirs.contains { FileManager.default.isExecutableFile(atPath: $0 + "/agy") }
            cmdArgs = [hasAgy ? "agy" : "claude"]
        }
        let cArgs: [UnsafeMutablePointer<CChar>?] = cmdArgs.map { strdup($0) } + [nil]
        execvp(cmdArgs[0], cArgs)
        perror("vmux agent-teams exec failed")
        exit(1)
    }

    private static func runTmuxCompatShim(_ args: [String]) {
        // Debug aid: VMUX_TMUX_SHIM_LOG=<file> records every tmux command an agent sends.
        if let logPath = ProcessInfo.processInfo.environment["VMUX_TMUX_SHIM_LOG"], !logPath.isEmpty,
           let handle = FileHandle(forWritingAtPath: logPath) ?? {
               FileManager.default.createFile(atPath: logPath, contents: nil)
               return FileHandle(forWritingAtPath: logPath)
           }() {
            handle.seekToEndOfFile()
            handle.write(Data(("tmux " + args.joined(separator: " ") + "\n").utf8))
            try? handle.close()
        }
        // Strip leading global tmux options (-S <sock>, -L <name>, -f <cfg>, -V, -u, etc.)
        var idx = 0
        var socketOverride: String? = nil
        let globalValueOpts: Set<String> = ["-S", "-L", "-f", "-c"]
        let globalBoolOpts: Set<String> = ["-u", "-2", "-8", "-C", "-l", "-N"]
        while idx < args.count {
            let tok = args[idx]
            if tok == "-V" || tok == "-v" {
                print("tmux 3.4")
                exit(0)
            }
            if globalValueOpts.contains(tok), idx + 1 < args.count {
                if tok == "-S" {
                    let cand = args[idx + 1]
                    if cand.hasPrefix("/") && FileManager.default.fileExists(atPath: cand) {
                        socketOverride = cand
                    }
                }
                idx += 2
                continue
            }
            if globalBoolOpts.contains(tok) {
                idx += 1
                continue
            }
            if tok.hasPrefix("-") {
                idx += 1
                continue
            }
            break
        }

        guard idx < args.count else { exit(0) }
        let sub = args[idx]
        let rest = Array(args.dropFirst(idx + 1))
        let targetSocket = socketOverride ?? VmuxDefaults.clientSocketPath
        var params = defaultEnvParams()

        let tmuxArgs = TmuxArguments.parse(rest, subcommand: sub)
        let parsed = (opts: tmuxArgs.options, bools: tmuxArgs.flags, pos: tmuxArgs.positionals)
        // A window or session that no longer exists falls back to the focused pane, which
        // agent tooling built on tmux expects. A named pane never does.
        if TmuxArguments.mayFallBackToFocused(subcommand: sub, target: parsed.opts["-t"]) {
            params[ExplicitReferenceCheck.lenientKey] = "true"
        }
        var targetWasWindow = false
        if let target = parsed.opts["-t"], !target.isEmpty {
            if target.hasPrefix("%") {
                params["surface"] = "surface:" + target.dropFirst()
                params.removeValue(forKey: "surface_id")
                params.removeValue(forKey: "pane_id")
                params.removeValue(forKey: "pane")
                params.removeValue(forKey: "workspace_id")
                params.removeValue(forKey: "workspace")
            } else if target.hasPrefix("@") {
                params["workspace"] = "workspace:" + target.dropFirst()
                params.removeValue(forKey: "workspace_id")
                params.removeValue(forKey: "pane_id")
                params.removeValue(forKey: "pane")
                params.removeValue(forKey: "surface_id")
                params.removeValue(forKey: "surface")
                targetWasWindow = true
            } else {
                let sessionPart = String(target.split(separator: ":", maxSplits: 1).first ?? Substring(target))
                if !sessionPart.isEmpty && sessionPart != "vmux" && sessionPart != "current" {
                    params["workspace"] = sessionPart
                }
                params.removeValue(forKey: "workspace_id")
                params.removeValue(forKey: "pane_id")
                params.removeValue(forKey: "pane")
                params.removeValue(forKey: "surface_id")
                params.removeValue(forKey: "surface")
            }
        } else if params["surface_id"] == nil,
                  let tmuxPane = ProcessInfo.processInfo.environment["TMUX_PANE"],
                  tmuxPane.hasPrefix("%") {
            params["surface"] = "surface:" + tmuxPane.dropFirst()
        }

        func formatTmux(_ template: String, info: [String: JSONValue]?, paneOverride: String? = nil) -> String {
            let paneVal = paneOverride ?? info?["pane_id"]?.stringValue ?? "%1"
            let winVal = info?["window_id"]?.stringValue ?? "@1"
            let winNameVal = info?["window_name"]?.stringValue ?? "vmux"
            let sessVal = info?["session_name"]?.stringValue ?? "vmux"
            return template
                .replacingOccurrences(of: "#{pane_id}", with: paneVal)
                .replacingOccurrences(of: "#{window_id}", with: winVal)
                .replacingOccurrences(of: "#{window_name}", with: winNameVal)
                .replacingOccurrences(of: "#{session_name}", with: sessVal)
        }

        switch sub {
        case "show-options", "show", "show-window-options", "showw":
            // Asked for one option's value (-v): answer the ones agents check. Panes here do
            // report focus changes, so say so; anything else is unset, as in stock tmux.
            let name = rest.last ?? ""
            let known = ["focus-events": "on", "allow-passthrough": "on", "prefix": "C-b", "default-shell": ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"]
            if let value = known[name] {
                print(rest.contains(where: { $0.hasPrefix("-") && $0.contains("v") }) ? value : "\(name) \(value)")
            }
            return

        case "display-message", "display":
            if let resp = try? sendRequest(VmuxRequest(command: "tmux_info", params: params), socketPath: targetSocket),
               resp.ok {
                let tmpl = parsed.opts["-F"] ?? parsed.pos.first ?? "#{pane_id}"
                print(formatTmux(tmpl, info: resp.data?.objectValue))
                exit(0)
            }
            let fallbackNum = ProcessInfo.processInfo.environment[VmuxDefaults.surfaceNumEnvVar] ?? "1"
            let tmpl = parsed.opts["-F"] ?? parsed.pos.first ?? "#{pane_id}"
            print(formatTmux(tmpl, info: nil, paneOverride: "%\(fallbackNum)"))
            exit(0)

        case "list-panes", "listp":
            if targetWasWindow {
                params["strict"] = "true"
            }
            if let resp = try? sendRequest(VmuxRequest(command: "tmux_list_panes", params: params), socketPath: targetSocket),
               resp.ok,
               let dict = resp.data?.objectValue,
               case .array(let items)? = dict["panes"] {
                let tmpl = parsed.opts["-F"] ?? "#{pane_id}"
                for item in items {
                    if let pid = item.stringValue {
                        print(formatTmux(tmpl, info: dict, paneOverride: pid))
                    }
                }
                exit(0)
            }
            exit(1)

        case "list-windows", "lsw":
            if let resp = try? sendRequest(VmuxRequest(command: "tmux_info", params: params), socketPath: targetSocket),
               resp.ok {
                let tmpl = parsed.opts["-F"] ?? "#{window_name}"
                print(formatTmux(tmpl, info: resp.data?.objectValue))
                exit(0)
            }
            print("swarm-view")
            exit(0)

        case "has-session", "has":
            params["session"] = parsed.opts["-t"] ?? ""
            if let resp = try? sendRequest(VmuxRequest(command: "tmux_has_session", params: params), socketPath: targetSocket),
               resp.ok {
                exit(0)
            }
            exit(1)

        case "new-session", "new":
            if let name = parsed.opts["-s"], !name.isEmpty {
                params["name"] = name
            }
            if let cwd = parsed.opts["-c"], !cwd.isEmpty {
                params["cwd"] = cwd
            }
            if !parsed.pos.isEmpty {
                let joined = parsed.pos.joined(separator: " ")
                params["command"] = (joined == "cat") ? "__vmux_tmux_hold__" : joined
            }
            if let resp = try? sendRequest(VmuxRequest(command: "new_workspace", params: params), socketPath: targetSocket),
               resp.ok,
               let dict = resp.data?.objectValue {
                let sid = dict["surface_id"]?.stringValue ?? ""
                let wsRef = dict["workspace_ref"]?.stringValue ?? "workspace:1"
                let wsNum = wsRef.replacingOccurrences(of: "workspace:", with: "")
                var paneStr = "%1"
                if !sid.isEmpty,
                   let infoResp = try? sendRequest(VmuxRequest(command: "tmux_info", params: ["surface_id": sid]), socketPath: targetSocket),
                   let p = infoResp.data?.objectValue?["pane_id"]?.stringValue {
                    paneStr = p
                }
                if parsed.bools.contains("-P") {
                    let tmpl = parsed.opts["-F"] ?? "#{pane_id}"
                    let out = tmpl
                        .replacingOccurrences(of: "#{pane_id}", with: paneStr)
                        .replacingOccurrences(of: "#{window_id}", with: "@\(wsNum)")
                        .replacingOccurrences(of: "#{window_name}", with: parsed.opts["-n"] ?? "swarm-view")
                        .replacingOccurrences(of: "#{session_name}", with: parsed.opts["-s"] ?? "claude-swarm")
                    print(out)
                }
                exit(0)
            }
            exit(1)

        case "split-window", "splitw":
            params["direction"] = parsed.bools.contains("-v") ? "down" : "right"
            // An agent opening a pane for a teammate: say which pane the agent itself is in,
            // so the app can tidy the teammate's pane away when the work is done.
            if let lead = ProcessInfo.processInfo.environment[VmuxDefaults.surfaceEnvVar] { params["spawned_by"] = lead }
            if parsed.bools.contains("-d") {
                params["select"] = "false"
            }
            if let cwd = parsed.opts["-c"], !cwd.isEmpty {
                params["cwd"] = cwd
            }
            if !parsed.pos.isEmpty {
                let joined = parsed.pos.joined(separator: " ")
                params["command"] = (joined == "cat") ? "__vmux_tmux_hold__" : joined
            }
            if let resp = try? sendRequest(VmuxRequest(command: "split", params: params), socketPath: targetSocket),
               resp.ok,
               let dict = resp.data?.objectValue,
               let ref = dict["surface_ref"]?.stringValue {
                let num = ref.replacingOccurrences(of: "surface:", with: "")
                if parsed.bools.contains("-P") {
                    let tmpl = parsed.opts["-F"] ?? "#{pane_id}"
                    print(tmpl.replacingOccurrences(of: "#{pane_id}", with: "%\(num)"))
                }
                exit(0)
            }
            fputs("vmux tmux shim split-window failed\n", stderr)
            exit(1)

        case "respawn-pane", "respawnp":
            guard !parsed.pos.isEmpty else { exit(0) }
            params["command"] = parsed.pos.joined(separator: " ")
            if let cwd = parsed.opts["-c"], !cwd.isEmpty {
                params["cwd"] = cwd
            }
            var forwardEnv: [String: String] = [:]
            for (k, v) in ProcessInfo.processInfo.environment {
                if k.hasPrefix("CLAUDE_") || k.hasPrefix("ANTHROPIC_") || k.hasPrefix("VMUX_") {
                    forwardEnv[k] = v
                }
            }
            if !forwardEnv.isEmpty,
               let data = try? JSONSerialization.data(withJSONObject: forwardEnv),
               let jsonStr = String(data: data, encoding: .utf8) {
                params["env_json"] = jsonStr
            }
            if let resp = try? sendRequest(VmuxRequest(command: "tmux_respawn_pane", params: params), socketPath: targetSocket),
               resp.ok {
                exit(0)
            }
            fputs("vmux tmux shim respawn-pane failed\n", stderr)
            exit(1)

        case "select-pane", "selectp":
            if let title = parsed.opts["-T"], !title.isEmpty {
                params["title"] = title
            } else {
                params["focus"] = "true"
            }
            _ = try? sendRequest(VmuxRequest(command: "tmux_select_pane", params: params), socketPath: targetSocket)
            exit(0)

        case "new-window", "neww":
            params["type"] = "terminal"
            if let cwd = parsed.opts["-c"], !cwd.isEmpty {
                params["cwd"] = cwd
            }
            if !parsed.pos.isEmpty {
                let joined = parsed.pos.joined(separator: " ")
                params["command"] = (joined == "cat") ? "__vmux_tmux_hold__" : joined
            }
            if let resp = try? sendRequest(VmuxRequest(command: "new_surface", params: params), socketPath: targetSocket),
               resp.ok,
               let ref = resp.data?.objectValue?["surface_ref"]?.stringValue {
                let num = ref.replacingOccurrences(of: "surface:", with: "")
                if parsed.bools.contains("-P") {
                    let tmpl = parsed.opts["-F"] ?? "#{pane_id}"
                    print(tmpl.replacingOccurrences(of: "#{pane_id}", with: "%\(num)"))
                }
                exit(0)
            }
            exit(1)

        case "send-keys", "send":
            var tokens = parsed.pos
            var pressEnter = false
            let literal = parsed.bools.contains("-l")
            if !literal, tokens.last == "Enter" || tokens.last == "C-m" {
                pressEnter = true
                tokens.removeLast()
            }
            if !literal, tokens == ["C-c"] {
                params["key"] = "ctrl-c"
                _ = try? sendRequest(VmuxRequest(command: "send_key", params: params), socketPath: targetSocket)
                exit(0)
            }
            params["text"] = tokens.joined(separator: " ")
            params["newline"] = pressEnter ? "true" : "false"
            _ = try? sendRequest(VmuxRequest(command: "send", params: params), socketPath: targetSocket)
            exit(0)

        case "capture-pane", "capturep":
            if let resp = try? sendRequest(VmuxRequest(command: "read_screen", params: params), socketPath: targetSocket),
               let txt = resp.data?.objectValue?["text"]?.stringValue {
                print(txt)
                exit(0)
            }
            exit(1)

        case "kill-pane", "killp":
            _ = try? sendRequest(VmuxRequest(command: "close_surface", params: params), socketPath: targetSocket)
            exit(0)

        case "select-layout", "selectl":
            _ = try? sendRequest(VmuxRequest(command: "tmux_equalize", params: params), socketPath: targetSocket)
            exit(0)

        case "resize-pane", "resizep", "set-option", "set", "set-window-option", "setw", "switch-client", "attach-session", "attach":
            exit(0)

        default:
            exit(0)
        }
    }

    private static func printCompletion(shell: String) {
        let cmds = "ping status current-workspace list-workspaces new-workspace select-workspace rename-workspace close-workspace ssh ssh-forward local-tmux fork new-surface close-surface split dock send send-key read-screen notify clear-notifications reopen-closed diff restore-session spawn-agent agent-teams msg events hooks report-tokens screenshot browser completion"
        switch shell.lowercased() {
        case "bash":
            print("""
            _vmux_complete() {
                local cur="${COMP_WORDS[COMP_CWORD]}"
                COMPREPLY=( $(compgen -W "\(cmds)" -- "$cur") )
            }
            complete -F _vmux_complete vmux
            """)
        case "fish":
            for c in cmds.split(separator: " ") {
                print("complete -c vmux -f -a '\(c)'")
            }
        default:
            print("""
            #compdef vmux
            _vmux() {
                local -a commands
                commands=(
                    'status:Show active workspace and token usage'
                    'list-workspaces:List all workspaces and panes'
                    'new-workspace:Create a new workspace'
                    'new-surface:Add a terminal or browser tab'
                    'close-surface:Close a tab or pane'
                    'split:Split focused pane right or down'
                    'dock:Move surface to left/right/top/bottom/center'
                    'send:Send text to a terminal'
                    'send-key:Send special key'
                    'read-screen:Read terminal output buffer'
                    'notify:Send notification and ring pane'
                    'diff:Show changed files and git diff'
                    'reopen-closed:Reopen last closed tab or workspace'
                    'restore-session:Export or import saved workspaces'
                    'fork:Clone workspace or create git worktree fork'
                    'spawn-agent:Launch subagent in a split pane'
                    'agent-teams:Run agent in subagent shim mode'
                    'msg:Send or inspect inter-agent bus messages'
                    'events:Show workspace and agent activity events'
                    'hooks:Install or check vmux subagent skill hooks'
                    'browser:Control built-in browser automation'
                    'ssh:Connect to remote SSH or Mosh workspace'
                    'ssh-forward:Forward a remote port over SSH tunnel'
                    'local-tmux:Open immortal local-tmux terminal tab'
                    'completion:Generate shell completions'
                )
                _describe 'vmux command' commands
            }
            if ! (( $+functions[compdef] )); then
                autoload -Uz compinit && compinit -C -u 2>/dev/null
            fi
            (( $+functions[compdef] )) && compdef _vmux vmux
            """)
        }
    }
}
