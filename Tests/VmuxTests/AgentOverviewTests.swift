import Testing
import Foundation
import VmuxProtocol

@Suite struct AgentOverviewTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    func item(_ state: AgentState?, _ offset: TimeInterval, _ id: UUID = UUID()) -> AgentOverview.Item {
        AgentOverview.Item(id: id, state: state, since: t0.addingTimeInterval(offset))
    }

    @Test func waitingAgentsComeFirstLongestWaitOnTop() {
        let idle = item(.idle, 50), working = item(.working, 40), silent = item(nil, 60)
        let waitedLong = item(.needsInput, 10), waitedShort = item(.needsInput, 30)
        let sorted = AgentOverview.sorted([idle, silent, waitedShort, working, waitedLong])
        #expect(sorted.map(\.id) == [waitedLong, waitedShort, working, idle, silent].map(\.id))
    }

    @Test func withinOtherStatesTheMostRecentChangeIsFirst() {
        let older = item(.working, 1), newer = item(.working, 9)
        #expect(AgentOverview.sorted([older, newer]).map(\.id) == [newer.id, older.id])
    }

    @Test func nextWalksThroughEveryWaitingAgentAndWraps() {
        let a = item(.needsInput, 1), b = item(.needsInput, 2), c = item(.needsInput, 3)
        let all = [c, item(.working, 0), a, b]
        #expect(AgentOverview.nextNeedingInput(all, after: nil) == a.id)
        #expect(AgentOverview.nextNeedingInput(all, after: UUID()) == a.id)
        #expect(AgentOverview.nextNeedingInput(all, after: a.id) == b.id)
        #expect(AgentOverview.nextNeedingInput(all, after: b.id) == c.id)
        #expect(AgentOverview.nextNeedingInput(all, after: c.id) == a.id)
    }

    @Test func nextIsNilWhenNobodyIsWaiting() {
        #expect(AgentOverview.nextNeedingInput([item(.working, 0), item(.idle, 1)], after: nil) == nil)
        #expect(AgentOverview.nextNeedingInput([], after: nil) == nil)
    }

    @Test func aTeammateHookReportsItsOwnPane() {
        // The lead's pane: both numbers agree, nothing to override.
        #expect(AgentHookEvent.paneNumberOverride(env: ["TMUX_PANE": "%1", "VMUX_SURFACE_NUM": "1"]) == nil)
        // A teammate: the lead's surface number, its own pane.
        #expect(AgentHookEvent.paneNumberOverride(env: ["TMUX_PANE": "%4", "VMUX_SURFACE_NUM": "1"]) == 4)
        #expect(AgentHookEvent.paneNumberOverride(env: ["VMUX_SURFACE_NUM": "1"]) == nil)
        #expect(AgentHookEvent.paneNumberOverride(env: ["TMUX_PANE": "%4"]) == nil)
        #expect(AgentHookEvent.paneNumberOverride(env: ["TMUX_PANE": "junk", "VMUX_SURFACE_NUM": "1"]) == nil)
        #expect(AgentHookEvent.paneNumberOverride(env: ["TMUX_PANE": "%0", "VMUX_SURFACE_NUM": "1"]) == nil)
    }

    @Test func groupChoicesListUsedNamesFirstWithoutRepeats() {
        #expect(WorkspaceOrder.groupChoices(inUse: []) == ["Development", "Agents", "Review"])
        #expect(WorkspaceOrder.groupChoices(inUse: ["Infra", "agents", " Infra ", ""]) == ["Infra", "agents", "Development", "Review"])
    }

    @Test func ageReadsShort() {
        #expect(AgentOverview.age(since: t0, now: t0.addingTimeInterval(2)) == "now")
        #expect(AgentOverview.age(since: t0, now: t0.addingTimeInterval(45)) == "45s")
        #expect(AgentOverview.age(since: t0, now: t0.addingTimeInterval(125)) == "2m")
        #expect(AgentOverview.age(since: t0, now: t0.addingTimeInterval(7300)) == "2h")
        #expect(AgentOverview.age(since: t0, now: t0.addingTimeInterval(200_000)) == "2d")
        #expect(AgentOverview.age(since: t0, now: t0.addingTimeInterval(-5)) == "now")
    }
}
