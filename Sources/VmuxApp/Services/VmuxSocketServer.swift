import Foundation
import Darwin
import VmuxProtocol

/// Unix-domain control socket: one JSON request line in, one JSON response line out, then close.
///
/// - Each connection is served on its own work item, so a client that connects and never
///   writes cannot hold up the others; it is dropped after `readTimeout`.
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
    private let readTimeout: TimeInterval
    private let maxLineBytes: Int
    private let handler: @MainActor (VmuxRequest) async -> VmuxResponse
    private var serverFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    /// Inode of the socket file this instance created; guards against unlinking someone else's.
    private var boundInode: ino_t?
    /// Only touched on `acceptQueue`.
    private var acceptedCount: UInt64 = 0
    private let acceptQueue = DispatchQueue(label: "dev.vmux.socket-server.accept", qos: .userInitiated)
    private let clientQueue = DispatchQueue(label: "dev.vmux.socket-server.clients", qos: .userInitiated, attributes: .concurrent)

    init(
        socketPath: String,
        readTimeout: TimeInterval = 5,
        maxLineBytes: Int = 4 * 1024 * 1024,
        handler: @escaping @MainActor (VmuxRequest) async -> VmuxResponse
    ) {
        self.socketPath = socketPath
        self.readTimeout = readTimeout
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

        guard listen(fd, 64) == 0 else {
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

            let clientFlags = fcntl(clientFD, F_GETFL, 0)
            if clientFlags >= 0 {
                _ = fcntl(clientFD, F_SETFL, clientFlags & ~O_NONBLOCK)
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
            clientQueue.async { [weak self] in
                self?.serve(fd: clientFD, sequence: sequence, canReply: canReply)
            }
        }
    }

    private func serve(fd: Int32, sequence: UInt64, canReply: Bool) {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 16 * 1024)
        var newlineIndex: Data.Index?

        // Read until newline, EOF, timeout, or the size limit.
        while newlineIndex == nil {
            let n = read(fd, &chunk, chunk.count)
            if n > 0 {
                buffer.append(contentsOf: chunk[0..<n])
                newlineIndex = buffer.firstIndex(of: UInt8(ascii: "\n"))
                if newlineIndex == nil, buffer.count > maxLineBytes {
                    if canReply { Self.send(.failure(id: "unknown", error: "Request too large"), to: fd) }
                    close(fd)
                    return
                }
            } else if n < 0, errno == EINTR {
                continue
            } else {
                break
            }
        }

        guard !buffer.isEmpty else {
            close(fd)
            return
        }
        // No newline: accept a complete line only if the peer closed its side (EOF),
        // which the read loop reports the same way as a timeout. A partial line that
        // fails to decode is answered with an error below.
        let lineData = newlineIndex.map { buffer.subdata(in: buffer.startIndex..<$0) } ?? buffer
        guard lineData.count <= maxLineBytes else {
            if canReply { Self.send(.failure(id: "unknown", error: "Request too large"), to: fd) }
            close(fd)
            return
        }

        let handler = self.handler
        Task {
            let response: VmuxResponse
            do {
                let req = try JSONDecoder().decode(VmuxRequest.self, from: lineData)
                response = await Self.$connectionSequence.withValue(sequence) { await handler(req) }
            } catch {
                response = .failure(id: "unknown", error: "Invalid JSON request: \(error.localizedDescription)")
            }
            if canReply { Self.send(response, to: fd) }
            close(fd)
        }
    }

    private static func send(_ response: VmuxResponse, to fd: Int32) {
        guard var outData = try? JSONEncoder().encode(response) else { return }
        outData.append(UInt8(ascii: "\n"))
        outData.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var totalSent = 0
            while totalSent < outData.count {
                let written = write(fd, base.advanced(by: totalSent), outData.count - totalSent)
                if written <= 0 { break }
                totalSent += written
            }
        }
    }
}
