import Testing
import Foundation
import Darwin
import VmuxProtocol
@testable import VmuxApp

@Suite struct PortScannerTests {
    @Test func findsAPortThisProcessIsListeningOn() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        #expect(fd >= 0)
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0   // let the kernel pick
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        #expect(bound == 0)
        #expect(listen(fd, 1) == 0)
        var actual = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &actual) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) }
        }
        let port = Int(UInt16(bigEndian: actual.sin_port))
        #expect(port > 0)

        let found = PortScanner.listeningPorts(pids: [getpid()])
        #expect(found.contains(port), "expected \(port) in \(found)")
    }

    @Test func aBoundButNotListeningSocketIsIgnored() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        _ = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        var actual = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &actual) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) }
        }
        let port = Int(UInt16(bigEndian: actual.sin_port))
        #expect(!PortScanner.listeningPorts(pids: [getpid()]).contains(port))
    }

    @Test func processTableGroupsByTerminal() {
        let table = PortScanner.processTable()
        for (device, pids) in table.pidsByTerminal {
            for pid in pids { #expect(table.terminalByPID[pid] == device) }
        }
    }
}

@Suite struct GitHeadTests {
    private func makeDir() throws -> String {
        let dir = NSTemporaryDirectory() + "vmux-git-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir + "/repo/.git", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: dir + "/repo/src/deep", withIntermediateDirectories: true)
        return (dir as NSString).resolvingSymlinksInPath
    }

    @Test func readsBranchFromNestedDirectory() throws {
        let dir = try makeDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        try "ref: refs/heads/feature/x\n".write(toFile: dir + "/repo/.git/HEAD", atomically: true, encoding: .utf8)
        #expect(GitHead.branch(at: dir + "/repo/src/deep") == "feature/x")
    }

    @Test func detachedHeadGivesShortCommit() throws {
        let dir = try makeDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        try "0123456789abcdef0123456789abcdef01234567\n".write(toFile: dir + "/repo/.git/HEAD", atomically: true, encoding: .utf8)
        #expect(GitHead.branch(at: dir + "/repo") == "0123456")
    }

    @Test func followsAWorktreePointerFile() throws {
        let dir = try makeDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let meta = dir + "/repo/.git/worktrees/wt"
        try FileManager.default.createDirectory(atPath: meta, withIntermediateDirectories: true)
        try "ref: refs/heads/fork/ab12\n".write(toFile: meta + "/HEAD", atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(atPath: dir + "/wt/sub", withIntermediateDirectories: true)
        try "gitdir: \(meta)\n".write(toFile: dir + "/wt/.git", atomically: true, encoding: .utf8)
        #expect(GitHead.branch(at: dir + "/wt/sub") == "fork/ab12")
    }

    @Test func outsideARepositoryIsNil() throws {
        let dir = NSTemporaryDirectory() + "vmux-nogit-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        // The temp directory itself is not inside a repository.
        #expect(GitHead.gitDirectory(containing: dir) == nil)
    }
}

@Suite struct ShellReportTests {
    @Test func parsesAPromptReport() {
        let id = UUID()
        let report = ShellReport(params: [
            "surface_id": id.uuidString, "event": "prompt", "exit": "2", "cwd": "/a b", "tty": "/dev/ttys004",
            "workspace_id": "stale", "pane_id": "stale"
        ])
        #expect(report == ShellReport(surfaceID: id, event: .prompt, cwd: "/a b", tty: "/dev/ttys004", exitCode: 2))
    }

    @Test func commandReportHasNoExitCode() {
        let id = UUID()
        let report = ShellReport(params: ["surface_id": id.uuidString, "event": "command", "exit": "", "cwd": "/x"])
        #expect(report?.event == .command)
        #expect(report?.exitCode == nil)
    }

    @Test func rejectsMissingSurfaceOrUnknownEvent() {
        #expect(ShellReport(params: ["event": "prompt"]) == nil)
        #expect(ShellReport(params: ["surface_id": "not-a-uuid", "event": "prompt"]) == nil)
        #expect(ShellReport(params: ["surface_id": UUID().uuidString, "event": "bogus"]) == nil)
    }
}

/// Runs the real zsh functions against a real socket server, without the app.
@Suite(.serialized) struct ZshReportingTests {
    final class Captured: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [VmuxRequest] = []
        func add(_ r: VmuxRequest) { lock.lock(); items.append(r); lock.unlock() }
        var all: [VmuxRequest] { lock.lock(); defer { lock.unlock() }; return items }
    }

