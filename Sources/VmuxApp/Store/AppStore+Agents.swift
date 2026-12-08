import AppKit
import Foundation
import VmuxProtocol

/// One agent in the overview: a pane where an agent reports its state, or one vmux spawned.
struct AgentEntry: Identifiable, Equatable {
    let id: UUID            // the surface
    let workspaceID: UUID
    let paneID: UUID
    let state: AgentState?
    let since: Date
    let title: String
    let workspaceName: String
    let workspaceNumber: Int
    let windowNumber: Int?
    let detail: String
}

extension AppStore {
    /// Every agent in every workspace and window, the ones waiting on the user first.
    var agentEntries: [AgentEntry] {
        var entries: [UUID: AgentEntry] = [:]
        let spawned = Dictionary(agentRuns.map { ($0.surfaceID, $0) }, uniquingKeysWith: { first, _ in first })
        for surf in surfaces.values where surf.kind == .terminal {
            let run = spawned[surf.id]
            // A spawned pane whose program has exited is no longer an agent.
            guard surf.agentState != nil || (run != nil && surf.isProcessRunning) else { continue }
            guard let wsID = findWorkspaceID(forSurfaceID: surf.id),
                  let ws = workspaces.first(where: { $0.id == wsID }),
                  let paneID = findPaneID(forSurfaceID: surf.id, in: wsID) else { continue }
            let window = windowLayout.window(of: wsID)
            entries[surf.id] = AgentEntry(
                id: surf.id, workspaceID: wsID, paneID: paneID,
                state: surf.agentState,
                since: surf.agentStateSince ?? run?.startedAt ?? Date(),
                title: run?.role ?? surf.displayTitle,
                workspaceName: workspaceDisplayTitle(ws), workspaceNumber: ws.shortNumber,
                windowNumber: windowLayout.windowIDs.count > 1 ? windowLayout.number(of: window) : nil,
                detail: surf.attentionReason ?? surf.lastOutputLine
            )
        }
        let order = AgentOverview.sorted(entries.values.map { AgentOverview.Item(id: $0.id, state: $0.state, since: $0.since) })
        return order.compactMap { entries[$0.id] }
    }

    var agentsNeedingInputCount: Int {
        surfaces.values.filter { $0.agentState == .needsInput }.count
    }

    /// Shows an agent's pane, bringing its window forward when it lives in another one.
    func jumpToAgent(_ entry: AgentEntry) {
        let window = windowLayout.window(of: entry.workspaceID)
        if window != activeWindowID { focusWindow(window) }
        selectSurface(entry.id, in: entry.paneID, workspaceID: entry.workspaceID)
    }

    /// Goes to the next agent waiting for the user; repeated use walks through all of them.
    @discardableResult
    func jumpToNextAgentNeedingInput() -> AgentEntry? {
        let entries = agentEntries
        let items = entries.map { AgentOverview.Item(id: $0.id, state: $0.state, since: $0.since) }
        guard let next = AgentOverview.nextNeedingInput(items, after: focusedSurface?.id),
              let entry = entries.first(where: { $0.id == next }) else {
            NSSound.beep()
            return nil
        }
        jumpToAgent(entry)
        return entry
    }

    /// Starts keeping the Dock badge up to date. Safe to call from every window.
    func startDockBadge() {
        guard !dockBadgeStarted else { return }
        dockBadgeStarted = true
        observeDockBadge()
    }

