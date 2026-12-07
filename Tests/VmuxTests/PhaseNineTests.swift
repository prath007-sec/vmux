import Testing
import Foundation
import VmuxProtocol
@testable import VmuxApp

@Suite(.serialized) struct BashIntegrationTests {
    /// Runs a real interactive bash with the generated rcfile and the built CLI, and checks
    /// the app's socket hears a command start and a prompt with the right exit status.
    @Test func bashReportsCommandsAndPrompts() async throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let cli = root.appendingPathComponent(".build/debug/vmux-cli").path
        try #require(FileManager.default.isExecutableFile(atPath: cli), "vmux-cli is built alongside the tests")

        let socket = TestSocket.tempPath()
        let captured = ZshReportingTests.Captured()
        let server = VmuxSocketServer(socketPath: socket) { req in
            captured.add(req)
            return .success(id: req.id)
        }
        try server.start()
        defer { server.stop(); TestSocket.cleanUp(socket) }

        let home = (socket as NSString).deletingLastPathComponent + "/home"
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        try "export FROM_PROFILE=yes\n".write(toFile: home + "/.bash_profile", atomically: true, encoding: .utf8)
        let rc = home + "/vmux.bashrc"
        try ShellIntegrationScripts.bashRC.write(toFile: rc, atomically: true, encoding: .utf8)
        let surface = UUID().uuidString

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/bash")
        proc.arguments = ["--rcfile", rc, "-i"]
        proc.environment = [
            "HOME": home, "PATH": "/usr/bin:/bin", "VMUX_SOCKET_PATH": socket,
            "VMUX_SURFACE_ID": surface, "VMUX_CLI_PATH": cli
        ]
        proc.currentDirectoryURL = URL(fileURLWithPath: home)
        let input = Pipe(), output = Pipe()
        proc.standardInput = input
        proc.standardOutput = output
        proc.standardError = Pipe()
        try proc.run()
        input.fileHandleForWriting.write(Data("echo profile=$FROM_PROFILE; false; echo status=$?\nexit\n".utf8))
        input.fileHandleForWriting.closeFile()
        proc.waitUntilExit()
        let out = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(out.contains("profile=yes"), "the user's login file is still read")
        #expect(out.contains("status=1"), "reporting leaves $? alone")

        let deadline = Date().addingTimeInterval(3)
        while captured.all.count < 3, Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
        let reports = captured.all.compactMap { ShellReport(params: $0.params) }
        #expect(reports.allSatisfy { $0.surfaceID.uuidString == surface })
        let events = reports.map(\.event)
        #expect(events.first == .prompt)
        #expect(events.contains(.command))
        if let first = events.firstIndex(of: .command) {
            #expect(events[(first + 1)...].contains(.prompt) || events.last == .command)
        }
        #expect(reports.first?.cwd.map { ($0 as NSString).resolvingSymlinksInPath } == (home as NSString).resolvingSymlinksInPath)
    }
}

@Suite(.serialized) struct FishIntegrationTests {
    static let fish = ["/opt/homebrew/bin/fish", "/usr/local/bin/fish", "/usr/bin/fish"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }

    /// Runs a real interactive fish with the generated config and the built CLI.
    @Test(.enabled(if: FishIntegrationTests.fish != nil)) func fishReportsAndLeavesTheUsersConfigAlone() async throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let cli = root.appendingPathComponent(".build/debug/vmux-cli").path
        try #require(FileManager.default.isExecutableFile(atPath: cli))

        let socket = TestSocket.tempPath()
        let captured = ZshReportingTests.Captured()
        let server = VmuxSocketServer(socketPath: socket) { req in
            captured.add(req)
            return .success(id: req.id)
        }
        try server.start()
        defer { server.stop(); TestSocket.cleanUp(socket) }

        let base = (socket as NSString).deletingLastPathComponent
        let home = base + "/home"
        try FileManager.default.createDirectory(atPath: home + "/.config/fish", withIntermediateDirectories: true)
        try "set -gx FROM_USER_CONFIG yes\n".write(toFile: home + "/.config/fish/config.fish", atomically: true, encoding: .utf8)
        // A universal variable, as `set -U` leaves it in the user's fish_variables file.
        try "# This file contains fish universal variable definitions.\n# VERSION: 3.0\nSETUVAR --export FROM_UNIVERSAL:yes\n"
            .write(toFile: home + "/.config/fish/fish_variables", atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(atPath: base + "/vmux-data/fish/vendor_conf.d", withIntermediateDirectories: true)
        try ShellIntegrationScripts.fishConfig.write(toFile: base + "/vmux-data/fish/vendor_conf.d/vmux.fish", atomically: true, encoding: .utf8)
        let surface = UUID().uuidString

        let proc = Process()
        // fish only raises its prompt and command events when it has a terminal.
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/script")
        proc.arguments = ["-q", "/dev/null", FishIntegrationTests.fish!, "-i"]
        proc.environment = [
            "HOME": home, "PATH": "/usr/bin:/bin", "XDG_DATA_DIRS": TerminalPaneController.fishDataDirs(adding: base + "/vmux-data", existing: nil),
            "VMUX_SOCKET_PATH": socket, "VMUX_SURFACE_ID": surface, "VMUX_CLI_PATH": cli, "TERM": "xterm"
        ]
        proc.currentDirectoryURL = URL(fileURLWithPath: home)
        let input = Pipe(), output = Pipe()
        proc.standardInput = input
        proc.standardOutput = output
        proc.standardError = Pipe()
        try proc.run()
        let reader = Task.detached { String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) }
        try await Task.sleep(nanoseconds: 1_000_000_000)
        input.fileHandleForWriting.write(Data("echo \"user=$FROM_USER_CONFIG universal=$FROM_UNIVERSAL xdg=<$XDG_CONFIG_HOME>\"; false\n".utf8))
        try await Task.sleep(nanoseconds: 700_000_000)
        input.fileHandleForWriting.write(Data("exit\n".utf8))
        try await Task.sleep(nanoseconds: 500_000_000)
        input.fileHandleForWriting.closeFile()
        proc.waitUntilExit()
        let out = await reader.value
        #expect(out.contains("user=yes universal=yes xdg=<>"), "the user's config and universal variables are untouched")

        let deadline = Date().addingTimeInterval(3)
        while captured.all.count < 2, Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
        let reports = captured.all.compactMap { ShellReport(params: $0.params) }
        #expect(reports.allSatisfy { $0.surfaceID.uuidString == surface })
        #expect(reports.first?.event == .prompt)
        #expect(reports.contains { $0.event == .command })
        #expect(reports.contains { $0.event == .prompt && $0.exitCode == 1 }, "the failing command's status is reported")
    }
}