    private func scriptFile() throws -> String {
        let path = NSTemporaryDirectory() + "vmux-zsh-\(UUID().uuidString).zsh"
        try ShellIntegrationScripts.zshReporting.write(toFile: path, atomically: true, encoding: .utf8)
        return path
    }

    /// Runs `body` in a bare zsh (no user config) and returns stdout+stderr.
    private func zsh(_ body: String, script: String, socket: String?, surface: String?) throws -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        proc.arguments = ["-f", "-c", "source '\(script)'\n\(body)"]
        var env: [String: String] = ["PATH": "/usr/bin:/bin", "HOME": NSTemporaryDirectory()]
        if let socket { env["VMUX_SOCKET_PATH"] = socket }
        if let surface { env["VMUX_SURFACE_ID"] = surface }
        proc.environment = env
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        try proc.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    private func waitFor(_ captured: Captured, count: Int) {
        let deadline = Date().addingTimeInterval(3)
        while captured.all.count < count, Date() < deadline { usleep(20_000) }
    }

    @Test func reportsPromptWithAwkwardDirectoryName() throws {
        let path = TestSocket.tempPath()
        let captured = Captured()
        let server = VmuxSocketServer(socketPath: path) { req in
            captured.add(req)
            return .success(id: req.id)
        }
        try server.start()
        defer { server.stop(); TestSocket.cleanUp(path) }
        let script = try scriptFile()
        defer { try? FileManager.default.removeItem(atPath: script) }

        let odd = NSTemporaryDirectory() + "vmux odd \"q\" \\b-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: odd, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: odd) }
        let surface = UUID().uuidString

        // $1 carries the directory so no quoting of it is needed inside the script text.
        let out = try zsh("cd \"$ODD\"; (exit 7); __vmux_report prompt 7; print \"rc=$?\"; __vmux_report command; print \"rc2=$?\"",
                          script: script, socket: path, surface: surface, extra: ["ODD": odd])
        #expect(out == "rc=7\nrc2=0\n", "output was: \(out)")

        waitFor(captured, count: 2)
        let requests = captured.all
        #expect(requests.count == 2)
        let prompt = requests.first { $0.params["event"] == "prompt" }
        #expect(prompt?.command == ShellReport.command)
        #expect(prompt?.params["surface_id"] == surface)
        #expect(prompt?.params["exit"] == "7")
        let reportedCWD = prompt?.params["cwd"] ?? ""
        #expect((reportedCWD as NSString).resolvingSymlinksInPath == (odd as NSString).resolvingSymlinksInPath)
        #expect(ShellReport(params: prompt?.params ?? [:])?.exitCode == 7)
        #expect(requests.contains { $0.params["event"] == "command" })
    }

    @Test func silentAndHarmlessWithoutAnApp() throws {
        let script = try scriptFile()
        defer { try? FileManager.default.removeItem(atPath: script) }
        let surface = UUID().uuidString

        // No socket file at all.
        var out = try zsh("(exit 3); __vmux_report prompt 3; print \"rc=$?\"", script: script,
                          socket: "/tmp/vmux-test-missing-\(UUID().uuidString).sock", surface: surface)
        #expect(out == "rc=3\n")

        // A socket file nobody is listening on.
        let dead = TestSocket.tempPath()
        defer { TestSocket.cleanUp(dead) }
        let server = TestSocket.makeServer(dead)
        try server.start()
        server.abandonForTesting()
        usleep(50_000)
        out = try zsh("(exit 5); __vmux_report prompt 5; print \"rc=$?\"", script: script, socket: dead, surface: surface)
        #expect(out == "rc=5\n")

        // Not inside a vmux pane.
        out = try zsh("(exit 4); __vmux_report prompt 4; print \"rc=$?\"", script: script, socket: nil, surface: nil)
        #expect(out == "rc=4\n")
    }

