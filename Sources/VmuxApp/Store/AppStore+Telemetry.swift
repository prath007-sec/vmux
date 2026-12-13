import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers
import UserNotifications
import VmuxProtocol

extension AppStore {
    // MARK: - Telemetry Loop

    func startTelemetryLoop() {
        telemetryTask = Task { [weak self] in
            while !Task.isCancelled {
                let isActive = await MainActor.run {
                    NSApp.isActive && (NSApp.windows.first?.occlusionState.contains(.visible) ?? true)
                }
                await self?.refreshTelemetry(isAppActive: isActive)
                try? await Task.sleep(for: .seconds(isActive ? 2.0 : 8.0))
            }
        }
    }

    private func refreshTelemetry(isAppActive: Bool = true) async {
        if socketServer?.isHealthyOnDisk != true {
            socketServer?.stop()
            startSocketServer()
        }

        let today = Self.todayDateString()
        if dailyTokensDate != today {
            dailyTokensDate = today
            dailyTokensTotal = 0
            manualReportedTokens = 0
            tokenResetCutoff = nil
        }

        refreshRunningApps()
        systemResources = await SystemMonitor.shared.sampleSystemResources()
        let summary = await AgentTokenTracker.shared.collectTodaySummary(after: tokenResetCutoff)
        tokenSummary = summary

        let terminalIDs: [UUID] = surfaces.values.filter { $0.kind == .terminal }.map(\.id)
        let processTable = await SystemMonitor.shared.processTable()

        for surfID in terminalIDs {
            await refreshPaneTelemetry(surfID, processTable: processTable, isAppActive: isAppActive)
            guard let surf = surfaces[surfID] else { continue }

            let normCWD = URL(fileURLWithPath: surf.cwd).standardizedFileURL.path
            if let wsSnap = summary.byWorkspacePath[normCWD] {
                surf.detectedTokens = wsSnap.totalTokens
                surf.contextPercent = wsSnap.contextPercent
                if let m = wsSnap.latestModel {
                    surf.detectedModel = m
                }
            }

            if let controller = terminalControllers[surfID] {
                let preview = controller.latestNonEmptyLine()
                if !preview.isEmpty {
                    surf.lastOutputLine = preview
                }
                if summary.byWorkspacePath[normCWD] == nil {
                    let screenText = controller.readScreenText(maxLines: 60)
                    let tokenSample = SystemMonitor.parseTokenTelemetry(from: screenText)
                    if let parsedTokens = tokenSample.tokens, parsedTokens > surf.detectedTokens {
                        manualReportedTokens += (parsedTokens - surf.detectedTokens)
                        surf.detectedTokens = parsedTokens
                    }
                    if let pct = tokenSample.contextPercent {
                        surf.contextPercent = pct
                    }
                    if let model = tokenSample.model {
                        surf.detectedModel = model
                    }
                }
            }
        }

        dailyTokensTotal = summary.todayTotalTokens + manualReportedTokens

        if showRightSidebar && rightSidebarTab == .changes {
            refreshDiffInspector()
        }

        if Date().timeIntervalSince(lastPersistenceSaveDate) >= 4.0 {
            savePersistedState()
        }
    }

    /// Refreshes one pane's directory, branch, change state, PR badge and listening ports.
    func refreshPaneTelemetry(
        _ surfID: UUID,
        processTable: PortScanner.ProcessTable? = nil,
        isAppActive: Bool = true
    ) async {
        guard let before = surfaces[surfID], before.kind == .terminal else { return }
        let pid = terminalControllers[surfID]?.shellPID
        // Trust the shell's own report only while it is at its prompt. During a command the
        // live directory of the deepest child is the better answer.
        let reportedCWD = (before.shellReportsActive && !before.isCommandRunning) ? before.cwd : nil
        let telemetry = await SystemMonitor.shared.inspect(
            shellPID: pid,
            fallbackCWD: before.cwd,
            isAppActive: isAppActive,
            reportedCWD: reportedCWD,
            processTable: processTable
        )
        guard let surf = surfaces[surfID] else { return }
        surf.childPID = pid
        if let cwd = telemetry.cwd {
            surf.cwd = cwd
        }
        surf.gitBranch = telemetry.gitBranch
        surf.gitDirty = telemetry.gitDirty
        if let pr = telemetry.prInfo {
            surf.prInfo = pr
        } else if telemetry.gitBranch == nil {
            surf.prInfo = nil
        }

        if !initializedPortBaseline.contains(surfID) {
            initializedPortBaseline.insert(surfID)
            surf.listeningPorts = telemetry.listeningPorts
        } else {
            let oldPorts = Set(surf.listeningPorts)
            let newPorts = Set(telemetry.listeningPorts).subtracting(oldPorts).sorted()
            surf.listeningPorts = telemetry.listeningPorts
            if let firstNewPort = newPorts.first,
               let wsID = findWorkspaceID(forSurfaceID: surfID) ?? selectedWorkspaceID {
                showPortToast(workspaceID: wsID, port: firstNewPort)
            }
        }
    }

