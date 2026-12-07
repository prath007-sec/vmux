import Testing
import Foundation
@testable import VmuxProtocol

@Suite struct TmuxArgumentsTests {
    @Test func sendKeysLiteralKeepsItsText() {
        let args = TmuxArguments.parse(["-t", "%3", "-l", "echo hi"], subcommand: "send-keys")
        #expect(args.options["-t"] == "%3")
        #expect(args.flags.contains("-l"))
        #expect(args.positionals == ["echo hi"])
    }

    @Test func splitWindowSizeStillTakesAValue() {
        let args = TmuxArguments.parse(["-h", "-l", "70%", "-t", "%1"], subcommand: "split-window")
        #expect(args.options["-l"] == "70%")
        #expect(args.options["-t"] == "%1")
        #expect(args.flags == ["-h"])
        #expect(args.positionals.isEmpty)
    }

    @Test func combinedFlagsAndDoubleDash() {
        let args = TmuxArguments.parse(["-dP", "--", "-not-a-flag", "x"], subcommand: "new-window")
        #expect(args.flags == ["-d", "-P"])
        #expect(args.positionals == ["-not-a-flag", "x"])
    }
}

@Suite struct ExplicitReferenceCheckTests {
    private func check(_ params: [String: String], known: Set<String> = ["surface:1", "workspace:1", "pane:1"]) -> String? {
        ExplicitReferenceCheck.firstUnresolved(
            in: params,
            workspaceExists: { known.contains($0) },
            paneExists: { known.contains($0) },
            surfaceExists: { known.contains($0) }
        )
    }

    @Test func typedTargetThatDoesNotExistFails() {
        #expect(check(["surface": "surface:99"]) == "Surface not found: surface:99")
        #expect(check(["workspace": "typo"]) == "Workspace not found: typo")
        #expect(check(["pane": "pane:7"]) == "Pane not found: pane:7")
    }

    @Test func typedTargetThatExistsPasses() {
        #expect(check(["surface": "surface:1", "workspace": "workspace:1"]) == nil)
    }

    @Test func noTargetStillDefaults() {
        #expect(check([:]) == nil)
        #expect(check(["surface": ""]) == nil)
    }

    @Test func environmentDerivedIDsAreAdvisory() {
        // A tab that was moved keeps the pane and workspace IDs it was started with.
        #expect(check(["workspace_id": "gone", "pane_id": "gone", "surface_id": "gone"]) == nil)
    }

    @Test func tmuxShimOptsOut() {
        #expect(check(["surface": "surface:99", ExplicitReferenceCheck.lenientKey: "true"]) == nil)
    }
}

@Suite struct ClientSocketPathTests {
    @Test func prefersTheNewLocationWhenPresent() throws {
        let dir = NSTemporaryDirectory() + "vmux-path-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let newPath = dir + "/new.sock"
        FileManager.default.createFile(atPath: newPath, contents: nil)
        #expect(VmuxDefaults.resolveClientSocketPath(defaultPath: newPath, legacyPath: dir + "/old.sock") == newPath)
    }

    @Test func ignoresALegacyPathThatIsNotASocket() throws {
        let dir = NSTemporaryDirectory() + "vmux-path-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let legacy = dir + "/old.sock"
        FileManager.default.createFile(atPath: legacy, contents: nil)   // a plain file, not a socket
        let missing = dir + "/new.sock"
        #expect(VmuxDefaults.resolveClientSocketPath(defaultPath: missing, legacyPath: legacy) == missing)
    }
}
