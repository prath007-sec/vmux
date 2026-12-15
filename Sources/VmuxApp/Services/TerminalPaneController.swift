import AppKit
import Darwin
import Foundation
import SwiftTerm
import VmuxProtocol

final class OutputRingBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    private var pendingLine: String = ""
    private var pendingCR: Bool = false
    private let maxLines = 500

    private static let ansiRegex = try? NSRegularExpression(
        pattern: "\u{001B}(?:\\[[0-?]*[ -/]*[@-~]|\\][^\u{0007}\u{001B}]*(?:\u{0007}|\u{001B}\\\\)|[@-Z\\\\-_])",
        options: []
    )

    func append(slice: ArraySlice<UInt8>) {
        guard let raw = String(bytes: slice, encoding: .utf8), !raw.isEmpty else { return }
        let stripped = Self.stripANSI(raw)
        guard !stripped.isEmpty else { return }

        lock.lock()
        defer { lock.unlock() }

        for scalar in stripped.unicodeScalars {
            switch scalar {
            case "\n":
                pendingCR = false
                lines.append(pendingLine)
                pendingLine = ""
                if lines.count > maxLines {
                    lines.removeFirst(lines.count - maxLines)
                }
            case "\r":
                pendingCR = true
            case "\u{8}":
                // Backspace: the shell is redrawing what was typed, so drop the character
                // it is about to write again.
                if !pendingLine.isEmpty { pendingLine.unicodeScalars.removeLast() }
            default:
                if pendingCR {
                    pendingCR = false
                    pendingLine = ""
                }
                if scalar.value >= 32 || scalar == "\t" {
                    pendingLine.unicodeScalars.append(scalar)
                }
            }
        }
    }

    func recentOutput(maxLines requested: Int) -> String {
        lock.lock()
        defer { lock.unlock() }
        var copy = lines
        if !pendingLine.isEmpty {
            copy.append(pendingLine)
        }
        return copy.suffix(requested).joined(separator: "\n")
    }

    func latestNonEmptyLine() -> String {
        lock.lock()
        defer { lock.unlock() }
        let pending = pendingLine.trimmingCharacters(in: .whitespacesAndNewlines)
        if !pending.isEmpty { return pending }
        for line in lines.reversed() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return ""
    }

    private static func stripANSI(_ input: String) -> String {
        guard let regex = ansiRegex else { return input }
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        return regex.stringByReplacingMatches(in: input, options: [], range: range, withTemplate: "")
    }
}

@MainActor
/// The SwiftTerm terminal engine.
final class TerminalPaneController: NSObject, TerminalEngine, TerminalViewDelegate, LocalProcessDelegate {
    let surfaceID: UUID
    let surfaceShortNumber: Int
    /// Shortest command, in seconds, that raises a "finished" notification in new panes.
    static var notifyMinSeconds: Int?
    var paneID: UUID
    var workspaceID: UUID
    let terminalView: VmuxTerminalView

    var onTitleChange: ((String) -> Void)?
    var onDirectoryChange: ((String) -> Void)?
    var onNotification: ((String, String, String) -> Void)?
    var onProcessExit: ((Int32?) -> Void)?
    var onFocusRequest: (() -> Void)?
    var onFilesDropped: (([URL]) -> Void)?
    /// Whether the program in the pane wants pastes bracketed.
    private var pasteTracker = BracketedPasteTracker()

    private var process: LocalProcess!
    private var currentCWD: String
    private let outputBuffer = OutputRingBuffer()
    private var oscObservation: TerminalOscObservation?
    private var hasStarted = false
    private var currentCols: UInt16 = 80
    private var currentRows: UInt16 = 24

    private var fontFamilyName: String?
    /// Environment the store adds to every shell started in this pane.
    private let extraEnvironment: [String: String]

