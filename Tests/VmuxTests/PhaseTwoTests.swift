import Testing
import Foundation
import VmuxProtocol
@testable import VmuxApp

@Suite struct AgentHookLogicTests {
    let surface = UUID().uuidString
    var env: [String: String] { ["VMUX_SURFACE_ID": surface, "VMUX_SOCKET_PATH": "/tmp/x.sock"] }

    @Test func statesFollowEvents() {
        #expect(AgentState.after(.sessionStart) == .idle)
        #expect(AgentState.after(.userPromptSubmit) == .working)
        #expect(AgentState.after(.notification) == .needsInput)
        #expect(AgentState.after(.preToolUse) == .working)
        #expect(AgentState.after(.postToolUse) == .working)
        #expect(AgentState.after(.stop) == .idle)
        #expect(AgentState.after(.sessionEnd) == nil)
    }

    @Test func paramsComeFromTheHookPayload() {
        let payload = Data(#"{"session_id":"5134A0CE-97C7-41E7-B8F6-68105E97FBE4","hook_event_name":"Notification","message":"Claude needs permission"}"#.utf8)
        let params = AgentHookEvent.params(event: "Notification", surfaceID: surface, payload: payload)
        let event = AgentHookEvent(params: params)
        #expect(event?.kind == .notification)
        #expect(event?.sessionID == "5134a0ce-97c7-41e7-b8f6-68105e97fbe4")
        #expect(event?.message == "Claude needs permission")
    }

    @Test func aSessionIDThatIsNotAUUIDIsDropped() {
        let event = AgentHookEvent(params: ["surface_id": surface, "event": "Stop", "session_id": "x; rm -rf ~"])
        #expect(event != nil)
        #expect(event?.sessionID == nil)
    }

    @Test func unknownEventOrSurfaceIsRejected() {
        #expect(AgentHookEvent(params: ["surface_id": surface, "event": "Nope"]) == nil)
        #expect(AgentHookEvent(params: ["event": "Stop"]) == nil)
        #expect(AgentHookEvent.params(event: "Stop", surfaceID: surface, payload: Data("not json".utf8))["session_id"] == nil)
    }

    @Test func injectsOnlyForInteractiveRunsInsideAPane() {
        #expect(AgentWrapper.shouldInject(args: [], env: env))
        #expect(AgentWrapper.shouldInject(args: ["fix the bug"], env: env))
        #expect(AgentWrapper.shouldInject(args: ["--resume", "abc"], env: env))
        #expect(!AgentWrapper.shouldInject(args: [], env: [:]))
        #expect(!AgentWrapper.shouldInject(args: ["mcp", "list"], env: env))
        #expect(!AgentWrapper.shouldInject(args: ["-p", "hi"], env: env))
        #expect(!AgentWrapper.shouldInject(args: ["--settings", "mine.json"], env: env))
        #expect(!AgentWrapper.shouldInject(args: ["--settings=mine.json"], env: env))
        #expect(!AgentWrapper.shouldInject(args: ["--version"], env: env))
    }

    @Test func argumentsAreUntouchedWhenNotInjecting() {
        #expect(AgentWrapper.arguments(args: ["mcp", "list"], env: env, cliPath: "/x/vmux") == ["mcp", "list"])
        // Without the CLI there are no hooks to add, but subagent panes still apply.
        let noHooks = AgentWrapper.arguments(args: ["a"], env: env, cliPath: nil)
        #expect(!noHooks.contains("--settings") && noHooks.last == "a")
        let injected = AgentWrapper.arguments(args: ["a"], env: env, cliPath: "/x/vmux")
        #expect(injected[0] == "--settings" && injected.last == "a")
        #expect(injected.filter { $0 == "--settings" }.count == 1)
    }

    @Test func settingsQuoteAnAwkwardCLIPath() throws {
        let json = AgentWrapper.settingsJSON(cliPath: "/Apps/My 'App'/vmux")
        let obj = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let hooks = try #require(obj["hooks"] as? [String: Any])
        #expect(Set(hooks.keys) == Set(AgentHookEvent.Kind.allCases.map(\.rawValue)))
        let stop = try #require((hooks["Stop"] as? [[String: Any]])?.first?["hooks"] as? [[String: Any]])
        #expect(stop.first?["command"] as? String == #"'/Apps/My '\''App'\''/vmux' hook Stop"#)
    }
}

/// Drives the built CLI as the `claude` shim against a stand-in for the real program.
@Suite(.serialized) struct AgentShimTests {
    final class Captured: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [(VmuxRequest, UInt64)] = []
        func add(_ r: VmuxRequest, _ s: UInt64) { lock.lock(); items.append((r, s)); lock.unlock() }
        var all: [(VmuxRequest, UInt64)] { lock.lock(); defer { lock.unlock() }; return items }
    }

