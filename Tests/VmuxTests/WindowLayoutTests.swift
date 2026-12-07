import Testing
import Foundation
@testable import VmuxApp

@Suite struct WindowLayoutTests {
    let a = UUID(), b = UUID(), c = UUID(), d = UUID()

    @Test func everythingStartsInOneWindow() {
        let layout = WindowLayout()
        let w = layout.windowIDs[0]
        #expect(layout.window(of: a) == w)
        #expect(layout.workspaces(in: w, order: [a, b]) == [a, b])
        #expect(layout.selected(in: w, order: [a, b]) == a)
        #expect(layout.selected(in: w, order: []) == nil)
    }

    @Test func workspacesSplitAcrossWindowsWithTheirOwnSelection() {
        var layout = WindowLayout()
        let w1 = layout.windowIDs[0], w2 = layout.addWindow()
        layout.assign(c, to: w2)
        layout.assign(d, to: w2)
        let order = [a, c, b, d]
        #expect(layout.workspaces(in: w1, order: order) == [a, b])
        #expect(layout.workspaces(in: w2, order: order) == [c, d])
        layout.select(b)
        layout.select(d)
        #expect(layout.selected(in: w1, order: order) == b)
        #expect(layout.selected(in: w2, order: order) == d)
        #expect(layout.number(of: w2) == 2 && layout.window(numbered: 2) == w2 && layout.window(numbered: 3) == nil)
    }

    @Test func closingTheSelectedWorkspaceSelectsANeighbourInTheSameWindow() {
        var layout = WindowLayout()
        let w1 = layout.windowIDs[0], w2 = layout.addWindow()
        layout.assign(c, to: w2)
        let order = [a, c, b]
        layout.select(b)
        layout.removeWorkspace(b, order: order)
        #expect(layout.selected(in: w1, order: [a, c]) == a, "not c, which is in the other window")
        layout.removeWorkspace(c, order: [a, c])
        #expect(layout.selected(in: w2, order: [a]) == nil)
        #expect(layout.emptyWindows(order: [a]) == [w2])
    }

    @Test func closingAWindowHandsItsWorkspacesOver() {
        var layout = WindowLayout()
        let w1 = layout.windowIDs[0], w2 = layout.addWindow()
        layout.assign(c, to: w2)
        layout.activate(w2)
        #expect(layout.removeWindow(w2) == w1)
        #expect(layout.window(of: c) == w1)
        #expect(layout.activeWindowID == w1)
        #expect(layout.removeWindow(w1) == nil, "the last window stays")
        #expect(layout.windowIDs == [w1])
    }

    @Test func movingStaysWithinTheWindow() {
        var layout = WindowLayout()
        let w2 = layout.addWindow()
        layout.assign(c, to: w2)
        let order = [a, c, b]
        #expect(layout.moveTarget(for: a, by: 1, order: order) == 2, "a swaps with b, skipping c")
        #expect(layout.moveTarget(for: b, by: -1, order: order) == 0)
        #expect(layout.moveTarget(for: a, by: -1, order: order) == nil)
        #expect(layout.moveTarget(for: c, by: 1, order: order) == nil)
    }

    @Test func renamingAWindowKeepsWhatItHolds() {
        var layout = WindowLayout()
        let w1 = layout.windowIDs[0], fresh = UUID()
        layout.select(b)
        layout.renameWindow(w1, to: fresh)
        #expect(layout.windowIDs == [fresh] && layout.activeWindowID == fresh)
        #expect(layout.selected(in: fresh, order: [a, b]) == b)
    }

    @Test func aFileFromBeforeWindowsLoadsIntoOneWindow() {
        let layout = WindowLayout.restored(windows: nil, workspaceWindows: [(a, nil), (b, nil)], fallbackSelection: b)
        #expect(layout.windowIDs.count == 1)
        #expect(layout.selected(in: layout.windowIDs[0], order: [a, b]) == b)
    }

    @Test func savedWindowsComeBackAndStrayOnesAreRepaired() {
        let w1 = UUID(), w2 = UUID(), empty = UUID(), unknown = UUID()
        let saved = [
            WindowLayout.Saved(id: w1, selectedWorkspaceID: b),
            WindowLayout.Saved(id: w2, selectedWorkspaceID: c),
            WindowLayout.Saved(id: empty, selectedWorkspaceID: nil)
        ]
        let layout = WindowLayout.restored(
            windows: saved,
            workspaceWindows: [(a, w1), (b, w1), (c, w2), (d, unknown)],
            fallbackSelection: nil
        )
        let order = [a, b, c, d]
        #expect(layout.windowIDs == [w1, w2], "the window with nothing in it is dropped")
        #expect(layout.workspaces(in: w1, order: order) == [a, b, d], "d named a window that is not there")
        #expect(layout.selected(in: w1, order: order) == b)
        #expect(layout.selected(in: w2, order: order) == c)
        #expect(layout.saved(order: order, frames: [w2: "f"]).map(\.frame) == [nil, "f"])
    }
}
