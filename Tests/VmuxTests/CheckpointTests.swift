import Testing
import Foundation
import VmuxProtocol
@testable import VmuxApp

@Suite struct CheckpointModelTests {
    @Test func theListIsParsedNewestFirst() {
        let sep = "\u{1F}"
        let output = [
            "refs/vmux/checkpoints/1700000001000\(sep)aaaaaaa1\(sep)vmux checkpoint: before a prompt",
            "refs/vmux/checkpoints/1700000009000\(sep)bbbbbbb2\(sep)vmux checkpoint: after a turn",
            "refs/heads/main\(sep)ccccccc3\(sep)not ours",
            "refs/vmux/checkpoints/junk\(sep)ddddddd4\(sep)x",
            "garbage"
        ].joined(separator: "\n")
        let parsed = Checkpoint.parseList(output)
        #expect(parsed.map(\.id) == ["1700000009000", "1700000001000"])
        #expect(parsed.map(\.label) == ["after a turn", "before a prompt"])
        #expect(parsed[0].date == Date(timeIntervalSince1970: 1_700_000_009))
        #expect(parsed[0].ref == "refs/vmux/checkpoints/1700000009000")
    }

    @Test func onlyTheNewestAreKept() {
        let all = (1...6).map { Checkpoint(id: "\(1000 + $0)", commit: "c\($0)aaaaaa", date: Date(), label: "") }
        #expect(Checkpoint.surplus(all, keep: 4).map(\.id) == ["1002", "1001"])
        #expect(Checkpoint.surplus(all, keep: 10).isEmpty)
    }

    @Test func aCheckpointIsFoundByIDCommitOrLatest() {
        let all = [
            Checkpoint(id: "100", commit: "abcdef1234", date: Date(), label: "old"),
            Checkpoint(id: "200", commit: "abcd999999", date: Date(), label: "new")
        ]
        #expect(Checkpoint.find("latest", in: all)?.id == "200")
        #expect(Checkpoint.find("100", in: all)?.label == "old")
        #expect(Checkpoint.find("abcdef", in: all)?.id == "100")
        #expect(Checkpoint.find("abcd", in: all) == nil)   // matches both
        #expect(Checkpoint.find("ab", in: all) == nil)     // too short to be safe
        #expect(Checkpoint.find("zzzz", in: all) == nil)
    }
}

/// Runs the real git against a throwaway repository.
@Suite(.serialized) struct CheckpointServiceTests {
    final class Repo {
        let root: String
        init() throws {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vmux-cp-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            root = dir.resolvingSymlinksInPath().path
            for args in [["init", "-q"], ["config", "user.email", "t@example.com"], ["config", "user.name", "t"]] {
                _ = CheckpointService.git(args, in: root)
            }
        }
        deinit { try? FileManager.default.removeItem(atPath: root) }
        func write(_ name: String, _ text: String) throws {
            let url = URL(fileURLWithPath: root).appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        func read(_ name: String) -> String? { try? String(contentsOfFile: root + "/" + name, encoding: .utf8) }
        func git(_ args: String...) -> String { CheckpointService.git(args, in: root).out }
    }

    @Test func restoreUndoesEditsDeletionsAndNewFilesAndLeavesTheRestAlone() throws {
        let repo = try Repo()
        try repo.write("kept.txt", "one")
        try repo.write("gone.txt", "will be deleted")
        try repo.write(".gitignore", "ignored.log\n")
        _ = repo.git("add", "-A"); _ = repo.git("commit", "-qm", "init")
        try repo.write("staged.txt", "staged by the user")
        _ = repo.git("add", "staged.txt")
        try repo.write("ignored.log", "build output")
        let before = (head: repo.git("rev-parse", "HEAD"), branch: repo.git("branch", "--show-current"),
                      index: repo.git("diff", "--cached", "--name-only"), stash: repo.git("stash", "list"))

        let saved = CheckpointService.create(in: repo.root, label: "before a prompt")
        let checkpoint = try #require(saved.checkpoint)
        // The same state again is not saved twice.
        #expect(CheckpointService.create(in: repo.root, label: "again").checkpoint == nil)

        // What an agent might do in a turn.
        try repo.write("kept.txt", "rewritten")
        try FileManager.default.removeItem(atPath: repo.root + "/gone.txt")
        try repo.write("src/new.swift", "let x = 1")
        try repo.write("ignored.log", "newer build output")
        #expect(Set(CheckpointService.changedFiles(since: checkpoint, in: repo.root)) == ["kept.txt", "gone.txt", "src/new.swift"])

        let restored = CheckpointService.restore(checkpoint.id, in: repo.root)
        #expect(restored.checkpoint?.id == checkpoint.id)
        #expect(repo.read("kept.txt") == "one")
        #expect(repo.read("gone.txt") == "will be deleted")
        #expect(repo.read("src/new.swift") == nil)
        #expect(repo.read("staged.txt") == "staged by the user")
        // Ignored files are not part of a checkpoint, so they are not touched.
        #expect(repo.read("ignored.log") == "newer build output")

        // The user's own git state is exactly as it was.
        #expect(repo.git("rev-parse", "HEAD") == before.head)
        #expect(repo.git("branch", "--show-current") == before.branch)
        #expect(repo.git("diff", "--cached", "--name-only") == before.index)
        #expect(repo.git("stash", "list") == before.stash)
        #expect(repo.git("branch", "--list").split(separator: "\n").count == 1)

        // The state before the restore was saved too, so the restore can be undone.
        let all = CheckpointService.list(in: repo.root)
        #expect(all.count == 2 && all[0].label == "before restoring")
        _ = CheckpointService.restore(all[0].id, in: repo.root)
        #expect(repo.read("kept.txt") == "rewritten")
        #expect(repo.read("gone.txt") == nil)
        #expect(repo.read("src/new.swift") == "let x = 1")
    }

    @Test func worksInARepositoryWithNoCommitsAndRefusesOutsideOne() throws {
        let repo = try Repo()
        try repo.write("a.txt", "first")
        let saved = try #require(CheckpointService.create(in: repo.root, label: "x").checkpoint)
        try repo.write("a.txt", "second")
        #expect(CheckpointService.restore(saved.id, in: repo.root).checkpoint != nil)
        #expect(repo.read("a.txt") == "first")
        #expect(CheckpointService.restore("nope", in: repo.root).checkpoint == nil)

        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("vmux-nogit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        #expect(CheckpointService.create(in: outside.path, label: "x").checkpoint == nil)
    }
}
