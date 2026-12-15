import Testing
import Foundation
import AppKit
@testable import VmuxProtocol
@testable import VmuxApp

@Suite struct AgentResumeTests {
    let session = "5134A0CE-97C7-41E7-B8F6-68105E97FBE4"

    @Test func resumesAKnownClaudeSessionByID() {
        #expect(AgentResume.command(provider: "claude", sessionID: session, wasActive: true, autoResume: true)
                == "claude --resume 5134a0ce-97c7-41e7-b8f6-68105e97fbe4")
        #expect(AgentResume.command(provider: "/opt/bin/claude --model x", sessionID: session, wasActive: nil, autoResume: true)
                == "claude --resume 5134a0ce-97c7-41e7-b8f6-68105e97fbe4")
    }

    @Test func nothingIsTypedWhenOffOrWhenTheAgentHadBeenClosed() {
        #expect(AgentResume.command(provider: "claude", sessionID: session, wasActive: true, autoResume: false) == nil)
        #expect(AgentResume.command(provider: "claude", sessionID: session, wasActive: false, autoResume: true) == nil)
        #expect(AgentResume.command(provider: nil, sessionID: session, wasActive: true, autoResume: true) == nil)
    }

    @Test func aBadSessionIDNeverReachesTheShell() {
        let typed = AgentResume.command(provider: "claude", sessionID: "x; rm -rf ~", wasActive: true, autoResume: true)
        #expect(typed == "claude")
    }

    @Test func otherAgentsStartFreshAsBefore() {
        #expect(AgentResume.command(provider: "agy", sessionID: nil, wasActive: nil, autoResume: true) == "agy")
        #expect(AgentResume.command(provider: "codex", sessionID: session, wasActive: nil, autoResume: true) == "codex")
    }
}

@Suite struct StateStorageTests {
    func tempDir() throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("vmux-state-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func unchangedStateIsNotRewritten() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("sub/state.json")
        let writer = StateFileWriter()

        #expect(try writer.write(Data("one".utf8), to: file) == true)
        #expect(try writer.write(Data("one".utf8), to: file) == false)
        #expect(try writer.write(Data("two".utf8), to: file) == true)
        #expect(try String(contentsOf: file, encoding: .utf8) == "two")
        // The previous version is kept beside it.
        #expect(try String(contentsOf: dir.appendingPathComponent("sub/state.json.bak"), encoding: .utf8) == "one")
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("sub/state.json.tmp").path))

        // If the file disappears, the same contents are written again.
        try FileManager.default.removeItem(at: file)
        #expect(try writer.write(Data("two".utf8), to: file) == true)
    }

    @Test func scrollbackIsWrittenOnlyWhenChangedAndCleanedUp() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ScrollbackStore(directory: dir.appendingPathComponent("scrollback"))
        let a = UUID(), b = UUID()

        #expect(store.save([a: "alpha", b: "beta"]) == 2)
        #expect(store.save([a: "alpha", b: "beta"]) == 0)
        #expect(store.save([a: "alpha", b: "beta 2"]) == 1)
        #expect(store.load(a) == "alpha" && store.load(b) == "beta 2")

        // A closed pane's file goes away; a fresh store (after a restart) reads what is left.
        #expect(store.save([a: "alpha"]) == 0)
        let afterRestart = ScrollbackStore(directory: dir.appendingPathComponent("scrollback"))
        #expect(afterRestart.load(a) == "alpha")
        #expect(afterRestart.load(b) == nil)
    }

    func surface(_ text: String?) -> PersistedSurface {
        PersistedSurface(id: UUID(), kind: .terminal, customTitle: nil, cwd: "/tmp", urlString: "", scrollbackSnapshot: text)
    }

    @Test func scrollbackIsMovedOutOfTheSavedWorkspace() {
        let s1 = surface("hello"), s2 = surface(nil)
        let paneID = UUID()
        let ws = PersistedWorkspace(id: UUID(), customName: nil, isMarkedDone: false, root: .leaf(paneID: paneID), focusedPaneID: paneID,
                                    panes: [PersistedPaneGroup(id: paneID, selectedSurfaceID: s1.id, surfaces: [s1, s2])])
        var collected: [UUID: String] = [:]
        let stripped = ws.strippingScrollback { collected[$0] = $1 }
        #expect(collected == [s1.id: "hello"])
        #expect(stripped.panes[0].surfaces.allSatisfy { $0.scrollbackSnapshot == nil })
        #expect(stripped.panes[0].surfaces.map(\.id) == [s1.id, s2.id])
    }

    @Test func closedHistoryRoundTripsAndOldFilesStillLoad() throws {
        let s = surface(nil)
        let paneID = UUID(), wsID = UUID()
        let ws = PersistedWorkspace(id: wsID, customName: "api", isMarkedDone: false, root: .leaf(paneID: paneID), focusedPaneID: paneID,
                                    panes: [PersistedPaneGroup(id: paneID, selectedSurfaceID: s.id, surfaces: [s])])
        let history: [ClosedItemEntry] = [.surface(s, workspaceID: wsID, paneID: paneID), .workspace(ws)]
        let state = PersistedAppState(sidebarWidth: 240, showSidebar: true, agentCommand: "claude", pinnedFolders: [], dockApps: [],
                                      snippets: [], dailyTokensDate: "2026-12-07", dailyTokensTotal: 0, tokenResetCutoffTimestamp: nil,
                                      selectedWorkspaceID: wsID, workspaces: [ws], closedHistory: history)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(state)
        #expect(try encoder.encode(state) == data, "the same state must encode to the same bytes")
        let decoded = try JSONDecoder().decode(PersistedAppState.self, from: data)
        #expect(decoded.closedHistory == history)

        // A file written before these fields existed.
        var obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        obj.removeValue(forKey: "closedHistory")
        let old = try JSONDecoder().decode(PersistedAppState.self, from: JSONSerialization.data(withJSONObject: obj))
        #expect(old.closedHistory == nil)
        #expect(old.workspaces.first?.panes.first?.surfaces.first?.agentActiveAtSave == nil)
    }
}

