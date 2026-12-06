import Foundation
import Darwin
import VmuxProtocol

final class VmuxSocketServer {
    private let socketPath: String
    private let handler: @MainActor (VmuxRequest) async -> VmuxResponse
    private var serverFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private let queue = DispatchQueue(label: "com.prathamverma.vmux.socket-server", qos: .userInitiated)

    init(socketPath: String, handler: @escaping @MainActor (VmuxRequest) async -> VmuxResponse) {
        self.socketPath = socketPath
        self.handler = handler
    }

    func start() throws {
        unlink(socketPath)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = socketPath.utf8CString
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= maxLen else {
            close(fd)
            throw NSError(domain: "VmuxSocketServer", code: 1, userInfo: [NSLocalizedDescriptionKey: "Socket path too long"])
        }

        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { dest in
                for i in 0..<pathBytes.count {
                    dest[i] = pathBytes[i]
                }
            }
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

        // Enforce owner-only socket permissions (rw-------)
        _ = chmod(socketPath, mode_t(0o600))

        guard listen(fd, 32) == 0 else {
            let err = errno
            close(fd)
            throw POSIXError(POSIXErrorCode(rawValue: err) ?? .EIO)
        }

        // Non-blocking accept
        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        self.serverFD = fd

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            self?.acceptPendingConnections()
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
        unlink(socketPath)
    }

    var isHealthyOnDisk: Bool {
        guard serverFD >= 0 else { return false }
        var st = stat()
        guard stat(socketPath, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFSOCK
    }

    private func acceptPendingConnections() {
        while serverFD >= 0 {
            var clientAddr = sockaddr_un()
            var clientLen = socklen_t(MemoryLayout<sockaddr_un>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    accept(serverFD, sockPtr, &clientLen)
                }
            }
            if clientFD < 0 {
                break
            }
            // Clear inherited O_NONBLOCK so handleClient performs blocking reads/writes cleanly
            let clientFlags = fcntl(clientFD, F_GETFL, 0)
            if clientFlags >= 0 {
                _ = fcntl(clientFD, F_SETFL, clientFlags & ~O_NONBLOCK)
            }
            var noSigPipe: Int32 = 1
            setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
            handleClient(fd: clientFD)
        }
    }

    private func handleClient(fd: Int32) {
        queue.async { [handler] in
            var buffer = Data()
            var chunk = [UInt8](repeating: 0, count: 4096)

            // Read until newline or EOF
            while true {
                let n = read(fd, &chunk, chunk.count)
                if n > 0 {
                    buffer.append(contentsOf: chunk[0..<n])
                    if buffer.contains(UInt8(ascii: "\n")) {
                        break
                    }
                } else {
                    break
                }
            }

            guard !buffer.isEmpty else {
                close(fd)
                return
            }

            let lineData: Data
            if let newlineIdx = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                lineData = buffer.subdata(in: 0..<newlineIdx)
            } else {
                lineData = buffer
            }

            let decoder = JSONDecoder()
            let encoder = JSONEncoder()

            Task {
                let response: VmuxResponse
                do {
                    let req = try decoder.decode(VmuxRequest.self, from: lineData)
                    response = await handler(req)
                } catch {
                    response = .failure(id: "unknown", error: "Invalid JSON request: \(error.localizedDescription)")
                }

                if var outData = try? encoder.encode(response) {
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
                close(fd)
            }
        }
    }
}
