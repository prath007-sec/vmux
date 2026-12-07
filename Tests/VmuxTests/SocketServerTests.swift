import Testing
import Foundation
import Darwin
import VmuxProtocol
@testable import VmuxApp

/// Raw client helpers. Tests always bind a private temp path and never read VmuxDefaults.
enum TestSocket {
    static func tempPath(_ name: String = "s") -> String {
        let dir = "/tmp/vmux-test-\(getpid())-\(UInt32.random(in: 0...UInt32.max))"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        return dir + "/\(name).sock"
    }

    static func cleanUp(_ socketPath: String) {
        try? FileManager.default.removeItem(atPath: (socketPath as NSString).deletingLastPathComponent)
    }

    static func connect(_ path: String) -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return -1 }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = path.utf8CString
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: bytes.count) { dest in
                for i in 0..<bytes.count { dest[i] = bytes[i] }
            }
        }
        let rc = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if rc != 0 { close(fd); return -1 }
        var tv = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        return fd
    }

    /// Sends one request line and returns the reply line, or nil on timeout / close.
    static func roundTrip(_ path: String, command: String = "ping") -> VmuxResponse? {
        let fd = connect(path)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        guard var data = try? JSONEncoder().encode(VmuxRequest(id: "t", command: command)) else { return nil }
        data.append(UInt8(ascii: "\n"))
        let sent = data.withUnsafeBytes { write(fd, $0.baseAddress, data.count) }
        guard sent == data.count else { return nil }
        var out = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while !out.contains(UInt8(ascii: "\n")) {
            let n = read(fd, &chunk, chunk.count)
            if n <= 0 { break }
            out.append(contentsOf: chunk[0..<n])
        }
        guard let nl = out.firstIndex(of: UInt8(ascii: "\n")) else { return nil }
        return try? JSONDecoder().decode(VmuxResponse.self, from: out.subdata(in: 0..<nl))
    }

    static func makeServer(_ path: String) -> VmuxSocketServer {
        VmuxSocketServer(socketPath: path) { req in
            .success(id: req.id, data: .string(req.command))
        }
    }
}

@Suite(.serialized) struct SocketServerTests {
    @Test func answersARequest() throws {
        let path = TestSocket.tempPath()
        let server = TestSocket.makeServer(path)
        try server.start()
        defer { server.stop(); TestSocket.cleanUp(path) }
        let resp = TestSocket.roundTrip(path)
        #expect(resp?.ok == true)
        #expect(resp?.data?.stringValue == "ping")
    }

    @Test func silentClientDoesNotStallOthers() throws {
        let path = TestSocket.tempPath()
        let server = TestSocket.makeServer(path)
        try server.start()
        defer { server.stop(); TestSocket.cleanUp(path) }
        let idle = TestSocket.connect(path)   // connects and never sends
        #expect(idle >= 0)
        defer { close(idle) }
        usleep(150_000)
        let resp = TestSocket.roundTrip(path)
        #expect(resp?.ok == true, "a second client must be served while the first is silent")
    }

    @Test func secondServerDoesNotStealALiveSocket() throws {
        let path = TestSocket.tempPath()
        let first = TestSocket.makeServer(path)
        try first.start()
        defer { first.stop(); TestSocket.cleanUp(path) }
        let second = VmuxSocketServer(socketPath: path) { req in
            .success(id: req.id, data: .string("second"))
        }
        #expect(throws: (any Error).self) { try second.start() }
        second.stop()
        let resp = TestSocket.roundTrip(path)
        #expect(resp?.data?.stringValue == "ping", "the first server must still own the socket")
    }

    @Test func staleSocketFileIsReplaced() throws {
        let path = TestSocket.tempPath()
        let dead = TestSocket.makeServer(path)
        try dead.start()
        // Simulate a crash: the listener goes away but the file stays.
        dead.abandonForTesting()
        // The listening socket is closed asynchronously; wait until nothing answers.
        let gone = Date().addingTimeInterval(2)
        while Date() < gone {
            let probe = TestSocket.connect(path)
            if probe < 0 { break }
            close(probe)
            usleep(5_000)
        }
        let server = TestSocket.makeServer(path)
        try server.start()
        defer { server.stop(); TestSocket.cleanUp(path) }
        #expect(TestSocket.roundTrip(path)?.ok == true)
    }

