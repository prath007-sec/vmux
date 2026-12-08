import Testing
import Foundation
@testable import VmuxProtocol

@Suite struct SubagentPaneTests {
    let pane: [String: String] = [
        "VMUX_SURFACE_ID": UUID().uuidString, "VMUX_SOCKET_PATH": "/tmp/x.sock", "VMUX_SURFACE_NUM": "4", "PATH": "/usr/bin:/bin"
    ]

    @Test func anInteractiveRunGetsTeammateModeAndGuidance() {
        let args = AgentWrapper.teamArguments(args: ["--continue"], env: pane)
        #expect(Array(args.prefix(2)) == ["--teammate-mode", "auto"])
        #expect(args[2] == "--append-system-prompt" && args[3] == AgentWrapper.teamGuidance(env: pane))
        #expect(args.last == "--continue")
        #expect(args[3].contains("name") && !args[3].contains("\n"))
        // Finished teammates are to be shut down, unless the user keeps them.
        #expect(args[3].contains("shut it down"))
        // Each teammate is to end with a summary, kept or not.
        #expect(args[3].contains("short summary") && AgentWrapper.teamGuidance.contains("short summary"))
        let keeping = AgentWrapper.teamArguments(args: [], env: pane.merging([AgentWrapper.keepSubagentsEnvVar: "1"]) { $1 })
        #expect(keeping[3] == AgentWrapper.teamGuidance && !keeping[3].contains("shut it down"))
    }

    @Test func theUsersOwnChoicesAreKept() {
        let mode = AgentWrapper.teamArguments(args: ["--teammate-mode", "in-process"], env: pane)
        #expect(mode.filter { $0 == "--teammate-mode" }.count == 1)
        #expect(mode.contains("--append-system-prompt"))
        let prompt = AgentWrapper.teamArguments(args: ["--append-system-prompt=mine"], env: pane)
        #expect(!prompt.contains(AgentWrapper.teamGuidance(env: pane)))
        #expect(prompt.contains("--teammate-mode"))
        let system = AgentWrapper.teamArguments(args: ["--system-prompt-file", "f"], env: pane)
        #expect(!system.contains("--append-system-prompt"))
    }

    @Test func aTeammateClaudeStartedIsLeftAlone() {
        let args = ["--agent-id", "red@s", "--agent-name", "red", "--team-name", "s"]
        #expect(AgentWrapper.teamArguments(args: args, env: pane) == args)
    }

    @Test func itCanBeSwitchedOff() {
        for off in [["VMUX_DISABLE_AGENT_TEAMS": "1"], ["VMUX_SUBAGENT_PANES": "0"]] {
            let env = pane.merging(off) { $1 }
            #expect(AgentWrapper.teamArguments(args: ["x"], env: env) == ["x"])
            #expect(AgentWrapper.teamEnvironment(env: env, shimDirectory: "/shims").isEmpty)
        }
    }

    @Test func printModeAndSubcommandsGetNothing() {
        #expect(AgentWrapper.arguments(args: ["-p", "hi"], env: pane, cliPath: "/cli") == ["-p", "hi"])
        #expect(AgentWrapper.arguments(args: ["mcp", "list"], env: pane, cliPath: "/cli") == ["mcp", "list"])
        #expect(AgentWrapper.arguments(args: [], env: ["PATH": "/bin"], cliPath: "/cli") == [], "outside a vmux pane")
        let full = AgentWrapper.arguments(args: [], env: pane, cliPath: "/cli")
        #expect(full.first == "--settings" && full.contains("--teammate-mode"))
    }

    @Test func theEnvironmentLooksLikeTmuxAndFindsTheShim() {
        let env = AgentWrapper.teamEnvironment(env: pane, shimDirectory: "/shims")
        #expect(env["TMUX"]?.hasPrefix("/tmp/x.sock,") == true)
        #expect(env["TMUX_PANE"] == "%4")
        #expect(env["CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS"] == "1")
        #expect(env["PATH"] == "/shims:/usr/bin:/bin")
        // Full colour: Claude otherwise treats the pane as tmux and uses 256 colours.
        #expect(env["CLAUDE_CODE_TMUX_TRUECOLOR"] == "1")
        // Values already set (by the zsh wrapper, or by the user) are not replaced.
        let preset = pane.merging(["TMUX": "t", "TMUX_PANE": "%9", "PATH": "/shims:/bin", "CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS": "0", "CLAUDE_CODE_TMUX_TRUECOLOR": "0"]) { $1 }
        #expect(AgentWrapper.teamEnvironment(env: preset, shimDirectory: "/shims").isEmpty)
    }

    @Test func aCommandForAClosedPaneNeverLandsOnAnotherPane() {
        for command in ["kill-pane", "killp", "send-keys", "send", "respawn-pane", "select-pane", "capture-pane", "resize-pane"] {
            #expect(!TmuxArguments.mayFallBackToFocused(subcommand: command, target: "%7"), "\(command)")
        }
        // Opening a pane beside a vanished one is harmless; so is a window or no target.
        #expect(TmuxArguments.mayFallBackToFocused(subcommand: "split-window", target: "%7"))
        #expect(TmuxArguments.mayFallBackToFocused(subcommand: "kill-pane", target: nil))
        #expect(TmuxArguments.mayFallBackToFocused(subcommand: "list-panes", target: "@1"))
        #expect(TmuxArguments.mayFallBackToFocused(subcommand: "has-session", target: "claude-swarm"))
    }

