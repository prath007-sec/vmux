import Testing
import Foundation
import VmuxProtocol

@Suite struct AgentOverviewTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    func item(_ state: AgentState?, _ offset: TimeInterval, _ id: UUID = UUID()) -> AgentOverview.Item {
        AgentOverview.Item(id: id, state: state, since: t0.addingTimeInterval(offset))
    }

    @Test func waitingAgentsComeFirstLongestWaitOnTop() {
        let idle = item(.idle, 50), working = item(.working, 40), silent = item(nil, 60)
        let waitedLong = item(.needsInput, 10), waitedShort = item(.needsInput, 30)
        let sorted = AgentOverview.sorted([idle, silent, waitedShort, working, waitedLong])
        #expect(sorted.map(\.id) == [waitedLong, waitedShort, working, idle, silent].map(\.id))
    }

    @Test func withinOtherStatesTheMostRecentChangeIsFirst() {
        let older = item(.working, 1), newer = item(.working, 9)
        #expect(AgentOverview.sorted([older, newer]).map(\.id) == [newer.id, older.id])
    }

    @Test func nextWalksThroughEveryWaitingAgentAndWraps() {
        let a = item(.needsInput, 1), b = item(.needsInput, 2), c = item(.needsInput, 3)
        let all = [c, item(.working, 0), a, b]
        #expect(AgentOverview.nextNeedingInput(all, after: nil) == a.id)
        #expect(AgentOverview.nextNeedingInput(all, after: UUID()) == a.id)
        #expect(AgentOverview.nextNeedingInput(all, after: a.id) == b.id)
        #expect(AgentOverview.nextNeedingInput(all, after: b.id) == c.id)
        #expect(AgentOverview.nextNeedingInput(all, after: c.id) == a.id)
    }

    @Test func nextIsNilWhenNobodyIsWaiting() {
        #expect(AgentOverview.nextNeedingInput([item(.working, 0), item(.idle, 1)], after: nil) == nil)
        #expect(AgentOverview.nextNeedingInput([], after: nil) == nil)
    }

    @Test func aTeammateHookReportsItsOwnPane() {
        // The lead's pane: both numbers agree, nothing to override.
        #expect(AgentHookEvent.paneNumberOverride(env: ["VMUX_SOCKET_PATH": "/s", "TMUX": "/s,1,0", "TMUX_PANE": "%1", "VMUX_SURFACE_NUM": "1"]) == nil)
        // A teammate: the lead's surface number, its own pane.
        #expect(AgentHookEvent.paneNumberOverride(env: ["VMUX_SOCKET_PATH": "/s", "TMUX": "/s,1,0", "TMUX_PANE": "%4", "VMUX_SURFACE_NUM": "1"]) == 4)
        #expect(AgentHookEvent.paneNumberOverride(env: ["VMUX_SURFACE_NUM": "1"]) == nil)
        #expect(AgentHookEvent.paneNumberOverride(env: ["TMUX_PANE": "%4"]) == nil)
        #expect(AgentHookEvent.paneNumberOverride(env: ["TMUX_PANE": "junk", "VMUX_SURFACE_NUM": "1"]) == nil)
        #expect(AgentHookEvent.paneNumberOverride(env: ["TMUX_PANE": "%0", "VMUX_SURFACE_NUM": "1"]) == nil)
    }

    @Test func groupChoicesListUsedNamesFirstWithoutRepeats() {
        #expect(WorkspaceOrder.groupChoices(inUse: []) == ["Development", "Agents", "Review"])
        #expect(WorkspaceOrder.groupChoices(inUse: ["Infra", "agents", " Infra ", ""]) == ["Infra", "agents", "Development", "Review"])
    }

    @Test func searchFindsLinesNewestFirstIgnoringCase() {
        let text = "npm install\nError: missing module\n  ok\nanother ERROR here  \nlast line"
        let hits = PaneSearch.hits(in: text, query: "error")
        #expect(hits == [PaneSearch.Hit(line: 4, text: "another ERROR here"), PaneSearch.Hit(line: 2, text: "Error: missing module")])
        #expect(PaneSearch.hits(in: text, query: "error", limit: 1).map(\.line) == [4])
        #expect(PaneSearch.hits(in: text, query: "  ").isEmpty)
        #expect(PaneSearch.hits(in: text, query: "absent").isEmpty)
    }

    @Test func aLongLineKeepsThePartAroundTheMatch() {
        let line = String(repeating: "a", count: 300) + "NEEDLE" + String(repeating: "b", count: 300)
        let hit = PaneSearch.hits(in: line, query: "needle", width: 60).first
        #expect(hit?.text.contains("NEEDLE") == true)
        #expect(hit?.text.hasPrefix("…") == true && hit?.text.hasSuffix("…") == true)
        #expect((hit?.text.count ?? 0) == 62)
        let atEnd = PaneSearch.hits(in: String(repeating: "a", count: 300) + "END", query: "end", width: 60).first
        #expect(atEnd?.text.hasSuffix("END") == true)
    }

    @Test func diffLinesAreNumberedFromTheirHunk() {
        let diff = """
        diff --git a/f.swift b/f.swift
        --- a/f.swift
        +++ b/f.swift
        @@ -10,4 +10,5 @@ func x()
         keep
        -old
        +new one
        +new two
         tail
        @@ -40 +41,2 @@
         far
        +added
        """
        let lines = DiffLine.parse(diff)
        #expect(lines.map(\.kind) == [.meta, .meta, .meta, .hunk, .context, .removed, .added, .added, .context, .hunk, .context, .added])
        #expect(lines.map(\.newLine) == [nil, nil, nil, nil, 10, nil, 11, 12, 13, nil, 41, 42])
        #expect(lines.map(\.oldLine) == [nil, nil, nil, nil, 10, 11, nil, nil, 12, nil, 40, nil])
        #expect(lines.filter(\.isCommentable).count == 7)
    }

    @Test func reviewMessageListsCommentsInFileAndLineOrder() {
        let lines = DiffLine.parse("@@ -1,2 +1,2 @@\n-let a = 1\n+let a = 2\n same")
        let comments = [
            ReviewComment(file: "z.swift", diffLine: lines[2], comment: " why 2? \n really"),
            ReviewComment(file: "a.swift", diffLine: lines[3], comment: "rename this"),
            ReviewComment(file: "a.swift", diffLine: lines[1], comment: "keep the old value")
        ]
        let message = ReviewComments.message(comments).split(separator: "\n").map(String.init)
        #expect(message.count == 4)
        #expect(message[0].contains("3 comments"))
        #expect(message[1] == "1. a.swift:1 (removed line) — `let a = 1` — keep the old value")
        #expect(message[2] == "2. a.swift:2 — `same` — rename this")
        #expect(message[3] == "3. z.swift:1 — `let a = 2` — why 2?   really")
        #expect(ReviewComments.message([]).isEmpty)
        #expect(ReviewComments.message([comments[1]]).hasPrefix("I reviewed your changes and have 1 comment. Please address it:"))
    }

    @Test func ciMessageNamesTheFailingChecks() {
        let text = ReviewComments.ciMessage(prNumber: 7, url: "https://x/pull/7", failing: ["build-and-test", "lint"])
        #expect(text.contains("pull request #7 (https://x/pull/7)"))
        #expect(text.contains("Failing checks: build-and-test, lint."))
        #expect(text.contains("gh pr checks 7"))
        #expect(!text.contains("\n"))
        #expect(!ReviewComments.ciMessage(prNumber: 7, url: "", failing: []).contains("Failing checks"))
    }

    @Test func severalLinesGoInAsOnePaste() {
        #expect(TerminalPaste.bytes(for: "one line") == Array("one line".utf8))
        let pasted = String(decoding: TerminalPaste.bytes(for: "a\nb"), as: UTF8.self)
        #expect(pasted == "\u{1B}[200~a\nb\u{1B}[201~")
    }

    @Test func ageReadsShort() {
        #expect(AgentOverview.age(since: t0, now: t0.addingTimeInterval(2)) == "now")
        #expect(AgentOverview.age(since: t0, now: t0.addingTimeInterval(45)) == "45s")
        #expect(AgentOverview.age(since: t0, now: t0.addingTimeInterval(125)) == "2m")
        #expect(AgentOverview.age(since: t0, now: t0.addingTimeInterval(7300)) == "2h")
        #expect(AgentOverview.age(since: t0, now: t0.addingTimeInterval(200_000)) == "2d")
        #expect(AgentOverview.age(since: t0, now: t0.addingTimeInterval(-5)) == "now")
    }
}

