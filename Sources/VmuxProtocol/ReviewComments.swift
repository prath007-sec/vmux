import Foundation

/// One line of a unified diff with the file line numbers it refers to.
public struct DiffLine: Equatable, Sendable {
    public enum Kind: Sendable { case added, removed, context, hunk, meta }
    public let index: Int
    public let text: String
    public let kind: Kind
    /// Line number in the old file; nil for added lines and headers.
    public let oldLine: Int?
    /// Line number in the new file; nil for removed lines and headers.
    public let newLine: Int?

    /// Splits a unified diff into lines, numbering each from its hunk header.
    public static func parse(_ diff: String) -> [DiffLine] {
        var out: [DiffLine] = []
        var old = 0, new = 0
        var inHunk = false
        for (index, raw) in diff.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let text = String(raw)
            if text.hasPrefix("@@") {
                // @@ -12,7 +15,9 @@
                let parts = text.split(separator: " ")
                if parts.count >= 3,
                   let o = Int(parts[1].dropFirst().split(separator: ",")[0]),
                   let n = Int(parts[2].dropFirst().split(separator: ",")[0]) {
                    old = o; new = n; inHunk = true
                }
                out.append(DiffLine(index: index, text: text, kind: .hunk, oldLine: nil, newLine: nil))
            } else if !inHunk || text.hasPrefix("diff ") || text.hasPrefix("\\") {
                if text.hasPrefix("diff ") { inHunk = false }
                out.append(DiffLine(index: index, text: text, kind: .meta, oldLine: nil, newLine: nil))
            } else if text.hasPrefix("+") {
                out.append(DiffLine(index: index, text: text, kind: .added, oldLine: nil, newLine: new))
                new += 1
            } else if text.hasPrefix("-") {
                out.append(DiffLine(index: index, text: text, kind: .removed, oldLine: old, newLine: nil))
                old += 1
            } else {
                out.append(DiffLine(index: index, text: text, kind: .context, oldLine: old, newLine: new))
                old += 1; new += 1
            }
        }
        return out
    }

    /// Whether a comment can be attached: only lines of code, not headers.
    public var isCommentable: Bool { kind == .added || kind == .removed || kind == .context }
}

/// A note the user left on one line of a diff, to be sent to an agent.
public struct ReviewComment: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let file: String
    /// Line number in the new file, or in the old file for a removed line.
    public let line: Int?
    public let removed: Bool
    /// The code on that line, without its diff marker.
    public let code: String
    public let comment: String

    public init(id: UUID = UUID(), file: String, line: Int?, removed: Bool, code: String, comment: String) {
        self.id = id
        self.file = file
        self.line = line
        self.removed = removed
        self.code = code
        self.comment = comment
    }

    public init(file: String, diffLine: DiffLine, comment: String) {
        self.init(
            file: file,
            line: diffLine.newLine ?? diffLine.oldLine,
            removed: diffLine.kind == .removed,
            code: String(diffLine.text.dropFirst()).trimmingCharacters(in: .whitespaces),
            comment: comment.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
}

public enum ReviewComments {
    /// The message sent to the agent: every comment with its file, line and code, in file
    /// order, on one line each so it reads the same typed or pasted.
    public static func message(_ comments: [ReviewComment]) -> String {
        guard !comments.isEmpty else { return "" }
        let ordered = comments.enumerated().sorted { a, b in
            if a.element.file != b.element.file { return a.element.file < b.element.file }
            let (la, lb) = (a.element.line ?? 0, b.element.line ?? 0)
            return la != lb ? la < lb : a.offset < b.offset
        }.map(\.element)
        var lines = ["I reviewed your changes and have \(ordered.count == 1 ? "1 comment" : "\(ordered.count) comments"). Please address \(ordered.count == 1 ? "it" : "each one"):"]
        for (number, c) in ordered.enumerated() {
            var place = c.file
            if let line = c.line { place += ":\(line)" }
            if c.removed { place += " (removed line)" }
            var entry = "\(number + 1). \(place)"
            if !c.code.isEmpty { entry += " — `\(String(c.code.prefix(120)))`" }
            entry += " — \(c.comment.replacingOccurrences(of: "\n", with: " "))"
            lines.append(entry)
        }
        return lines.joined(separator: "\n")
    }

    /// The message asking an agent to fix a failing pull request.
    public static func ciMessage(prNumber: Int, url: String, failing: [String]) -> String {
        var text = "CI is failing on pull request #\(prNumber)"
        if !url.isEmpty { text += " (\(url))" }
        text += "."
        if !failing.isEmpty {
            text += " Failing checks: \(failing.prefix(8).joined(separator: ", "))."
        }
        text += " Run `gh pr checks \(prNumber)` to list them and `gh run view --log-failed` on the failed run to read the errors, then fix the cause and push."
        return text
    }
}

/// How text is delivered to a program reading a terminal.
public enum TerminalPaste {
    /// Text of more than one line is wrapped as a bracketed paste, so a full-screen program
    /// takes it as one block instead of submitting at the first newline.
    public static func bytes(for text: String) -> [UInt8] {
        guard text.contains("\n") else { return Array(text.utf8) }
        return Array("\u{1B}[200~".utf8) + Array(text.utf8) + Array("\u{1B}[201~".utf8)
    }
}
