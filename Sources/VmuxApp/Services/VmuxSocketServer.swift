import Foundation
import Darwin
import VmuxProtocol

/// Unix-domain control socket: one JSON request line in, one JSON response line out, then close.
///
/// - Each connection is served on its own work item, so a client that connects and never
///   writes cannot hold up the others; it is dropped after `readTimeout`. Connections are
///   driven by readiness events, so none of them ties up a thread while it waits.
/// - Only processes running as the same user are served.
/// - A socket another live instance is listening on is never taken over.
final class VmuxSocketServer {
    /// Order in which the current request's connection was accepted (1, 2, 3, ...); 0 outside
    /// a request. Requests are handled concurrently, so a handler that must not apply an
    /// older message over a newer one compares these.
    @TaskLocal static var connectionSequence: UInt64 = 0

    enum StartError: Error, LocalizedError {
        case pathTooLong
        case socketInUse(String)
        case notASocket(String)

        var errorDescription: String? {
            switch self {
            case .pathTooLong: return "Socket path too long"
            case .socketInUse(let path): return "Another vmux instance is already listening on \(path)"
            case .notASocket(let path): return "\(path) exists and is not a socket"
            }
        }
    }

    private let socketPath: String
    fileprivate let readTimeout: TimeInterval
    fileprivate let idleTimeout: TimeInterval
    fileprivate let eventBus: VmuxEventBus?
    fileprivate let maxLineBytes: Int
    fileprivate let handler: @MainActor (VmuxRequest) async -> VmuxResponse
    private var serverFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    /// Inode of the socket file this instance created; guards against unlinking someone else's.
    private var boundInode: ino_t?
    /// Only touched on `acceptQueue`.
    private var acceptedCount: UInt64 = 0
    private let acceptQueue = DispatchQueue(label: "dev.vmux.socket-server.accept", qos: .userInitiated)
    fileprivate let clientQueue = DispatchQueue(label: "dev.vmux.socket-server.clients", qos: .userInitiated, attributes: .concurrent)

    init(
        socketPath: String,
        readTimeout: TimeInterval = 5,
        idleTimeout: TimeInterval = 30,
        eventBus: VmuxEventBus? = nil,
        maxLineBytes: Int = 4 * 1024 * 1024,
        handler: @escaping @MainActor (VmuxRequest) async -> VmuxResponse
    ) {
        self.socketPath = socketPath
        self.readTimeout = readTimeout
        self.idleTimeout = idleTimeout
        self.eventBus = eventBus
        self.maxLineBytes = maxLineBytes
        self.handler = handler
    }

    func start() throws {
        guard var addr = Self.makeAddress(socketPath) else {
            throw StartError.pathTooLong
        }

        Self.prepareParentDirectory(for: socketPath)

        // A file may already be there. If something answers on it, it belongs to a running
        // instance and must be left alone; otherwise it is a leftover from a crash.
        var existing = stat()
        if lstat(socketPath, &existing) == 0 {
            guard (existing.st_mode & S_IFMT) == S_IFSOCK else {
                // Never delete something that is not a socket.
                throw StartError.notASocket(socketPath)
            }
            if Self.somethingIsListening(on: addr) {
                throw StartError.socketInUse(socketPath)
            }
            unlink(socketPath)
        }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            let err = errno
            close(fd)
            throw POSIXError(POSIXErrorCode(rawValue: err) ?? .EADDRINUSE)
        }

        // Owner-only before the socket starts accepting.
        _ = chmod(socketPath, mode_t(0o600))

        var created = stat()
        if lstat(socketPath, &created) == 0 {
            boundInode = created.st_ino
        }

        guard listen(fd, 128) == 0 else {
            let err = errno
            close(fd)
            unlinkIfOwned()
            throw POSIXError(POSIXErrorCode(rawValue: err) ?? .EIO)
        }

        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        self.serverFD = fd

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
        source.setEventHandler { [weak self] in
            self?.acceptPendingConnections(serverFD: fd)
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()
        self.acceptSource = source
    }

    func stop() {
        acceptSource?.cancel()
        acceptSource = nil
        serverFD = -1
        unlinkIfOwned()
    }

    /// Test hook: stop listening but leave the socket file behind, as a crash would.
    func abandonForTesting() {
        acceptSource?.cancel()
        acceptSource = nil
        serverFD = -1
        boundInode = nil
    }

    var isHealthyOnDisk: Bool {
        guard serverFD >= 0, let boundInode else { return false }
        var st = stat()
        guard lstat(socketPath, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFSOCK && st.st_ino == boundInode
    }

    // MARK: - Setup helpers

    private func unlinkIfOwned() {
        guard let inode = boundInode else { return }
        boundInode = nil
        var st = stat()
        if lstat(socketPath, &st) == 0, st.st_ino == inode {
            unlink(socketPath)
        }
    }

    private static func makeAddress(_ path: String) -> sockaddr_un? {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = path.utf8CString
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= maxLen else { return nil }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { dest in
                for i in 0..<pathBytes.count {
                    dest[i] = pathBytes[i]
                }
            }
        }
        return addr
    }

