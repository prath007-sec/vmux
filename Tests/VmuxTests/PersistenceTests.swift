import Testing
import Foundation
@testable import VmuxApp

@Suite struct PersistenceTests {
    @Test func savedSurfaceKeepsAgentResumeFields() throws {
        let surface = SurfaceModel(
            id: UUID(),
            shortNumber: 4,
            kind: .terminal,
            customTitle: "agent",
            cwd: "/tmp",
            urlString: "",
            customCommand: nil
        )
        surface.lastAgentProvider = "claude"
        surface.lastAgentSessionID = "abc-123"
        surface.autoResumeCommand = "tmux -L vmux new-session -A -s work"

        let saved = PersistedSurface(surface: surface, scrollbackSnapshot: "last line")
        let decoded = try JSONDecoder().decode(PersistedSurface.self, from: JSONEncoder().encode(saved))

        #expect(decoded.lastAgentProvider == "claude")
        #expect(decoded.lastAgentSessionID == "abc-123")
        #expect(decoded.autoResumeCommand == "tmux -L vmux new-session -A -s work")
        #expect(decoded.scrollbackSnapshot == "last line")
        #expect(decoded.cwd == "/tmp")
    }
}
