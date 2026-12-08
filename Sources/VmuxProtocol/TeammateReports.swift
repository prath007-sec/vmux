import Foundation

/// Which teammates a lead has heard back from, read from the lead's own session log.
///
/// A teammate's pane going idle is not enough to act on: its report travels to the lead as
/// a message, and reaches it a moment later. Shutting the teammate down in between loses
/// the report. The log shows each message at the point the lead received it.
public enum TeammateReports {
    /// The time of the latest message received from each teammate, by teammate name.
    /// `transcript` is the session log: one JSON object per line.
    public static func latest(inTranscript transcript: String) -> [String: Date] {
        var out: [String: Date] = [:]
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        for line in transcript.split(separator: "\n") where line.contains("teammate-message") {
            guard let entry = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  entry["type"] as? String == "user",
                  let stamp = entry["timestamp"] as? String,
                  let date = withFraction.date(from: stamp) ?? plain.date(from: stamp),
                  let message = entry["message"] as? [String: Any] else { continue }
            let text: String
            if let whole = message["content"] as? String {
                text = whole
            } else if let blocks = message["content"] as? [[String: Any]] {
                text = blocks.compactMap { $0["text"] as? String }.joined(separator: "\n")
            } else {
                continue
            }
            for name in senders(in: text) where (out[name] ?? .distantPast) < date {
                out[name] = date
            }
        }
        return out
    }

    /// The `teammate_id` of every `<teammate-message …>` tag in `text`.
    static func senders(in text: String) -> [String] {
        var names: [String] = []
        var rest = Substring(text)
        let opener = "<teammate-message teammate_id=\""
        while let start = rest.range(of: opener) {
            let after = rest[start.upperBound...]
            guard let end = after.firstIndex(of: "\"") else { break }
            let name = String(after[..<end])
            if !name.isEmpty, name.count <= 80 { names.append(name) }
            rest = after[end...]
        }
        return names
    }

    /// Packs the times for a request, and unpacks them: `name=seconds` pairs, one per line.
    public static func encode(_ reports: [String: Date]) -> String {
        reports.keys.sorted().map { "\($0)=\(reports[$0]!.timeIntervalSince1970)" }.joined(separator: "\n")
    }

    public static func decode(_ text: String) -> [String: Date] {
        var out: [String: Date] = [:]
        for line in text.split(separator: "\n") {
            guard let cut = line.lastIndex(of: "="), let seconds = Double(line[line.index(after: cut)...]) else { continue }
            out[String(line[..<cut])] = Date(timeIntervalSince1970: seconds)
        }
        return out
    }
}