    init(
        surfaceID: UUID,
        surfaceShortNumber: Int = 1,
        paneID: UUID,
        workspaceID: UUID,
        initialCWD: String,
        ghosttyConfig: GhosttyUserConfig,
        customCommand: String? = nil,
        restoredScrollback: String? = nil,
        extraEnvironment: [String: String] = [:]
    ) {
        self.extraEnvironment = extraEnvironment
        self.surfaceID = surfaceID
        self.surfaceShortNumber = surfaceShortNumber
        self.paneID = paneID
        self.workspaceID = workspaceID
        self.currentCWD = initialCWD
        self.fontFamilyName = ghosttyConfig.fontFamily
        self.terminalView = VmuxTerminalView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        terminalView.acceptDrops()
        super.init()

        self.process = LocalProcess(delegate: self)
        configureAppearance(ghosttyConfig)
        terminalView.terminalDelegate = self
        terminalView.onMouseFocus = { [weak self] in
            self?.onFocusRequest?()
        }

        registerOSCHandlers()
        if let snapshot = restoredScrollback?.trimmingCharacters(in: .whitespacesAndNewlines), !snapshot.isEmpty {
            replayScrollbackSnapshot(snapshot)
        }
        startShell(cwd: initialCWD, customCommand: customCommand)
    }

    private func replayScrollbackSnapshot(_ snapshot: String) {
        let recentLines = snapshot
            .split(separator: "\n", omittingEmptySubsequences: false)
            .suffix(150)
            .map(String.init)
        guard !recentLines.isEmpty else { return }

        outputBuffer.append(slice: Array((recentLines.joined(separator: "\n") + "\n").utf8)[...])
        let dimmed = "\u{001B}[2m"
            + recentLines.joined(separator: "\r\n")
            + "\r\n─── Restored previous session ───\u{001B}[0m\r\n"
        let bytes = Array(dimmed.utf8)
        terminalView.feed(byteArray: bytes[...])
    }

    var shellPID: pid_t? {
        let pid = process.shellPid
        return pid > 0 ? pid : nil
    }

    private func configureAppearance(_ config: GhosttyUserConfig) {
        if let family = config.fontFamily, let customFont = NSFont(name: family, size: config.fontSize) {
            terminalView.font = customFont
        } else if let menlo = NSFont(name: "Menlo-Regular", size: config.fontSize) {
            terminalView.font = menlo
        } else {
            terminalView.font = NSFont.monospacedSystemFont(ofSize: config.fontSize, weight: .regular)
        }

        terminalView.translucentCellBackgrounds = true
        applyColors(VmuxTheme.palette)
        terminalView.setCursorStyle(.steadyBlock)
    }

    func applyColors(_ palette: ThemePalette) {
        terminalView.appearance = NSAppearance(named: palette.isDark ? .darkAqua : .aqua)
        // The 16 ANSI colours go in first: installing them resets the foreground and background.
        terminalView.installColors(palette.ansi.map(hexColor))
        terminalView.nativeBackgroundColor = NSColor.fromHex(palette.canvas).withAlphaComponent(0.999)
        terminalView.nativeForegroundColor = NSColor.fromHex(palette.foreground)
        terminalView.caretColor = NSColor.fromHex(palette.foreground).withAlphaComponent(0.9)
        terminalView.selectedTextBackgroundColor = NSColor.fromHex(palette.accent).withAlphaComponent(palette.isDark ? 0.35 : 0.22)
        terminalView.updateColorScheme(palette.isDark ? .dark : .light, notify: true)
        terminalView.needsDisplay = true
    }

    private func hexColor(_ hex: UInt32) -> SwiftTerm.Color {
        let r = UInt16((hex >> 16) & 0xFF) * 257
        let g = UInt16((hex >> 8) & 0xFF) * 257
        let b = UInt16(hex & 0xFF) * 257
        return SwiftTerm.Color(red: r, green: g, blue: b)
    }