    /// Keeps the Dock icon's badge at the number of panes waiting on the user.
    private func observeDockBadge() {
        let count = withObservationTracking {
            surfaces.values.filter { $0.agentState == .needsInput || $0.needsAttention }.count
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeDockBadge() }
        }
        dockBadgeCount = count
        NSApp?.dockTile.badgeLabel = count > 0 ? String(count) : nil
    }

    func agentEntryJSON(_ entry: AgentEntry) -> JSONValue {
        .object([
            "surface": .string("surface:\(surfaces[entry.id]?.shortNumber ?? 0)"),
            "surface_id": .string(entry.id.uuidString),
            "workspace": .string("workspace:\(entry.workspaceNumber)"),
            "workspace_name": .string(entry.workspaceName),
            "window": entry.windowNumber.map { .string("window:\($0)") } ?? .null,
            "title": .string(entry.title),
            "state": entry.state.map { .string($0.rawValue) } ?? .null,
            "seconds_in_state": .int(Int(Date().timeIntervalSince(entry.since))),
            "detail": .string(entry.detail)
        ])
    }

    /// The most pressing agent state among a workspace's panes.
    func agentState(for workspace: WorkspaceModel) -> AgentState? {
        let states = workspace.paneIDs
            .flatMap { paneGroups[$0]?.surfaceIDs ?? [] }
            .compactMap { surfaces[$0]?.agentState }
        return [.needsInput, .working, .idle].first(where: states.contains)
    }

    func paneAgentNeedsInput(_ paneGroup: PaneGroupModel) -> Bool {
        paneGroup.surfaceIDs.contains { surfaces[$0]?.agentState == .needsInput }
    }

    // MARK: - Sidebar order and groups

    /// Group names offered in the workspace menu: the ones in use, then the stock ones.
    var workspaceGroupChoices: [String] {
        WorkspaceOrder.groupChoices(inUse: workspaces.compactMap(\.groupName))
    }

    /// Asks for a new group name and puts the workspace in it.
    func promptForWorkspaceGroup(_ workspaceID: UUID) {
        let alert = NSAlert()
        alert.messageText = "New Workspace Group"
        alert.informativeText = "Workspaces in the same group sit together in the sidebar."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = "Group name"
        alert.accessoryView = field
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        setWorkspaceGroup(workspaceID, name: field.stringValue)
    }

    /// A workspace row dropped on another: it takes that row's place and joins its group
    /// and window.
    @discardableResult
    func dropWorkspace(_ dragged: UUID, onto target: UUID) -> Bool {
        workspaceDropTargetID = nil
        guard dragged != target,
              let moving = workspaces.first(where: { $0.id == dragged }),
              let destination = workspaces.first(where: { $0.id == target }),
              let index = workspaces.firstIndex(where: { $0.id == target }) else { return false }
        let window = windowLayout.window(of: target)
        if windowLayout.window(of: dragged) != window { _ = moveWorkspace(dragged, toWindow: window) }
        moving.groupName = destination.groupName
        return moveWorkspace(dragged, toIndex: index)
    }

    // MARK: - Search across panes

    /// Where `query` appears in the recent output of every terminal, the focused workspace's
    /// panes first.
    func searchAllPanes(_ query: String, limit: Int = 60) -> [PaneSearchResult] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        var out: [PaneSearchResult] = []
        let selected = selectedWorkspaceID
        let ordered = workspaces.sorted { ($0.id == selected ? 0 : 1) < ($1.id == selected ? 0 : 1) }
        for ws in ordered {
            for paneID in ws.paneIDs {
                for surfaceID in paneGroups[paneID]?.surfaceIDs ?? [] {
                    guard let surf = surfaces[surfaceID], let term = terminalControllers[surfaceID] else { continue }
                    let place = "\(workspaceDisplayTitle(ws)) · \(surf.displayTitle)"
                    // Printed lines plus what is drawn now: a full-screen program such as an
                    // agent redraws in place, so its text is only reliably in the second.
                    let text = term.readScreenText(maxLines: 500) + "\n" + term.visibleText()
                    var seen: Set<String> = []
                    for hit in PaneSearch.hits(in: text, query: query, limit: 16) where seen.insert(hit.text).inserted {
                        guard seen.count <= 8 else { break }
                        out.append(PaneSearchResult(
                            workspaceID: ws.id, paneID: paneID, surfaceID: surfaceID,
                            workspaceNumber: ws.shortNumber, surfaceNumber: surf.shortNumber,
                            place: place, text: hit.text, query: query
                        ))
                        if out.count == limit { return out }
                    }
                }
            }
        }
        return out
    }

    /// Goes to the pane a search hit is in and starts the find bar there on the same text.
    func jumpToSearchHit(_ hit: PaneSearchResult) {
        let window = windowLayout.window(of: hit.workspaceID)
        if window != activeWindowID { focusWindow(window) }
        selectSurface(hit.surfaceID, in: hit.paneID, workspaceID: hit.workspaceID)
        findQuery = hit.query
        showFindBar = true
        runFindSearch(forward: false, resetIndex: true)
    }

    // MARK: - Sending text to an agent

    /// The pane to hand a message to in a workspace; see `AgentOverview.messageTarget`.
    func agentTarget(in workspace: WorkspaceModel) -> UUID? {
        let panes = workspace.paneIDs.flatMap { paneGroups[$0]?.surfaceIDs ?? [] }
            .filter { terminalControllers[$0] != nil }
            .map { (id: $0, state: surfaces[$0]?.agentState) }
        return AgentOverview.messageTarget(panes, focused: paneGroups[workspace.focusedPaneID]?.selectedSurfaceID)
    }

    /// Types `text` into a terminal and presses Enter. Several lines go in as one paste, and
    /// Enter follows a moment later: sent together, a full-screen program would treat the
    /// newline as part of the paste and not submit.
    @discardableResult
    func submitText(_ text: String, toSurface surfaceID: UUID) -> Bool {
        guard let term = terminalControllers[surfaceID], !text.isEmpty else { return false }
        term.sendText(String(decoding: TerminalPaste.bytes(for: text), as: UTF8.self))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.terminalControllers[surfaceID]?.sendText("\r")
        }
        return true
    }

    // MARK: - Review comments

    func beginReviewComment(onLine index: Int) {
        reviewDraftLine = (reviewDraftLine == index) ? nil : index
        reviewDraftText = ""
    }

    /// Saves the comment being written against the diff line it was opened on.
    @discardableResult
    func commitReviewComment() -> Bool {
        defer { reviewDraftLine = nil; reviewDraftText = "" }
        guard let index = reviewDraftLine, let file = selectedDiffFilePath,
              !reviewDraftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let line = DiffLine.parse(selectedDiffText).first(where: { $0.index == index }), line.isCommentable else {
            return false
        }
        reviewComments.append(ReviewComment(file: file, diffLine: line, comment: reviewDraftText))
        return true
    }

    func removeReviewComment(_ id: UUID) {
        reviewComments.removeAll { $0.id == id }
    }

    /// Sends every pending comment to the selected workspace's agent as one message.
    @discardableResult
    func sendReviewComments() -> Bool {
        guard !reviewComments.isEmpty, let ws = selectedWorkspace, let target = agentTarget(in: ws) else { return false }
        guard submitText(ReviewComments.message(reviewComments), toSurface: target) else { return false }
        recordEvent("review.sent", detail: "\(reviewComments.count) comment(s) to \(surfaces[target]?.displayTitle ?? "pane")")
        reviewComments.removeAll()
        return true
    }

    /// Asks a workspace's agent to fix its failing pull request checks.
    @discardableResult
    func sendCIFailureToAgent(in workspace: WorkspaceModel) -> Bool {
        guard let pr = primarySurface(for: workspace)?.prInfo, pr.ciStatus == .failing,
              let target = agentTarget(in: workspace) else { return false }
        let text = ReviewComments.ciMessage(prNumber: pr.number, url: pr.url, failing: pr.failingChecks ?? [])
        guard submitText(text, toSurface: target) else { return false }
        recordEvent("ci.sent", detail: "PR #\(pr.number) to \(surfaces[target]?.displayTitle ?? "pane")")
        return true
    }

    // MARK: - Project setup

    /// Runs the project's `setup` and `run` commands, from its vmux.json, in a new tab of
    /// the workspace. Returns the line it ran, or nil when the project defines neither.
    @discardableResult
    func runWorkspaceSetup(in workspace: WorkspaceModel) -> String? {
        guard let cwd = primarySurface(for: workspace)?.cwd,
              let config = VmuxConfigService.loadProjectConfig(in: cwd),
              let line = WorkspacePorts.setupLine(setup: config.setup, run: config.run),
              let surface = addSurface(in: workspace.id, kind: .terminal, select: false) else { return nil }
        surface.customTitle = "setup"
        // The new shell needs a moment before it reads input.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.submitText(line, toSurface: surface.id)
        }
        recordEvent("workspace.setup", detail: line, workspaceID: workspace.id)
        return line
    }

    // MARK: - Subagent panes

    /// The sub-workspace holding `parent`'s subagents, if it has one.
    func subagentWorkspace(of parent: WorkspaceModel) -> WorkspaceModel? {
        workspaces.first { $0.parentWorkspaceID == parent.id }
    }

    /// Opens a pane for a subagent of the agent in `leadWorkspace`, in the sub-workspace
    /// nested under it (made on first use). The user stays where they are.
    func openSubagentPaneInSubWorkspace(leadWorkspace: WorkspaceModel, beside target: UUID?, command: String?, cwd: String?) -> SurfaceModel? {
        let selectedBefore = selectedWorkspaceID
        defer { if selectedWorkspaceID != selectedBefore { selectedWorkspaceID = selectedBefore } }
        if let child = subagentWorkspace(of: leadWorkspace) {
            // Beside the pane asked for when it is in the sub-workspace, else after the last.
            let panes = child.paneIDs
            let targetPane = target.flatMap { findPaneID(forSurfaceID: $0, in: child.id) } ?? panes.last ?? child.focusedPaneID
            return splitPane(
                workspaceID: child.id, targetPaneID: targetPane,
                direction: SubWorkspaces.splitsSideBySide(existingPanes: panes.count) ? .horizontal : .vertical,
                command: command, cwdOverride: cwd ?? primarySurface(for: leadWorkspace)?.cwd, select: false
            )
        }
        let child = createWorkspace(
            customName: SubWorkspaces.title,
            cwd: cwd ?? primarySurface(for: leadWorkspace)?.cwd,
            command: command, select: false, inWindow: windowID(of: leadWorkspace.id)
        )
        child.parentWorkspaceID = leadWorkspace.id
        child.groupName = leadWorkspace.groupName
        // Listed straight under its parent.
        if let from = workspaces.firstIndex(where: { $0.id == child.id }) {
            workspaces.remove(at: from)
            let at = SubWorkspaces.insertionIndex(
                order: workspaces.map(\.id), parents: workspaces.map(\.parentWorkspaceID), parent: leadWorkspace.id
            ) ?? workspaces.count
            workspaces.insert(child, at: at)
        }
        recordEvent("agent.subworkspace", detail: "Sub-workspace for \(workspaceDisplayTitle(leadWorkspace))", workspaceID: leadWorkspace.id)
        return primarySurface(for: child)
    }

    /// Closes the panes `lead` opened for its subagents, if all of them are finished both now
    /// and after `delay`. The wait leaves time to read what they said, and lets a lead that
    /// stopped only for a moment (more work on the way) keep its team.
    func closeFinishedSubagentPanes(ofLead lead: UUID, after delay: Double) {
        func finished() -> [UUID] {
            let subs = surfaces.values.filter { $0.subagentOf == lead }.map { (id: $0.id, state: $0.agentState) }
            return AgentOverview.finishedSubagents(lead: surfaces[lead]?.agentState, subagents: subs)
        }
        guard !finished().isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.closeFinishedSubagents else { return }
            // Closing a pane moves the selection to it; this must not pull the user out of
            // the workspace they are in, nor take a pane away while they are in it.
            let selectedBefore = self.selectedWorkspaceID
            var ids: [UUID] = []
            for id in finished() {
                guard let wsID = self.findWorkspaceID(forSurfaceID: id),
                      let paneID = self.findPaneID(forSurfaceID: id, in: wsID),
                      let ws = self.workspaces.first(where: { $0.id == wsID }) else { continue }
                let userIsInIt = selectedBefore == wsID && ws.focusedPaneID == paneID
                    && self.paneGroups[paneID]?.selectedSurfaceID == id
                if userIsInIt { continue }
                let focusBefore = ws.focusedPaneID
                self.closeSurface(id, in: paneID, workspaceID: wsID)
                if self.paneGroups[focusBefore] != nil { ws.focusedPaneID = focusBefore }
                ids.append(id)
            }
            if self.selectedWorkspaceID != selectedBefore { self.selectedWorkspaceID = selectedBefore }
            if !ids.isEmpty {
                self.recordEvent("agent.subagents_closed", detail: "\(ids.count) finished subagent pane\(ids.count == 1 ? "" : "s") closed")
            }
        }
    }

    // MARK: - Checkpoints

    /// Saves the files of the repository at `path`, off the main thread.
    /// An automatic save skips a repository rooted at the home folder: that is somebody's
    /// dotfiles, far too big to copy on every prompt.
    func saveCheckpoint(at path: String, label: String, automatic: Bool = false, then done: (@MainActor (CheckpointService.Result) -> Void)? = nil) {
        guard !path.isEmpty else { return }
        let home = NSHomeDirectory()
        Task.detached(priority: .utility) { [weak self] in
            if automatic, CheckpointService.repositoryRoot(for: path) == home { return }
            let result = CheckpointService.create(in: path, label: label)
            await MainActor.run { [weak self] in
                if let checkpoint = result.checkpoint {
                    self?.recordEvent("checkpoint.saved", detail: "\(label) (\(checkpoint.commit.prefix(7)))")
                }
                done?(result)
            }
        }
    }

    /// Opens the list of checkpoints for the focused pane's repository.
    func openCheckpoints() {
        checkpoints = []
        checkpointsRoot = nil
        openCommandPalette(mode: .checkpoints)
        let path = focusedSurface?.cwd ?? NSHomeDirectory()
        Task.detached(priority: .userInitiated) { [weak self] in
            let root = CheckpointService.repositoryRoot(for: path)
            let found = root.map(CheckpointService.list(in:)) ?? []
            await MainActor.run { [weak self] in
                self?.checkpointsRoot = root
                self?.checkpoints = found
            }
        }
    }

    /// Asks before putting the files back, naming how many will change.
    func confirmAndRestoreCheckpoint(_ checkpoint: Checkpoint) {
        guard let root = checkpointsRoot else { return }
        let changed = CheckpointService.changedFiles(since: checkpoint, in: root)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Restore files to \(AgentOverview.age(since: checkpoint.date)) ago?"
        alert.informativeText = changed.isEmpty
            ? "Nothing has changed since this checkpoint."
            : "\(changed.count) file\(changed.count == 1 ? "" : "s") in \((root as NSString).lastPathComponent) will go back to how \(changed.count == 1 ? "it was" : "they were") (\(checkpoint.label)). Files created since then are removed. The current state is saved first, so you can undo this from the same list.\n\n"
                + changed.prefix(12).joined(separator: "\n") + (changed.count > 12 ? "\n…" : "")
        alert.addButton(withTitle: "Restore")
        alert.addButton(withTitle: "Cancel")
        guard !changed.isEmpty, alert.runModal() == .alertFirstButtonReturn else { return }
        restoreCheckpoint(checkpoint.id, at: root)
    }

    func restoreCheckpoint(_ id: String, at path: String, then done: (@MainActor (CheckpointService.Result) -> Void)? = nil) {
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = CheckpointService.restore(id, in: path)
            await MainActor.run { [weak self] in
                self?.recordEvent("checkpoint.restored", detail: result.checkpoint.map { "\($0.label) (\($0.commit.prefix(7)))" } ?? result.message)
                self?.refreshDiffInspector()
                done?(result)
            }
        }
    }
}

struct PaneSearchResult: Equatable {
    let workspaceID: UUID
    let paneID: UUID
    let surfaceID: UUID
    let workspaceNumber: Int
    let surfaceNumber: Int
    /// "workspace · tab", for display.
    let place: String
    let text: String
    let query: String
}