@Suite struct ResumeOptionsTests {
    @Test func aResumedSessionKeepsItsOptionsButNotItsPrompt() {
        let id = "0f8fad5b-d9cb-469f-a165-70867728950e"
        let launch = ["--model", "haiku", "--permission-mode=plan", "fix the bug", "-p", "--continue",
                      "--resume", "old", "--dangerously-skip-permissions", "--add-dir", "/tmp/my dir"]
        #expect(AgentResume.resumeOptions(from: launch) == ["--model", "haiku", "--permission-mode=plan",
                                                              "--dangerously-skip-permissions", "--add-dir", "/tmp/my dir"])
        #expect(AgentResume.command(provider: "claude", sessionID: id, wasActive: true, autoResume: true, launchArgs: launch)
                == "claude --model haiku --permission-mode=plan --dangerously-skip-permissions --add-dir '/tmp/my dir' --resume \(id)")
        // Nothing known: as before.
        #expect(AgentResume.command(provider: "claude", sessionID: id, wasActive: true, autoResume: true) == "claude --resume \(id)")
        // Quotes cannot break out of the shell word.
        #expect(AgentResume.shellQuoted("a'b; rm -rf ~") == "'a'\\''b; rm -rf ~'")
    }

    @Test func theSessionStartHookCarriesTheLaunchOptions() {
        let event = AgentHookEvent(params: ["surface_id": UUID().uuidString, "event": "SessionStart",
                                            "launch_args": #"["--model","haiku"]"#])
        #expect(event?.launchArgs == ["--model", "haiku"])
        #expect(AgentHookEvent(params: ["surface_id": UUID().uuidString, "event": "Stop"])?.launchArgs == nil)
    }
}

@Suite struct DropTests {
    @Test func droppedPathsAreQuotedAndPasted() {
        #expect(TerminalPaste.dropped(paths: ["/tmp/a.png"]) == "/tmp/a.png ")
        #expect(TerminalPaste.dropped(paths: ["/tmp/my shot.png", "/tmp/it's.txt"]) == "'/tmp/my shot.png' '/tmp/it'\\''s.txt' ")
        #expect(TerminalPaste.pasted("x", bracketedMode: false) == Array("x".utf8))
        #expect(TerminalPaste.pasted("x", bracketedMode: true) == Array("\u{1B}[200~x\u{1B}[201~".utf8))
    }

    @MainActor @Test func aDropIsReadAsFilesAnImageALinkOrText() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("vmux-drop-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func board() -> NSPasteboard { let pb = NSPasteboard(name: .init("vmux-test-\(UUID().uuidString)")); pb.clearContents(); return pb }

        let file = folder.appendingPathComponent("notes.txt")
        try "hi".write(to: file, atomically: true, encoding: .utf8)
        let files = board(); files.writeObjects([file as NSURL])
        #expect(TerminalDrop.read(files, imageFolder: folder) == .files([file]))

        // An image with no file behind it is saved as a PNG and dropped as that file.
        let image = NSImage(size: NSSize(width: 4, height: 4)); image.lockFocus(); NSColor.red.setFill(); NSRect(x: 0, y: 0, width: 4, height: 4).fill(); image.unlockFocus()
        let pic = board(); pic.setData(image.tiffRepresentation, forType: .tiff)
        guard case .files(let saved)? = TerminalDrop.read(pic, imageFolder: folder, now: Date(timeIntervalSince1970: 1)) else {
            Issue.record("image not read"); return
        }
        #expect(saved.first?.lastPathComponent == "dropped-image-1000.png")
        #expect(NSBitmapImageRep(data: try Data(contentsOf: saved[0])) != nil)

        let link = board(); link.writeObjects([URL(string: "https://example.com/a")! as NSURL])
        #expect(TerminalDrop.read(link, imageFolder: folder) == .text("https://example.com/a "))

        let text = board(); text.setString("some words", forType: .string)
        #expect(TerminalDrop.read(text, imageFolder: folder) == .text("some words"))

        #expect(TerminalDrop.read(board(), imageFolder: folder) == nil)
    }

    @Test func bracketedPasteIsFollowedFromTheOutput() {
        var t = BracketedPasteTracker()
        #expect(!t.isOn)
        t.feed(Array("prompt \u{1B}[?2004h".utf8)); #expect(t.isOn)
        t.feed(Array("output \u{1B}[?20".utf8)); t.feed(Array("04l more".utf8)); #expect(!t.isOn)   // split across chunks
        t.feed(Array("\u{1B}[?2004l\u{1B}[?2004h".utf8)); #expect(t.isOn)   // the later one wins
        t.feed(Array("plain text".utf8)); #expect(t.isOn)
    }
}