    private func registerOSCHandlers() {
        oscObservation = terminalView.observeOscEvents(codes: [9, 99, 777]) { [weak self] event in
            guard let payload = String(bytes: event.payload, encoding: .utf8), !payload.isEmpty else { return }
            if event.code == 99, payload.hasPrefix("vmux-cmd;") {
                let parts = payload.split(separator: ";", maxSplits: 3, omittingEmptySubsequences: false)
                let exitCode = parts.count > 1 ? (Int(parts[1]) ?? 0) : 0
                let elapsed = parts.count > 2 ? (Int(parts[2]) ?? 0) : 0
                let cmd = parts.count > 3 ? String(parts[3]) : ""
                let title = exitCode == 0
                    ? "Command Finished (\(elapsed)s)"
                    : "Command Failed (exit \(exitCode) · \(elapsed)s)"
                let body = cmd.isEmpty ? "Completed in \(elapsed)s" : cmd
                Task { @MainActor [weak self] in
                    self?.onNotification?(title, body, "shell-hook")
                }
                return
            }

            guard let parsed = OSCNotification.parse(code: event.code, payload: payload) else { return }
            Task { @MainActor [weak self] in
                self?.onNotification?(parsed.title ?? "Notification", parsed.body, "osc\(event.code)")
            }
        }
    }

    private func buildEnvironment(includeTmuxShim: Bool = false, extraEnv: [String: String] = [:]) -> [String] {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        var envDict = ProcessInfo.processInfo.environment
        // Strip transient agent-harness metadata and local proxy vars so child shells stay clean
        envDict.removeValue(forKey: "ANTIGRAVITY_SOURCE_METADATA")
        let proxyKeys = ["HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "http_proxy", "https_proxy", "all_proxy"]
        for key in proxyKeys {
            if let val = envDict[key], val.contains("127.0.0.1:") {
                envDict.removeValue(forKey: key)
            }
        }
        let certKeys = [
            "AWS_CA_BUNDLE", "CURL_CA_BUNDLE", "GIT_SSL_CAINFO",
            "GRPC_DEFAULT_SSL_ROOTS_FILE_PATH", "NODE_EXTRA_CA_CERTS",
            "PIP_CERT", "REQUESTS_CA_BUNDLE", "SSL_CERT_FILE", "npm_config_cafile"
        ]
        for key in certKeys {
            if let val = envDict[key], val.contains("/proxy_cert_") {
                envDict.removeValue(forKey: key)
            }
        }

        for (key, value) in extraEnvironment { envDict[key] = value }
        envDict["TERM"] = "xterm-256color"
        envDict["COLORTERM"] = "truecolor"
        envDict["TERM_PROGRAM"] = "vmux"
        envDict[VmuxDefaults.socketEnvVar] = VmuxDefaults.socketPath
        envDict[VmuxDefaults.workspaceEnvVar] = workspaceID.uuidString
        envDict[VmuxDefaults.paneEnvVar] = paneID.uuidString
        envDict[VmuxDefaults.surfaceEnvVar] = surfaceID.uuidString
        envDict[VmuxDefaults.surfaceNumEnvVar] = "\(surfaceShortNumber)"

        if URL(fileURLWithPath: shell).lastPathComponent == "zsh",
           let shimDir = Self.ensureZshIntegrationDirectory() {
            envDict["VMUX_USER_ZDOTDIR"] = envDict["ZDOTDIR"] ?? ""
            envDict["ZDOTDIR"] = shimDir.path
        }

        if URL(fileURLWithPath: shell).lastPathComponent == "fish",
           let dataDir = Self.ensureFishIntegrationDataDirectory() {
            envDict["XDG_DATA_DIRS"] = Self.fishDataDirs(adding: dataDir.path, existing: envDict["XDG_DATA_DIRS"])
        }

        let existingPath = envDict["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        let resBinDir = (Bundle.main.resourceURL?.appendingPathComponent("bin").path) ?? ""
        let macosDir = (Bundle.main.executableURL?.deletingLastPathComponent().path) ?? ""
        let agentShimsDir1 = (Bundle.main.resourceURL?.appendingPathComponent("agent-shims").path) ?? ""
        let agentShimsDir = FileManager.default.fileExists(atPath: agentShimsDir1) ? agentShimsDir1 : "/Applications/Vmux.app/Contents/Resources/agent-shims"
        let homeDir = NSHomeDirectory()
        // Lets the shell's agent wrapper find the shim of the app that started it,
        // whether that is the installed copy or a development build.
        envDict["VMUX_AGENT_SHIMS_DIR"] = agentShimsDir
        if envDict["VMUX_NOTIFY_MIN_SECONDS"] == nil, let seconds = Self.notifyMinSeconds {
            envDict["VMUX_NOTIFY_MIN_SECONDS"] = "\(seconds)"
        }
        if !resBinDir.isEmpty {
            // Hooks call the CLI by absolute path, so they work whatever PATH the agent has.
            envDict["VMUX_CLI_PATH"] = resBinDir + "/vmux"
        }
        var extraPaths = [
            resBinDir,
            macosDir,
            "/opt/homebrew/bin",
            "/usr/local/bin",
            homeDir + "/.local/bin",
            homeDir + "/.claude/local",
            homeDir + "/.gemini/bin"
        ].filter { !$0.isEmpty }
        if includeTmuxShim {
            extraPaths.insert(agentShimsDir, at: 0)
            envDict["TMUX"] = "\(VmuxDefaults.socketPath),\(getpid()),0"
            envDict["TMUX_PANE"] = "%\(surfaceShortNumber)"
            envDict["CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS"] = "1"
            // Seeing TMUX, Claude assumes tmux's limits and drops to 256 colours. This is not
            // tmux: the pane draws full colour.
            envDict["CLAUDE_CODE_TMUX_TRUECOLOR"] = "1"
        }
        envDict["PATH"] = (extraPaths + [existingPath]).joined(separator: ":")

        for (k, v) in extraEnv {
            envDict[k] = v
        }
        return envDict.map { "\($0.key)=\($0.value)" }
    }

    private func startShell(cwd: String, customCommand: String?) {
        guard !hasStarted else { return }
        hasStarted = true

        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        var shellName = "-" + URL(fileURLWithPath: shell).lastPathComponent
        var shellArgs = ["-l"]
        // bash ignores an rcfile when it is a login shell, so it is started plain and the
        // rcfile does the login steps itself.
        if shellName == "-bash", let rc = Self.ensureBashIntegrationFile() {
            shellName = "bash"
            shellArgs = ["--rcfile", rc.path, "-i"]
        }
        let envArray = buildEnvironment(includeTmuxShim: false)
        let safeCWD = FileManager.default.fileExists(atPath: cwd) ? cwd : NSHomeDirectory()
        self.currentCWD = safeCWD

        process.startProcess(
            executable: shell,
            args: shellArgs,
            environment: envArray,
            execName: shellName,
            currentDirectory: safeCWD
        )

        if let cmd = customCommand, !cmd.isEmpty, cmd != "__vmux_tmux_hold__" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) { [weak self] in
                self?.sendText(cmd + "\n")
            }
        }
    }