    @Test func aHundredReportsAreCheap() throws {
        let path = TestSocket.tempPath()
        let captured = Captured()
        let server = VmuxSocketServer(socketPath: path) { req in
            captured.add(req)
            return .success(id: req.id)
        }
        try server.start()
        defer { server.stop(); TestSocket.cleanUp(path) }
        let script = try scriptFile()
        defer { try? FileManager.default.removeItem(atPath: script) }

        let out = try zsh("typeset -F SECONDS; s=$SECONDS; repeat 100 __vmux_report prompt 0; printf '%.0f' $(( (SECONDS - s) * 1000 ))",
                          script: script, socket: path, surface: UUID().uuidString)
        let millis = Int(out.trimmingCharacters(in: .whitespacesAndNewlines)) ?? -1
        print("zsh: 100 shell reports took \(millis) ms")
        #expect(millis >= 0 && millis < 2000, "100 reports took \(out) ms")
        waitFor(captured, count: 100)
        #expect(captured.all.count == 100)
    }
}

extension ZshReportingTests {
    fileprivate func zsh(_ body: String, script: String, socket: String?, surface: String?, extra: [String: String]) throws -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        proc.arguments = ["-f", "-c", "source '\(script)'\n\(body)"]
        var env: [String: String] = ["PATH": "/usr/bin:/bin", "HOME": NSTemporaryDirectory()]
        if let socket { env["VMUX_SOCKET_PATH"] = socket }
        if let surface { env["VMUX_SURFACE_ID"] = surface }
        for (k, v) in extra { env[k] = v }
        proc.environment = env
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        try proc.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}

/// Checks the startup files exactly as the app writes them, in a throwaway ZDOTDIR.
@Suite(.serialized) struct GeneratedZshFilesTests {
    @MainActor private func writeFiles() throws -> String {
        let dir = NSTemporaryDirectory() + "vmux-zdot-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir + "/home", withIntermediateDirectories: true)
        for file in TerminalPaneController.zshIntegrationFiles {
            try file.body.write(toFile: dir + "/" + file.name, atomically: true, encoding: .utf8)
        }
        return dir
    }

    private func run(_ args: [String], env: [String: String]) throws -> (status: Int32, out: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        proc.arguments = args
        proc.environment = env
        proc.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        try proc.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return (proc.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    @Test @MainActor func everyFileParses() throws {
        let dir = try writeFiles()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        for file in TerminalPaneController.zshIntegrationFiles {
            let result = try run(["-n", dir + "/" + file.name], env: ["PATH": "/usr/bin:/bin"])
            #expect(result.status == 0, "\(file.name): \(result.out)")
        }
    }

    // Not on the main actor: the server's handler runs there and this test waits for it.
    @Test func anInteractiveShellLoadsThemAndReports() async throws {
        let dir = try await writeFiles()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        // The user's own .zshrc must still be run.
        try "USER_RC_RAN=yes\n".write(toFile: dir + "/home/.zshrc", atomically: true, encoding: .utf8)

        let path = TestSocket.tempPath()
        let captured = ZshReportingTests.Captured()
        let server = VmuxSocketServer(socketPath: path) { req in
            captured.add(req)
            return .success(id: req.id)
        }
        try server.start()
        defer { server.stop(); TestSocket.cleanUp(path) }
        let surface = UUID().uuidString

        let script = #"__vmux_preexec "make build"; (exit 3); __vmux_precmd; print "user=$USER_RC_RAN zdot=${ZDOTDIR:-unset} claude=$(whence -w claude) hooks=${precmd_functions[(r)__vmux_precmd]}""#
        let result = try run(["-i", "-c", script], env: [
            "PATH": "/usr/bin:/bin", "HOME": dir + "/home", "ZDOTDIR": dir, "VMUX_USER_ZDOTDIR": "",
            "VMUX_SOCKET_PATH": path, "VMUX_SURFACE_ID": surface, "TERM": "dumb"
        ])
        #expect(result.out.contains("user=yes zdot=unset claude=claude: function hooks=__vmux_precmd"), "output: \(result.out)")

        let deadline = Date().addingTimeInterval(3)
        while captured.all.count < 2, Date() < deadline { usleep(20_000) }
        let events = captured.all.compactMap { ShellReport(params: $0.params) }
        #expect(events.contains { $0.event == .command }, "got: \(captured.all.map { $0.command + " " + $0.params.description })")
        #expect(events.contains { $0.event == .prompt && $0.exitCode == 3 })
    }
}
