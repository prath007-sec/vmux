import Testing
import Foundation
import Darwin
@testable import VmuxProtocol
@testable import VmuxApp

/// Reads newline-delimited frames from a socket.
final class LineReader {
    let fd: Int32
    private var buffer = Data()
    init(fd: Int32) { self.fd = fd }

    func send(_ text: String) {
        let bytes = Array((text + "\n").utf8)
        _ = bytes.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
    }

    /// The next line as a JSON object, or nil on timeout or close.
    func next() -> [String: Any]? {
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            if let nl = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                let line = buffer.subdata(in: buffer.startIndex..<nl)
                buffer = buffer.subdata(in: buffer.index(after: nl)..<buffer.endIndex)
                return (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
            }
            let n = read(fd, &chunk, chunk.count)
            if n <= 0 { return nil }
            buffer.append(contentsOf: chunk[0..<n])
        }
    }
}

@Suite struct WireFormatTests {
    @Test func v1RequestStillDecodes() throws {
        let req = try JSONDecoder().decode(VmuxRequest.self, from: Data(#"{"id":"a","command":"send","params":{"text":"hi"}}"#.utf8))
        #expect(req.id == "a" && req.command == "send" && req.params == ["text": "hi"] && !req.isV2)
    }

    @Test func v2RequestTakesTypedParamsAndNumericID() throws {
        let line = #"{"id":7,"method":"send","params":{"text":"hi","newline":false,"count":3,"skip":null,"tags":["a"]}}"#
        let req = try JSONDecoder().decode(VmuxRequest.self, from: Data(line.utf8))
        #expect(req.isV2)
        #expect(req.id == "7" && req.command == "send")
        #expect(req.params == ["text": "hi", "newline": "false", "count": "3", "tags": #"["a"]"#])
    }

    @Test func v2ReplyShapes() throws {
        let ok = try JSONSerialization.jsonObject(with: VmuxResponse.success(id: "1", data: .object(["n": .int(2)])).encodedV2()) as? [String: Any]
        #expect(ok?["ok"] as? Bool == true)
        #expect((ok?["result"] as? [String: Any])?["n"] as? Int == 2)
        #expect(ok?["error"] == nil)

        let bad = try JSONSerialization.jsonObject(with: VmuxResponse.failure(id: "1", error: "Workspace not found").encodedV2()) as? [String: Any]
        let error = bad?["error"] as? [String: Any]
        #expect(bad?["ok"] as? Bool == false)
        #expect(error?["code"] as? String == "not_found")
        #expect(error?["message"] as? String == "Workspace not found")
        #expect(VmuxResponse.inferCode(from: "Unknown command: x") == "unknown_method")
        #expect(VmuxResponse.inferCode(from: "Missing key") == "invalid_params")
    }

    @Test func oldClientsCanStillReadReplies() throws {
        // A v1 reply gains an optional field; decoding one without it must keep working.
        let old = try JSONDecoder().decode(VmuxResponse.self, from: Data(#"{"id":"x","ok":false,"error":"nope"}"#.utf8))
        #expect(old.code == nil && old.error == "nope")
    }
}

@Suite(.serialized) struct ConnectionTests {
    func makeServer(_ path: String, bus: VmuxEventBus? = nil) -> VmuxSocketServer {
        VmuxSocketServer(socketPath: path, eventBus: bus) { req in
            req.command == "ping"
                ? .success(id: req.id, data: .object(["pong": .bool(true)]))
                : .failure(id: req.id, error: "Unknown command: \(req.command)", code: "unknown_method")
        }
    }

    @Test func oneConnectionServesSeveralRequestsInBothFormats() throws {
        let path = TestSocket.tempPath()
        let server = makeServer(path)
        try server.start()
        defer { server.stop(); TestSocket.cleanUp(path) }
        let fd = TestSocket.connect(path)
        #expect(fd >= 0)
        defer { close(fd) }
        let conn = LineReader(fd: fd)

        conn.send(#"{"id":"1","command":"ping","params":{}}"#)
        let first = conn.next()
        #expect(first?["id"] as? String == "1" && first?["ok"] as? Bool == true)
        #expect(first?["data"] != nil)

        conn.send(#"{"id":2,"method":"ping"}"#)
        let second = conn.next()
        #expect(second?["id"] as? String == "2")
        #expect((second?["result"] as? [String: Any])?["pong"] as? Bool == true)

        conn.send(#"{"id":3,"method":"nope"}"#)
        let third = conn.next()
        #expect(((third?["error"]) as? [String: Any])?["code"] as? String == "unknown_method")

        // Two requests written together are answered in order.
        conn.send(#"{"id":"a","command":"ping"}"# + "\n" + #"{"id":"b","command":"ping"}"#)
        #expect(conn.next()?["id"] as? String == "a")
        #expect(conn.next()?["id"] as? String == "b")

        conn.send("this is not json")
        #expect(conn.next()?["ok"] as? Bool == false)
        // ...and the connection is still usable afterwards.
        conn.send(#"{"id":"z","command":"ping"}"#)
        #expect(conn.next()?["id"] as? String == "z")
    }

    @Test func subscribersGetAckReplayAndLiveEvents() throws {
        let path = TestSocket.tempPath()
        let bus = VmuxEventBus(capacity: 5, heartbeatInterval: 0)
        let server = makeServer(path, bus: bus)
        try server.start()
        defer { bus.closeAll(); server.stop(); TestSocket.cleanUp(path) }
        let ws = UUID()
        bus.publish("surface.prompt", payload: ["cwd": "/a"])            // seq 1
        bus.publish("agent.hook.Stop", workspaceID: ws)                  // seq 2
        bus.publish("agent.hook.Notification")                           // seq 3

        let fd = TestSocket.connect(path)
        defer { close(fd) }
        let conn = LineReader(fd: fd)
        conn.send(#"{"id":"s","method":"subscribe","params":{"after_seq":1,"names":"agent"}}"#)

        let ack = conn.next()
        #expect(ack?["type"] as? String == "ack")
        #expect(ack?["boot_id"] as? String == bus.bootID)
        #expect(ack?["latest_seq"] as? Int == 3)
        #expect(ack?["replay_count"] as? Int == 2)
        #expect(ack?["gap"] as? Bool == false)

        let replayed = [conn.next(), conn.next()]
        #expect(replayed.map { $0?["seq"] as? Int } == [2, 3])
        #expect(replayed[0]?["workspace_id"] as? String == ws.uuidString)

        // Wait until the server has handed the socket over, then publish live.
        let deadline = Date().addingTimeInterval(2)
        while bus.subscriberCount == 0, Date() < deadline { usleep(10_000) }
        bus.publish("surface.command")                                   // filtered out
        bus.publish("agent.hook.SessionEnd", payload: ["state": "none"]) // seq 5
        let live = conn.next()
        #expect(live?["name"] as? String == "agent.hook.SessionEnd")
        #expect(live?["seq"] as? Int == 5)
        #expect((live?["payload"] as? [String: String])?["state"] == "none")
    }

    @Test func aSubscriberThatFellTooFarBehindIsToldAboutTheGap() throws {
        let path = TestSocket.tempPath()
        let bus = VmuxEventBus(capacity: 3, heartbeatInterval: 0)
        let server = makeServer(path, bus: bus)
        try server.start()
        defer { bus.closeAll(); server.stop(); TestSocket.cleanUp(path) }
        for i in 1...10 { bus.publish("tick", payload: ["i": "\(i)"]) }

        let fd = TestSocket.connect(path)
        defer { close(fd) }
        let conn = LineReader(fd: fd)
        conn.send(#"{"id":"s","command":"subscribe","params":{"after_seq":"2"}}"#)
        let ack = conn.next()
        #expect(ack?["gap"] as? Bool == true)
        #expect(ack?["oldest_seq"] as? Int == 8)
        #expect(ack?["replay_count"] as? Int == 3)
    }

    @Test func aSubscriberThatLeavesIsForgotten() throws {
        let path = TestSocket.tempPath()
        let bus = VmuxEventBus(capacity: 5, heartbeatInterval: 0)
        let server = makeServer(path, bus: bus)
        try server.start()
        defer { bus.closeAll(); server.stop(); TestSocket.cleanUp(path) }
        let fd = TestSocket.connect(path)
        let conn = LineReader(fd: fd)
        conn.send(#"{"id":"s","command":"subscribe"}"#)
        #expect(conn.next()?["type"] as? String == "ack")
        close(fd)
        // Writes to the vanished subscriber fail and it is dropped; the process survives.
        let deadline = Date().addingTimeInterval(3)
        while bus.subscriberCount > 0, Date() < deadline {
            bus.publish("tick")
            usleep(20_000)
        }
        #expect(bus.subscriberCount == 0)
    }
}

@Suite struct EventBusLogicTests {
    @Test func nameFilters() {
        #expect(VmuxEventBus.matches("agent.hook.Stop", prefixes: []))
        #expect(VmuxEventBus.matches("agent.hook.Stop", prefixes: ["agent"]))
        #expect(VmuxEventBus.matches("agent.hook.Stop", prefixes: ["agent.hook.Stop"]))
        #expect(!VmuxEventBus.matches("agents.x", prefixes: ["agent"]))
        #expect(!VmuxEventBus.matches("surface.prompt", prefixes: ["agent", "sidebar"]))
    }

    @Test func descendantCheckWalksParents() {
        #expect(VmuxSocketServer.isDescendant(getpid(), of: getpid()))
        #expect(VmuxSocketServer.isDescendant(getpid(), of: getppid()))
        #expect(!VmuxSocketServer.isDescendant(getppid(), of: getpid()))
        #expect(!VmuxSocketServer.isDescendant(1, of: getpid()))
    }
}