    // MARK: - TerminalEngine

    var hostView: NSView { terminalView }

    var backgroundColor: NSColor {
        get { terminalView.nativeBackgroundColor }
        set { terminalView.nativeBackgroundColor = newValue }
    }

    func search(_ query: String, forward: Bool, restart: Bool) -> TerminalSearchResult {
        // Every match is highlighted, and the view scrolls to the one selected.
        terminalView.highlightsAllSearchMatches = true
        if restart {
            terminalView.clearSearch()
        }
        // A new search starts from the most recent output and works backwards.
        let found = (forward && !restart) ? terminalView.findNext(query) : terminalView.findPrevious(query)
        guard found else { return .none }
        let summary = terminalView.searchMatchSummary(query)
        return TerminalSearchResult(found: true, current: summary.index, total: summary.total)
    }

    func clearSearch() {
        terminalView.clearSearch()
    }

    func respawn(cwd: String? = nil, command: String, extraEnv: [String: String] = [:]) {
        let oldFD: Int32 = process.running ? process.childfd : -1
        let oldPID = shellPID
        SystemMonitor.reapProcessTree(shellPID: oldPID, childFD: oldFD)
        process.terminate()

        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let execName = URL(fileURLWithPath: shell).lastPathComponent
        let targetCWD = (cwd?.isEmpty == false && FileManager.default.fileExists(atPath: cwd!)) ? cwd! : currentCWD
        let safeCWD = FileManager.default.fileExists(atPath: targetCWD) ? targetCWD : NSHomeDirectory()
        self.currentCWD = safeCWD

        let clearBytes = Array("\u{001B}[2J\u{001B}[H".utf8)
        terminalView.feed(byteArray: clearBytes[...])

        let envArray = buildEnvironment(includeTmuxShim: true, extraEnv: extraEnv)
        let newProc = LocalProcess(delegate: self)
        self.process = newProc
        newProc.startProcess(
            executable: shell,
            args: ["-c", command],
            environment: envArray,
            execName: execName,
            currentDirectory: safeCWD
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.refreshSizeAndDisplay()
        }
    }

