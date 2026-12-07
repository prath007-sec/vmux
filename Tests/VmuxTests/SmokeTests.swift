import Testing
import Foundation
import VmuxProtocol
@testable import VmuxApp

@Suite struct SmokeTests {
    @Test func requestRoundTrips() throws {
        let req = VmuxRequest(id: "1", command: "ping", params: ["a": "b"])
        let data = try JSONEncoder().encode(req)
        let back = try JSONDecoder().decode(VmuxRequest.self, from: data)
        #expect(back.command == "ping")
        #expect(back.params["a"] == "b")
    }

    @Test func splitTreeIsReachable() {
        let id = UUID()
        let node = SplitNode.leaf(paneID: id)
        #expect(node.contains(paneID: id))
    }
}

@Suite struct PaletteSelectionTests {
    @Test func staysInsideTheList() {
        #expect(PaletteSelection.moved(from: 0, by: 1, count: 3) == 1)
        #expect(PaletteSelection.moved(from: 2, by: 1, count: 3) == 2)
        #expect(PaletteSelection.moved(from: 0, by: -1, count: 3) == 0)
        #expect(PaletteSelection.moved(from: 5, by: 1, count: 0) == 0)
    }
}