    /// Creates the socket's directory when missing, private to the user. An existing
    /// directory (such as /tmp) is left as it is.
    private static func prepareParentDirectory(for path: String) {
        let dir = (path as NSString).deletingLastPathComponent
        guard !dir.isEmpty, !FileManager.default.fileExists(atPath: dir) else { return }
        try? FileManager.default.createDirectory(
            atPath: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
    }

    private static func somethingIsListening(on address: sockaddr_un) -> Bool {
        let probe = socket(AF_UNIX, SOCK_STREAM, 0)
        guard probe >= 0 else { return false }
        defer { close(probe) }
        var addr = address
        let rc = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                connect(probe, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        return rc == 0
    }

    // MARK: - Connections

    private func acceptPendingConnections(serverFD fd: Int32) {
        while true {
            let clientFD = accept(fd, nil, nil)
            if clientFD < 0 {
                break
            }

            // Same-user peers only.
            var peerUID: uid_t = 0
            var peerGID: gid_t = 0
            guard getpeereid(clientFD, &peerUID, &peerGID) == 0, peerUID == geteuid() else {
                close(clientFD)
                continue
            }
            if Self.accessMode == .descendants, !Self.peerIsDescendant(clientFD) {
                close(clientFD)
                continue
            }

            // macOS refuses this option once the peer has hung up, which a client that sends
            // and leaves at once (the shell integration) often has by now. Writing to such a
            // socket would raise SIGPIPE and end the app, so it gets no reply at all.
            var noSigPipe: Int32 = 1
            let canReply = setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size)) == 0

            let seconds = Int(readTimeout)
            var timeout = timeval(
                tv_sec: seconds,
                tv_usec: Int32((readTimeout - TimeInterval(seconds)) * 1_000_000)
            )
            setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            setsockopt(clientFD, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

            acceptedCount += 1
            let sequence = acceptedCount
            let connection = Connection(server: self, fd: clientFD, sequence: sequence, canReply: canReply)
            connection.start()
        }
    }

    /// One client connection, driven by read-readiness events so that no thread waits on it.
    /// It takes any number of request lines, answering each in turn, until the client hangs
    /// up or goes quiet. `subscribe` hands the socket to the event bus instead.
    ///
    /// Everything here runs on the connection's own serial queue.
    private final class Connection: @unchecked Sendable {
        private let server: VmuxSocketServer
        private let fd: Int32
        private let sequence: UInt64
        private let canReply: Bool
        private let queue: DispatchQueue
        private var source: DispatchSourceRead?
        private var sourceSuspended = false
        private var timer: DispatchSourceTimer?
        private var buffer = Data()
        private var served = 0
        private var peerClosed = false
        private var finished = false
        /// Set when the socket has been given to the event bus and must not be closed here.
        private var handedOver = false

        init(server: VmuxSocketServer, fd: Int32, sequence: UInt64, canReply: Bool) {
            self.server = server
            self.fd = fd
            self.sequence = sequence
            self.canReply = canReply
            self.queue = DispatchQueue(label: "dev.vmux.socket-server.connection", target: server.clientQueue)
        }

        /// Returns at once, so the accept loop is not held up by setting the connection up.
        func start() {
            queue.async { self.begin() }
        }

        private func begin() {
            let flags = fcntl(fd, F_GETFL, 0)
            _ = fcntl(fd, F_SETFL, (flags < 0 ? 0 : flags) | O_NONBLOCK)
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            // The closures keep the connection alive until it finishes.
            source.setEventHandler { self.readAvailable() }
            source.setCancelHandler { if !self.handedOver { close(self.fd) } }
            self.source = source
            armTimer(server.readTimeout)
            source.resume()
        }

        private func armTimer(_ seconds: TimeInterval) {
            timer?.cancel()
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + seconds)
            timer.setEventHandler { self.timedOut() }
            timer.resume()
            self.timer = timer
        }

        private func timedOut() {
            guard !finished, !sourceSuspended else { return }
            // Whatever arrived without a newline is taken as a final line.
            peerClosed = true
            processBuffer()
        }

        private func readAvailable() {
            guard !finished else { return }
            var chunk = [UInt8](repeating: 0, count: 16 * 1024)
            while true {
                let n = read(fd, &chunk, chunk.count)
                if n > 0 {
                    buffer.append(contentsOf: chunk[0..<n])
                    if buffer.count > server.maxLineBytes, buffer.firstIndex(of: UInt8(ascii: "\n")) == nil {
                        reply(.failure(id: "unknown", error: "Request too large"), v2: false)
                        finish()
                        return
                    }
                } else if n < 0, errno == EINTR {
                    continue
                } else if n < 0, errno == EAGAIN || errno == EWOULDBLOCK {
                    break
                } else {
                    peerClosed = true
                    break
                }
            }
            processBuffer()
        }

        private static func isBlank(_ data: Data) -> Bool {
            data.allSatisfy { $0 == UInt8(ascii: " ") || $0 == UInt8(ascii: "\r") || $0 == UInt8(ascii: "\t") || $0 == UInt8(ascii: "\n") }
        }

        private func processBuffer() {
            while !finished {
                let line: Data
                if let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                    line = buffer.subdata(in: buffer.startIndex..<newline)
                    buffer = buffer.subdata(in: buffer.index(after: newline)..<buffer.endIndex)
                } else if peerClosed, !Self.isBlank(buffer) {
                    line = buffer
                    buffer = Data()
                } else {
                    if peerClosed { finish() }
                    return
                }
                if Self.isBlank(line) { continue }
                handle(line)
                return // continues from `handle` once the reply has gone out
            }
        }