    func sendText(_ text: String) {
        let bytes = Array(text.utf8)
        process.send(data: bytes[...])
    }

    func pasteText(_ text: String) {
        let bytes = TerminalPaste.pasted(text, bracketedMode: pasteTracker.isOn)
        process.send(data: bytes[...])
    }

    func sendKey(_ key: String) {
        let seq: [UInt8]
        switch key.lowercased() {
        case "enter", "return": seq = [0x0D]
        case "esc", "escape": seq = [0x1B]
        case "tab": seq = [0x09]
        case "ctrl-c", "c-c": seq = [0x03]
        case "ctrl-d", "c-d": seq = [0x04]
        case "ctrl-z", "c-z": seq = [0x1A]
        case "ctrl-l", "c-l": seq = [0x0C]
        case "up": seq = [0x1B, 0x5B, 0x41]
        case "down": seq = [0x1B, 0x5B, 0x42]
        case "right": seq = [0x1B, 0x5B, 0x43]
        case "left": seq = [0x1B, 0x5B, 0x44]
        default:
            seq = Array(key.utf8)
        }
        process.send(data: seq[...])
    }

    func focus() {
        let targetWindow = terminalView.window ?? NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible })
        if let targetWindow, terminalView.window === targetWindow {
            targetWindow.makeFirstResponder(terminalView)
        }
        terminalView.needsDisplay = true
    }

    func setFontSize(_ size: CGFloat) {
        let clamped = min(max(size, 9), 30)
        if let family = fontFamilyName, let customFont = NSFont(name: family, size: clamped) {
            terminalView.font = customFont
        } else if let menlo = NSFont(name: "Menlo-Regular", size: clamped) {
            terminalView.font = menlo
        } else {
            terminalView.font = NSFont.monospacedSystemFont(ofSize: clamped, weight: .regular)
        }
        refreshSizeAndDisplay()
    }

    func clearScrollback() {
        let seq = Array("\u{001B}[3J\u{001B}[H\u{001B}[2J".utf8)
        terminalView.feed(byteArray: seq[...])
        sendText("clear\n")
    }

    func refreshSizeAndDisplay() {
        terminalView.needsLayout = true
        terminalView.setNeedsDisplay(terminalView.bounds)
        if process.running, currentCols > 0, currentRows > 0 {
            var ws = winsize(ws_row: currentRows, ws_col: currentCols, ws_xpixel: 0, ws_ypixel: 0)
            _ = ioctl(process.childfd, TIOCSWINSZ, &ws)
        }
    }

    func readScreenText(maxLines: Int = 200) -> String {
        outputBuffer.recentOutput(maxLines: maxLines)
    }

    func latestNonEmptyLine() -> String {
        outputBuffer.latestNonEmptyLine()
    }

    func visibleText() -> String {
        var rows = terminalView.terminalStateSnapshot().visibleRows.map { row -> String in
            var text = row.text
            while text.last == " " || text.last == "\0" { text.removeLast() }
            return text
        }
        while let last = rows.last, last.isEmpty { rows.removeLast() }
        return rows.joined(separator: "\n")
    }

    func terminate() {
        oscObservation = nil
        let activeFD: Int32 = process.running ? process.childfd : -1
        SystemMonitor.reapProcessTree(shellPID: shellPID, childFD: activeFD)
        process.terminate()
    }

    /// The startup files placed in the stand-in ZDOTDIR. Each one runs the user's own file of
    /// the same name; `.zshrc` then adds the reporting hooks and the agent wrapper.
    static var zshIntegrationFiles: [(name: String, body: String)] {
        [
            (".zshenv", """
            [[ -f "${VMUX_USER_ZDOTDIR:-$HOME}/.zshenv" ]] && source "${VMUX_USER_ZDOTDIR:-$HOME}/.zshenv"
            """),
            (".zprofile", """
            [[ -f "${VMUX_USER_ZDOTDIR:-$HOME}/.zprofile" ]] && source "${VMUX_USER_ZDOTDIR:-$HOME}/.zprofile"
            """),
            (".zshrc", """
            if [[ -n "$VMUX_USER_ZDOTDIR" ]]; then
              export ZDOTDIR="$VMUX_USER_ZDOTDIR"
            else
              unset ZDOTDIR
            fi
            [[ -f "${ZDOTDIR:-$HOME}/.zshrc" ]] && source "${ZDOTDIR:-$HOME}/.zshrc"

            typeset -g __vmux_cmd_active=0
            typeset -g __vmux_cmd_start=0
            typeset -g __vmux_cmd_text=""
            \(ShellIntegrationScripts.zshReporting)
            __vmux_preexec() {
              __vmux_cmd_active=1
              __vmux_cmd_start=$SECONDS
              __vmux_cmd_text="$1"
              __vmux_report command
            }
            __vmux_precmd() {
              local exit_code=$?
              __vmux_report prompt $exit_code
              if (( __vmux_cmd_active == 1 )); then
                local elapsed=$(( SECONDS - __vmux_cmd_start ))
                __vmux_cmd_active=0
                local threshold=${VMUX_NOTIFY_MIN_SECONDS:-10}
                if (( elapsed >= threshold )); then
                  local clean_cmd="${__vmux_cmd_text//[[:cntrl:]]/ }"
                  clean_cmd="${clean_cmd//;/,}"
                  clean_cmd="${clean_cmd[1,72]}"
                  printf '\\e]99;vmux-cmd;%d;%d;%s\\a' "$exit_code" "$elapsed" "$clean_cmd"
                fi
              fi
            }
            autoload -Uz add-zsh-hook
            add-zsh-hook preexec __vmux_preexec
            add-zsh-hook precmd __vmux_precmd
            if command -v vmux >/dev/null 2>&1; then
              if ! (( $+functions[compdef] )); then
                autoload -Uz compinit && compinit -C -u 2>/dev/null
              fi
              eval "$(vmux completion zsh 2>/dev/null)" 2>/dev/null || true
            fi
            __vmux_claude_exec() {
              local bin="$1"
              shift
              local shim="${VMUX_AGENT_SHIMS_DIR:-/Applications/Vmux.app/Contents/Resources/agent-shims}"
              local new_path="$PATH"
              [[ -d "$shim" ]] && new_path="$shim:$PATH"
              PATH="$new_path" \
              TMUX="${VMUX_SOCKET_PATH:-/tmp/vmux.sock},$$,0" \
              TMUX_PANE="%${VMUX_SURFACE_NUM:-1}" \
              CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1 \
              CLAUDE_CODE_TMUX_TRUECOLOR=1 \
              command "$bin" "$@"
            }
            claude() { __vmux_claude_exec claude "$@"; }
            fcc-claude() { __vmux_claude_exec fcc-claude "$@"; }
            """),
            (".zlogin", """
            [[ -f "${VMUX_USER_ZDOTDIR:-$HOME}/.zlogin" ]] && source "${VMUX_USER_ZDOTDIR:-$HOME}/.zlogin"
            """)
        ]
    }

    /// XDG_DATA_DIRS with our directory in front. When the variable was unset its standard
    /// default is spelled out, since setting it at all replaces that default.
    nonisolated static func fishDataDirs(adding ours: String, existing: String?) -> String {
        let rest = (existing?.isEmpty == false) ? existing! : "/usr/local/share:/usr/share"
        return rest.split(separator: ":").contains(Substring(ours)) ? rest : ours + ":" + rest
    }

    static func ensureFishIntegrationDataDirectory() -> URL? {
        let base = VmuxPaths.fishIntegrationDataDirectory
        let dir = base.appendingPathComponent("fish/vendor_conf.d", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try ShellIntegrationScripts.fishConfig.write(to: dir.appendingPathComponent("vmux.fish"), atomically: true, encoding: .utf8)
            return base
        } catch {
            return nil
        }
    }

    static func ensureBashIntegrationFile() -> URL? {
        let file = VmuxPaths.bashIntegrationFile
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try ShellIntegrationScripts.bashRC.write(to: file, atomically: true, encoding: .utf8)
            return file
        } catch {
            return nil
        }
    }

    private static func ensureZshIntegrationDirectory() -> URL? {
        let dir = VmuxPaths.zshIntegrationDirectory
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for (name, body) in zshIntegrationFiles {
                let target = dir.appendingPathComponent(name)
                try body.write(to: target, atomically: true, encoding: .utf8)
            }
            return dir
        } catch {
            return nil
        }
    }

    // MARK: - LocalProcessDelegate

    nonisolated func dataReceived(slice: ArraySlice<UInt8>) {
        outputBuffer.append(slice: slice)
        let bytes = Array(slice)
        Task { @MainActor [weak self] in
            self?.pasteTracker.feed(bytes)
            self?.terminalView.feed(byteArray: bytes[...])
        }
    }

    nonisolated func processTerminated(_ source: LocalProcess, exitCode: Int32?) {
        Task { @MainActor [weak self] in
            guard let self, source === self.process else { return }
            self.onProcessExit?(exitCode)
        }
    }

    nonisolated func getWindowSize() -> winsize {
        winsize(ws_row: 24, ws_col: 80, ws_xpixel: 0, ws_ypixel: 0)
    }

    // MARK: - TerminalViewDelegate

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        currentCols = UInt16(max(newCols, 1))
        currentRows = UInt16(max(newRows, 1))
        guard process.running else { return }
        var ws = winsize(ws_row: currentRows, ws_col: currentCols, ws_xpixel: 0, ws_ypixel: 0)
        _ = ioctl(process.childfd, TIOCSWINSZ, &ws)
    }

    func setTerminalTitle(source: TerminalView, title: String) {
        guard !title.isEmpty else { return }
        onTitleChange?(title)
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        guard let directory, !directory.isEmpty else { return }
        if let url = URL(string: directory), url.isFileURL {
            onDirectoryChange?(url.path)
        } else {
            onDirectoryChange?(directory)
        }
    }

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        process.send(data: data)
    }

    func scrolled(source: TerminalView, position: Double) {}

    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        if let url = URL(string: link) {
            NSWorkspace.shared.open(url)
        }
    }

    func bell(source: TerminalView) {
        let preview = latestNonEmptyLine()
        onNotification?(
            "Terminal Bell",
            preview.isEmpty ? "Surface needs attention" : preview,
            "bell"
        )
    }

    func bell(source: TerminalView, style: BellStyle) {
        bell(source: source)
    }

    func clipboardCopy(source: TerminalView, content: Data) {
        if let str = String(data: content, encoding: .utf8) {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(str, forType: .string)
        }
    }

    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}

    func notification(source: TerminalView, title: String, body: String) {
        let cleanTitle = title.isEmpty ? "Notification" : title
        let cleanBody = body.isEmpty ? latestNonEmptyLine() : body
        onNotification?(cleanTitle, cleanBody, "osc")
    }
}

final class VmuxTerminalView: TerminalView {
    var onMouseFocus: (() -> Void)?

    /// Drops land on the terminal's text, which covers the pane: they are handed to the
    /// pane behind it, which knows what to do with them.
    private var dropTarget: TerminalBackdropNSView? { superview as? TerminalBackdropNSView }

    func acceptDrops() { registerForDraggedTypes(TerminalDrop.acceptedTypes) }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        dropTarget?.draggingEntered(sender) ?? []
    }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        dropTarget?.draggingUpdated(sender) ?? []
    }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { dropTarget?.draggingExited(sender) }
    override func draggingEnded(_ sender: any NSDraggingInfo) { dropTarget?.draggingEnded(sender) }
    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool { dropTarget != nil }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        dropTarget?.performDragOperation(sender) ?? false
    }

    override var isOpaque: Bool { false }

    override func mouseDown(with event: NSEvent) {
        onMouseFocus?()
        super.mouseDown(with: event)
    }
}