    @Test func plainFileAtThePathIsNeverDeleted() throws {
        let path = TestSocket.tempPath()
        defer { TestSocket.cleanUp(path) }
        FileManager.default.createFile(atPath: path, contents: Data("keep".utf8))
        let server = TestSocket.makeServer(path)
        #expect(throws: (any Error).self) { try server.start() }
        #expect(FileManager.default.contents(atPath: path) == Data("keep".utf8))
    }

    @Test func socketFileIsOwnerOnly() throws {
        let path = TestSocket.tempPath()
        let server = TestSocket.makeServer(path)
        try server.start()
        defer { server.stop(); TestSocket.cleanUp(path) }
        var st = stat()
        #expect(stat(path, &st) == 0)
        #expect(st.st_mode & 0o777 == 0o600)
    }

    @Test func oversizedRequestIsRejected() throws {
        let path = TestSocket.tempPath()
        let server = VmuxSocketServer(socketPath: path, readTimeout: 2, maxLineBytes: 1024) { req in
            .success(id: req.id)
        }
        try server.start()
        defer { server.stop(); TestSocket.cleanUp(path) }
        let fd = TestSocket.connect(path)
        defer { close(fd) }
        let junk = [UInt8](repeating: UInt8(ascii: "x"), count: 8192)
        _ = junk.withUnsafeBytes { write(fd, $0.baseAddress, junk.count) }
        var chunk = [UInt8](repeating: 0, count: 4096)
        var out = Data()
        while true {
            let n = read(fd, &chunk, chunk.count)
            if n <= 0 { break }
            out.append(contentsOf: chunk[0..<n])
        }
        let text = String(decoding: out, as: UTF8.self)
        #expect(text.contains("\"ok\":false"))
    }

    @Test func idleConnectionIsClosedAfterTimeout() throws {
        let path = TestSocket.tempPath()
        let server = VmuxSocketServer(socketPath: path, readTimeout: 0.3, maxLineBytes: 1024) { req in
            .success(id: req.id)
        }
        try server.start()
        defer { server.stop(); TestSocket.cleanUp(path) }
        let fd = TestSocket.connect(path)
        defer { close(fd) }
        var byte: UInt8 = 0
        let start = Date()
        let n = read(fd, &byte, 1)   // returns 0 when the server hangs up
        #expect(n == 0)
        #expect(Date().timeIntervalSince(start) < 2.5)
    }
}

@Suite(.serialized) struct HastyClientTests {
    /// A client that sends its line and hangs up without waiting, as the shell integration
    /// does. Answering a peer that has already gone must not raise SIGPIPE, which would
    /// take the whole app down.
    @Test func clientsThatHangUpAtOnceDoNotKillTheServer() throws {
        let path = TestSocket.tempPath()
        let handled = ZshReportingTests.Captured()
        let server = VmuxSocketServer(socketPath: path) { req in
            handled.add(req)
            return .success(id: req.id)
        }
        try server.start()
        defer { server.stop(); TestSocket.cleanUp(path) }

        let line = Array(#"{"id":"x","command":"ping","params":{}}"#.utf8) + [UInt8(ascii: "\n")]
        let total = 400
        for _ in 0..<total {
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            var addr = sockaddr_un()
            addr.sun_family = sa_family_t(AF_UNIX)
            withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: 104) { dest in
                    _ = path.withCString { strlcpy(dest, $0, 104) }
                }
            }
            // A burst this tight can briefly fill the listen queue; a refused connect is retried.
            var rc: Int32 = -1
            for _ in 0..<200 {
                rc = withUnsafePointer(to: &addr) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
                }
                if rc == 0 || errno != ECONNREFUSED { break }
                usleep(2_000)
            }
            #expect(rc == 0, "connect failed with errno \(errno)")
            _ = line.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            close(fd)
        }
        let deadline = Date().addingTimeInterval(5)
        while handled.all.count < total, Date() < deadline { usleep(20_000) }
        #expect(handled.all.count == total)
    }
}