    @Test func aLeadIsAskedOnceToShutFinishedTeammatesDown() {
        typealias Sub = AgentOverview.Subagent
        let done = [Sub(name: "red", state: .idle, finishedATurn: true, reported: true), Sub(name: "blue", state: .idle, finishedATurn: true, reported: true)]
        let reason = AgentOverview.shutdownRequest(subagents: done, stopHookActive: false)
        #expect(reason?.contains("(blue, red)") == true && reason?.contains("Shut each one down if you have no further work for it") == true)
        // Never twice in a row, or it could not stop.
        #expect(AgentOverview.shutdownRequest(subagents: done, stopHookActive: true) == nil)
        // Not while one is working, asking, or only just started (idle, but no turn yet).
        // Nor while a finished one's report has not reached the lead: shutting it down would lose it.
        for other in [Sub(name: "x", state: .working, finishedATurn: true, reported: true), Sub(name: "x", state: .needsInput, finishedATurn: true, reported: true),
                      Sub(name: "x", state: .idle, finishedATurn: false, reported: true), Sub(name: "x", state: nil, finishedATurn: false, reported: true),
                      Sub(name: "x", state: .idle, finishedATurn: true, reported: false)] {
            #expect(AgentOverview.shutdownRequest(subagents: [done[0], other], stopHookActive: false) == nil)
        }
        #expect(AgentOverview.shutdownRequest(subagents: [], stopHookActive: false) == nil)
        #expect(AgentOverview.shutdownRequest(subagents: [done[0]], stopHookActive: false)?.contains("Shut it down if") == true)
    }

    @Test func theStopHookReadsItsFlagAndCanAskClaudeToCarryOn() throws {
        let id = UUID().uuidString
        let active = AgentHookEvent.params(event: "Stop", surfaceID: id, payload: Data(#"{"stop_hook_active":true,"last_assistant_message":"done"}"#.utf8))
        #expect(AgentHookEvent(params: active)?.stopHookActive == true)
        #expect(AgentHookEvent(params: active)?.message == "done")
        let first = AgentHookEvent.params(event: "Stop", surfaceID: id, payload: Data(#"{"stop_hook_active":false}"#.utf8))
        #expect(AgentHookEvent(params: first)?.stopHookActive == false)
        let out = try #require(JSONSerialization.jsonObject(with: Data(AgentHookEvent.stopBlockOutput(reason: "do \"it\"").utf8)) as? [String: String])
        #expect(out == ["decision": "block", "reason": "do \"it\""])
    }

    @Test func theLeadsLogSaysWhichTeammatesItHasHeardFrom() {
        func entry(_ type: String, _ stamp: String, _ content: String) -> String {
            let data = try! JSONSerialization.data(withJSONObject: ["type": type, "timestamp": stamp, "message": ["role": "user", "content": content]])
            return String(decoding: data, as: UTF8.self)
        }
        let report = { (name: String) in "Another Claude session sent a message:\n<teammate-message teammate_id=\"\(name)\" color=\"blue\">\n{\"type\":\"idle_notification\",\"from\":\"\(name)\"}\n</teammate-message>\n\nThis came from another session" }
        let log = [
            entry("user", "2026-12-08T00:53:00.000Z", "open 2 subagents, one called teammate-message teammate_id"),
            entry("user", "2026-12-08T00:53:10.173Z", report("red")),
            "not json at all <teammate-message teammate_id=\"ghost\">",
            entry("assistant", "2026-12-08T00:53:11.000Z", report("fake")),
            entry("user", "2026-12-08T00:53:12Z", report("blue") + report("red"))
        ].joined(separator: "\n")
        let heard = TeammateReports.latest(inTranscript: log)
        #expect(Set(heard.keys) == ["red", "blue"])
        #expect(heard["red"] == heard["blue"])
        #expect(heard["red"] == ISO8601DateFormatter().date(from: "2026-12-08T00:53:12Z"))
        #expect(TeammateReports.decode(TeammateReports.encode(heard)) == heard)
        #expect(TeammateReports.latest(inTranscript: "").isEmpty)
        // A name with "=" in it survives the trip.
        let odd = ["a=b": Date(timeIntervalSince1970: 12.5)]
        #expect(TeammateReports.decode(TeammateReports.encode(odd)) == odd)
    }

    @Test func aSubWorkspaceIsListedStraightUnderItsParent() {
        // a, b(child of a), c
        #expect(SubWorkspaces.insertionIndex(order: ["a", "c"], parents: [nil, nil], parent: "a") == 1)
        #expect(SubWorkspaces.insertionIndex(order: ["a", "b", "c"], parents: [nil, "a", nil], parent: "a") == 2)
        #expect(SubWorkspaces.insertionIndex(order: ["a", "c"], parents: [nil, nil], parent: "c") == 2)
        // Another parent's child does not count as ours.
        #expect(SubWorkspaces.insertionIndex(order: ["a", "c", "d"], parents: [nil, nil, "c"], parent: "a") == 1)
        #expect(SubWorkspaces.insertionIndex(order: ["a"], parents: [nil], parent: "zz") == nil)
        #expect(SubWorkspaces.insertionIndex(order: ["a", "b"], parents: [nil], parent: "a") == nil)
        #expect(SubWorkspaces.splitsSideBySide(existingPanes: 1) && !SubWorkspaces.splitsSideBySide(existingPanes: 2))
    }
}
