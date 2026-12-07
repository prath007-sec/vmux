import Foundation

/// Which window each workspace lives in, and what is selected in each window.
///
/// Plain data with no AppKit in it. The store keeps the list of workspaces in sidebar
/// order and passes it in as `order` wherever position matters.
struct WindowLayout: Equatable, Sendable {
    /// Open windows, oldest first. Never empty.
    private(set) var windowIDs: [UUID]
    /// The window that last had keyboard focus.
    private(set) var activeWindowID: UUID
    private var assignment: [UUID: UUID] = [:]
    private var selection: [UUID: UUID] = [:]

    init(firstWindowID: UUID = UUID()) {
        windowIDs = [firstWindowID]
        activeWindowID = firstWindowID
    }

    // MARK: Reading

    func contains(window id: UUID) -> Bool { windowIDs.contains(id) }

    /// The window a workspace is shown in. One that was never assigned, or whose window is
    /// gone, belongs to the first window.
    func window(of workspaceID: UUID) -> UUID {
        if let id = assignment[workspaceID], windowIDs.contains(id) { return id }
        return windowIDs[0]
    }

    func workspaces(in windowID: UUID, order: [UUID]) -> [UUID] {
        order.filter { window(of: $0) == windowID }
    }

    /// The selected workspace of a window: the remembered one if it is still there,
    /// otherwise the window's first.
    func selected(in windowID: UUID, order: [UUID]) -> UUID? {
        let mine = workspaces(in: windowID, order: order)
        if let id = selection[windowID], mine.contains(id) { return id }
        return mine.first
    }

    /// 1-based position of a window, as used in `window:N` references.
    func number(of windowID: UUID) -> Int? {
        windowIDs.firstIndex(of: windowID).map { $0 + 1 }
    }

    func window(numbered n: Int) -> UUID? {
        windowIDs.indices.contains(n - 1) ? windowIDs[n - 1] : nil
    }

    // MARK: Changing

    @discardableResult
    mutating func addWindow(id: UUID = UUID()) -> UUID {
        if !windowIDs.contains(id) { windowIDs.append(id) }
        return id
    }

    mutating func activate(_ windowID: UUID) {
        if windowIDs.contains(windowID) { activeWindowID = windowID }
    }

    mutating func assign(_ workspaceID: UUID, to windowID: UUID) {
        guard windowIDs.contains(windowID) else { return }
        assignment[workspaceID] = windowID
    }

    /// Makes a workspace the selected one in its own window.
    mutating func select(_ workspaceID: UUID) {
        selection[window(of: workspaceID)] = workspaceID
    }

    /// Forgets a closed workspace. If it was the selected one, its neighbour in the same
    /// window takes over. `order` is the list from before it was removed.
    mutating func removeWorkspace(_ workspaceID: UUID, order: [UUID]) {
        let windowID = window(of: workspaceID)
        let siblings = workspaces(in: windowID, order: order)
        if selected(in: windowID, order: order) == workspaceID, let at = siblings.firstIndex(of: workspaceID) {
            let rest = siblings.filter { $0 != workspaceID }
            selection[windowID] = rest.isEmpty ? nil : rest[min(at, rest.count - 1)]
        }
        assignment[workspaceID] = nil
    }

    /// Closes a window, handing its workspaces to the first one left. The last window
    /// cannot be removed. Returns the window that took the workspaces.
    @discardableResult
    mutating func removeWindow(_ windowID: UUID) -> UUID? {
        guard windowIDs.count > 1, let at = windowIDs.firstIndex(of: windowID) else { return nil }
        windowIDs.remove(at: at)
        let heir = windowIDs[0]
        for (workspace, window) in assignment where window == windowID {
            assignment[workspace] = heir
        }
        selection[windowID] = nil
        if activeWindowID == windowID { activeWindowID = heir }
        return heir
    }

    /// Gives a window a different ID, keeping what it holds. Used when the system hands
    /// back a window under an ID of its own choosing.
    mutating func renameWindow(_ old: UUID, to new: UUID) {
        guard let at = windowIDs.firstIndex(of: old), !windowIDs.contains(new) else { return }
        windowIDs[at] = new
        for (workspace, window) in assignment where window == old { assignment[workspace] = new }
        if let sel = selection.removeValue(forKey: old) { selection[new] = sel }
        if activeWindowID == old { activeWindowID = new }
    }

    /// Windows that hold no workspace, which have nothing to show.
    func emptyWindows(order: [UUID]) -> [UUID] {
        windowIDs.filter { workspaces(in: $0, order: order).isEmpty }
    }

    /// Where a workspace should go in the full list so that it lands `delta` places away
    /// among the workspaces of its own window. Nil when it cannot move that way.
    func moveTarget(for workspaceID: UUID, by delta: Int, order: [UUID]) -> Int? {
        let siblings = workspaces(in: window(of: workspaceID), order: order)
        guard let at = siblings.firstIndex(of: workspaceID) else { return nil }
        let to = at + delta
        guard siblings.indices.contains(to), to != at else { return nil }
        return order.firstIndex(of: siblings[to])
    }

    // MARK: Saving

    struct Saved: Codable, Equatable, Sendable {
        var id: UUID
        var selectedWorkspaceID: UUID?
        /// The window's position and size, as AppKit writes a rectangle.
        var frame: String?
    }

    func saved(order: [UUID], frames: [UUID: String]) -> [Saved] {
        windowIDs.map { Saved(id: $0, selectedWorkspaceID: selected(in: $0, order: order), frame: frames[$0]) }
    }

    /// Rebuilds the layout from a saved file. Files from before windows were saved have no
    /// window list, and everything lands in one window. A workspace naming a window that
    /// is not listed falls back to the first; a window left with nothing is dropped.
    static func restored(
        windows: [Saved]?,
        workspaceWindows: [(workspace: UUID, window: UUID?)],
        fallbackSelection: UUID?
    ) -> WindowLayout {
        let order = workspaceWindows.map(\.workspace)
        let listed = windows ?? []
        guard let first = listed.first else {
            var layout = WindowLayout()
            if let fallbackSelection, order.contains(fallbackSelection) { layout.select(fallbackSelection) }
            return layout
        }
        var layout = WindowLayout(firstWindowID: first.id)
        for window in listed.dropFirst() { layout.addWindow(id: window.id) }
        for entry in workspaceWindows {
            if let window = entry.window { layout.assign(entry.workspace, to: window) }
        }
        for window in layout.emptyWindows(order: order) where layout.windowIDs.count > 1 {
            layout.removeWindow(window)
        }
        for window in listed where layout.contains(window: window.id) {
            if let sel = window.selectedWorkspaceID, layout.window(of: sel) == window.id, order.contains(sel) {
                layout.select(sel)
            }
        }
        return layout
    }
}
