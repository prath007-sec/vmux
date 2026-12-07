import Foundation

/// Text search over the recent output of many panes.
public enum PaneSearch {
    public struct Hit: Equatable, Sendable {
        /// 1-based line number within the text searched.
        public let line: Int
        public let text: String

        public init(line: Int, text: String) {
            self.line = line
            self.text = text
        }
    }

    /// Lines of `text` containing `query`, ignoring case, most recent first. Each line is
    /// reported once and trimmed; lines longer than `width` keep the part around the match.
    public static func hits(in text: String, query: String, limit: Int = 20, width: Int = 160) -> [Hit] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty, limit > 0 else { return [] }
        var out: [Hit] = []
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        for (index, raw) in lines.enumerated().reversed() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard let range = line.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
            out.append(Hit(line: index + 1, text: excerpt(line, around: range, width: width)))
            if out.count == limit { break }
        }
        return out
    }

    static func excerpt(_ line: String, around range: Range<String.Index>, width: Int) -> String {
        guard line.count > width else { return line }
        let matchStart = line.distance(from: line.startIndex, to: range.lowerBound)
        let lead = max(0, min(matchStart - width / 3, line.count - width))
        let start = line.index(line.startIndex, offsetBy: lead)
        let end = line.index(start, offsetBy: width)
        return (lead > 0 ? "…" : "") + line[start..<end] + (end < line.endIndex ? "…" : "")
    }
}
