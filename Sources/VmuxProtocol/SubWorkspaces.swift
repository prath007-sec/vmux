import Foundation

/// Sub-workspaces: a workspace nested under another, where an agent's subagents live so the
/// agent's own workspace stays as it was.
public enum SubWorkspaces {
    public static let title = "Subagents"

    /// Where a sub-workspace goes in the list: straight after its parent and any
    /// sub-workspaces the parent already has. `parents` gives, for each workspace in order,
    /// the id of its parent if it is nested. Nil when the parent is not in the list.
    public static func insertionIndex<ID: Equatable>(order: [ID], parents: [ID?], parent: ID) -> Int? {
        guard order.count == parents.count, let at = order.firstIndex(of: parent) else { return nil }
        var index = at + 1
        while index < order.count, parents[index] == parent { index += 1 }
        return index
    }

    /// Which way to split for the next subagent, given how many panes the sub-workspace
    /// has: the second sits beside the first, later ones stack below.
    public static func splitsSideBySide(existingPanes: Int) -> Bool {
        existingPanes <= 1
    }
}
