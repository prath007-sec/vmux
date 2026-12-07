import Foundation

/// Reads the current branch straight from the repository's HEAD file, with no subprocess.
enum GitHead {
    /// The branch name for the repository containing `path`, a 7-character commit prefix
    /// for a detached HEAD, or nil outside a repository.
    static func branch(at path: String) -> String? {
        guard let gitDir = gitDirectory(containing: path),
              let raw = try? String(contentsOfFile: gitDir + "/HEAD", encoding: .utf8) else {
            return nil
        }
        let head = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !head.isEmpty else { return nil }
        let refPrefix = "ref: refs/heads/"
        if head.hasPrefix(refPrefix) {
            return String(head.dropFirst(refPrefix.count))
        }
        if head.hasPrefix("ref: ") {
            return String(head.dropFirst("ref: ".count))
        }
        return String(head.prefix(7))
    }

    /// Walks up from `path` to the directory that holds the repository's metadata. A linked
    /// worktree has a `.git` file pointing at it instead of a `.git` directory.
    static func gitDirectory(containing path: String) -> String? {
        let fm = FileManager.default
        var dir = (path as NSString).standardizingPath
        guard dir.hasPrefix("/") else { return nil }
        while true {
            let candidate = dir == "/" ? "/.git" : dir + "/.git"
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: candidate, isDirectory: &isDir) {
                if isDir.boolValue {
                    return candidate
                }
                guard let pointer = try? String(contentsOfFile: candidate, encoding: .utf8) else { return nil }
                let line = pointer.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
                guard line.hasPrefix("gitdir:") else { return nil }
                let target = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
                guard !target.isEmpty else { return nil }
                return target.hasPrefix("/") ? target : ((dir as NSString).appendingPathComponent(target) as NSString).standardizingPath
            }
            if dir == "/" { return nil }
            dir = (dir as NSString).deletingLastPathComponent
            if dir.isEmpty { return nil }
        }
    }
}
