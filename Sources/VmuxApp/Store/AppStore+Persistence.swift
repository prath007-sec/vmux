import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers
import UserNotifications
import VmuxProtocol

extension AppStore {
    // MARK: - Personal Features: Persistence

    static var stateFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("Vmux/state.json")
    }

    static func todayDateString() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: Date())
    }

    func setupDefaultsForFreshLaunch() {
        agentCommand = Self.detectDefaultAgentCommand()
        _ = installHooksAndSkill()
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

    func savePersistedState() {
        // One builder for every save path, so fields cannot drift between them.
        let persistedWorkspaces: [PersistedWorkspace] = workspaces.compactMap { makePersistedWorkspaceSnapshot($0) }

        let state = PersistedAppState(
            sidebarWidth: sidebarWidth,
            showSidebar: showSidebar,
            showRightSidebar: showRightSidebar,
            rightSidebarWidth: rightSidebarWidth,
            collapsedGroups: Array(collapsedGroups),
            agentCommand: agentCommand,
            pinnedFolders: pinnedFolders,
            dockApps: dockApps,
            snippets: snippets,
            dailyTokensDate: dailyTokensDate,
            dailyTokensTotal: dailyTokensTotal,
            tokenResetCutoffTimestamp: tokenResetCutoff?.timeIntervalSince1970,
            selectedWorkspaceID: selectedWorkspaceID,
            workspaces: persistedWorkspaces
        )

        let url = Self.stateFileURL
        let dir = url.deletingLastPathComponent()
        let tmpURL = dir.appendingPathComponent("state.json.tmp")
        let bakURL = dir.appendingPathComponent("state.json.bak")
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted]
            let data = try encoder.encode(state)
            try data.write(to: tmpURL, options: [])

            let fd = Darwin.open(tmpURL.path, O_RDONLY)
            if fd >= 0 {
                _ = Darwin.fsync(fd)
                Darwin.close(fd)
            }

            if fm.fileExists(atPath: url.path) {
                try? fm.removeItem(at: bakURL)
                try? fm.copyItem(at: url, to: bakURL)
            }

            if Darwin.rename(tmpURL.path, url.path) != 0 {
                try data.write(to: url, options: .atomic)
                try? fm.removeItem(at: tmpURL)
            }
            lastPersistenceSaveDate = Date()
        } catch {
            try? fm.removeItem(at: tmpURL)
        }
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
                        customCommand: ps.autoResumeCommand ?? ((autoResumeAgents && ps.lastAgentProvider != nil) ? ps.lastAgentProvider : nil)
                    )
                    surf.lastAgentProvider = ps.lastAgentProvider
                    surf.lastAgentSessionID = ps.lastAgentSessionID
                    surf.autoResumeCommand = ps.autoResumeCommand
                    let surface = surf
                    surfaces[surface.id] = surface
                    builtSurfaceIDs.append(surface.id)
                    switch ps.kind {
                    case .terminal:
                        createTerminalController(
                            for: surface,
                            paneID: pp.id,
                            workspaceID: pws.id,
                            restoredScrollback: ps.scrollbackSnapshot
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
            ws.root = pws.root
            ws.focusedPaneID = pws.root.contains(paneID: pws.focusedPaneID) ? pws.focusedPaneID : firstPaneID
            workspaces.append(ws)
        }

        guard !workspaces.isEmpty else { return false }

        if let savedSel = state.selectedWorkspaceID,
           workspaces.contains(where: { $0.id == savedSel }) {
            selectedWorkspaceID = savedSel
        } else {
            selectedWorkspaceID = workspaces.first?.id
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
