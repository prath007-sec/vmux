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

        let snapshots: [(UUID, pid_t?, String)] = surfaces.values.compactMap { surf in
            guard surf.kind == .terminal else { return nil }
            let pid = terminalControllers[surf.id]?.shellPID
            return (surf.id, pid, surf.cwd)
        }

        for (surfID, pid, fallbackCWD) in snapshots {
            let telemetry = await SystemMonitor.shared.inspect(shellPID: pid, fallbackCWD: fallbackCWD, isAppActive: isAppActive)
            guard let surf = surfaces[surfID] else { continue }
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
}
