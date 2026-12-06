import Foundation

struct GitChangedFile: Identifiable, Equatable, Sendable {
    var id: String { path }
    let status: String
    let path: String
    let added: Int
    let deleted: Int
}

struct DirectoryEntryItem: Identifiable, Equatable, Sendable {
    var id: String { path }
    let name: String
    let path: String
    let isDirectory: Bool
}

actor GitDiffService {
    static let shared = GitDiffService()

    func repoRoot(for cwd: String) -> String? {
        guard FileManager.default.fileExists(atPath: cwd) else { return nil }
        guard let out = runGit(["-C", cwd, "rev-parse", "--show-toplevel"]) else { return nil }
        let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func changedFiles(in cwd: String) -> [GitChangedFile] {
        guard let root = repoRoot(for: cwd) else { return [] }
        guard let porcelain = runGit(["-C", root, "status", "--porcelain", "-uall"]) else { return [] }

        var numstatMap: [String: (Int, Int)] = [:]
        if let numstat = runGit(["-C", root, "diff", "--numstat", "HEAD"]) {
            for line in numstat.split(separator: "\n") {
                let parts = line.split(separator: "\t", maxSplits: 2)
                guard parts.count == 3 else { continue }
                let added = Int(parts[0]) ?? 0
                let deleted = Int(parts[1]) ?? 0
                let filePath = String(parts[2])
                numstatMap[filePath] = (added, deleted)
            }
        }

        var items: [GitChangedFile] = []
        for rawLine in porcelain.split(separator: "\n") {
            let line = String(rawLine)
            guard line.count >= 4 else { continue }
            let codeRaw = String(line.prefix(2))
            let pathPart = String(line.dropFirst(3))
            let cleanPath: String
            if let arrowRange = pathPart.range(of: " -> ") {
                cleanPath = String(pathPart[arrowRange.upperBound...])
            } else {
                cleanPath = pathPart
            }
            let statusChar: String
            if codeRaw.contains("?") {
                statusChar = "?"
            } else if codeRaw.contains("A") {
                statusChar = "A"
            } else if codeRaw.contains("D") {
                statusChar = "D"
            } else if codeRaw.contains("R") {
                statusChar = "R"
            } else {
                statusChar = "M"
            }
            let counts = numstatMap[cleanPath] ?? (0, 0)
            items.append(GitChangedFile(
                status: statusChar,
                path: cleanPath,
                added: counts.0,
                deleted: counts.1
            ))
        }
        return items
    }

    func unifiedDiff(for relativePath: String, status: String, in cwd: String) -> String {
        guard let root = repoRoot(for: cwd) else {
            return "Not inside a Git repository."
        }
        if status == "?" {
            let fullURL = URL(fileURLWithPath: root).appendingPathComponent(relativePath)
            guard let content = try? String(contentsOf: fullURL, encoding: .utf8) else {
                return "New untracked binary or unreadable file: \(relativePath)"
            }
            let lines = content.split(separator: "\n", omittingEmptySubsequences: false).prefix(300)
            return ([
                "--- /dev/null",
                "+++ b/\(relativePath)",
                "@@ -0,0 +1,\(lines.count) @@"
            ] + lines.map { "+\($0)" }).joined(separator: "\n")
        }

        if let headDiff = runGit(["-C", root, "diff", "HEAD", "--", relativePath]), !headDiff.isEmpty {
            return headDiff
        }
        if let staged = runGit(["-C", root, "diff", "--cached", "--", relativePath]), !staged.isEmpty {
            return staged
        }
        if let unstaged = runGit(["-C", root, "diff", "--", relativePath]), !unstaged.isEmpty {
            return unstaged
        }
        return "No textual diff available for \(relativePath)."
    }

    nonisolated static func listDirectory(at path: String) -> [DirectoryEntryItem] {
        let url = URL(fileURLWithPath: path)
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        ) else {
            return []
        }

        var items: [DirectoryEntryItem] = []
        for entry in entries {
            let name = entry.lastPathComponent
            if name == ".git" || name == ".DS_Store" || name == "node_modules" || name == ".build" {
                continue
            }
            if name.hasPrefix(".") && !name.hasPrefix(".env") && name != ".github" && name != ".vmux.json" {
                continue
            }
            let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            items.append(DirectoryEntryItem(name: name, path: entry.path, isDirectory: isDir))
        }

        items.sort { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory && !rhs.isDirectory
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
        return Array(items.prefix(200))
    }

    private func runGit(_ args: [String]) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        proc.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        do {
            try proc.run()
        } catch {
            return nil
        }
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
