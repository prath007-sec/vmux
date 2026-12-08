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
        #expect(args[2] == "--append-system-prompt" && args[3] == AgentWrapper.teamGuidance)
        #expect(args.last == "--continue")
        #expect(AgentWrapper.teamGuidance.contains("name") && !AgentWrapper.teamGuidance.contains("\n"))
    }

    @Test func theUsersOwnChoicesAreKept() {
        let mode = AgentWrapper.teamArguments(args: ["--teammate-mode", "in-process"], env: pane)
        #expect(mode.filter { $0 == "--teammate-mode" }.count == 1)
        #expect(mode.contains("--append-system-prompt"))
        let prompt = AgentWrapper.teamArguments(args: ["--append-system-prompt=mine"], env: pane)
        #expect(!prompt.contains(AgentWrapper.teamGuidance))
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
}