@Suite struct ReviewFixTests {
    @Test func realTmuxInsideAPaneIsNotMistakenForATeammate() {
        // tmux's own socket, not vmux's: its pane numbers are its own business.
        #expect(AgentHookEvent.paneNumberOverride(env: [
            "VMUX_SOCKET_PATH": "/s", "TMUX": "/private/tmp/tmux-501/default,123,0", "TMUX_PANE": "%4", "VMUX_SURFACE_NUM": "1"
        ]) == nil)
        #expect(AgentHookEvent.paneNumberOverride(env: ["VMUX_SOCKET_PATH": "/s", "TMUX_PANE": "%4", "VMUX_SURFACE_NUM": "1"]) == nil)
    }

    @Test func anIdlePromptIsNotARequestForInput() {
        let id = UUID()
        #expect(AgentHookEvent(surfaceID: id, kind: .notification, message: "x", notificationType: "idle_prompt").isIdlePrompt)
        #expect(!AgentHookEvent(surfaceID: id, kind: .notification, message: "Claude is waiting for your input", notificationType: "permission_prompt").isIdlePrompt)
        #expect(AgentHookEvent(surfaceID: id, kind: .notification, message: "Claude is waiting for your input").isIdlePrompt)
        #expect(!AgentHookEvent(surfaceID: id, kind: .notification, message: "Claude needs your permission to use Bash").isIdlePrompt)
        #expect(!AgentHookEvent(surfaceID: id, kind: .stop, message: "waiting for your input").isIdlePrompt)
        let parsed = AgentHookEvent(params: ["surface_id": id.uuidString, "event": "Notification", "notification_type": "idle_prompt"])
        #expect(parsed?.isIdlePrompt == true)
    }

    @Test func aMessageIsNeverTypedIntoAnAgentWaitingOnAQuestion() {
        let asking = UUID(), idle = UUID(), busy = UUID(), shell = UUID(), shell2 = UUID()
        #expect(AgentOverview.messageTarget([(asking, .needsInput), (busy, .working), (idle, .idle)], focused: asking) == idle)
        #expect(AgentOverview.messageTarget([(asking, .needsInput), (busy, .working)], focused: asking) == busy)
        #expect(AgentOverview.messageTarget([(asking, .needsInput)], focused: asking) == nil)
        #expect(AgentOverview.messageTarget([(asking, .needsInput), (shell, nil), (shell2, nil)], focused: shell2) == shell2)
        #expect(AgentOverview.messageTarget([(asking, .needsInput), (shell, nil)], focused: asking) == shell)
    }

    @Test func shortcutsAreShownAsKeyGlyphs() {
        #expect(ShortcutSpec.parse("cmd+shift+n")?.glyphs == "⇧⌘N")
        #expect(ShortcutSpec.parse("ctrl+opt+left")?.glyphs == "⌃⌥←")
        #expect(ShortcutSpec.parse("cmd+,")?.glyphs == "⌘,")
    }

    @Test func anAgentsTerminalTitleBecomesATabName() {
        #expect(AgentOverview.title(fromTerminalTitle: "✳ Red and blue subagents") == "Red and blue subagents")
        #expect(AgentOverview.title(fromTerminalTitle: "⠂ Claude Code") == "Claude Code")
        #expect(AgentOverview.title(fromTerminalTitle: "  2 files changed ") == "2 files changed")
        #expect(AgentOverview.title(fromTerminalTitle: "✳ ") == nil)
        #expect(AgentOverview.title(fromTerminalTitle: "") == nil)
        #expect(AgentOverview.title(fromTerminalTitle: String(repeating: "a", count: 200))?.count == 80)
    }

    @Test func agentsAreRecognisedFromTheirCommand() {
        #expect(AgentBrand.identify(commandLine: "claude --resume abc") == .claude)
        #expect(AgentBrand.identify(commandLine: "/Users/me/.local/bin/agy") == .antigravity)
        #expect(AgentBrand.identify(commandLine: "node /opt/homebrew/bin/gemini -m pro") == .gemini)
        #expect(AgentBrand.identify(commandLine: "npx codex") == .codex)
        #expect(AgentBrand.identify(commandLine: "FOO=1 env cursor-agent") == .cursor)
        #expect(AgentBrand.identify(commandLine: "/Applications/Vmux.app/Contents/Resources/agent-shims/claude") == .claude)
        // Not agents: a file that happens to be named after one, a shell, nothing.
        #expect(AgentBrand.identify(commandLine: "vim claude.md") == nil)
        #expect(AgentBrand.identify(commandLine: "cat codex") == nil)
        #expect(AgentBrand.identify(commandLine: "-zsh") == nil)
        #expect(AgentBrand.identify(commandLine: "") == nil)
        #expect(AgentBrand.identify(processList: "-zsh\nnode /x/claude\nps -o args=") == .claude)
        #expect(AgentBrand.identify(processList: "-zsh\npython3 -m http.server") == nil)
    }

    @Test func subagentPanesCloseOnlyWhenEveryoneIsFinished() {
        let a = UUID(), b = UUID()
        #expect(AgentOverview.finishedSubagents(lead: .idle, subagents: [(a, .idle), (b, nil)]) == [a, b])
        #expect(AgentOverview.finishedSubagents(lead: .idle, subagents: [(a, .idle), (b, .working)]).isEmpty)
        #expect(AgentOverview.finishedSubagents(lead: .idle, subagents: [(a, .needsInput)]).isEmpty)
        #expect(AgentOverview.finishedSubagents(lead: .working, subagents: [(a, .idle)]).isEmpty)
        #expect(AgentOverview.finishedSubagents(lead: .needsInput, subagents: [(a, .idle)]).isEmpty)
        #expect(AgentOverview.finishedSubagents(lead: .idle, subagents: []).isEmpty)
    }

    @Test func aSidebarMessageIsShownWithoutMarkdownMarks() {
        let raw = "Both are done:\n\n- `green` said **green**\n- `yellow` said **yellow**\n\n## Notes\nNo files were read."
        #expect(AgentOverview.plainMessage(raw) == "Both are done:\n• green said green\n• yellow said yellow\nNotes\nNo files were read.")
        #expect(AgentOverview.plainMessage("plain words") == "plain words")
        #expect(AgentOverview.plainMessage("") == "")
    }
}
