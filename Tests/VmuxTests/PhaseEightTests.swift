import Testing
import AppKit
import Foundation
@testable import VmuxApp

/// A terminal engine with no terminal library behind it. That it compiles and can stand in
/// for the real one is the point: the app depends on the protocol alone.
@MainActor
final class FakeTerminalEngine: TerminalEngine {
    let surfaceID = UUID()
    var paneID = UUID()
    var workspaceID = UUID()
    let hostView = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 200))
    var backgroundColor = NSColor.black
    var shellPID: pid_t? = nil
    var onTitleChange: ((String) -> Void)?
    var onDirectoryChange: ((String) -> Void)?
    var onNotification: ((String, String, String) -> Void)?
    var onProcessExit: ((Int32?) -> Void)?
    var onFocusRequest: (() -> Void)?
    var onFilesDropped: (([URL]) -> Void)?

    var sent: [String] = []
    var lines: [String] = []

    func respawn(cwd: String?, command: String, extraEnv: [String: String]) { sent.append("respawn:" + command) }
    func terminate() { onProcessExit?(0) }
    func sendText(_ text: String) { sent.append(text) }
    func pasteText(_ text: String) { sendText(text) }
    func sendKey(_ key: String) { sent.append("key:" + key) }
    func readScreenText(maxLines: Int) -> String { lines.suffix(maxLines).joined(separator: "\n") }
    func latestNonEmptyLine() -> String { lines.last { !$0.isEmpty } ?? "" }
    func visibleText() -> String { lines.joined(separator: "\n") }
    func focus() {}
    func setFontSize(_ size: CGFloat) {}
    func clearScrollback() { lines.removeAll() }
    func refreshSizeAndDisplay() {}
    func search(_ query: String, forward: Bool, restart: Bool) -> TerminalSearchResult {
        let total = lines.filter { $0.contains(query) }.count
        return total == 0 ? .none : TerminalSearchResult(found: true, current: total, total: total)
    }
    func clearSearch() {}
}

@Suite struct TerminalEngineSeamTests {
    @Test @MainActor func anEngineWithoutSwiftTermSatisfiesTheApp() {
        let fake = FakeTerminalEngine()
        fake.lines = ["one", "two needle", "", "three needle"]
        let engine: any TerminalEngine = fake

        engine.sendText("ls\n")
        engine.sendKey("enter")
        engine.respawn(cwd: nil, command: "claude", extraEnv: [:])
        #expect(fake.sent == ["ls\n", "key:enter", "respawn:claude"])
        #expect(engine.readScreenText() == "one\ntwo needle\n\nthree needle")
        #expect(engine.readScreenText(maxLines: 1) == "three needle")
        #expect(engine.search("needle", forward: true, restart: true) == TerminalSearchResult(found: true, current: 2, total: 2))
        #expect(engine.search("absent", forward: true, restart: true) == .none)
        #expect(!engine.isInWindow && !engine.isFirstResponder)

        var exited: Int32? = -1
        engine.onProcessExit = { exited = $0 }
        engine.terminate()
        #expect(exited == 0)
    }

    @Test func engineNamesResolveWithAWarningWhenUnknown() {
        #expect(TerminalEngineKind.resolve(nil).kind == .swiftTerm)
        #expect(TerminalEngineKind.resolve(nil).warning == nil)
        #expect(TerminalEngineKind.resolve(" SwiftTerm ").kind == .swiftTerm)
        let unknown = TerminalEngineKind.resolve("ghostty")
        #expect(unknown.kind == .swiftTerm)
        #expect(unknown.warning?.contains("ghostty") == true)
    }

    /// The seam only holds if nothing else reaches past it.
    @Test func onlyTheSwiftTermEngineImportsSwiftTerm() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        var offenders: [String] = []
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)
        while let url = files?.nextObject() as? URL {
            guard url.pathExtension == "swift", url.lastPathComponent != "TerminalPaneController.swift" else { continue }
            let text = try String(contentsOf: url, encoding: .utf8)
            if text.split(separator: "\n").contains(where: { $0.trimmingCharacters(in: .whitespaces) == "import SwiftTerm" }) {
                offenders.append(url.lastPathComponent)
            }
        }
        #expect(offenders.isEmpty, "these files import SwiftTerm directly: \(offenders)")
    }
}