    /// Applies what a pane's shell just told us, then refreshes that one pane straight away
    /// instead of waiting for the next timer tick.
    func applyShellReport(_ report: ShellReport) -> Bool {
        guard let surf = surfaces[report.surfaceID], surf.kind == .terminal else { return false }
        guard isNewestMessage(for: report.surfaceID) else { return true }
        surf.shellReportsActive = true
        if report.event == .prompt {
            // Back at the prompt, so any agent that ran here has gone, even if it was killed
            // and never sent its own goodbye.
            surf.setAgentState(nil)
            surf.agentBrand = nil
        }
        surf.isCommandRunning = (report.event == .command)
        if let tty = report.tty {
            surf.ttyName = tty
        }
        if report.event == .command, let tty = surf.ttyName {
            // See whether the command just started is an agent, once it has had a moment to
            // start. Agents without hooks (Antigravity, Gemini, Codex…) are known only this way.
            let id = surf.id
            Task.detached(priority: .utility) { [weak self] in
                try? await Task.sleep(nanoseconds: 700_000_000)
                let brand = AgentBrand.identify(processList: AgentIcons.processList(onTTY: tty))
                await MainActor.run { [weak self] in
                    guard let surf = self?.surfaces[id], surf.isCommandRunning, surf.agentBrand != brand else { return }
                    if brand != nil || surf.agentState == nil { surf.agentBrand = brand }
                }
            }
        }
        if let cwd = report.cwd {
            surf.cwd = cwd
        }
        if report.event == .prompt {
            surf.lastExitCode = report.exitCode
        }
        VmuxEventBus.shared.publish(
            report.event == .prompt ? "surface.prompt" : "surface.command",
            workspaceID: findWorkspaceID(forSurfaceID: surf.id), surfaceID: surf.id,
            payload: report.event == .prompt
                ? ["cwd": surf.cwd, "exit": report.exitCode.map(String.init) ?? ""]
                : ["cwd": surf.cwd]
        )
        let surfID = report.surfaceID
        let finishedCommand = report.event == .prompt
        let cwd = surf.cwd
        Task { [weak self] in
            if finishedCommand {
                // A command just ended; it may have changed the working tree.
                await SystemMonitor.shared.invalidateGit(at: cwd)
            }
            await self?.refreshPaneTelemetry(surfID)
        }
        return true
    }

    /// False when a message accepted later has already been applied to this surface. Requests
    /// are handled concurrently, so two sent back to back can arrive here in either order.
    func isNewestMessage(for surfaceID: UUID) -> Bool {
        let sequence = VmuxSocketServer.connectionSequence
        guard sequence > 0 else { return true }
        if let last = lastAppliedSequence[surfaceID], sequence < last { return false }
        lastAppliedSequence[surfaceID] = sequence
        return true
    }

    /// For a lead about to stop with finished teammates still running: what to tell it so
    /// that it shuts them down first. Nil lets it stop.
    func shutdownRequestForLead(_ event: AgentHookEvent) -> String? {
        guard closeFinishedSubagents, event.kind == .stop,
              let lead = surfaces[event.surfaceID], lead.subagentOf == nil else { return nil }
        let subs = surfaces.values.filter { $0.subagentOf == lead.id }.map { sub -> AgentOverview.Subagent in
            let name = sub.customTitle ?? "surface \(sub.shortNumber)"
            // A message dated before the pane opened is from an earlier teammate of the same name.
            let heard = event.teammateReports[name].map { $0 >= (sub.subagentSince ?? .distantPast).addingTimeInterval(-1) } ?? false
            return AgentOverview.Subagent(name: name, state: sub.agentState, finishedATurn: sub.subagentFinishedATurn, reported: heard)
        }
        return AgentOverview.shutdownRequest(subagents: subs, stopHookActive: event.stopHookActive)
    }

