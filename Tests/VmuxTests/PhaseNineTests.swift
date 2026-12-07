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