    static var cliPath: String? {
        // The test bundle sits next to the built products.
        var dir = Bundle(for: Captured.self).bundleURL
        for _ in 0..<4 {
            dir.deleteLastPathComponent()
            let candidate = dir.appendingPathComponent("vmux-cli").path
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    struct Sandbox {
        let root: String
        let shimDir: String
        let realDir: String
        let record: String
        var shim: String { shimDir + "/claude" }
    }

    /// A shim directory holding the CLI as `claude`, and a "real" claude that records its
    /// arguments and then runs every injected hook, as the real one would.
    func makeSandbox(cli: String) throws -> Sandbox {
        let root = NSTemporaryDirectory() + "vmux-shim-\(UUID().uuidString)"
        let box = Sandbox(root: root, shimDir: root + "/shims", realDir: root + "/real bin", record: root + "/args.txt")
        let fm = FileManager.default
        try fm.createDirectory(atPath: box.shimDir, withIntermediateDirectories: true)
        try fm.createDirectory(atPath: box.realDir, withIntermediateDirectories: true)
        try fm.copyItem(atPath: cli, toPath: box.shim)
        let fake = """
        #!/bin/zsh -f
        print -rl -- "$@" > "$RECORD"
        if [[ "$1" == "--settings" ]]; then
          for cmd in "${(@f)$(/usr/bin/python3 -I -c 'import json,sys
        h=json.loads(sys.argv[1])["hooks"]
        for k in ["SessionStart","UserPromptSubmit","Stop"]: print(h[k][0]["hooks"][0]["command"])' "$2")}"; do
            print -r -- '{"session_id":"5134a0ce-97c7-41e7-b8f6-68105e97fbe4","message":"m"}' | /bin/sh -c "$cmd"
            print "hook-rc=$?"
          done
        fi
        """
        try fake.write(toFile: box.realDir + "/claude", atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: box.realDir + "/claude")
        return box
    }

    func run(_ box: Sandbox, cli: String, args: [String], socket: String?, surface: String?) throws -> (out: String, seconds: Double) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: box.shim)
        proc.arguments = args
        var env = ["PATH": "\(box.shimDir):\(box.realDir):/usr/bin:/bin", "HOME": box.root,
                   "RECORD": box.record, "VMUX_CLI_PATH": cli]
        if let socket { env["VMUX_SOCKET_PATH"] = socket }
        if let surface { env["VMUX_SURFACE_ID"] = surface }
        proc.environment = env
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        let start = Date()
        try proc.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return (String(decoding: data, as: UTF8.self), Date().timeIntervalSince(start))
    }

    @Test func hooksReachTheAppInOrder() throws {
        let cli = try #require(Self.cliPath, "vmux-cli has not been built")
        let box = try makeSandbox(cli: cli)
        defer { try? FileManager.default.removeItem(atPath: box.root) }
        let path = TestSocket.tempPath()
        let captured = Captured()
        let server = VmuxSocketServer(socketPath: path) { req in
            captured.add(req, VmuxSocketServer.connectionSequence)
            return .success(id: req.id)
        }
        try server.start()
        defer { server.stop(); TestSocket.cleanUp(path) }
        let surface = UUID().uuidString

        let result = try run(box, cli: cli, args: ["fix it"], socket: path, surface: surface)
        // Hooks print nothing of their own and always succeed.
        #expect(result.out == "hook-rc=0\nhook-rc=0\nhook-rc=0\n", "output: \(result.out)")

        let recorded = try String(contentsOfFile: box.record, encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(recorded.first == "--settings")
        #expect(recorded.last == "fix it")

        let deadline = Date().addingTimeInterval(3)
        while captured.all.count < 3, Date() < deadline { usleep(20_000) }
        let bySequence = captured.all.sorted { $0.1 < $1.1 }
        #expect(bySequence.map(\.0.params["event"]) == ["SessionStart", "UserPromptSubmit", "Stop"])
        #expect(bySequence.map(\.1) == [1, 2, 3])
        #expect(bySequence.allSatisfy { $0.0.command == AgentHookEvent.command && $0.0.params["surface_id"] == surface })
        #expect(AgentHookEvent(params: bySequence[0].0.params)?.sessionID == "5134a0ce-97c7-41e7-b8f6-68105e97fbe4")
    }

    @Test func passesThroughOutsideAPaneAndForSubcommands() throws {
        let cli = try #require(Self.cliPath, "vmux-cli has not been built")
        let box = try makeSandbox(cli: cli)
        defer { try? FileManager.default.removeItem(atPath: box.root) }

        _ = try run(box, cli: cli, args: ["--resume", "x y"], socket: nil, surface: nil)
        #expect(try String(contentsOfFile: box.record, encoding: .utf8) == "--resume\nx y\n")

        _ = try run(box, cli: cli, args: ["mcp", "list"], socket: "/tmp/none.sock", surface: UUID().uuidString)
        #expect(try String(contentsOfFile: box.record, encoding: .utf8) == "mcp\nlist\n")
    }

    @Test func aDeadSocketIsSilentQuickAndHarmless() throws {
        let cli = try #require(Self.cliPath, "vmux-cli has not been built")
        let box = try makeSandbox(cli: cli)
        defer { try? FileManager.default.removeItem(atPath: box.root) }
        let result = try run(box, cli: cli, args: [], socket: "/tmp/vmux-test-missing-\(UUID().uuidString).sock", surface: UUID().uuidString)
        #expect(result.out == "hook-rc=0\nhook-rc=0\nhook-rc=0\n", "output: \(result.out)")
        #expect(result.seconds < 2)
    }
}
