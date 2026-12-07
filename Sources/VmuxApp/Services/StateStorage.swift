import Foundation
import Darwin

/// Writes the state file safely, and only when its contents have changed.
final class StateFileWriter {
    private var lastWritten: Data?

    /// - Returns: true if the file was written, false if `data` matched the last write.
    @discardableResult
    func write(_ data: Data, to url: URL) throws -> Bool {
        if data == lastWritten, FileManager.default.fileExists(atPath: url.path) {
            return false
        }
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        let tmpURL = dir.appendingPathComponent(url.lastPathComponent + ".tmp")
        let bakURL = dir.appendingPathComponent(url.lastPathComponent + ".bak")
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: tmpURL, options: [])
            let fd = Darwin.open(tmpURL.path, O_RDONLY)
            if fd >= 0 {
                _ = Darwin.fsync(fd)
                Darwin.close(fd)
            }
            // Keep the previous good copy in case this one is ever cut short.
            if fm.fileExists(atPath: url.path) {
                try? fm.removeItem(at: bakURL)
                try? fm.copyItem(at: url, to: bakURL)
            }
            if Darwin.rename(tmpURL.path, url.path) != 0 {
                try data.write(to: url, options: .atomic)
                try? fm.removeItem(at: tmpURL)
            }
            lastWritten = data
            return true
        } catch {
            try? fm.removeItem(at: tmpURL)
            throw error
        }
    }
}

/// Keeps each pane's recent output in its own file, so the state file stays small and a
/// busy pane does not force everything else to be rewritten.
final class ScrollbackStore {
    let directory: URL
    private var lastSaved: [UUID: Int] = [:]

    init(directory: URL) {
        self.directory = directory
    }

    private func file(for id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString + ".txt")
    }

    /// Saves the given panes' text and deletes files for panes that no longer exist.
    /// - Returns: how many files were written.
    @discardableResult
    func save(_ snapshots: [UUID: String]) -> Int {
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        var written = 0
        for (id, text) in snapshots {
            let digest = text.hashValue
            if lastSaved[id] == digest, fm.fileExists(atPath: file(for: id).path) { continue }
            if (try? text.write(to: file(for: id), atomically: true, encoding: .utf8)) != nil {
                lastSaved[id] = digest
                written += 1
            }
        }
        if let existing = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for url in existing where url.pathExtension == "txt" {
                guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { continue }
                if snapshots[id] == nil {
                    try? fm.removeItem(at: url)
                    lastSaved.removeValue(forKey: id)
                }
            }
        }
        return written
    }

    func load(_ id: UUID) -> String? {
        try? String(contentsOf: file(for: id), encoding: .utf8)
    }
}
