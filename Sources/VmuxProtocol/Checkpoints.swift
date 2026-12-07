import Foundation

/// A saved copy of a project's files at one moment, kept in the repository under a private
/// ref so it never appears among the user's branches, commits or stashes.
public struct Checkpoint: Equatable, Identifiable, Sendable {
    public static let refPrefix = "refs/vmux/checkpoints/"
    public static let keep = 40

    /// The last part of the ref: the creation time in milliseconds.
    public let id: String
    public let commit: String
    public let date: Date
    public let label: String

    public init(id: String, commit: String, date: Date, label: String) {
        self.id = id
        self.commit = commit
        self.date = date
        self.label = label
    }

    public var ref: String { Self.refPrefix + id }

    public static func newID(at date: Date = Date()) -> String {
        String(Int64((date.timeIntervalSince1970 * 1000).rounded()))
    }

    /// The format handed to `git for-each-ref`; fields are separated by a unit separator.
    public static let listFormat = "%(refname)\u{1F}%(objectname)\u{1F}%(subject)"

    /// Checkpoints from `git for-each-ref` output in `listFormat`, newest first.
    public static func parseList(_ output: String) -> [Checkpoint] {
        output.split(separator: "\n").compactMap { line -> Checkpoint? in
            let fields = line.split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 3, fields[0].hasPrefix(refPrefix) else { return nil }
            let id = String(fields[0].dropFirst(refPrefix.count))
            guard let millis = Int64(id), fields[1].count >= 7 else { return nil }
            return Checkpoint(
                id: id, commit: fields[1],
                date: Date(timeIntervalSince1970: Double(millis) / 1000),
                label: fields[2].hasPrefix(subjectPrefix) ? String(fields[2].dropFirst(subjectPrefix.count)) : fields[2]
            )
        }
        .sorted { $0.id.count != $1.id.count ? $0.id.count > $1.id.count : $0.id > $1.id }
    }

    public static let subjectPrefix = "vmux checkpoint: "

    /// The ones to delete so that only the newest `keep` remain.
    public static func surplus(_ all: [Checkpoint], keep: Int = keep) -> [Checkpoint] {
        Array(parseOrder(all).dropFirst(max(keep, 0)))
    }

    static func parseOrder(_ all: [Checkpoint]) -> [Checkpoint] {
        all.sorted { $0.id.count != $1.id.count ? $0.id.count > $1.id.count : $0.id > $1.id }
    }

    /// Finds a checkpoint by its id, a unique prefix of its commit, or "latest".
    public static func find(_ wanted: String, in all: [Checkpoint]) -> Checkpoint? {
        let ordered = parseOrder(all)
        if wanted == "latest" || wanted.isEmpty { return ordered.first }
        if let exact = ordered.first(where: { $0.id == wanted }) { return exact }
        guard wanted.count >= 4 else { return nil }
        let matches = ordered.filter { $0.commit.hasPrefix(wanted.lowercased()) }
        return matches.count == 1 ? matches[0] : nil
    }
}
