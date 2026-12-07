import Foundation
import VmuxProtocol

/// Saves and restores copies of a project's working files, using git plumbing only.
///
/// Nothing here touches the user's branch, index or stash list: a checkpoint is built in a
/// scratch index and stored as a commit under `refs/vmux/checkpoints/`.
enum CheckpointService {
    struct Result {
        var checkpoint: Checkpoint?
        /// Why nothing was saved or restored, in words for the user.
        var message: String
    }

    static func git(_ args: [String], in root: String, env: [String: String] = [:]) -> (ok: Bool, out: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        proc.arguments = ["-C", root] + args
        var environment = ProcessInfo.processInfo.environment
        for (key, value) in env { environment[key] = value }
        // A hook or prompt must never run or block on our behalf.
        environment["GIT_TERMINAL_PROMPT"] = "0"
        environment["GIT_OPTIONAL_LOCKS"] = "0"
        proc.environment = environment
        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = Pipe()
        do { try proc.run() } catch { return (false, "") }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return (proc.terminationStatus == 0, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func repositoryRoot(for path: String) -> String? {
        let result = git(["rev-parse", "--show-toplevel"], in: path)
        return result.ok && !result.out.isEmpty ? result.out : nil
    }

    static func list(in root: String) -> [Checkpoint] {
        let result = git(["for-each-ref", "--format=\(Checkpoint.listFormat)", Checkpoint.refPrefix], in: root)
        return result.ok ? Checkpoint.parseList(result.out) : []
    }

    /// The tree of every file as it is on disk now (tracked, changed and new; ignored files
    /// left out), written through a scratch index so the real one is not disturbed.
    static func currentTree(in root: String) -> String? {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("vmux-index-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: scratch) }
        // Starting from a copy of the real index keeps git's file-stat cache, so only files
        // that changed are read again.
        let indexPath = git(["rev-parse", "--path-format=absolute", "--git-path", "index"], in: root)
        if indexPath.ok, FileManager.default.fileExists(atPath: indexPath.out) {
            try? FileManager.default.copyItem(atPath: indexPath.out, toPath: scratch)
        }
        let env = ["GIT_INDEX_FILE": scratch]
        guard git(["add", "-A", "--", "."], in: root, env: env).ok else { return nil }
        let tree = git(["write-tree"], in: root, env: env)
        return tree.ok && !tree.out.isEmpty ? tree.out : nil
    }

    /// Saves the working files as a new checkpoint. Skipped when nothing changed since the
    /// newest one.
    static func create(in path: String, label: String) -> Result {
        guard let root = repositoryRoot(for: path) else { return Result(message: "Not inside a git repository") }
        guard let tree = currentTree(in: root) else { return Result(message: "Could not read the working files") }
        let existing = list(in: root)
        if let newest = existing.first, git(["rev-parse", "\(newest.commit)^{tree}"], in: root).out == tree {
            return Result(checkpoint: nil, message: "Nothing changed since the last checkpoint")
        }
        var args = ["commit-tree", tree, "-m", Checkpoint.subjectPrefix + label]
        let head = git(["rev-parse", "--verify", "-q", "HEAD"], in: root)
        if head.ok, !head.out.isEmpty { args += ["-p", head.out] }
        let identity = [
            "GIT_AUTHOR_NAME": "vmux", "GIT_AUTHOR_EMAIL": "vmux@localhost",
            "GIT_COMMITTER_NAME": "vmux", "GIT_COMMITTER_EMAIL": "vmux@localhost"
        ]
        let commit = git(args, in: root, env: identity)
        guard commit.ok, !commit.out.isEmpty else { return Result(message: "Could not save the checkpoint") }
        let id = Checkpoint.newID()
        guard git(["update-ref", Checkpoint.refPrefix + id, commit.out], in: root).ok else {
            return Result(message: "Could not save the checkpoint")
        }
        let made = Checkpoint(id: id, commit: commit.out, date: Date(), label: label)
        for old in Checkpoint.surplus([made] + existing) {
            _ = git(["update-ref", "-d", old.ref], in: root)
        }
        return Result(checkpoint: made, message: "Saved")
    }

    /// Files that differ between a checkpoint and the working files now.
    static func changedFiles(since checkpoint: Checkpoint, in root: String) -> [String] {
        guard let tree = currentTree(in: root) else { return [] }
        let diff = git(["diff", "--name-only", checkpoint.commit, tree], in: root)
        return diff.ok ? diff.out.split(separator: "\n").map(String.init) : []
    }

    /// Puts the working files back as they were at a checkpoint: changed and deleted files
    /// are restored, and files created since are removed. The current state is saved as a
    /// checkpoint first, so a restore can itself be undone. The index is left alone.
    static func restore(_ wanted: String, in path: String) -> Result {
        guard let root = repositoryRoot(for: path) else { return Result(message: "Not inside a git repository") }
        guard let target = Checkpoint.find(wanted, in: list(in: root)) else {
            return Result(message: "No such checkpoint")
        }
        _ = create(in: root, label: "before restoring")
        guard let nowTree = currentTree(in: root) else { return Result(message: "Could not read the working files") }
        // Files that exist now but did not at the checkpoint.
        let added = git(["diff", "--name-only", "--diff-filter=A", "-z", target.commit, nowTree], in: root)
        guard git(["restore", "--source=\(target.commit)", "--worktree", "--", "."], in: root).ok else {
            return Result(message: "git could not restore the files")
        }
        if added.ok {
            for file in added.out.split(separator: "\0") where !file.isEmpty {
                let url = URL(fileURLWithPath: root).appendingPathComponent(String(file)).standardizedFileURL
                // Never follow a path out of the repository.
                guard url.path.hasPrefix(URL(fileURLWithPath: root).standardizedFileURL.path + "/") else { continue }
                try? FileManager.default.removeItem(at: url)
            }
        }
        return Result(checkpoint: target, message: "Restored")
    }
}
