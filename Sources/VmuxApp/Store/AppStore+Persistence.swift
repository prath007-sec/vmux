import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers
import UserNotifications
import VmuxProtocol

extension AppStore {
    // MARK: - Personal Features: Persistence

    static var stateFileURL: URL {
        VmuxPaths.stateFile
    }

    static func todayDateString() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: Date())
    }

    func setupDefaultsForFreshLaunch() {
        agentCommand = Self.detectDefaultAgentCommand()
        if !VmuxPaths.isIsolatedProfile { _ = installHooksAndSkill() }
        dockApps = Self.discoverDefaultDockApps()
        snippets = [
            CommandSnippet(title: "Launch Agent CLI (\(agentCommand))", command: agentCommand),
            CommandSnippet(title: "Git Status", command: "git status -sb"),
            CommandSnippet(title: "Git Diff Stat", command: "git diff --stat"),
            CommandSnippet(title: "Listening Ports", command: "lsof -iTCP -sTCP:LISTEN -nP"),
        ]
    }

    private static func detectDefaultAgentCommand() -> String {
        let home = NSHomeDirectory()
        let searchDirs = [
            home + "/.local/bin",
            home + "/.claude/local",
            home + "/.gemini/bin",
            home + "/.npm-global/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin"
        ]
        let candidates = ["agy", "gemini", "codex", "claude"]
        let fm = FileManager.default
        for cmd in candidates {
            for dir in searchDirs {
                if fm.isExecutableFile(atPath: dir + "/" + cmd) {
                    return cmd
                }
            }
        }
        return "agy"
    }

    private static func discoverDefaultDockApps() -> [DockAppItem] {
        let candidates = [
            "/Applications/Obsidian.app",
            "/Applications/Notion.app",
            "/Applications/Gemini.app",
            "/Applications/Google Chrome.app",
            "/Applications/Antigravity.app",
        ]
        var items: [DockAppItem] = []
        for path in candidates where FileManager.default.fileExists(atPath: path) {
            let bundle = Bundle(path: path)
            let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            items.append(DockAppItem(name: name, appPath: path, bundleIdentifier: bundle?.bundleIdentifier))
        }
        return items
    }

    /// Saves every few seconds, so that if the Mac loses power or the app is killed, the
    /// workspaces, tabs, their output and the agent sessions to resume are at most a few
    /// seconds old. Unchanged files are not rewritten. Safe to call more than once.
    func startAutosave(every seconds: TimeInterval = 5) {
        guard autosaveTimer == nil else { return }
        autosaveTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.savePersistedState() }
        }
    }

    func savePersistedState() {
        // One builder for every save path, so fields cannot drift between them.
        var scrollbacks: [UUID: String] = [:]
        let persistedWorkspaces: [PersistedWorkspace] = workspaces
            .compactMap { makePersistedWorkspaceSnapshot($0) }
            .map { $0.strippingScrollback { scrollbacks[$0] = $1 } }
            .map { saved in
                var saved = saved
                saved.windowID = windowLayout.window(of: saved.id)
                return saved
            }

        // Output text of closed items is not kept across restarts; their layout and
        // directories are.
        let closed: [ClosedItemEntry] = closedHistory.suffix(20).map { entry in
            switch entry {
            case .surface(let surface, let workspaceID, let paneID):
                return .surface(surface.withoutScrollback, workspaceID: workspaceID, paneID: paneID)
            case .workspace(let workspace):
                return .workspace(workspace.strippingScrollback())
            }
        }

        let state = PersistedAppState(
            sidebarWidth: sidebarWidth,
            showSidebar: showSidebar,
            showRightSidebar: showRightSidebar,
            rightSidebarWidth: rightSidebarWidth,
            collapsedGroups: Array(collapsedGroups).sorted(),
            agentCommand: agentCommand,
            pinnedFolders: pinnedFolders,
            dockApps: dockApps,
            snippets: snippets,
            dailyTokensDate: dailyTokensDate,
            dailyTokensTotal: dailyTokensTotal,
            tokenResetCutoffTimestamp: tokenResetCutoff?.timeIntervalSince1970,
            selectedWorkspaceID: selectedWorkspaceID,
            workspaces: persistedWorkspaces,
            closedHistory: closed.isEmpty ? nil : closed,
            windows: windowLayout.saved(order: workspaces.map(\.id), frames: currentWindowFrames())
        )

        // Sorted keys make the output identical when nothing changed, so the file is only
        // rewritten when there is something new to keep.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(state) {
            _ = try? stateWriter.write(data, to: Self.stateFileURL)
        }
        scrollbackStore.save(scrollbacks)
        lastPersistenceSaveDate = Date()
    }

    func loadPersistedState() -> Bool {
        let url = Self.stateFileURL
        let bakURL = url.deletingLastPathComponent().appendingPathComponent("state.json.bak")
        let loadedState: PersistedAppState? = {
            for candidate in [url, bakURL] {
                if FileManager.default.fileExists(atPath: candidate.path),
                   let data = try? Data(contentsOf: candidate),
                   let decoded = try? JSONDecoder().decode(PersistedAppState.self, from: data),
                   !decoded.workspaces.isEmpty {
                    return decoded
                }
            }
            return nil
        }()
        guard let state = loadedState else {
            return false
        }

        sidebarWidth = min(max(state.sidebarWidth, VmuxTheme.minSidebarWidth), VmuxTheme.maxSidebarWidth)
        showSidebar = state.showSidebar
        showRightSidebar = state.showRightSidebar ?? false
        rightSidebarWidth = min(max(state.rightSidebarWidth ?? 340, 260), 540)
        collapsedGroups = Set(state.collapsedGroups ?? [])
        agentCommand = state.agentCommand.isEmpty ? "agy" : state.agentCommand
        pinnedFolders = state.pinnedFolders
        dockApps = state.dockApps.isEmpty ? Self.discoverDefaultDockApps() : state.dockApps
        snippets = state.snippets

        let today = Self.todayDateString()
        if state.dailyTokensDate == today {
            dailyTokensDate = today
            dailyTokensTotal = state.dailyTokensTotal
            if let cutoffTS = state.tokenResetCutoffTimestamp {
                tokenResetCutoff = Date(timeIntervalSince1970: cutoffTS)
            }
        } else {
            dailyTokensDate = today
            dailyTokensTotal = 0
            tokenResetCutoff = nil
        }

        for pws in state.workspaces {
            let wsNum = nextWorkspaceNum; nextWorkspaceNum += 1
            var paneMap: [UUID: PersistedPaneGroup] = [:]
            for pp in pws.panes {
                paneMap[pp.id] = pp
            }

            var validPaneIDs: [UUID] = []
            for pid in pws.root.allPaneIDs {
                guard let pp = paneMap[pid], !pp.surfaces.isEmpty else { continue }
                let paneNum = nextPaneNum; nextPaneNum += 1
                var builtSurfaceIDs: [UUID] = []
                for ps in pp.surfaces {
                    let surfNum = nextSurfaceNum; nextSurfaceNum += 1
                    let surf = SurfaceModel(
                        id: ps.id,
                        shortNumber: surfNum,
                        kind: ps.kind,
                        customTitle: ps.customTitle,
                        cwd: ps.cwd,
                        urlString: ps.urlString,
                        customCommand: ps.autoResumeCommand ?? AgentResume.command(
                            provider: ps.lastAgentProvider,
                            sessionID: ps.lastAgentSessionID,
                            wasActive: ps.agentActiveAtSave,
                            autoResume: autoResumeAgents,
                            launchArgs: ps.lastAgentLaunchArgs
                        )
                    )
                    surf.lastAgentProvider = ps.lastAgentProvider
                    surf.lastAgentSessionID = ps.lastAgentSessionID
                    surf.lastAgentLaunchArgs = ps.lastAgentLaunchArgs
                    surf.autoResumeCommand = ps.autoResumeCommand
                    surf.browserProfile = ps.browserProfile
                    let surface = surf
                    surfaces[surface.id] = surface
                    builtSurfaceIDs.append(surface.id)
                    switch ps.kind {
                    case .terminal:
                        createTerminalController(
                            for: surface,
                            paneID: pp.id,
                            workspaceID: pws.id,
                            // Older state files carried the text inline.
                            restoredScrollback: ps.scrollbackSnapshot ?? scrollbackStore.load(ps.id)
                        )
                    case .browser:
                        createBrowserController(for: surface, paneID: pp.id, workspaceID: pws.id)
                    }
                }
                let selectedSurf = builtSurfaceIDs.contains(pp.selectedSurfaceID) ? pp.selectedSurfaceID : builtSurfaceIDs[0]
                let pg = PaneGroupModel(id: pp.id, shortNumber: paneNum, initialSurfaceID: selectedSurf)
                pg.surfaceIDs = builtSurfaceIDs
                pg.selectedSurfaceID = selectedSurf
                paneGroups[pp.id] = pg
                validPaneIDs.append(pp.id)
            }

            guard let firstPaneID = validPaneIDs.first else { continue }
            let ws = WorkspaceModel(
                id: pws.id,
                shortNumber: wsNum,
                customName: pws.customName,
                initialPaneID: firstPaneID
            )
            ws.isMarkedDone = pws.isMarkedDone
            ws.groupName = pws.groupName
            ws.notes = pws.notes ?? ""
            ws.todos = pws.todos ?? []
            ws.sshHost = pws.sshHost
            ws.sshTransport = pws.sshTransport
            // Panes that had nothing left to bring back come out of the layout.
            var root = pws.root
            for pid in pws.root.allPaneIDs where !validPaneIDs.contains(pid) {
                if let pruned = root.removing(targetPaneID: pid) { root = pruned }
            }
            ws.root = root
            ws.focusedPaneID = root.contains(paneID: pws.focusedPaneID) ? pws.focusedPaneID : firstPaneID
            workspaces.append(ws)
        }

        guard !workspaces.isEmpty else { return false }
        closedHistory = state.closedHistory ?? []

        let live = Set(workspaces.map(\.id))
        windowLayout = WindowLayout.restored(
            windows: state.windows,
            workspaceWindows: state.workspaces.filter { live.contains($0.id) }.map { ($0.id, $0.windowID) },
            fallbackSelection: state.selectedWorkspaceID
        )
        for window in state.windows ?? [] {
            if let frame = window.frame { savedWindowFrames[window.id] = frame }
        }

        if let ws = selectedWorkspace, let pg = paneGroups[ws.focusedPaneID] {
            recordFocusHistory(workspaceID: ws.id, paneID: pg.id, surfaceID: pg.selectedSurfaceID)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                self?.focusNativeView(forSurfaceID: pg.selectedSurfaceID)
            }
        }
        return true
    }
}
