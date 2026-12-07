import Foundation
import Darwin

/// Numbers every event, keeps the most recent ones, and streams them to subscribers.
///
/// A subscriber is a socket that asked to `subscribe`. It first receives an `ack` frame,
/// then any events it missed, then each new event as it happens, one JSON object per line.
final class VmuxEventBus: @unchecked Sendable {
    static let shared = VmuxEventBus()

    struct Event: Sendable {
        let seq: UInt64
        let name: String
        let occurredAt: Date
        let workspaceID: UUID?
        let surfaceID: UUID?
        let payload: [String: String]
    }

    private struct Subscriber {
        /// Descriptor numbers are reused by the system, so a subscriber is known by this.
        let id: UUID
        let fd: Int32
        let prefixes: [String]
        let queue: DispatchQueue
    }

    /// Identifies this run of the app, so a client can tell a restart from a gap.
    let bootID = UUID().uuidString.lowercased()
    private let capacity: Int
    private let heartbeatInterval: TimeInterval
    private let lock = NSLock()
    private var events: [Event] = []
    private var nextSeq: UInt64 = 1
    private var subscribers: [UUID: Subscriber] = [:]
    private var heartbeat: DispatchSourceTimer?

    init(capacity: Int = 2000, heartbeatInterval: TimeInterval = 15) {
        self.capacity = capacity
        self.heartbeatInterval = heartbeatInterval
    }

    var latestSeq: UInt64 {
        lock.lock(); defer { lock.unlock() }
        return nextSeq - 1
    }

    var subscriberCount: Int {
        lock.lock(); defer { lock.unlock() }
        return subscribers.count
    }

    @discardableResult
    func publish(_ name: String, workspaceID: UUID? = nil, surfaceID: UUID? = nil, payload: [String: String] = [:]) -> UInt64 {
        lock.lock()
        let event = Event(seq: nextSeq, name: name, occurredAt: Date(), workspaceID: workspaceID, surfaceID: surfaceID, payload: payload)
        nextSeq += 1
        events.append(event)
        if events.count > capacity {
            events.removeFirst(events.count - capacity)
        }
        let targets = subscribers.values.filter { Self.matches(name, prefixes: $0.prefixes) }
        lock.unlock()

        let frame = Self.frame(for: event)
        for sub in targets {
            sub.queue.async { [weak self] in self?.write(frame, to: sub) }
        }
        return event.seq
    }

    /// Takes ownership of `fd` and starts streaming to it. `prefixes` limits the stream to
    /// events whose name starts with one of them; empty means everything.
    func attach(fd: Int32, afterSeq: UInt64?, prefixes: [String]) {
        let queue = DispatchQueue(label: "dev.vmux.events.subscriber.\(fd)")
        lock.lock()
        let latest = nextSeq - 1
        let oldest = events.first?.seq ?? nextSeq
        var replay: [Event] = []
        var gap = false
        if let afterSeq {
            // Events the client asked for that have already been discarded.
            gap = afterSeq + 1 < oldest && afterSeq < latest
            replay = events.filter { $0.seq > afterSeq && Self.matches($0.name, prefixes: prefixes) }
        }
        let subscriber = Subscriber(id: UUID(), fd: fd, prefixes: prefixes, queue: queue)
        subscribers[subscriber.id] = subscriber
        startHeartbeatIfNeeded()
        lock.unlock()

        let ack: [String: Any] = [
            "type": "ack", "protocol": "vmux-events", "version": 1, "boot_id": bootID,
            "latest_seq": latest, "oldest_seq": oldest, "replay_count": replay.count, "gap": gap,
            "heartbeat_interval_seconds": heartbeatInterval
        ]
        let frames = [Self.encode(ack)] + replay.map(Self.frame(for:))
        queue.async { [weak self] in
            for frame in frames { self?.write(frame, to: subscriber) }
        }
    }

    func closeAll() {
        lock.lock()
        let all = Array(subscribers.values)
        subscribers.removeAll()
        heartbeat?.cancel()
        heartbeat = nil
        lock.unlock()
        // Closed on each subscriber's queue, after any write already under way there.
        for sub in all { sub.queue.async { close(sub.fd) } }
    }

    // MARK: - Internals

    static func matches(_ name: String, prefixes: [String]) -> Bool {
        prefixes.isEmpty || prefixes.contains { name == $0 || name.hasPrefix($0.hasSuffix(".") ? $0 : $0 + ".") }
    }

    private static let timestampFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static func frame(for event: Event) -> Data {
        var obj: [String: Any] = [
            "type": "event", "seq": event.seq, "name": event.name,
            "occurred_at": timestampFormatter.string(from: event.occurredAt),
            "payload": event.payload
        ]
        if let id = event.workspaceID { obj["workspace_id"] = id.uuidString }
        if let id = event.surfaceID { obj["surface_id"] = id.uuidString }
        return encode(obj)
    }

    private static func encode(_ obj: [String: Any]) -> Data {
        var data = (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data("{}".utf8)
        data.append(UInt8(ascii: "\n"))
        return data
    }

    /// Runs on the subscriber's own queue. A subscriber that cannot be written to (gone, or
    /// too slow to drain within the socket's send timeout) is dropped.
    private func write(_ data: Data, to subscriber: Subscriber) {
        let fd = subscriber.fd
        lock.lock()
        let stillAttached = subscribers[subscriber.id] != nil
        lock.unlock()
        guard stillAttached else { return }
        let ok = data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            var sent = 0
            while sent < data.count {
                let n = Darwin.write(fd, base.advanced(by: sent), data.count - sent)
                if n > 0 { sent += n } else if n < 0, errno == EINTR { continue } else { return false }
            }
            return true
        }
        if !ok {
            lock.lock()
            let removed = subscribers.removeValue(forKey: subscriber.id) != nil
            lock.unlock()
            if removed { close(fd) }
        }
    }

    /// Called with the lock held.
    private func startHeartbeatIfNeeded() {
        guard heartbeat == nil, heartbeatInterval > 0 else { return }
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + heartbeatInterval, repeating: heartbeatInterval)
        timer.setEventHandler { [weak self] in self?.sendHeartbeat() }
        timer.resume()
        heartbeat = timer
    }

    private func sendHeartbeat() {
        lock.lock()
        let all = Array(subscribers.values)
        let latest = nextSeq - 1
        lock.unlock()
        let frame = Self.encode(["type": "heartbeat", "latest_seq": latest,
                                 "occurred_at": Self.timestampFormatter.string(from: Date())])
        for sub in all {
            sub.queue.async { [weak self] in self?.write(frame, to: sub) }
        }
    }
}
