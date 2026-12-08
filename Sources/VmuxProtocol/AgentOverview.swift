import Foundation

/// Ordering for the list of agents across every workspace: the ones waiting on the user come
/// first, longest wait at the top.
public enum AgentOverview {
    public struct Item: Equatable, Sendable {
        public let id: UUID
        public let state: AgentState?
        /// When the agent entered `state`.
        public let since: Date

        public init(id: UUID, state: AgentState?, since: Date) {
            self.id = id
            self.state = state
            self.since = since
        }
    }

    static func rank(_ state: AgentState?) -> Int {
        switch state {
        case .needsInput: return 0
        case .working: return 1
        case .idle: return 2
        case nil: return 3
        }
    }

    /// Needs input, then working, then idle, then agents that report no state. Among those
    /// needing input the longest wait is first; elsewhere the most recent change is first.
    public static func sorted(_ items: [Item]) -> [Item] {
        items.sorted { a, b in
            let (ra, rb) = (rank(a.state), rank(b.state))
            if ra != rb { return ra < rb }
            if a.since != b.since { return ra == 0 ? a.since < b.since : a.since > b.since }
            return a.id.uuidString < b.id.uuidString
        }
    }

    /// The agent to jump to next: the one after `current` among those needing input, wrapping
    /// round, or the longest-waiting one when `current` is not among them.
    public static func nextNeedingInput(_ items: [Item], after current: UUID?) -> UUID? {
        let waiting = sorted(items).filter { $0.state == .needsInput }.map(\.id)
        guard !waiting.isEmpty else { return nil }
        if let current, let index = waiting.firstIndex(of: current) {
            return waiting[(index + 1) % waiting.count]
        }
        return waiting[0]
    }

    /// Which pane a message for "the agent" is typed into: an agent at its prompt, else one
    /// that is working (it queues the message), else a plain terminal, the focused one first.
    /// An agent stopped on a question is never chosen, because the Enter that submits the
    /// message would answer the question.
    public static func messageTarget(_ panes: [(id: UUID, state: AgentState?)], focused: UUID?) -> UUID? {
        for wanted in [AgentState.idle, .working] {
            if let hit = panes.first(where: { $0.state == wanted }) { return hit.id }
        }
        let plain = panes.filter { $0.state == nil }
        if let focused, plain.contains(where: { $0.id == focused }) { return focused }
        return plain.first?.id
    }

    /// One of a lead's subagent panes, as far as closing it is concerned.
    public struct Subagent: Equatable, Sendable {
        public let name: String
        public let state: AgentState?
        /// It has ended at least one turn. A teammate that has only just been started is
        /// idle too, but has done nothing yet.
        public let finishedATurn: Bool
        /// The lead has received a message from it since it was started. Until then its
        /// result is still on the way, and shutting it down would lose it.
        public let reported: Bool
        public init(name: String, state: AgentState?, finishedATurn: Bool, reported: Bool) {
            self.name = name; self.state = state; self.finishedATurn = finishedATurn; self.reported = reported
        }
    }

    /// What to tell a lead that is about to stop while finished teammates are still running,
    /// or nil to let it stop. Asked once per turn: never while it is already carrying on at
    /// a hook's request, and only when every teammate has finished and been heard from: one
    /// still working, or whose report is still on its way, will wake the lead again by itself.
    public static func shutdownRequest(subagents: [Subagent], stopHookActive: Bool) -> String? {
        guard !stopHookActive, !subagents.isEmpty,
              subagents.allSatisfy({ $0.finishedATurn && $0.state == .idle && $0.reported }) else { return nil }
        let names = subagents.map(\.name).sorted().joined(separator: ", ")
        return "vmux: your teammate\(subagents.count == 1 ? "" : "s") (\(names)) \(subagents.count == 1 ? "has" : "have") finished "
            + "and \(subagents.count == 1 ? "is" : "are") still running. Shut \(subagents.count == 1 ? "it" : "each of them") down now "
            + "(stop its task, or send it a shutdown request) so that its pane closes and it leaves your teammate list. "
            + "You have already given the user your answer: do not repeat it. When they are shut down, end with one short line at most."
    }

    /// The subagent panes to close now that their lead has finished its turn: all of them,
    /// but only when the lead is at its prompt and none of them is still working or asking
    /// something. A pane whose agent has already gone (nil) counts as finished.
    public static func finishedSubagents(lead: AgentState?, subagents: [(id: UUID, state: AgentState?)]) -> [UUID] {
        guard lead == .idle, !subagents.isEmpty,
              subagents.allSatisfy({ $0.state == .idle || $0.state == nil }) else { return [] }
        return subagents.map(\.id)
    }

    /// An agent's message as plain words for a sidebar row: the marks it uses for emphasis,
    /// code and lists are dropped, and blank lines closed up.
    public static func plainMessage(_ message: String) -> String {
        var lines: [String] = []
        for raw in message.split(separator: "\n") {
            var line = raw.trimmingCharacters(in: .whitespaces)
            line = line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
            while line.hasPrefix("#") { line.removeFirst() }
            for bullet in ["- ", "* "] where line.hasPrefix(bullet) { line = "• " + line.dropFirst(2) }
            line = line.trimmingCharacters(in: .whitespaces)
            if !line.isEmpty { lines.append(line) }
        }
        return lines.joined(separator: "\n")
    }

    /// The name an agent gives its terminal, ready to show on a tab: the spinner or status
    /// mark it puts in front is dropped, and so is anything too long. Nil when nothing is left.
    public static func title(fromTerminalTitle raw: String) -> String? {
        let body = raw.drop { !($0.isLetter || $0.isNumber) }
        let cleaned = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return cleaned.count > 80 ? String(cleaned.prefix(79)) + "…" : cleaned
    }

    public static func label(_ state: AgentState?) -> String {
        switch state {
        case .needsInput: return "Needs input"
        case .working: return "Working"
        case .idle: return "Idle"
        case nil: return "Running"
        }
    }

    /// "now", "45s", "12m", "3h", "2d": how long an agent has been in its state.
    public static func age(since: Date, now: Date = Date()) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(since)))
        if seconds < 5 { return "now" }
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        if seconds < 86400 { return "\(seconds / 3600)h" }
        return "\(seconds / 86400)d"
    }
}