        private func handle(_ line: Data) {
            guard line.count <= server.maxLineBytes else {
                reply(.failure(id: "unknown", error: "Request too large"), v2: false)
                finish()
                return
            }
            guard let request = try? JSONDecoder().decode(VmuxRequest.self, from: line) else {
                reply(.failure(id: "unknown", error: "Invalid JSON request", code: "invalid_request"), v2: false)
                afterReply()
                return
            }
            if request.command == "subscribe" || request.command == "events.stream" {
                guard canReply, let bus = server.eventBus else {
                    finish()
                    return
                }
                let prefixes = (request.params["names"] ?? "").split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                // The bus writes with ordinary blocking calls, bounded by the send timeout.
                let flags = fcntl(fd, F_GETFL, 0)
                _ = fcntl(fd, F_SETFL, flags & ~O_NONBLOCK)
                handedOver = true
                finish()
                bus.attach(fd: fd, afterSeq: request.params["after_seq"].flatMap { UInt64($0) }, prefixes: prefixes)
                return
            }

            // Stop reading while the request is handled, so requests are answered in order.
            source?.suspend()
            sourceSuspended = true
            timer?.cancel()
            let handler = server.handler
            let sequence = self.sequence
            Task {
                let response = await VmuxSocketServer.$connectionSequence.withValue(sequence) { await handler(request) }
                self.queue.async {
                    self.source?.resume()
                    self.sourceSuspended = false
                    self.reply(response, v2: request.isV2)
                    self.afterReply()
                }
            }
        }

        private func afterReply() {
            served += 1
            guard !finished else { return }
            if !canReply {
                finish()
                return
            }
            // After its first request a client may hold the connection open between requests.
            armTimer(server.idleTimeout)
            processBuffer()
        }

        private func reply(_ response: VmuxResponse, v2: Bool) {
            guard canReply, !finished else { return }
            guard var data = v2 ? response.encodedV2() : (try? JSONEncoder().encode(response)) else { return }
            data.append(UInt8(ascii: "\n"))
            let deadline = Date().addingTimeInterval(server.readTimeout)
            data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                var sent = 0
                while sent < data.count {
                    let n = write(fd, base.advanced(by: sent), data.count - sent)
                    if n > 0 {
                        sent += n
                    } else if n < 0, errno == EINTR {
                        continue
                    } else if n < 0, errno == EAGAIN || errno == EWOULDBLOCK {
                        // The client is not reading fast enough; wait for room, but not forever.
                        let remaining = Int32(max(0, deadline.timeIntervalSinceNow) * 1000)
                        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                        if remaining == 0 || poll(&pfd, 1, remaining) <= 0 { break }
                    } else {
                        break
                    }
                }
            }
        }

        private func finish() {
            guard !finished else { return }
            finished = true
            timer?.cancel()
            timer = nil
            if let source {
                // A suspended source never runs its cancel handler.
                if sourceSuspended { source.resume() }
                sourceSuspended = false
                source.cancel()
            }
            source = nil
        }
    }

    // MARK: - Access

    enum AccessMode: String {
        /// Any process running as the same user (the default).
        case sameUser
        /// Only processes started from inside the app: its shells and what they run.
        case descendants
    }

    /// Set from the environment (`VMUX_SOCKET_ACCESS`) or the config file.
    nonisolated(unsafe) static var accessMode: AccessMode =
        AccessMode(rawValue: ProcessInfo.processInfo.environment["VMUX_SOCKET_ACCESS"] ?? "") ?? .sameUser

    private static func peerIsDescendant(_ fd: Int32) -> Bool {
        var pid: pid_t = 0
        var len = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &len) == 0, pid > 0 else { return false }
        return isDescendant(pid, of: getpid())
    }

    static func isDescendant(_ pid: pid_t, of ancestor: pid_t) -> Bool {
        var current = pid
        let infoSize = Int32(MemoryLayout<proc_bsdinfo>.stride)
        for _ in 0..<64 {
            if current == ancestor { return true }
            if current <= 1 { return false }
            var info = proc_bsdinfo()
            guard proc_pidinfo(current, PROC_PIDTBSDINFO, 0, &info, infoSize) == infoSize else { return false }
            current = pid_t(info.pbi_ppid)
        }
        return false
    }
}