    /// Applies one agent hook: updates the pane's status, remembers the session so it can be
    /// resumed, and raises a notification when the agent wants the user.
    func applyAgentEvent(_ event: AgentHookEvent) -> Bool {
        guard let surf = surfaces[event.surfaceID], surf.kind == .terminal else { return false }
        guard isNewestMessage(for: event.surfaceID) else { return true }
        // "Still waiting at the prompt" changes nothing: the agent is as idle as it was.
        if event.isIdlePrompt { return true }
        let previous = surf.agentState
        surf.setAgentState(AgentState.after(event.kind))
        switch event.kind {
        case .stop:
            // A stop that follows a hook's request ("shut your teammates down") says only
            // that the chore is done; the answer the user wants is the one before it.
            if let message = event.message, !(event.stopHookActive && surf.agentMessage != nil) { surf.agentMessage = message }
            if surf.subagentOf != nil { surf.subagentFinishedATurn = true }
        case .notification: if let message = event.message { surf.agentMessage = message }
        case .userPromptSubmit, .sessionStart, .sessionEnd: surf.agentMessage = nil
        default: break
        }
        if surf.subagentOf != nil, AgentState.after(event.kind) == .working { surf.subagentFinishedATurn = false }
        if event.kind == .sessionEnd {
            surf.agentBrand = nil
        } else if surf.agentBrand == nil {
            surf.agentBrand = AgentBrand.identify(commandLine: event.provider)
        }
        // A new session id, or the end of a turn, is worth keeping at once in case the app
        // does not get to quit normally.
        defer { if [.sessionStart, .stop, .sessionEnd].contains(event.kind) { savePersistedState() } }
        if event.kind == .sessionStart, let args = event.launchArgs { surf.lastAgentLaunchArgs = args }
        if event.kind != .sessionEnd {
            surf.lastAgentProvider = event.provider
            if let session = event.sessionID {
                surf.lastAgentSessionID = session
            }
        }

        VmuxEventBus.shared.publish(
            "agent.hook.\(event.kind.rawValue)",
            workspaceID: findWorkspaceID(forSurfaceID: surf.id), surfaceID: surf.id,
            payload: ["provider": event.provider, "state": surf.agentState?.rawValue ?? "none",
                      "session_id": event.sessionID ?? ""]
        )

        // A checkpoint before each turn (so the turn can be undone) and after it.
        if autoCheckpoints {
            if event.kind == .userPromptSubmit {
                saveCheckpoint(at: surf.cwd, label: "before a prompt", automatic: true)
            } else if event.kind == .stop, previous == .working {
                saveCheckpoint(at: surf.cwd, label: "after a turn", automatic: true)
            }
        }

        let title: String?
        switch event.kind {
        case .notification: title = "Agent needs input"
        case .stop where previous == .working: title = "Agent finished"
        default: title = nil
        }
        if let title,
           let wsID = findWorkspaceID(forSurfaceID: surf.id),
           let paneID = findPaneID(forSurfaceID: surf.id, in: wsID) {
            triggerNotification(
                workspaceID: wsID,
                paneID: paneID,
                surfaceID: surf.id,
                title: title,
                // After a stop that only finished a chore set by a hook, the answer worth
                // showing is the one kept from before it.
                body: (event.kind == .stop ? surf.agentMessage.map(AgentOverview.plainMessage) : nil) ?? event.message ?? surf.displayTitle,
                source: "agent"
            )
        }
        return true
    }

    /// The most pressing agent status among a workspace's panes, for the sidebar.
    func agentStatusLabel(for workspace: WorkspaceModel) -> String? {
        let states = surfaces.values
            .filter { $0.agentState != nil && findWorkspaceID(forSurfaceID: $0.id) == workspace.id }
            .compactMap(\.agentState)
        if states.contains(.needsInput) { return "Needs input" }
        if states.contains(.working) { return "Working" }
        if states.contains(.idle) { return "Idle" }
        return nil
    }
}
