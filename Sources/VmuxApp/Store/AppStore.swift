import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers
import UserNotifications
import VmuxProtocol

enum CommandPaletteMode: Sendable {
    case allCommands
    case workspacesOnly
}

struct PaletteItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String?
    let shortcut: String?
    let icon: String
    let action: @MainActor () -> Void
}

@MainActor
@Observable
final class AppStore {
    var workspaces: [WorkspaceModel] = []
    var paneGroups: [UUID: PaneGroupModel] = [:]
    var surfaces: [UUID: SurfaceModel] = [:]
    var selectedWorkspaceID: UUID?
    var notifications: [VmuxNotification] = []

    // Chrome & Layout State
    var showSidebar: Bool = true
    var sidebarWidth: CGFloat = VmuxTheme.defaultSidebarWidth
    var isFullScreen: Bool = false

    // Popovers & Modals (stored on @Observable store so SwiftUI views need zero @State macros)
    var showNotificationsPopover: Bool = false
    var showAccountPopover: Bool = false
    var showCloudPopover: Bool = false
    var showShortcutsSheet: Bool = false
    var showCommandPalette: Bool = false
    var commandPaletteMode: CommandPaletteMode = .allCommands
    var commandPaletteQuery: String = ""
    var commandPaletteSelectedIndex: Int = 0
    var isUpgradeDismissed: Bool = false
    var isHoveringUpgrade: Bool = false

    // Inline Rename & Hover State
    var renamingWorkspaceID: UUID?
    var renameWorkspaceDraft: String = ""
    var renamingSurfaceID: UUID?
    var renameSurfaceDraft: String = ""
    var hoveredWorkspaceID: UUID?
    var hoveredSurfaceID: UUID?
    var activeTabDrag: DraggedTabState? = nil

    // Wave 1: Right Inspector, Find Bar, Zoom, Flash, Closed History & Groups
    var showRightSidebar: Bool = false
    var rightSidebarWidth: CGFloat = 340
    var rightSidebarTab: RightSidebarTab = .changes
    var gitChangedFiles: [GitChangedFile] = []
    var selectedDiffFilePath: String? = nil
    var selectedDiffText: String = ""
    var previewedFilePath: String? = nil
    var previewedFileText: String = ""
    var expandedDirectoryPaths: Set<String> = []
    var newTodoDraft: String = ""

    var showFindBar: Bool = false
    var findQuery: String = ""
    var findMatchCount: Int = 0
    var findCurrentIndex: Int = 0
    var findPreviewLine: String = ""

    var fontSizeOffset: CGFloat = 0
    var flashingPaneID: UUID? = nil

    var collapsedGroups: Set<String> = []
    var groupingWorkspaceID: UUID? = nil
    var groupNameDraft: String = ""

    // Wave 2: Settings, Themes, vmux.json Config & Bookmarks
    var showSettingsSheet: Bool = false
    var themePreset: VmuxThemePreset = .matteDark
    var autoResumeAgents: Bool = false
    var notifyMinSeconds: Int = 10
    var defaultBrowserURL: String = "https://www.google.com"
    var defaultSSHTransport: String = "ssh"
    var browserBookmarks: [BrowserBookmarkItem] = []
    var globalUserCommands: [VmuxProjectCommand] = []

    // Wave 3: Multi-Agent Inbox, Inter-Agent Bus, Events & Settings Banner
    var agentRuns: [AgentRunItem] = []
    var agentMessages: [AgentBusMessage] = []
    var eventLog: [VmuxEventEntry] = []
    var newSubagentRoleDraft: String = ""
    var newSubagentPromptDraft: String = ""
    var statusBannerMessage: String = ""

    // Wave 4: Supercharged SSH, Mosh, Port Tunneling & Immortal local-tmux
    var showSSHConnectSheet: Bool = false
    var sshHostDraft: String = ""
    var sshTransportDraft: String = "ssh"
    var sshForwardPortDraft: String = ""

    var activeCanvasHex: String {
        if themePreset == .matteDark {
            return ghosttyConfig.backgroundHex
        }
        return themePreset.canvasHex
    }

    @ObservationIgnored
    var closedHistory: [ClosedItemEntry] = []

    // Focus History (powers <- and -> buttons in sidebar header)
    var focusHistory: [FocusHistoryEntry] = []
    var focusHistoryIndex: Int = -1

    // Personal Features State
    var agentCommand: String = "agy"
    var pinnedFolders: [PinnedFolderItem] = []
    var dockApps: [DockAppItem] = []
    var runningBundleIDs: Set<String> = []
    var snippets: [CommandSnippet] = []
    var showSnippetsOverlay: Bool = false
    var snippetSearchQuery: String = ""
    var newSnippetTitle: String = ""
    var newSnippetCommand: String = ""

    var showTokenPopover: Bool = false
    var tokenSummary: AgentTokenSummary = .empty
    var manualReportedTokens: Int = 0
    var tokenResetCutoff: Date? = nil
    var dailyTokensTotal: Int = 0
    var dailyTokensDate: String = ""

    var activePortToast: PortToast? = nil
    var systemResources = SystemResourceSnapshot(cpuPercent: 0, memoryUsedGB: 0, memoryTotalGB: 16)

    var focusTimerRemainingSeconds: Int? = nil
    var focusTimerRunning: Bool = false
    var showFocusTimerPopover: Bool = false

    var socketStatusText: String = "Starting..."

    @ObservationIgnored
    let ghosttyConfig = GhosttyUserConfig.load()

    @ObservationIgnored
    private var terminalControllers: [UUID: TerminalPaneController] = [:]

    @ObservationIgnored
    private var browserControllers: [UUID: BrowserPaneController] = [:]

    @ObservationIgnored
    private var telemetryTask: Task<Void, Never>?

    @ObservationIgnored
    private var focusTimerTask: Task<Void, Never>?

    @ObservationIgnored
    private var portToastDismissTask: Task<Void, Never>?

    @ObservationIgnored
    private var initializedPortBaseline: Set<UUID> = []

    @ObservationIgnored
    private var lastPersistenceSaveDate: Date = .distantPast

    @ObservationIgnored
    private var socketServer: VmuxSocketServer?

    @ObservationIgnored
    private let sshTunnelManager = SSHTunnelManager()

    @ObservationIgnored
    private var isNavigatingHistory = false

    @ObservationIgnored
    private var nextWorkspaceNum = 1

    @ObservationIgnored
    private var nextPaneNum = 1

    @ObservationIgnored
    private var nextSurfaceNum = 1

    @ObservationIgnored
    private var paneFramesInWindow: [UUID: CGRect] = [:]

    @ObservationIgnored
    private var workspaceRowFramesInWindow: [UUID: CGRect] = [:]

    @ObservationIgnored
    private var dragEventMonitor: Any? = nil

    init() {
        setupNotificationsIfBundled()
        dailyTokensDate = Self.todayDateString()
        if !loadPersistedState() {
            setupDefaultsForFreshLaunch()
            _ = createWorkspace(customName: nil, cwd: NSHomeDirectory(), select: true)
        }
        reloadConfiguration()
        _ = installHooksAndSkill()
        refreshRunningApps()
        startTelemetryLoop()
        startFocusTimerLoop()
        startSocketServer()
    }

    // MARK: - Computed Selections

    var selectedWorkspace: WorkspaceModel? {
        guard let id = selectedWorkspaceID else { return workspaces.first }
        return workspaces.first(where: { $0.id == id }) ?? workspaces.first
    }

    var focusedPaneGroup: PaneGroupModel? {
        guard let ws = selectedWorkspace else { return nil }
        return paneGroups[ws.focusedPaneID]
    }

    var focusedSurface: SurfaceModel? {
        guard let pg = focusedPaneGroup else { return nil }
        return surfaces[pg.selectedSurfaceID]
    }

    var totalUnreadCount: Int {
        notifications.filter { !$0.isRead }.count
    }

    var canNavigateBack: Bool {
        focusHistoryIndex > 0
    }

    var canNavigateForward: Bool {
        focusHistoryIndex >= 0 && focusHistoryIndex < focusHistory.count - 1
    }

    // MARK: - Controller Accessors

    func terminalController(for surfaceID: UUID) -> TerminalPaneController? {
        terminalControllers[surfaceID]
    }

    func browserController(for surfaceID: UUID) -> BrowserPaneController? {
        browserControllers[surfaceID]
    }

    // MARK: - Workspace Lifecycle

    @discardableResult
    func createWorkspace(
        customName: String? = nil,
        cwd: String? = nil,
        command: String? = nil,
        select: Bool = true
    ) -> WorkspaceModel {
        let wsNum = nextWorkspaceNum; nextWorkspaceNum += 1
        let paneNum = nextPaneNum; nextPaneNum += 1
        let surfNum = nextSurfaceNum; nextSurfaceNum += 1

        let resolvedCWD = cwd ?? NSHomeDirectory()
        let workspaceID = UUID()
        let paneID = UUID()

        let surface = SurfaceModel(
            shortNumber: surfNum,
            kind: .terminal,
            cwd: resolvedCWD,
            customCommand: command
        )
        surfaces[surface.id] = surface

        let paneGroup = PaneGroupModel(
            id: paneID,
            shortNumber: paneNum,
            initialSurfaceID: surface.id
        )
        paneGroups[paneID] = paneGroup

        let cleanName = (customName?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
        let workspace = WorkspaceModel(
            id: workspaceID,
            shortNumber: wsNum,
            customName: cleanName,
            initialPaneID: paneID
        )

        createTerminalController(for: surface, paneID: paneID, workspaceID: workspaceID)
        workspaces.append(workspace)

        if select {
            selectedWorkspaceID = workspaceID
            recordFocusHistory(workspaceID: workspaceID, paneID: paneID, surfaceID: surface.id)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
                self?.terminalControllers[surface.id]?.focus()
            }
        }

        return workspace
    }

    func createWorkspaceChoosingFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "New Workspace"
        if panel.runModal() == .OK, let url = panel.url {
            _ = createWorkspace(customName: nil, cwd: url.path, select: true)
        }
    }

    func selectWorkspace(_ id: UUID) {
        guard let ws = workspaces.first(where: { $0.id == id }) else { return }
        selectedWorkspaceID = ws.id
        if let pg = paneGroups[ws.focusedPaneID] {
            clearAttention(forSurfaceID: pg.selectedSurfaceID)
            recordFocusHistory(workspaceID: ws.id, paneID: pg.id, surfaceID: pg.selectedSurfaceID)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
                self?.focusNativeView(forSurfaceID: pg.selectedSurfaceID)
            }
        }
    }

    func selectWorkspace(at index: Int) {
        guard index >= 0 && index < workspaces.count else { return }
        selectWorkspace(workspaces[index].id)
    }

    func startRenamingSelectedWorkspace() {
        guard let ws = selectedWorkspace else { return }
        renamingWorkspaceID = ws.id
        renameWorkspaceDraft = workspaceDisplayTitle(ws)
    }

    func commitWorkspaceRename(_ id: UUID) {
        let trimmed = renameWorkspaceDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if let ws = workspaces.first(where: { $0.id == id }) {
            ws.customName = trimmed.isEmpty ? nil : trimmed
        }
        renamingWorkspaceID = nil
    }

    func toggleMarkSelectedWorkspaceDone() {
        guard let ws = selectedWorkspace else { return }
        ws.isMarkedDone.toggle()
    }

    func closeWorkspace(_ id: UUID) {
        guard let idx = workspaces.firstIndex(where: { $0.id == id }) else { return }
        let ws = workspaces[idx]
        sshTunnelManager.stopTunnels(for: id)
        if let snapshot = makePersistedWorkspaceSnapshot(ws) {
            pushClosedHistory(.workspace(snapshot))
        }

        for pid in ws.paneIDs {
            paneFramesInWindow.removeValue(forKey: pid)
            if let pg = paneGroups.removeValue(forKey: pid) {
                for sid in pg.surfaceIDs {
                    destroySurfaceResources(sid)
                }
            }
        }
        workspaceRowFramesInWindow.removeValue(forKey: id)
        notifications.removeAll { $0.workspaceID == id }
        focusHistory.removeAll { $0.workspaceID == id }
        focusHistoryIndex = min(focusHistoryIndex, focusHistory.count - 1)
        workspaces.remove(at: idx)

        if workspaces.isEmpty {
            _ = createWorkspace(cwd: NSHomeDirectory(), select: true)
        } else if selectedWorkspaceID == id {
            let nextIdx = min(idx, workspaces.count - 1)
            selectWorkspace(workspaces[nextIdx].id)
        }
    }

    // MARK: - Surfaces (Tabs inside a Pane)

    @discardableResult
    func addSurface(
        in workspaceID: UUID? = nil,
        paneID: UUID? = nil,
        kind: SurfaceKind = .terminal,
        url: String? = nil,
        command: String? = nil,
        select: Bool = true
    ) -> SurfaceModel? {
        guard let ws = workspaceID.flatMap({ id in workspaces.first(where: { $0.id == id }) }) ?? selectedWorkspace else {
            return nil
        }
        let targetPaneID = paneID ?? ws.focusedPaneID
        guard let pg = paneGroups[targetPaneID] else { return nil }

        let baseCWD = surfaces[pg.selectedSurfaceID]?.cwd ?? NSHomeDirectory()
        let resolvedURL = url ?? detectedDefaultBrowserURL(for: ws)
        let surfNum = nextSurfaceNum; nextSurfaceNum += 1

        let surface = SurfaceModel(
            shortNumber: surfNum,
            kind: kind,
            cwd: baseCWD,
            urlString: resolvedURL,
            customCommand: command
        )
        surfaces[surface.id] = surface
        pg.surfaceIDs.append(surface.id)

        switch kind {
        case .terminal:
            createTerminalController(for: surface, paneID: pg.id, workspaceID: ws.id)
        case .browser:
            createBrowserController(for: surface, paneID: pg.id, workspaceID: ws.id)
        }

        if select {
            pg.selectedSurfaceID = surface.id
            ws.focusedPaneID = pg.id
            selectedWorkspaceID = ws.id
            recordFocusHistory(workspaceID: ws.id, paneID: pg.id, surfaceID: surface.id)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.focusNativeView(forSurfaceID: surface.id)
            }
        }
        return surface
    }

    func selectSurface(_ surfaceID: UUID, in paneID: UUID, workspaceID: UUID) {
        guard let ws = workspaces.first(where: { $0.id == workspaceID }),
              let pg = paneGroups[paneID],
              pg.surfaceIDs.contains(surfaceID) else { return }
        selectedWorkspaceID = workspaceID
        ws.focusedPaneID = paneID
        pg.selectedSurfaceID = surfaceID
        clearAttention(forSurfaceID: surfaceID)
        recordFocusHistory(workspaceID: workspaceID, paneID: paneID, surfaceID: surfaceID)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
            self?.focusNativeView(forSurfaceID: surfaceID)
        }
    }

    func cycleSurfaceInFocusedPane(delta: Int) {
        guard let ws = selectedWorkspace,
              let pg = paneGroups[ws.focusedPaneID],
              pg.surfaceIDs.count > 1,
              let idx = pg.surfaceIDs.firstIndex(of: pg.selectedSurfaceID) else { return }
        let nextIdx = (idx + delta + pg.surfaceIDs.count) % pg.surfaceIDs.count
        selectSurface(pg.surfaceIDs[nextIdx], in: pg.id, workspaceID: ws.id)
    }

    func startRenamingFocusedSurface() {
        guard let surf = focusedSurface else { return }
        renamingSurfaceID = surf.id
        renameSurfaceDraft = surf.displayTitle
    }

    func commitSurfaceRename(_ id: UUID) {
        let trimmed = renameSurfaceDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if let surf = surfaces[id] {
            surf.customTitle = trimmed.isEmpty ? nil : trimmed
        }
        renamingSurfaceID = nil
    }

    func closeFocusedSurface() {
        guard let ws = selectedWorkspace,
              let pg = paneGroups[ws.focusedPaneID] else { return }
        closeSurface(pg.selectedSurfaceID, in: pg.id, workspaceID: ws.id)
    }

    func closeSurface(_ surfaceID: UUID, in paneID: UUID, workspaceID: UUID) {
        guard workspaces.contains(where: { $0.id == workspaceID }),
              let pg = paneGroups[paneID],
              let idx = pg.surfaceIDs.firstIndex(of: surfaceID) else { return }

        if pg.surfaceIDs.count == 1 {
            closePane(paneID, in: workspaceID)
            return
        }

        if let s = surfaces[surfaceID] {
            pushClosedHistory(.surface(makePersistedSurfaceSnapshot(s), workspaceID: workspaceID, paneID: paneID))
        }

        pg.surfaceIDs.remove(at: idx)
        if pg.selectedSurfaceID == surfaceID {
            let nextIdx = min(idx, pg.surfaceIDs.count - 1)
            pg.selectedSurfaceID = pg.surfaceIDs[nextIdx]
        }
        destroySurfaceResources(surfaceID)
        selectedWorkspaceID = workspaceID
        if let ws = workspaces.first(where: { $0.id == workspaceID }) {
            ws.focusedPaneID = paneID
            recordFocusHistory(workspaceID: workspaceID, paneID: paneID, surfaceID: pg.selectedSurfaceID)
        }
        focusNativeView(forSurfaceID: pg.selectedSurfaceID)
    }

    // MARK: - Split Panes

    @discardableResult
    func splitFocusedPane(
        direction: SplitDirection,
        kind: SurfaceKind = .terminal,
        url: String? = nil,
        command: String? = nil
    ) -> SurfaceModel? {
        guard let ws = selectedWorkspace else { return nil }
        return splitPane(
            workspaceID: ws.id,
            targetPaneID: ws.focusedPaneID,
            direction: direction,
            kind: kind,
            url: url,
            command: command
        )
    }

    @discardableResult
    func splitPane(
        workspaceID: UUID,
        targetPaneID: UUID,
        direction: SplitDirection,
        kind: SurfaceKind = .terminal,
        url: String? = nil,
        command: String? = nil,
        cwdOverride: String? = nil,
        select: Bool = true
    ) -> SurfaceModel? {
        guard let ws = workspaces.first(where: { $0.id == workspaceID }) else { return nil }
        let baseCWD: String
        if let override = cwdOverride?.trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty,
           FileManager.default.fileExists(atPath: override) {
            baseCWD = override
        } else if let targetPG = paneGroups[targetPaneID],
                  let activeSurf = surfaces[targetPG.selectedSurfaceID] {
            baseCWD = activeSurf.cwd
        } else {
            baseCWD = NSHomeDirectory()
        }

        let resolvedURL = url ?? detectedDefaultBrowserURL(for: ws)
        let paneNum = nextPaneNum; nextPaneNum += 1
        let surfNum = nextSurfaceNum; nextSurfaceNum += 1

        let newSurface = SurfaceModel(
            shortNumber: surfNum,
            kind: kind,
            cwd: baseCWD,
            urlString: resolvedURL,
            customCommand: command
        )
        surfaces[newSurface.id] = newSurface

        let newPane = PaneGroupModel(
            shortNumber: paneNum,
            initialSurfaceID: newSurface.id
        )
        paneGroups[newPane.id] = newPane

        switch kind {
        case .terminal:
            createTerminalController(for: newSurface, paneID: newPane.id, workspaceID: workspaceID)
        case .browser:
            createBrowserController(for: newSurface, paneID: newPane.id, workspaceID: workspaceID)
        }

        ws.zoomedPaneID = nil
        ws.root = ws.root.splitting(targetPaneID: targetPaneID, newPaneID: newPane.id, direction: direction)
        if select {
            ws.focusedPaneID = newPane.id
            selectedWorkspaceID = ws.id
            recordFocusHistory(workspaceID: ws.id, paneID: newPane.id, surfaceID: newSurface.id)

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
                self?.focusNativeView(forSurfaceID: newSurface.id)
            }
        }
        return newSurface
    }

    func openBrowserInSplit(url: String? = nil) {
        guard let ws = selectedWorkspace else { return }
        // If there is already a browser surface visible in any pane, focus/navigate it
        for pid in ws.paneIDs {
            if let pg = paneGroups[pid],
               let bSurfID = pg.surfaceIDs.first(where: { surfaces[$0]?.kind == .browser }) {
                selectSurface(bSurfID, in: pid, workspaceID: ws.id)
                if let url, !url.isEmpty {
                    browserControllers[bSurfID]?.navigate(to: url)
                }
                return
            }
        }
        _ = splitFocusedPane(direction: .horizontal, kind: .browser, url: url)
    }

    func focusAddressBarIfBrowser() {
        guard let surf = focusedSurface, surf.kind == .browser else { return }
        browserControllers[surf.id]?.focusAddressBar()
    }

    func closePane(_ paneID: UUID, in workspaceID: UUID) {
        guard let ws = workspaces.first(where: { $0.id == workspaceID }),
              ws.root.contains(paneID: paneID) else { return }

        if ws.paneIDs.count == 1 {
            closeWorkspace(workspaceID)
            return
        }

        if let pg = paneGroups[paneID] {
            for sid in pg.surfaceIDs {
                if let s = surfaces[sid] {
                    pushClosedHistory(.surface(makePersistedSurfaceSnapshot(s), workspaceID: workspaceID, paneID: paneID))
                }
            }
        }

        let allIDs = ws.paneIDs
        let fallbackPane = allIDs.first(where: { $0 != paneID })
        if let newRoot = ws.root.removing(targetPaneID: paneID) {
            ws.root = newRoot
            paneFramesInWindow.removeValue(forKey: paneID)
            if ws.zoomedPaneID == paneID {
                ws.zoomedPaneID = nil
            }
            if ws.focusedPaneID == paneID, let next = fallbackPane ?? newRoot.allPaneIDs.first {
                ws.focusedPaneID = next
            }
            if let removedPG = paneGroups.removeValue(forKey: paneID) {
                for sid in removedPG.surfaceIDs {
                    destroySurfaceResources(sid)
                }
            }
            selectedWorkspaceID = workspaceID
            if let activePG = paneGroups[ws.focusedPaneID] {
                recordFocusHistory(workspaceID: workspaceID, paneID: ws.focusedPaneID, surfaceID: activePG.selectedSurfaceID)
                focusNativeView(forSurfaceID: activePG.selectedSurfaceID)
            }
        }
    }

    func focusPane(_ paneID: UUID, in workspaceID: UUID) {
        guard let ws = workspaces.first(where: { $0.id == workspaceID }),
              let pg = paneGroups[paneID] else { return }
        selectedWorkspaceID = workspaceID
        ws.focusedPaneID = paneID
        clearAttention(forSurfaceID: pg.selectedSurfaceID)
        recordFocusHistory(workspaceID: workspaceID, paneID: paneID, surfaceID: pg.selectedSurfaceID)
        focusNativeView(forSurfaceID: pg.selectedSurfaceID)
    }

    func moveFocusDirectionally(_ direction: NavigationDirection) {
        guard let ws = selectedWorkspace,
              let target = ws.root.neighbor(of: ws.focusedPaneID, direction: direction) else { return }
        focusPane(target, in: ws.id)
    }

    func resizeFocusedSplit(axis: SplitDirection, delta: CGFloat) {
        guard let ws = selectedWorkspace else { return }
        ws.root = ws.root.nudgingRatio(containing: ws.focusedPaneID, axis: axis, delta: delta)
    }

    func toggleZoomFocusedPane() {
        guard let ws = selectedWorkspace else { return }
        if ws.zoomedPaneID == ws.focusedPaneID {
            ws.zoomedPaneID = nil
        } else {
            ws.zoomedPaneID = ws.focusedPaneID
        }
    }

    func updateSplitRatio(workspaceID: UUID, splitID: UUID, ratio: CGFloat) {
        guard let ws = workspaces.first(where: { $0.id == workspaceID }) else { return }
        ws.root = ws.root.updatingRatio(splitID: splitID, ratio: ratio)
    }

    // MARK: - Wave 1: Find, Zoom, Equalize, Flash, Groups, Right Inspector, Reopen Closed

    func toggleRightSidebar(tab: RightSidebarTab? = nil) {
        if let tab {
            if showRightSidebar && rightSidebarTab == tab {
                showRightSidebar = false
            } else {
                rightSidebarTab = tab
                showRightSidebar = true
                if tab == .changes {
                    refreshDiffInspector()
                }
            }
        } else {
            showRightSidebar.toggle()
            if showRightSidebar && rightSidebarTab == .changes {
                refreshDiffInspector()
            }
        }
        savePersistedState()
    }

    func refreshDiffInspector() {
        let cwd = focusedSurface?.cwd ?? NSHomeDirectory()
        Task { [weak self] in
            let files = await GitDiffService.shared.changedFiles(in: cwd)
            let chosenFile: GitChangedFile? = {
                if let current = self?.selectedDiffFilePath,
                   let match = files.first(where: { $0.path == current }) {
                    return match
                }
                return files.first
            }()
            let diffText: String
            if let chosenFile {
                diffText = await GitDiffService.shared.unifiedDiff(for: chosenFile.path, status: chosenFile.status, in: cwd)
            } else {
                diffText = ""
            }
            await MainActor.run {
                guard let self else { return }
                self.gitChangedFiles = files
                self.selectedDiffFilePath = chosenFile?.path
                self.selectedDiffText = diffText
            }
        }
    }

    func selectDiffFile(_ file: GitChangedFile) {
        selectedDiffFilePath = file.path
        let cwd = focusedSurface?.cwd ?? NSHomeDirectory()
        Task { [weak self] in
            let diffText = await GitDiffService.shared.unifiedDiff(for: file.path, status: file.status, in: cwd)
            await MainActor.run {
                self?.selectedDiffText = diffText
            }
        }
    }

    func previewFile(at path: String) {
        previewedFilePath = path
        if let content = try? String(contentsOfFile: path, encoding: .utf8) {
            let lines = content.split(separator: "\n", omittingEmptySubsequences: false).prefix(250)
            previewedFileText = lines.joined(separator: "\n")
        } else {
            previewedFileText = "(Binary or unreadable file)"
        }
    }

    func addTodoToSelectedWorkspace() {
        guard let ws = selectedWorkspace else { return }
        let trimmed = newTodoDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        ws.todos.append(WorkspaceTodoItem(text: trimmed))
        newTodoDraft = ""
        savePersistedState()
    }

    func toggleTodo(_ todoID: UUID, in workspaceID: UUID) {
        guard let ws = workspaces.first(where: { $0.id == workspaceID }),
              let idx = ws.todos.firstIndex(where: { $0.id == todoID }) else { return }
        ws.todos[idx].isDone.toggle()
        savePersistedState()
    }

    func deleteTodo(_ todoID: UUID, in workspaceID: UUID) {
        guard let ws = workspaces.first(where: { $0.id == workspaceID }) else { return }
        ws.todos.removeAll { $0.id == todoID }
        savePersistedState()
    }

    func setWorkspaceGroup(_ workspaceID: UUID, name: String?) {
        guard let ws = workspaces.first(where: { $0.id == workspaceID }) else { return }
        let cleaned = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        ws.groupName = (cleaned?.isEmpty == false) ? cleaned : nil
        groupingWorkspaceID = nil
        savePersistedState()
    }

    func toggleGroupCollapsed(_ groupName: String) {
        if collapsedGroups.contains(groupName) {
            collapsedGroups.remove(groupName)
        } else {
            collapsedGroups.insert(groupName)
        }
        savePersistedState()
    }

    func openFindBar() {
        showFindBar = true
        runFindSearch(forward: true, resetIndex: true)
    }

    func closeFindBar() {
        showFindBar = false
        findMatchCount = 0
        findPreviewLine = ""
        if let sid = focusedSurface?.id {
            focusNativeView(forSurfaceID: sid)
        }
    }

    func runFindSearch(forward: Bool = true, resetIndex: Bool = false) {
        let q = findQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            findMatchCount = 0
            findCurrentIndex = 0
            findPreviewLine = ""
            return
        }
        guard let surf = focusedSurface else { return }
        if surf.kind == .browser, let browser = browserControllers[surf.id] {
            let escaped = q.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
            let backwards = forward ? "false" : "true"
            Task {
                _ = try? await browser.evaluateJavaScript("window.find('\(escaped)', false, \(backwards), true)")
            }
            findMatchCount = 1
            findCurrentIndex = 1
            findPreviewLine = "Browser match"
            return
        }
        guard let term = terminalControllers[surf.id] else { return }
        let lines = term.readScreenText(maxLines: 500)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        let matching = lines.filter { $0.range(of: q, options: .caseInsensitive) != nil }
        findMatchCount = matching.count
        guard !matching.isEmpty else {
            findCurrentIndex = 0
            findPreviewLine = "No matches in recent buffer"
            return
        }
        if resetIndex {
            findCurrentIndex = matching.count
        } else {
            let zeroBased = max(findCurrentIndex - 1, 0)
            let nextZero = (zeroBased + (forward ? 1 : -1) + matching.count) % matching.count
            findCurrentIndex = nextZero + 1
        }
        findPreviewLine = matching[max(findCurrentIndex - 1, 0)].trimmingCharacters(in: .whitespaces)
    }

    func adjustFontSize(delta: CGFloat) {
        fontSizeOffset = min(max(fontSizeOffset + delta, -4), 14)
        let targetSize = ghosttyConfig.fontSize + fontSizeOffset
        for controller in terminalControllers.values {
            controller.setFontSize(targetSize)
        }
    }

    func resetFontSize() {
        fontSizeOffset = 0
        for controller in terminalControllers.values {
            controller.setFontSize(ghosttyConfig.fontSize)
        }
    }

    func clearFocusedScrollback() {
        guard let surf = focusedSurface, surf.kind == .terminal else { return }
        terminalControllers[surf.id]?.clearScrollback()
    }

    func equalizeFocusedSplits() {
        guard let ws = selectedWorkspace else { return }
        ws.root = ws.root.equalizingRatios()
        savePersistedState()
    }

    func flashFocusedPane() {
        guard let ws = selectedWorkspace else { return }
        let targetPane = ws.focusedPaneID
        flashingPaneID = targetPane
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
            if self?.flashingPaneID == targetPane {
                self?.flashingPaneID = nil
            }
        }
    }

    private func pushClosedHistory(_ item: ClosedItemEntry) {
        closedHistory.append(item)
        if closedHistory.count > 30 {
            closedHistory.removeFirst()
        }
    }

    @discardableResult
    func reopenLastClosedItem() -> Bool {
        guard let last = closedHistory.popLast() else {
            NSSound.beep()
            return false
        }
        switch last {
        case .surface(let ps, let wsID, let paneID):
            guard let ws = workspaces.first(where: { $0.id == wsID }) ?? selectedWorkspace else { return false }
            let targetPaneID = (paneGroups[paneID] != nil && ws.root.contains(paneID: paneID)) ? paneID : ws.focusedPaneID
            guard let pg = paneGroups[targetPaneID] else { return false }

            let surfNum = nextSurfaceNum; nextSurfaceNum += 1
            let restored = SurfaceModel(
                id: UUID(),
                shortNumber: surfNum,
                kind: ps.kind,
                customTitle: ps.customTitle,
                cwd: ps.cwd,
                urlString: ps.urlString
            )
            surfaces[restored.id] = restored
            pg.surfaceIDs.append(restored.id)
            pg.selectedSurfaceID = restored.id
            switch restored.kind {
            case .terminal:
                createTerminalController(for: restored, paneID: pg.id, workspaceID: ws.id, restoredScrollback: ps.scrollbackSnapshot)
            case .browser:
                createBrowserController(for: restored, paneID: pg.id, workspaceID: ws.id)
            }
            selectSurface(restored.id, in: pg.id, workspaceID: ws.id)
            savePersistedState()
            return true

        case .workspace(let pws):
            restoreWorkspaceFromSnapshot(pws, regenerateIDs: true, select: true)
            savePersistedState()
            return true
        }
    }

    private func makePersistedSurfaceSnapshot(_ s: SurfaceModel) -> PersistedSurface {
        let snapshot: String? = {
            guard s.kind == .terminal,
                  let raw = terminalControllers[s.id]?.readScreenText(maxLines: 150) else {
                return nil
            }
            let trimmed = raw.trimmingCharacters(in: .newlines)
            guard !trimmed.isEmpty else { return nil }
            if trimmed.count > 16_384 {
                return String(trimmed.suffix(16_384))
            }
            return trimmed
        }()
        return PersistedSurface(
            id: s.id,
            kind: s.kind,
            customTitle: s.customTitle,
            cwd: s.cwd,
            urlString: s.urlString,
            scrollbackSnapshot: snapshot,
            lastAgentProvider: s.lastAgentProvider,
            lastAgentSessionID: s.lastAgentSessionID,
            autoResumeCommand: s.autoResumeCommand
        )
    }

    private func makePersistedWorkspaceSnapshot(_ ws: WorkspaceModel) -> PersistedWorkspace? {
        let persistedPanes: [PersistedPaneGroup] = ws.paneIDs.compactMap { pid in
            guard let pg = paneGroups[pid] else { return nil }
            let persistedSurfaces = pg.surfaceIDs.compactMap { sid in
                surfaces[sid].map { makePersistedSurfaceSnapshot($0) }
            }
            guard !persistedSurfaces.isEmpty else { return nil }
            return PersistedPaneGroup(
                id: pg.id,
                selectedSurfaceID: pg.selectedSurfaceID,
                surfaces: persistedSurfaces
            )
        }
        guard !persistedPanes.isEmpty else { return nil }
        return PersistedWorkspace(
            id: ws.id,
            customName: ws.customName,
            isMarkedDone: ws.isMarkedDone,
            groupName: ws.groupName,
            notes: ws.notes,
            todos: ws.todos,
            sshHost: ws.sshHost,
            sshTransport: ws.sshTransport,
            root: ws.root,
            focusedPaneID: ws.focusedPaneID,
            panes: persistedPanes
        )
    }

    private func restoreWorkspaceFromSnapshot(_ pws: PersistedWorkspace, regenerateIDs: Bool, select: Bool) {
        let wsID = regenerateIDs ? UUID() : pws.id
        let wsNum = nextWorkspaceNum; nextWorkspaceNum += 1
        var paneIDRemap: [UUID: UUID] = [:]
        for oldPID in pws.root.allPaneIDs {
            paneIDRemap[oldPID] = regenerateIDs ? UUID() : oldPID
        }

        var paneMap: [UUID: PersistedPaneGroup] = [:]
        for pp in pws.panes {
            paneMap[pp.id] = pp
        }

        var validPaneIDs: [UUID] = []
        for oldPID in pws.root.allPaneIDs {
            guard let pp = paneMap[oldPID], !pp.surfaces.isEmpty,
                  let newPID = paneIDRemap[oldPID] else { continue }
            let paneNum = nextPaneNum; nextPaneNum += 1
            var builtSurfaceIDs: [UUID] = []
            var selectedNewSurfID: UUID?
            for ps in pp.surfaces {
                let surfNum = nextSurfaceNum; nextSurfaceNum += 1
                let newSID = regenerateIDs ? UUID() : ps.id
                let surface = SurfaceModel(
                    id: newSID,
                    shortNumber: surfNum,
                    kind: ps.kind,
                    customTitle: ps.customTitle,
                    cwd: ps.cwd,
                    urlString: ps.urlString,
                    customCommand: ps.autoResumeCommand
                )
                surface.lastAgentProvider = ps.lastAgentProvider
                surface.lastAgentSessionID = ps.lastAgentSessionID
                surface.autoResumeCommand = ps.autoResumeCommand
                surfaces[surface.id] = surface
                builtSurfaceIDs.append(surface.id)
                if ps.id == pp.selectedSurfaceID {
                    selectedNewSurfID = newSID
                }
                switch ps.kind {
                case .terminal:
                    createTerminalController(for: surface, paneID: newPID, workspaceID: wsID, restoredScrollback: ps.scrollbackSnapshot)
                case .browser:
                    createBrowserController(for: surface, paneID: newPID, workspaceID: wsID)
                }
            }
            let resolvedSelected = selectedNewSurfID ?? builtSurfaceIDs[0]
            let pg = PaneGroupModel(id: newPID, shortNumber: paneNum, initialSurfaceID: resolvedSelected)
            pg.surfaceIDs = builtSurfaceIDs
            pg.selectedSurfaceID = resolvedSelected
            paneGroups[newPID] = pg
            validPaneIDs.append(newPID)
        }

        guard let firstPane = validPaneIDs.first else { return }
        func remapNode(_ node: SplitNode) -> SplitNode {
            switch node {
            case .leaf(let oldPID):
                return .leaf(paneID: paneIDRemap[oldPID] ?? firstPane)
            case .split(_, let dir, let ratio, let first, let second):
                return .split(id: regenerateIDs ? UUID() : node.id, direction: dir, ratio: ratio, first: remapNode(first), second: remapNode(second))
            }
        }

        let ws = WorkspaceModel(id: wsID, shortNumber: wsNum, customName: pws.customName, initialPaneID: firstPane)
        ws.isMarkedDone = pws.isMarkedDone
        ws.groupName = pws.groupName
        ws.notes = pws.notes ?? ""
        ws.todos = pws.todos ?? []
        ws.sshHost = pws.sshHost
        ws.sshTransport = pws.sshTransport
        ws.root = remapNode(pws.root)
        let mappedFocused = paneIDRemap[pws.focusedPaneID]
        ws.focusedPaneID = (mappedFocused != nil && ws.root.contains(paneID: mappedFocused!)) ? mappedFocused! : firstPane
        workspaces.append(ws)
        if select {
            selectWorkspace(ws.id)
        }
    }

    func exportSession(to path: String) throws {
        savePersistedState()
        let src = Self.stateFileURL
        let dest = URL(fileURLWithPath: path)
        let fm = FileManager.default
        if fm.fileExists(atPath: dest.path) {
            try fm.removeItem(at: dest)
        }
        try fm.copyItem(at: src, to: dest)
    }

    func importSession(from path: String) throws -> Int {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let state = try JSONDecoder().decode(PersistedAppState.self, from: data)
        for pws in state.workspaces {
            restoreWorkspaceFromSnapshot(pws, regenerateIDs: true, select: true)
        }
        savePersistedState()
        return state.workspaces.count
    }

    // MARK: - Premiere Pro-Style Tab Drag & Docking

    func reportPaneFrame(_ rect: CGRect, for paneID: UUID) {
        guard rect.width > 1, rect.height > 1 else { return }
        paneFramesInWindow[paneID] = rect
    }

    func clearPaneFrame(for paneID: UUID) {
        paneFramesInWindow.removeValue(forKey: paneID)
    }

    func reportWorkspaceRowFrame(_ rect: CGRect, for workspaceID: UUID) {
        guard rect.width > 1, rect.height > 1 else { return }
        workspaceRowFramesInWindow[workspaceID] = rect
    }

    func clearWorkspaceRowFrame(for workspaceID: UUID) {
        workspaceRowFramesInWindow.removeValue(forKey: workspaceID)
    }

    func beginPotentialTabDrag(
        surface: SurfaceModel,
        sourcePaneID: UUID,
        sourceWorkspaceID: UUID,
        initialPointInWindow: CGPoint
    ) {
        endDragMonitor()
        var hasExceededThreshold = false
        dragEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp, .keyDown]) { [weak self] event in
            guard let self else { return event }
            switch event.type {
            case .keyDown:
                if event.keyCode == 53 && hasExceededThreshold {
                    self.endDragMonitor()
                    self.cancelTabDrag()
                    return nil
                }
                return event

            case .leftMouseDragged:
                let winH = event.window?.contentView?.bounds.height ?? event.window?.frame.height ?? 800
                let pt = CGPoint(x: event.locationInWindow.x, y: winH - event.locationInWindow.y)
                if !hasExceededThreshold {
                    if hypot(pt.x - initialPointInWindow.x, pt.y - initialPointInWindow.y) < 5 {
                        return event
                    }
                    hasExceededThreshold = true
                }
                self.updateTabDrag(
                    surface: surface,
                    sourcePaneID: sourcePaneID,
                    sourceWorkspaceID: sourceWorkspaceID,
                    pointInWindow: pt
                )
                return nil

            case .leftMouseUp:
                self.endDragMonitor()
                if hasExceededThreshold {
                    self.commitTabDrop()
                } else {
                    self.selectSurface(surface.id, in: sourcePaneID, workspaceID: sourceWorkspaceID)
                }
                return nil

            default:
                return event
            }
        }
    }

    private func endDragMonitor() {
        if let monitor = dragEventMonitor {
            NSEvent.removeMonitor(monitor)
            dragEventMonitor = nil
        }
    }

    func updateTabDrag(
        surface: SurfaceModel,
        sourcePaneID: UUID,
        sourceWorkspaceID: UUID,
        pointInWindow: CGPoint
    ) {
        let previewText: String = {
            if surface.kind == .terminal, let term = terminalControllers[surface.id] {
                let recent = term.readScreenText(maxLines: 8)
                    .split(separator: "\n", omittingEmptySubsequences: true)
                    .suffix(2)
                    .map(String.init)
                    .joined(separator: "\n")
                if !recent.isEmpty { return recent }
            }
            return surface.kind == .browser ? surface.urlString : surface.shortCWD
        }()

        var drag = activeTabDrag ?? DraggedTabState(
            surfaceID: surface.id,
            sourcePaneID: sourcePaneID,
            sourceWorkspaceID: sourceWorkspaceID,
            title: surface.displayTitle,
            kind: surface.kind,
            previewText: previewText,
            currentPoint: pointInWindow,
            targetPaneID: nil,
            targetZone: nil,
            targetWorkspaceID: nil
        )
        drag.currentPoint = pointInWindow

        if showSidebar,
           let matchedWS = workspaces.first(where: { ws in
               ws.id != sourceWorkspaceID && (workspaceRowFramesInWindow[ws.id]?.contains(pointInWindow) == true)
           }) {
            drag.targetWorkspaceID = matchedWS.id
            drag.targetPaneID = nil
            drag.targetZone = nil
            activeTabDrag = drag
            return
        }

        drag.targetWorkspaceID = nil
        drag.targetPaneID = nil
        drag.targetZone = nil

        if let ws = selectedWorkspace {
            let visiblePaneIDs = ws.zoomedPaneID.map { [$0] } ?? ws.paneIDs
            let sourceCount = paneGroups[sourcePaneID]?.surfaceIDs.count ?? 0
            let isSourcePaneCollapsed = (sourceWorkspaceID == ws.id) && (ws.paneIDs.count > 1) && (sourceCount <= 1)
            let candidatePaneIDs = isSourcePaneCollapsed
                ? visiblePaneIDs.filter { $0 != sourcePaneID }
                : visiblePaneIDs

            for pid in candidatePaneIDs {
                guard let rect = paneFramesInWindow[pid], rect.contains(pointInWindow) else { continue }
                let zone = Self.computeDropZone(point: pointInWindow, in: rect)
                let isNoOpSelfCenter = (pid == sourcePaneID && zone == .center && sourceCount <= 1)
                if !isNoOpSelfCenter {
                    drag.targetPaneID = pid
                    drag.targetZone = zone
                }
                break
            }
        }

        activeTabDrag = drag
    }

    func cancelTabDrag() {
        endDragMonitor()
        activeTabDrag = nil
    }

    func commitTabDrop() {
        endDragMonitor()
        guard let drag = activeTabDrag else { return }
        activeTabDrag = nil

        if let targetWSID = drag.targetWorkspaceID {
            _ = moveSurfaceToWorkspace(
                surfaceID: drag.surfaceID,
                fromPaneID: drag.sourcePaneID,
                fromWorkspaceID: drag.sourceWorkspaceID,
                toWorkspaceID: targetWSID
            )
            return
        }

        if let targetPaneID = drag.targetPaneID, let zone = drag.targetZone {
            let targetWSID = selectedWorkspace?.id ?? drag.sourceWorkspaceID
            _ = dockSurface(
                surfaceID: drag.surfaceID,
                sourcePaneID: drag.sourcePaneID,
                sourceWorkspaceID: drag.sourceWorkspaceID,
                targetPaneID: targetPaneID,
                targetWorkspaceID: targetWSID,
                zone: zone
            )
        }
    }

    private static func computeDropZone(point: CGPoint, in rect: CGRect) -> PaneDropZone {
        if point.y <= rect.minY + VmuxTheme.tabBarHeight + 6 {
            return .center
        }
        let bodyMinY = rect.minY + VmuxTheme.tabBarHeight
        let bodyHeight = max(rect.height - VmuxTheme.tabBarHeight, 1)
        let nx = min(max((point.x - rect.minX) / max(rect.width, 1), 0), 1)
        let ny = min(max((point.y - bodyMinY) / bodyHeight, 0), 1)

        if nx > 0.24 && nx < 0.76 && ny > 0.24 && ny < 0.76 {
            return .center
        }

        let dLeft = nx
        let dRight = 1.0 - nx
        let dTop = ny
        let dBottom = 1.0 - ny
        let minEdge = min(min(dLeft, dRight), min(dTop, dBottom))

        if minEdge == dLeft { return .left }
        if minEdge == dRight { return .right }
        if minEdge == dTop { return .top }
        return .bottom
    }

    @discardableResult
    func dockSurface(
        surfaceID: UUID,
        sourcePaneID: UUID,
        sourceWorkspaceID: UUID,
        targetPaneID: UUID,
        targetWorkspaceID: UUID,
        zone: PaneDropZone
    ) -> UUID? {
        guard surfaces[surfaceID] != nil,
              let sourceWS = workspaces.first(where: { $0.id == sourceWorkspaceID }),
              let targetWS = workspaces.first(where: { $0.id == targetWorkspaceID }),
              let sourcePG = paneGroups[sourcePaneID],
              let targetPG = paneGroups[targetPaneID],
              sourcePG.surfaceIDs.contains(surfaceID) else {
            return nil
        }

        if zone == .center {
            if sourcePaneID == targetPaneID {
                selectSurface(surfaceID, in: targetPaneID, workspaceID: targetWorkspaceID)
                return targetPaneID
            }

            if !detachSurfaceFromSource(
                surfaceID: surfaceID,
                sourcePaneID: sourcePaneID,
                sourceWS: sourceWS,
                allowCollapseSinglePaneWorkspace: sourceWorkspaceID != targetWorkspaceID
            ) {
                return nil
            }

            if !targetPG.surfaceIDs.contains(surfaceID) {
                targetPG.surfaceIDs.append(surfaceID)
            }
            targetPG.selectedSurfaceID = surfaceID
            updateSurfaceOwnership(surfaceID: surfaceID, paneID: targetPaneID, workspaceID: targetWorkspaceID)
            targetWS.focusedPaneID = targetPaneID
            selectedWorkspaceID = targetWorkspaceID
            clearAttention(forSurfaceID: surfaceID)
            recordFocusHistory(workspaceID: targetWorkspaceID, paneID: targetPaneID, surfaceID: surfaceID)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
                self?.focusNativeView(forSurfaceID: surfaceID)
            }
            savePersistedState()
            return targetPaneID
        }

        let direction: SplitDirection = (zone == .left || zone == .right) ? .horizontal : .vertical
        let insertFirst: Bool = (zone == .left || zone == .top)

        if sourcePaneID == targetPaneID && sourcePG.surfaceIDs.count == 1 {
            // Lone tab dragged to edge of its own pane: spawn fresh shell on vacated half and dock live surface at target edge.
            let surfNum = nextSurfaceNum; nextSurfaceNum += 1
            let replacement = SurfaceModel(
                shortNumber: surfNum,
                kind: .terminal,
                cwd: surfaces[surfaceID]?.cwd ?? NSHomeDirectory()
            )
            surfaces[replacement.id] = replacement
            createTerminalController(for: replacement, paneID: sourcePG.id, workspaceID: targetWorkspaceID)
            sourcePG.surfaceIDs = [replacement.id]
            sourcePG.selectedSurfaceID = replacement.id

            let paneNum = nextPaneNum; nextPaneNum += 1
            let newPane = PaneGroupModel(shortNumber: paneNum, initialSurfaceID: surfaceID)
            paneGroups[newPane.id] = newPane

            targetWS.zoomedPaneID = nil
            targetWS.root = targetWS.root.splitting(
                targetPaneID: targetPaneID,
                newPaneID: newPane.id,
                direction: direction,
                insertFirst: insertFirst
            )
            updateSurfaceOwnership(surfaceID: surfaceID, paneID: newPane.id, workspaceID: targetWorkspaceID)
            targetWS.focusedPaneID = newPane.id
            selectedWorkspaceID = targetWorkspaceID
            clearAttention(forSurfaceID: surfaceID)
            recordFocusHistory(workspaceID: targetWorkspaceID, paneID: newPane.id, surfaceID: surfaceID)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
                self?.focusNativeView(forSurfaceID: surfaceID)
            }
            savePersistedState()
            return newPane.id
        }

        if !detachSurfaceFromSource(
            surfaceID: surfaceID,
            sourcePaneID: sourcePaneID,
            sourceWS: sourceWS,
            allowCollapseSinglePaneWorkspace: sourceWorkspaceID != targetWorkspaceID
        ) {
            return nil
        }

        let paneNum = nextPaneNum; nextPaneNum += 1
        let newPane = PaneGroupModel(shortNumber: paneNum, initialSurfaceID: surfaceID)
        paneGroups[newPane.id] = newPane

        targetWS.zoomedPaneID = nil
        targetWS.root = targetWS.root.splitting(
            targetPaneID: targetPaneID,
            newPaneID: newPane.id,
            direction: direction,
            insertFirst: insertFirst
        )
        updateSurfaceOwnership(surfaceID: surfaceID, paneID: newPane.id, workspaceID: targetWorkspaceID)
        targetWS.focusedPaneID = newPane.id
        selectedWorkspaceID = targetWorkspaceID
        clearAttention(forSurfaceID: surfaceID)
        recordFocusHistory(workspaceID: targetWorkspaceID, paneID: newPane.id, surfaceID: surfaceID)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            self?.focusNativeView(forSurfaceID: surfaceID)
        }
        savePersistedState()
        return newPane.id
    }

    @discardableResult
    func moveSurfaceToWorkspace(
        surfaceID: UUID,
        fromPaneID: UUID,
        fromWorkspaceID: UUID,
        toWorkspaceID: UUID
    ) -> UUID? {
        guard fromWorkspaceID != toWorkspaceID,
              let toWS = workspaces.first(where: { $0.id == toWorkspaceID }),
              let targetPG = paneGroups[toWS.focusedPaneID] else {
            return nil
        }
        return dockSurface(
            surfaceID: surfaceID,
            sourcePaneID: fromPaneID,
            sourceWorkspaceID: fromWorkspaceID,
            targetPaneID: targetPG.id,
            targetWorkspaceID: toWS.id,
            zone: .center
        )
    }

    private func detachSurfaceFromSource(
        surfaceID: UUID,
        sourcePaneID: UUID,
        sourceWS: WorkspaceModel,
        allowCollapseSinglePaneWorkspace: Bool
    ) -> Bool {
        guard let sourcePG = paneGroups[sourcePaneID],
              let idx = sourcePG.surfaceIDs.firstIndex(of: surfaceID) else {
            return false
        }

        if sourcePG.surfaceIDs.count > 1 {
            sourcePG.surfaceIDs.remove(at: idx)
            if sourcePG.selectedSurfaceID == surfaceID {
                let nextIdx = min(idx, sourcePG.surfaceIDs.count - 1)
                sourcePG.selectedSurfaceID = sourcePG.surfaceIDs[nextIdx]
            }
            return true
        }

        if sourceWS.paneIDs.count > 1 {
            sourcePG.surfaceIDs.removeAll { $0 == surfaceID }
            if let collapsed = sourceWS.root.removing(targetPaneID: sourcePaneID) {
                sourceWS.root = collapsed
            }
            if sourceWS.zoomedPaneID == sourcePaneID {
                sourceWS.zoomedPaneID = nil
            }
            paneGroups.removeValue(forKey: sourcePaneID)
            paneFramesInWindow.removeValue(forKey: sourcePaneID)
            if sourceWS.focusedPaneID == sourcePaneID, let nextPane = sourceWS.paneIDs.first {
                sourceWS.focusedPaneID = nextPane
            }
            return true
        }

        guard allowCollapseSinglePaneWorkspace else { return false }

        if workspaces.count > 1 {
            sourcePG.surfaceIDs.removeAll { $0 == surfaceID }
            paneGroups.removeValue(forKey: sourcePaneID)
            paneFramesInWindow.removeValue(forKey: sourcePaneID)
            workspaceRowFramesInWindow.removeValue(forKey: sourceWS.id)
            focusHistory.removeAll { $0.workspaceID == sourceWS.id }
            focusHistoryIndex = min(focusHistoryIndex, focusHistory.count - 1)
            workspaces.removeAll { $0.id == sourceWS.id }
            return true
        }

        return false
    }

    private func updateSurfaceOwnership(surfaceID: UUID, paneID: UUID, workspaceID: UUID) {
        if let term = terminalControllers[surfaceID] {
            term.paneID = paneID
            term.workspaceID = workspaceID
            term.refreshSizeAndDisplay()
        }
        if let browser = browserControllers[surfaceID] {
            browser.paneID = paneID
        }
        for i in notifications.indices where notifications[i].surfaceID == surfaceID {
            let old = notifications[i]
            if old.paneID != paneID || old.workspaceID != workspaceID {
                notifications[i] = VmuxNotification(
                    id: old.id,
                    workspaceID: workspaceID,
                    paneID: paneID,
                    surfaceID: old.surfaceID,
                    title: old.title,
                    body: old.body,
                    timestamp: old.timestamp,
                    isRead: old.isRead,
                    source: old.source
                )
            }
        }
    }

    // MARK: - Wave 2: Configuration, Theme Presets, Bookmarks & Browser Navigation

    func reloadConfiguration() {
        let cfg = VmuxConfigService.loadGlobalConfig()
        if let presetRaw = cfg.themePreset, let preset = VmuxThemePreset(rawValue: presetRaw) {
            themePreset = preset
        }
        if let cmd = cfg.agentCommand, !cmd.isEmpty {
            agentCommand = cmd
        }
        if let autoRes = cfg.autoResumeAgents {
            autoResumeAgents = autoRes
        }
        if let minSec = cfg.notifyMinSeconds, minSec >= 1 {
            notifyMinSeconds = minSec
        }
        if let url = cfg.defaultBrowserURL, !url.isEmpty {
            defaultBrowserURL = url
        }
        if let transport = cfg.defaultSSHTransport, !transport.isEmpty {
            defaultSSHTransport = transport
        }
        globalUserCommands = cfg.commands ?? []
    }

    func setThemePreset(_ preset: VmuxThemePreset) {
        themePreset = preset
        let bg = NSColor.fromHex(preset == .matteDark ? ghosttyConfig.backgroundHex : preset.canvasHex)
        for controller in terminalControllers.values {
            controller.terminalView.nativeBackgroundColor = bg.withAlphaComponent(0.999)
            controller.refreshSizeAndDisplay()
        }
    }

    func activeProjectCommands() -> [VmuxProjectCommand] {
        let cwd = focusedSurface?.cwd ?? NSHomeDirectory()
        return VmuxConfigService.loadProjectCommands(in: cwd) + globalUserCommands
    }

    func runProjectCommand(_ item: VmuxProjectCommand) {
        let target = (item.target ?? "current").lowercased()
        switch target {
        case "tab":
            _ = addSurface(kind: .terminal, command: item.command, select: true)
        case "right":
            _ = splitFocusedPane(direction: .horizontal, kind: .terminal, command: item.command)
        case "down":
            _ = splitFocusedPane(direction: .vertical, kind: .terminal, command: item.command)
        default:
            if let surf = focusedSurface, surf.kind == .terminal,
               let term = terminalControllers[surf.id] {
                term.sendText(item.command + "\n")
                focusNativeView(forSurfaceID: surf.id)
            } else {
                _ = addSurface(kind: .terminal, command: item.command, select: true)
            }
        }
    }

    func openOrCreateGlobalConfig() {
        let url = VmuxConfigService.globalConfigURL
        if !FileManager.default.fileExists(atPath: url.path) {
            try? VmuxConfigService.createStarterConfig(at: url, isProject: false)
        }
        _ = addSurface(kind: .terminal, command: "${EDITOR:-nano} \"\(url.path)\"", select: true)
    }

    func createProjectConfigInFocusedWorkspace() {
        let cwd = focusedSurface?.cwd ?? NSHomeDirectory()
        let url = URL(fileURLWithPath: cwd).appendingPathComponent("vmux.json")
        if !FileManager.default.fileExists(atPath: url.path) {
            try? VmuxConfigService.createStarterConfig(at: url, isProject: true)
        }
        reloadConfiguration()
    }

    func importBookmarksViaPicker() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.html]
        panel.prompt = "Import Bookmarks"
        if panel.runModal() == .OK, let url = panel.url {
            let imported = VmuxConfigService.parseHTMLBookmarks(from: url)
            if !imported.isEmpty {
                browserBookmarks = imported
            }
        }
    }

    func browserBackIfFocused() {
        guard let surf = focusedSurface, surf.kind == .browser else { return }
        browserControllers[surf.id]?.goBack()
    }

    func browserForwardIfFocused() {
        guard let surf = focusedSurface, surf.kind == .browser else { return }
        browserControllers[surf.id]?.goForward()
    }

    func reloadBrowserIfFocused() {
        guard let surf = focusedSurface, surf.kind == .browser else { return }
        browserControllers[surf.id]?.reload()
    }

    // MARK: - Wave 3: Multi-Agent Subagents, Bus, Events, Fork & Hooks

    func recordEvent(_ kind: String, detail: String, workspaceID: UUID? = nil) {
        eventLog.insert(VmuxEventEntry(id: UUID(), kind: kind, detail: detail, workspaceID: workspaceID, timestamp: Date()), at: 0)
        if eventLog.count > 200 {
            eventLog.removeLast(eventLog.count - 200)
        }
    }

    func spawnSubagentFromUI() {
        let role = newSubagentRoleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedRole = role.isEmpty ? "subagent-\(agentRuns.count + 1)" : role
        newSubagentRoleDraft = ""
        _ = spawnSubagentPane(role: resolvedRole, command: agentCommand, cwd: nil, placement: "right", workspaceID: selectedWorkspaceID)
    }

    @discardableResult
    func spawnSubagentPane(
        role: String,
        command: String?,
        cwd: String?,
        placement: String = "right",
        workspaceID: UUID? = nil
    ) -> SurfaceModel? {
        let targetWS = workspaceID.flatMap { id in workspaces.first(where: { $0.id == id }) } ?? selectedWorkspace
        let resolvedCMD = (command?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? agentCommand
        let spawnSurface: SurfaceModel?

        switch placement.lowercased() {
        case "workspace":
            let ws = createWorkspace(customName: role, cwd: cwd ?? primarySurface(for: targetWS!)?.cwd ?? NSHomeDirectory(), command: resolvedCMD, select: true)
            spawnSurface = paneGroups[ws.focusedPaneID].flatMap { surfaces[$0.selectedSurfaceID] }
        case "tab":
            spawnSurface = addSurface(in: targetWS?.id, paneID: targetWS?.focusedPaneID, kind: .terminal, command: resolvedCMD, select: true)
        case "down", "vertical":
            if let ws = targetWS {
                spawnSurface = splitPane(workspaceID: ws.id, targetPaneID: ws.focusedPaneID, direction: .vertical, kind: .terminal, command: resolvedCMD)
            } else {
                spawnSurface = nil
            }
        default:
            if let ws = targetWS {
                spawnSurface = splitPane(workspaceID: ws.id, targetPaneID: ws.focusedPaneID, direction: .horizontal, kind: .terminal, command: resolvedCMD)
            } else {
                spawnSurface = nil
            }
        }

        guard let surf = spawnSurface,
              let wsID = findWorkspaceID(forSurfaceID: surf.id),
              let pid = findPaneID(forSurfaceID: surf.id, in: wsID) else {
            return nil
        }

        surf.customTitle = role
        surf.lastAgentProvider = resolvedCMD
        let run = AgentRunItem(
            id: UUID(),
            role: role,
            cli: resolvedCMD,
            workspaceID: wsID,
            paneID: pid,
            surfaceID: surf.id,
            status: "running",
            startedAt: Date()
        )
        agentRuns.insert(run, at: 0)
        recordEvent("agent.spawn", detail: "\(role) (\(resolvedCMD))", workspaceID: wsID)
        savePersistedState()
        return surf
    }

    @discardableResult
    func forkWorkspace(_ workspaceID: UUID?, newName: String? = nil, useGitWorktree: Bool = false) -> WorkspaceModel? {
        guard let sourceWS = workspaceID.flatMap({ id in workspaces.first(where: { $0.id == id }) }) ?? selectedWorkspace,
              var snap = makePersistedWorkspaceSnapshot(sourceWS) else {
            return nil
        }

        if useGitWorktree, let baseCWD = primarySurface(for: sourceWS)?.cwd {
            let shortToken = String(UUID().uuidString.prefix(4)).lowercased()
            if let rootPath = gitTopLevelSync(at: baseCWD) {
                let worktreePath = "\(rootPath)-fork-\(shortToken)"
                let branchName = "fork/\(shortToken)"
                if createGitWorktreeSync(repoRoot: rootPath, worktreePath: worktreePath, branchName: branchName) {
                    let remappedPanes: [PersistedPaneGroup] = snap.panes.map { pg in
                        let remappedSurfs = pg.surfaces.map { s in
                            PersistedSurface(
                                id: s.id,
                                kind: s.kind,
                                customTitle: s.customTitle,
                                cwd: s.kind == .terminal ? worktreePath : s.cwd,
                                urlString: s.urlString,
                                scrollbackSnapshot: s.scrollbackSnapshot,
                                lastAgentProvider: s.lastAgentProvider,
                                lastAgentSessionID: s.lastAgentSessionID,
                                autoResumeCommand: s.autoResumeCommand
                            )
                        }
                        return PersistedPaneGroup(id: pg.id, selectedSurfaceID: pg.selectedSurfaceID, surfaces: remappedSurfs)
                    }
                    snap = PersistedWorkspace(
                        id: snap.id,
                        customName: snap.customName,
                        isMarkedDone: snap.isMarkedDone,
                        groupName: snap.groupName,
                        notes: snap.notes,
                        todos: snap.todos,
                        sshHost: snap.sshHost,
                        sshTransport: snap.sshTransport,
                        root: snap.root,
                        focusedPaneID: snap.focusedPaneID,
                        panes: remappedPanes
                    )
                }
            }
        }

        let beforeCount = workspaces.count
        restoreWorkspaceFromSnapshot(snap, regenerateIDs: true, select: true)
        guard workspaces.count > beforeCount, let forked = workspaces.last else { return nil }
        forked.customName = newName ?? "\(workspaceDisplayTitle(sourceWS)) (fork)"
        recordEvent("workspace.fork", detail: workspaceDisplayTitle(forked), workspaceID: forked.id)
        savePersistedState()
        return forked
    }

    private func gitTopLevelSync(at cwd: String) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        proc.arguments = ["-C", cwd, "rev-parse", "--show-toplevel"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        try? proc.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else { return nil }
        let path = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (path?.isEmpty == false) ? path : nil
    }

    private func createGitWorktreeSync(repoRoot: String, worktreePath: String, branchName: String) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        proc.arguments = ["-C", repoRoot, "worktree", "add", "-b", branchName, worktreePath]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try? proc.run()
        proc.waitUntilExit()
        return proc.terminationStatus == 0
    }

    @discardableResult
    func installHooksAndSkill() -> String {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let skillDirs = [
            home.appendingPathComponent(".claude/skills/vmux-subagents", isDirectory: true),
            home.appendingPathComponent(".gemini/config/skills/vmux-subagents", isDirectory: true),
            home.appendingPathComponent(".agents/skills/vmux-subagents", isDirectory: true)
        ]
        let content = """
        ---
        name: vmux-subagents
        description: Spawn, monitor, message, and orchestrate visible subagent split panes, workspaces, diffs, and browser automation inside vmux whenever $TERM_PROGRAM is vmux or the user asks to open subagents in separate windows or splits.
        ---

        # Vmux Multi-Agent & Subagent Orchestrator

        You are running inside `vmux` (`TERM_PROGRAM=vmux`). When asked to run subagents in separate panes/windows, split workspaces, or inspect UI/diffs, use the `vmux` CLI directly:

        - Spawn visible subagent split: `vmux spawn-agent <role> --direction right|down|tab|workspace` (uses configured default CLI, or pass `--command "claude"` / `--command "agy"` / `--command "codex"`)
        - Check active agents: `vmux agents`
        - Send output / keys to a pane: `vmux send --surface <surface:N> "<text>"`
        - Read pane output: `vmux read-screen --surface <surface:N>`
        - Send inter-agent message: `vmux msg send --to <role> "<message>" [--deliver true]`
        - Check inbox & events: `vmux msg inbox` / `vmux events`
        - Ring notification badge when done: `vmux notify --title "Done" --body "Summary"`
        - Browser automation: `vmux browser open <url>` / `snapshot` / `fill <@ref> <val>` / `click <@ref>` / `console`
        - Review git changes: `vmux diff`
        - Fork workspace cleanly: `vmux fork [--worktree]`
        """
        var installed: [String] = []
        var lastError: String?
        for dir in skillDirs {
            let skillURL = dir.appendingPathComponent("SKILL.md")
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try content.write(to: skillURL, atomically: true, encoding: .utf8)
                installed.append(skillURL.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
            } catch {
                lastError = error.localizedDescription
            }
        }
        if !installed.isEmpty {
            _ = upsertClaudeInstructionsSection()
            let summary = installed.joined(separator: ", ")
            recordEvent("hooks.setup", detail: "Installed vmux-subagents skills: \(summary)")
            return summary
        }
        _ = upsertClaudeInstructionsSection()
        return lastError ?? "Failed to install vmux-subagents skill"
    }

    private func upsertClaudeInstructionsSection() -> Bool {
        let claudeDir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claude", isDirectory: true)
        let claudeMDURL = claudeDir.appendingPathComponent("CLAUDE.md")
        let startMarker = "<!-- vmux:start -->"
        let endMarker = "<!-- vmux:end -->"
        let section = """
        \(startMarker)
        ## Running Inside `vmux` (`TERM_PROGRAM=vmux`)

        When running inside `vmux` and the user asks to open, create, or run subagents, teammates, or parallel agents in separate panes or windows:
        - Prefer **visible split-pane Agent Teams** (`TeamCreate` + `Agent` with `team_name` and `name`) over silent in-process subagents whenever `TeamCreate` is available so each teammate opens in its own live `vmux` split pane.
        - Otherwise (if `TeamCreate` is unavailable or the user asks for standalone CLI panes), run `vmux spawn-agent <role> --direction right` (or `--direction down|tab|workspace`) via Bash.
        \(endMarker)
        """
        do {
            try FileManager.default.createDirectory(at: claudeDir, withIntermediateDirectories: true)
            let existing = (try? String(contentsOf: claudeMDURL, encoding: .utf8)) ?? ""
            let updated: String
            if let sRange = existing.range(of: startMarker),
               let eRange = existing.range(of: endMarker, range: sRange.upperBound..<existing.endIndex) {
                var copy = existing
                copy.replaceSubrange(sRange.lowerBound..<eRange.upperBound, with: section)
                updated = copy
            } else if existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                updated = section + "\n"
            } else {
                updated = existing.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n" + section + "\n"
            }
            if updated != existing {
                try updated.write(to: claudeMDURL, atomically: true, encoding: .utf8)
            }
            return true
        } catch {
            return false
        }
    }

    // MARK: - Focus History (<- and -> in Sidebar Header)

    private func recordFocusHistory(workspaceID: UUID, paneID: UUID, surfaceID: UUID) {
        guard !isNavigatingHistory else { return }
        let entry = FocusHistoryEntry(workspaceID: workspaceID, paneID: paneID, surfaceID: surfaceID)
        if focusHistoryIndex >= 0 && focusHistoryIndex < focusHistory.count && focusHistory[focusHistoryIndex] == entry {
            return
        }
        if focusHistoryIndex < focusHistory.count - 1 {
            focusHistory.removeSubrange((focusHistoryIndex + 1)..<focusHistory.count)
        }
        focusHistory.append(entry)
        if focusHistory.count > 60 {
            focusHistory.removeFirst()
        }
        focusHistoryIndex = focusHistory.count - 1
    }

    func navigateBack() {
        guard canNavigateBack else {
            NSSound.beep()
            return
        }
        isNavigatingHistory = true
        defer { isNavigatingHistory = false }
        focusHistoryIndex -= 1
        applyHistoryEntry(focusHistory[focusHistoryIndex])
    }

    func navigateForward() {
        guard canNavigateForward else {
            NSSound.beep()
            return
        }
        isNavigatingHistory = true
        defer { isNavigatingHistory = false }
        focusHistoryIndex += 1
        applyHistoryEntry(focusHistory[focusHistoryIndex])
    }

    private func applyHistoryEntry(_ entry: FocusHistoryEntry) {
        guard workspaces.contains(where: { $0.id == entry.workspaceID }),
              let pg = paneGroups[entry.paneID] else { return }
        let targetSurface = pg.surfaceIDs.contains(entry.surfaceID) ? entry.surfaceID : pg.selectedSurfaceID
        selectSurface(targetSurface, in: entry.paneID, workspaceID: entry.workspaceID)
    }

    // MARK: - Wave 4: Supercharged SSH, Mosh, Drag-Drop Upload & local-tmux

    func submitSSHConnectSheet() {
        let host = sshHostDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else { return }
        let fwdPort = Int(sshForwardPortDraft.trimmingCharacters(in: .whitespacesAndNewlines))
        _ = createSSHWorkspace(
            host: host,
            transport: sshTransportDraft,
            forwardPort: fwdPort,
            remoteCommand: nil
        )
        sshHostDraft = ""
        sshForwardPortDraft = ""
        showSSHConnectSheet = false
    }

    @discardableResult
    func createSSHWorkspace(
        host: String,
        transport: String = "ssh",
        forwardPort: Int? = nil,
        remoteCommand: String? = nil
    ) -> WorkspaceModel {
        let useMosh = (transport.lowercased() == "mosh")
        let cmd: String
        let resolvedTransport: String
        if useMosh, let moshPath = SSHWorkspaceService.moshBinaryPath {
            if let remoteCommand, !remoteCommand.isEmpty {
                cmd = "\"\(moshPath)\" \(host) -- \(remoteCommand)"
            } else {
                cmd = "\"\(moshPath)\" \(host)"
            }
            resolvedTransport = "mosh"
        } else {
            if useMosh {
                statusBannerMessage = "mosh not found; falling back to ssh"
            }
            cmd = (remoteCommand != nil && !remoteCommand!.isEmpty) ? "ssh -t \(host) \(remoteCommand!)" : "ssh \(host)"
            resolvedTransport = "ssh"
        }

        let ws = createWorkspace(customName: host, cwd: NSHomeDirectory(), command: cmd, select: true)
        ws.sshHost = host
        ws.sshTransport = resolvedTransport
        if let forwardPort, forwardPort > 0 {
            _ = startSSHPortForward(workspaceID: ws.id, remotePort: forwardPort)
        }
        recordEvent("ssh.connect", detail: "\(resolvedTransport)://\(host)", workspaceID: ws.id)
        savePersistedState()
        return ws
    }

    @discardableResult
    func startSSHPortForward(workspaceID: UUID? = nil, remotePort: Int) -> Bool {
        guard let ws = workspaceID.flatMap({ id in workspaces.first(where: { $0.id == id }) }) ?? selectedWorkspace,
              let host = ws.sshHost, !host.isEmpty else {
            return false
        }
        let started = sshTunnelManager.startTunnel(workspaceID: ws.id, host: host, remotePort: remotePort)
        if started {
            if !ws.forwardedPorts.contains(remotePort) {
                ws.forwardedPorts.append(remotePort)
            }
            recordEvent("ssh.forward", detail: "\(host) localhost:\(remotePort)", workspaceID: ws.id)
            savePersistedState()
        }
        return started
    }

    func handleDroppedFiles(_ urls: [URL], onSurfaceID surfaceID: UUID) {
        guard !urls.isEmpty, let controller = terminalControllers[surfaceID] else { return }
        let wsID = findWorkspaceID(forSurfaceID: surfaceID)
        let ws = wsID.flatMap { id in workspaces.first(where: { $0.id == id }) }

        if let sshHost = ws?.sshHost, !sshHost.isEmpty {
            statusBannerMessage = "Uploading \(urls.count) file(s) to \(sshHost)…"
            Task { @MainActor [weak self, weak controller] in
                var remotePaths: [String] = []
                var errors: [String] = []
                for url in urls {
                    let result = await SSHWorkspaceService.uploadViaSCP(localURL: url, sshHost: sshHost)
                    switch result {
                    case .success(let remotePath):
                        remotePaths.append(SSHWorkspaceService.shellEscape(remotePath))
                    case .failure(let err):
                        errors.append("\(url.lastPathComponent): \(err.localizedDescription)")
                    }
                }
                if !remotePaths.isEmpty {
                    controller?.sendText(remotePaths.joined(separator: " ") + " ")
                    self?.statusBannerMessage = "Uploaded \(remotePaths.count) file(s) to \(sshHost):/tmp/"
                } else if let firstErr = errors.first {
                    self?.statusBannerMessage = "SCP upload failed: \(firstErr)"
                }
            }
            return
        }

        let escaped = urls.map { SSHWorkspaceService.shellEscape($0.path) }.joined(separator: " ") + " "
        controller.sendText(escaped)
    }

    @discardableResult
    func createLocalTmuxSurface(
        in workspaceID: UUID? = nil,
        sessionName: String? = nil
    ) -> (surface: SurfaceModel?, session: String, error: String?) {
        guard let tmuxPath = SSHWorkspaceService.systemTmuxPath else {
            let msg = "System tmux not found at /opt/homebrew/bin/tmux or /usr/local/bin/tmux"
            statusBannerMessage = "Install tmux (brew install tmux) to use immortal local-tmux sessions"
            return (nil, "", msg)
        }
        let cleaned = sessionName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let sess = cleaned.isEmpty ? "vmux-\(Int(Date().timeIntervalSince1970) % 100000)" : cleaned
        let cmd = "\"\(tmuxPath)\" -L vmux new-session -A -s \(SSHWorkspaceService.shellEscape(sess))"
        let surf = addSurface(in: workspaceID, kind: .terminal, command: cmd, select: true)
        surf?.customTitle = sess
        surf?.autoResumeCommand = cmd
        recordEvent("local_tmux.open", detail: sess, workspaceID: workspaceID ?? selectedWorkspaceID)
        savePersistedState()
        return (surf, sess, nil)
    }

    // MARK: - Command Palette

    func openCommandPalette(mode: CommandPaletteMode) {
        commandPaletteMode = mode
        commandPaletteQuery = ""
        commandPaletteSelectedIndex = 0
        showCommandPalette = true
    }

    func paletteItems() -> [PaletteItem] {
        var items: [PaletteItem] = []

        // Workspaces first
        for (idx, ws) in workspaces.enumerated() {
            let title = workspaceDisplayTitle(ws)
            let sub = workspaceSubtitle(ws)
            items.append(PaletteItem(
                id: "ws-\(ws.id.uuidString)",
                title: "Switch to Workspace: \(title)",
                subtitle: sub,
                shortcut: idx < 8 ? "⌘\(idx + 1)" : nil,
                icon: "rectangle.stack",
                action: { [weak self] in self?.selectWorkspace(ws.id) }
            ))
        }

        if commandPaletteMode == .allCommands {
            let projectPalette = activeProjectCommands().map { cmd in
                PaletteItem(
                    id: "proj-\(cmd.id)",
                    title: "Run: \(cmd.name)",
                    subtitle: "\(cmd.command) (\(cmd.target ?? "current"))",
                    shortcut: nil,
                    icon: "terminal.fill",
                    action: { [weak self] in self?.runProjectCommand(cmd) }
                )
            }
            items.append(contentsOf: projectPalette)

            let cmds: [PaletteItem] = [
                PaletteItem(id: "new-ws", title: "New Workspace", subtitle: "Create a new workspace", shortcut: "⌘N", icon: "plus.rectangle", action: { [weak self] in _ = self?.createWorkspace() }),
                PaletteItem(id: "new-ws-dir", title: "New Workspace in Folder…", subtitle: "Pick a working directory", shortcut: nil, icon: "folder.badge.plus", action: { [weak self] in self?.createWorkspaceChoosingFolder() }),
                PaletteItem(id: "launch-gemini-tab", title: "New Gemini (agy) Tab", subtitle: "Launch \(agentCommand) in focused pane", shortcut: "⇧⌘G", icon: "sparkles", action: { [weak self] in self?.launchGeminiInCurrentPane() }),
                PaletteItem(id: "new-gemini-ws", title: "New Gemini (agy) Workspace", subtitle: "Open workspace running \(agentCommand)", shortcut: nil, icon: "sparkles.rectangle.stack", action: { [weak self] in self?.createGeminiWorkspace() }),
                PaletteItem(id: "snippets", title: "Saved Snippets & Commands", subtitle: "Run or save frequent terminal commands", shortcut: "⇧⌘K", icon: "text.badge.star", action: { [weak self] in
                    self?.snippetSearchQuery = ""
                    self?.showSnippetsOverlay = true
                }),
                PaletteItem(id: "pin-folder", title: "Pin Current Folder", subtitle: "Pin active workspace directory to sidebar", shortcut: nil, icon: "pin", action: { [weak self] in self?.pinCurrentWorkspaceFolder() }),
                PaletteItem(id: "add-dock-app", title: "Add App to Sidebar Launcher…", subtitle: "Pin a macOS application icon to sidebar", shortcut: nil, icon: "square.grid.2x2", action: { [weak self] in self?.addDockAppViaPicker() }),
                PaletteItem(id: "new-term-tab", title: "New Terminal Tab", subtitle: "Add terminal surface to focused pane", shortcut: "⌘T", icon: "apple.terminal", action: { [weak self] in _ = self?.addSurface(kind: .terminal) }),
                PaletteItem(id: "new-web-tab", title: "New Browser Tab", subtitle: "Add browser surface to focused pane", shortcut: nil, icon: "globe", action: { [weak self] in _ = self?.addSurface(kind: .browser) }),
                PaletteItem(id: "split-right", title: "Split Right", subtitle: "Split focused pane horizontally", shortcut: "⌘D", icon: "rectangle.split.2x1", action: { [weak self] in _ = self?.splitFocusedPane(direction: .horizontal) }),
                PaletteItem(id: "split-down", title: "Split Down", subtitle: "Split focused pane vertically", shortcut: "⇧⌘D", icon: "rectangle.split.1x2", action: { [weak self] in _ = self?.splitFocusedPane(direction: .vertical) }),
                PaletteItem(id: "open-browser-split", title: "Open Browser in Split", subtitle: "Split right with embedded browser", shortcut: "⇧⌘L", icon: "globe", action: { [weak self] in self?.openBrowserInSplit() }),
                PaletteItem(id: "toggle-sidebar", title: "Toggle Left Sidebar", subtitle: "Show or hide workspaces sidebar", shortcut: "⌘B", icon: "sidebar.left", action: { [weak self] in self?.showSidebar.toggle() }),
                PaletteItem(id: "jump-unread", title: "Jump to Latest Unread", subtitle: "Focus most recent ringing agent pane", shortcut: "⇧⌘U", icon: "bell.badge", action: { [weak self] in self?.jumpToLatestUnreadNotification() }),
                PaletteItem(id: "rename-ws", title: "Rename Workspace", subtitle: "Set custom name on active workspace", shortcut: "⇧⌘R", icon: "pencil", action: { [weak self] in self?.startRenamingSelectedWorkspace() }),
                PaletteItem(id: "rename-tab", title: "Rename Tab", subtitle: "Set custom name on active surface", shortcut: "⌘R", icon: "character.cursor.ibeam", action: { [weak self] in self?.startRenamingFocusedSurface() }),
                PaletteItem(id: "mark-done", title: "Toggle Workspace Done", subtitle: "Mark or unmark workspace completed", shortcut: "⌘;", icon: "checkmark.circle", action: { [weak self] in self?.toggleMarkSelectedWorkspaceDone() }),
                PaletteItem(id: "zoom-pane", title: "Toggle Pane Zoom", subtitle: "Maximize or restore focused split pane", shortcut: "⇧⌘↩", icon: "arrow.up.left.and.arrow.down.right", action: { [weak self] in self?.toggleZoomFocusedPane() }),
                PaletteItem(id: "toggle-right-sidebar", title: "Toggle Diff & Inspector Sidebar", subtitle: "Inspect git changes, file tree & workspace notes", shortcut: "⌥⌘B", icon: "sidebar.right", action: { [weak self] in self?.toggleRightSidebar() }),
                PaletteItem(id: "open-notes", title: "Workspace Notes & Todos", subtitle: "Open workspace scratchpad and checklist", shortcut: "⌥⌘E", icon: "checklist", action: { [weak self] in self?.toggleRightSidebar(tab: .notes) }),
                PaletteItem(id: "reopen-closed", title: "Reopen Closed Tab / Workspace", subtitle: "Restore last closed terminal or workspace", shortcut: "⇧⌘T", icon: "arrow.uturn.backward.circle", action: { [weak self] in _ = self?.reopenLastClosedItem() }),
                PaletteItem(id: "equalize-splits", title: "Equalize Split Panes", subtitle: "Reset split ratios to 50/50", shortcut: "⌃⌘=", icon: "rectangle.split.2x2", action: { [weak self] in self?.equalizeFocusedSplits() }),
                PaletteItem(id: "flash-pane", title: "Flash Focused Panel", subtitle: "Briefly highlight the active pane", shortcut: "⇧⌘H", icon: "sparkle", action: { [weak self] in self?.flashFocusedPane() }),
                PaletteItem(id: "agent-inbox", title: "Open Agent Inbox & Subagents", subtitle: "View spawned subagents, messages & events", shortcut: "⌥⌘A", icon: "cpu", action: { [weak self] in self?.toggleRightSidebar(tab: .agents) }),
                PaletteItem(id: "ssh-connect", title: "Connect SSH / Mosh Workspace…", subtitle: "Open SSH config picker with port forwarding", shortcut: "⇧⌘S", icon: "network", action: { [weak self] in self?.showSSHConnectSheet = true }),
                PaletteItem(id: "local-tmux", title: "New Immortal Terminal (local-tmux)", subtitle: "Attach or create persistent tmux session", shortcut: nil, icon: "infinity", action: { [weak self] in _ = self?.createLocalTmuxSurface() }),
                PaletteItem(id: "fork-ws", title: "Fork Workspace", subtitle: "Clone layout and directory into a new workspace", shortcut: nil, icon: "arrow.branch", action: { [weak self] in _ = self?.forkWorkspace(self?.selectedWorkspaceID, useGitWorktree: false) }),
                PaletteItem(id: "fork-ws-wt", title: "Fork Workspace (New Git Worktree)", subtitle: "Create an isolated git worktree branch & workspace", shortcut: nil, icon: "arrow.triangle.branch", action: { [weak self] in _ = self?.forkWorkspace(self?.selectedWorkspaceID, useGitWorktree: true) }),
                PaletteItem(id: "settings-open", title: "Open vmux Settings…", subtitle: "Configure theme, agent CLI, browser & config", shortcut: "⌘,", icon: "gearshape", action: { [weak self] in self?.showSettingsSheet = true }),
                PaletteItem(id: "reload-cfg", title: "Reload Configuration (vmux.json)", subtitle: "Reload ~/.config/vmux/vmux.json & Ghostty config", shortcut: "⌘⇧,", icon: "arrow.triangle.2.circlepath", action: { [weak self] in self?.reloadConfiguration() }),
                PaletteItem(id: "find-buffer", title: "Find in Terminal / Browser", subtitle: "Search text in the focused pane", shortcut: "⌘F", icon: "magnifyingglass", action: { [weak self] in self?.openFindBar() }),
                PaletteItem(id: "clear-notifs", title: "Mark All Notifications Read", subtitle: "Clear all rings and badges", shortcut: nil, icon: "bell.slash", action: { [weak self] in self?.clearAllNotifications() }),
                PaletteItem(id: "shortcuts-help", title: "Keyboard Shortcuts Reference", subtitle: "View all vmux shortcuts", shortcut: nil, icon: "keyboard", action: { [weak self] in self?.showShortcutsSheet = true })
            ]
            items.append(contentsOf: cmds)
        }

        let q = commandPaletteQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return items }
        return items.filter {
            $0.title.lowercased().contains(q) || ($0.subtitle?.lowercased().contains(q) == true)
        }
    }

    // MARK: - Notifications

    func triggerNotification(
        workspaceID: UUID,
        paneID: UUID,
        surfaceID: UUID,
        title: String,
        body: String,
        source: String
    ) {
        let isFocusedNow = (selectedWorkspaceID == workspaceID)
            && (selectedWorkspace?.focusedPaneID == paneID)
            && (paneGroups[paneID]?.selectedSurfaceID == surfaceID)
            && NSApp.isActive

        if source == "shell-hook" && isFocusedNow {
            return
        }

        if let surf = surfaces[surfaceID] {
            surf.needsAttention = !isFocusedNow || source == "cli"
            surf.attentionReason = body.isEmpty ? title : body
        }

        let item = VmuxNotification(
            workspaceID: workspaceID,
            paneID: paneID,
            surfaceID: surfaceID,
            title: title,
            body: body,
            isRead: isFocusedNow && source != "cli",
            source: source
        )
        notifications.insert(item, at: 0)
        if notifications.count > 100 {
            notifications.removeLast(notifications.count - 100)
        }

        if !NSApp.isActive {
            NSApp.requestUserAttention(.informationalRequest)
        }
        postSystemNotificationIfAvailable(title: title, body: body)
    }

    func toggleUnreadOnFocusedSurface() {
        guard let ws = selectedWorkspace,
              let pg = paneGroups[ws.focusedPaneID],
              let surf = surfaces[pg.selectedSurfaceID] else { return }
        if surf.needsAttention {
            clearAttention(forSurfaceID: surf.id)
        } else {
            surf.needsAttention = true
            surf.attentionReason = "Marked unread"
            notifications.insert(VmuxNotification(
                workspaceID: ws.id,
                paneID: pg.id,
                surfaceID: surf.id,
                title: workspaceDisplayTitle(ws),
                body: "Marked unread",
                isRead: false,
                source: "manual"
            ), at: 0)
        }
    }

    func clearAttention(forSurfaceID surfaceID: UUID) {
        surfaces[surfaceID]?.needsAttention = false
        surfaces[surfaceID]?.attentionReason = nil
        for i in notifications.indices where notifications[i].surfaceID == surfaceID {
            notifications[i].isRead = true
        }
    }

    func jumpToNotification(_ item: VmuxNotification) {
        selectSurface(item.surfaceID, in: item.paneID, workspaceID: item.workspaceID)
        showNotificationsPopover = false
    }

    func jumpToLatestUnreadNotification() {
        if let latest = notifications.first(where: { !$0.isRead }) {
            jumpToNotification(latest)
        }
    }

    func clearAllNotifications() {
        for surf in surfaces.values {
            surf.needsAttention = false
            surf.attentionReason = nil
        }
        for i in notifications.indices {
            notifications[i].isRead = true
        }
    }

    // MARK: - Workspace Display Helpers (Matching Screenshot!)

    func primarySurface(for workspace: WorkspaceModel) -> SurfaceModel? {
        if let pg = paneGroups[workspace.focusedPaneID],
           let surf = surfaces[pg.selectedSurfaceID] {
            return surf
        }
        for pid in workspace.paneIDs {
            if let pg = paneGroups[pid], let sid = pg.surfaceIDs.first, let s = surfaces[sid] {
                return s
            }
        }
        return nil
    }

    /// Defaults to `~` or the active directory folder name unless manually renamed — matching screenshot!
    func workspaceDisplayTitle(_ workspace: WorkspaceModel) -> String {
        if let custom = workspace.customName, !custom.isEmpty {
            return custom
        }
        return primarySurface(for: workspace)?.displayTitle ?? "~"
    }

    /// Second line in the sidebar card: `~` (plus git branch / ports / notification when active)
    func workspaceSubtitle(_ workspace: WorkspaceModel) -> String {
        if let unread = notifications.first(where: { $0.workspaceID == workspace.id && !$0.isRead }) {
            return unread.body.isEmpty ? unread.title : unread.body
        }
        guard let primary = primarySurface(for: workspace) else { return "~" }
        var parts: [String] = [primary.shortCWD]
        if let branch = primary.gitBranch {
            parts.append(branch + (primary.gitDirty ? "*" : ""))
        }
        let ports = listeningPorts(for: workspace)
        if !ports.isEmpty {
            parts.append(ports.prefix(2).map { ":\($0)" }.joined(separator: " "))
        }
        return parts.joined(separator: " · ")
    }

    func listeningPorts(for workspace: WorkspaceModel) -> [Int] {
        var all: Set<Int> = []
        for pid in workspace.paneIDs {
            if let pg = paneGroups[pid] {
                for sid in pg.surfaceIDs {
                    if let ports = surfaces[sid]?.listeningPorts {
                        all.formUnion(ports)
                    }
                }
            }
        }
        return all.sorted()
    }

    func unreadCount(for workspace: WorkspaceModel) -> Int {
        notifications.filter { $0.workspaceID == workspace.id && !$0.isRead }.count
    }

    func paneNeedsAttention(_ paneGroup: PaneGroupModel) -> Bool {
        paneGroup.surfaceIDs.contains { surfaces[$0]?.needsAttention == true }
    }

    func workspaceNeedsAttention(_ workspace: WorkspaceModel) -> Bool {
        workspace.paneIDs.contains { pid in
            guard let pg = paneGroups[pid] else { return false }
            return paneNeedsAttention(pg)
        }
    }

    private func detectedDefaultBrowserURL(for workspace: WorkspaceModel) -> String {
        if let port = listeningPorts(for: workspace).first {
            return "http://localhost:\(port)"
        }
        return "https://www.google.com"
    }

    // MARK: - Controller Creation & Cleanup

    private func applyNativeFocusNow(forSurfaceID surfaceID: UUID) {
        if let term = terminalControllers[surfaceID] {
            term.focus()
            term.refreshSizeAndDisplay()
        } else if let browser = browserControllers[surfaceID] {
            let targetWindow = browser.webView.window ?? NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible })
            if let targetWindow, browser.webView.window === targetWindow {
                targetWindow.makeFirstResponder(browser.webView)
            }
        }
    }

    private func focusNativeView(forSurfaceID surfaceID: UUID) {
        applyNativeFocusNow(forSurfaceID: surfaceID)
        for delay in [0.04, 0.12] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.focusedSurface?.id == surfaceID else { return }
                self.applyNativeFocusNow(forSurfaceID: surfaceID)
            }
        }
    }

    private func createTerminalController(
        for surface: SurfaceModel,
        paneID: UUID,
        workspaceID: UUID,
        restoredScrollback: String? = nil
    ) {
        let controller = TerminalPaneController(
            surfaceID: surface.id,
            surfaceShortNumber: surface.shortNumber,
            paneID: paneID,
            workspaceID: workspaceID,
            initialCWD: surface.cwd,
            ghosttyConfig: ghosttyConfig,
            customCommand: surface.customCommand,
            restoredScrollback: restoredScrollback
        )
        controller.onTitleChange = { [weak self] title in
            self?.surfaces[surface.id]?.terminalTitle = title
        }
        controller.onDirectoryChange = { [weak self] dir in
            self?.surfaces[surface.id]?.cwd = dir
        }
        controller.onNotification = { [weak self] title, body, source in
            guard let self else { return }
            let resolvedWSID = self.findWorkspaceID(forSurfaceID: surface.id) ?? workspaceID
            let resolvedPaneID = self.findPaneID(forSurfaceID: surface.id, in: resolvedWSID) ?? paneID
            self.triggerNotification(
                workspaceID: resolvedWSID,
                paneID: resolvedPaneID,
                surfaceID: surface.id,
                title: title,
                body: body,
                source: source
            )
        }
        controller.onProcessExit = { [weak self] _ in
            self?.surfaces[surface.id]?.isProcessRunning = false
        }
        controller.onFocusRequest = { [weak self] in
            guard let self else { return }
            let resolvedWSID = self.findWorkspaceID(forSurfaceID: surface.id) ?? workspaceID
            if let pid = self.findPaneID(forSurfaceID: surface.id, in: resolvedWSID) {
                self.selectSurface(surface.id, in: pid, workspaceID: resolvedWSID)
            }
        }
        controller.onFilesDropped = { [weak self] urls in
            self?.handleDroppedFiles(urls, onSurfaceID: surface.id)
        }
        terminalControllers[surface.id] = controller
    }

    private func createBrowserController(for surface: SurfaceModel, paneID: UUID, workspaceID: UUID) {
        let controller = BrowserPaneController(surfaceID: surface.id, paneID: paneID, initialURL: surface.urlString)
        controller.onMetadataChange = { [weak self] url, title in
            self?.surfaces[surface.id]?.urlString = url
            self?.surfaces[surface.id]?.pageTitle = title
        }
        controller.onFocusRequest = { [weak self] in
            guard let self else { return }
            let resolvedWSID = self.findWorkspaceID(forSurfaceID: surface.id) ?? workspaceID
            if let pid = self.findPaneID(forSurfaceID: surface.id, in: resolvedWSID) {
                self.selectSurface(surface.id, in: pid, workspaceID: resolvedWSID)
            }
        }
        browserControllers[surface.id] = controller
    }

    private func findPaneID(forSurfaceID surfaceID: UUID, in workspaceID: UUID) -> UUID? {
        guard let ws = workspaces.first(where: { $0.id == workspaceID }) else { return nil }
        return ws.paneIDs.first { paneGroups[$0]?.surfaceIDs.contains(surfaceID) == true }
    }

    private func destroySurfaceResources(_ surfaceID: UUID) {
        if let term = terminalControllers.removeValue(forKey: surfaceID) {
            term.terminate()
        }
        browserControllers.removeValue(forKey: surfaceID)
        surfaces.removeValue(forKey: surfaceID)
        initializedPortBaseline.remove(surfaceID)
    }

    private func findWorkspaceID(forSurfaceID surfaceID: UUID) -> UUID? {
        for ws in workspaces {
            for pid in ws.paneIDs {
                if paneGroups[pid]?.surfaceIDs.contains(surfaceID) == true {
                    return ws.id
                }
            }
        }
        return nil
    }

    // MARK: - Personal Features: Persistence

    private static var stateFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("Vmux/state.json")
    }

    private static func todayDateString() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: Date())
    }

    private func setupDefaultsForFreshLaunch() {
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
        let persistedWorkspaces: [PersistedWorkspace] = workspaces.compactMap { ws in
            let persistedPanes: [PersistedPaneGroup] = ws.paneIDs.compactMap { pid in
                guard let pg = paneGroups[pid] else { return nil }
                let persistedSurfaces: [PersistedSurface] = pg.surfaceIDs.compactMap { sid in
                    guard let s = surfaces[sid] else { return nil }
                    let snapshot: String? = {
                        guard s.kind == .terminal,
                              let raw = terminalControllers[sid]?.readScreenText(maxLines: 150) else {
                            return nil
                        }
                        let trimmed = raw.trimmingCharacters(in: .newlines)
                        guard !trimmed.isEmpty else { return nil }
                        if trimmed.count > 16_384 {
                            return String(trimmed.suffix(16_384))
                        }
                        return trimmed
                    }()
                    return PersistedSurface(
                        id: s.id,
                        kind: s.kind,
                        customTitle: s.customTitle,
                        cwd: s.cwd,
                        urlString: s.urlString,
                        scrollbackSnapshot: snapshot
                    )
                }
                guard !persistedSurfaces.isEmpty else { return nil }
                return PersistedPaneGroup(
                    id: pg.id,
                    selectedSurfaceID: pg.selectedSurfaceID,
                    surfaces: persistedSurfaces
                )
            }
            guard !persistedPanes.isEmpty else { return nil }
            return PersistedWorkspace(
                id: ws.id,
                customName: ws.customName,
                isMarkedDone: ws.isMarkedDone,
                groupName: ws.groupName,
                notes: ws.notes,
                todos: ws.todos,
                sshHost: ws.sshHost,
                sshTransport: ws.sshTransport,
                root: ws.root,
                focusedPaneID: ws.focusedPaneID,
                panes: persistedPanes
            )
        }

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

    private func loadPersistedState() -> Bool {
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

    // MARK: - Personal Features: App Launcher Dock

    func refreshRunningApps() {
        runningBundleIDs = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }

    func isDockAppRunning(_ item: DockAppItem) -> Bool {
        if let bid = item.bundleIdentifier {
            return runningBundleIDs.contains(bid)
        }
        return false
    }

    func launchOrActivateApp(_ item: DockAppItem) {
        let url = URL(fileURLWithPath: item.appPath)
        guard FileManager.default.fileExists(atPath: item.appPath) else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] _, _ in
            Task { @MainActor in
                self?.refreshRunningApps()
            }
        }
    }

    func addDockAppViaPicker() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.applicationBundle]
        panel.prompt = "Add to Dock"
        if panel.runModal() == .OK, let url = panel.url {
            let path = url.path
            guard !dockApps.contains(where: { $0.appPath == path }) else { return }
            let bundle = Bundle(path: path)
            let name = url.deletingPathExtension().lastPathComponent
            dockApps.append(DockAppItem(name: name, appPath: path, bundleIdentifier: bundle?.bundleIdentifier))
            savePersistedState()
        }
    }

    func removeDockApp(_ id: UUID) {
        dockApps.removeAll { $0.id == id }
        savePersistedState()
    }

    // MARK: - Personal Features: Pinned Project Folders

    func pinFolder(path: String, name: String? = nil) {
        guard !path.isEmpty, !pinnedFolders.contains(where: { $0.path == path }) else { return }
        pinnedFolders.append(PinnedFolderItem(name: name, path: path))
        savePersistedState()
    }

    func pinCurrentWorkspaceFolder() {
        guard let cwd = focusedSurface?.cwd ?? selectedWorkspace.flatMap({ primarySurface(for: $0)?.cwd }) else { return }
        pinFolder(path: cwd)
    }

    func pinFolderViaPicker() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Pin Folder"
        if panel.runModal() == .OK, let url = panel.url {
            pinFolder(path: url.path)
        }
    }

    func unpinFolder(_ id: UUID) {
        pinnedFolders.removeAll { $0.id == id }
        savePersistedState()
    }

    func openPinnedFolder(_ item: PinnedFolderItem) {
        if let existing = workspaces.first(where: { primarySurface(for: $0)?.cwd == item.path }) {
            selectWorkspace(existing.id)
        } else {
            _ = createWorkspace(customName: nil, cwd: item.path, select: true)
            savePersistedState()
        }
    }

    // MARK: - Personal Features: 1-Click Gemini (agy) Launcher

    func launchGeminiInCurrentPane() {
        let cmd = agentCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = addSurface(kind: .terminal, command: cmd.isEmpty ? "agy" : cmd, select: true)
    }

    func createGeminiWorkspace(cwd: String? = nil) {
        let cmd = agentCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetCWD = cwd ?? focusedSurface?.cwd ?? NSHomeDirectory()
        _ = createWorkspace(customName: nil, cwd: targetCWD, command: cmd.isEmpty ? "agy" : cmd, select: true)
        savePersistedState()
    }

    // MARK: - Personal Features: Saved Snippets & Commands

    func filteredSnippets() -> [CommandSnippet] {
        let q = snippetSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return snippets }
        return snippets.filter {
            $0.title.lowercased().contains(q) || $0.command.lowercased().contains(q)
        }
    }

    func runSnippet(_ snippet: CommandSnippet, executeImmediately: Bool = true) {
        showSnippetsOverlay = false
        let payload = executeImmediately ? snippet.command + "\n" : snippet.command
        if let surf = focusedSurface, surf.kind == .terminal, let term = terminalControllers[surf.id] {
            term.sendText(payload)
            term.focus()
            return
        }
        if let newSurf = addSurface(kind: .terminal, command: executeImmediately ? snippet.command : nil, select: true),
           !executeImmediately {
            terminalControllers[newSurf.id]?.sendText(snippet.command)
        }
    }

    func addSnippet() {
        let title = newSnippetTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let cmd = newSnippetCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return }
        snippets.append(CommandSnippet(title: title.isEmpty ? cmd : title, command: cmd))
        newSnippetTitle = ""
        newSnippetCommand = ""
        savePersistedState()
    }

    func deleteSnippet(_ id: UUID) {
        snippets.removeAll { $0.id == id }
        savePersistedState()
    }

    // MARK: - Personal Features: Token Meter & Formatting

    func workspaceTokens(_ workspace: WorkspaceModel) -> Int {
        var uniqueCWDs: Set<String> = []
        var fallbackTotal = 0
        for pid in workspace.paneIDs {
            if let pg = paneGroups[pid] {
                for sid in pg.surfaceIDs {
                    if let s = surfaces[sid] {
                        let norm = URL(fileURLWithPath: s.cwd).standardizedFileURL.path
                        uniqueCWDs.insert(norm)
                        fallbackTotal += s.detectedTokens
                    }
                }
            }
        }
        let logTotal = uniqueCWDs.reduce(0) { sum, path in
            sum + (tokenSummary.byWorkspacePath[path]?.totalTokens ?? 0)
        }
        return logTotal > 0 ? logTotal : fallbackTotal
    }

    var sessionTotalTokens: Int {
        surfaces.values.reduce(0) { $0 + $1.detectedTokens }
    }

    func formattedTokenCount(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.1fM", Double(count) / 1_000_000.0)
        } else if count >= 1_000 {
            return String(format: "%.1fk", Double(count) / 1_000.0)
        }
        return "\(count)"
    }

    func resetDailyTokens() {
        tokenResetCutoff = Date()
        manualReportedTokens = 0
        dailyTokensTotal = 0
        dailyTokensDate = Self.todayDateString()
        tokenSummary = .empty
        for surf in surfaces.values {
            surf.detectedTokens = 0
            surf.contextPercent = nil
        }
        savePersistedState()
    }

    // MARK: - Personal Features: Port Toast

    private func showPortToast(workspaceID: UUID, port: Int) {
        portToastDismissTask?.cancel()
        let toast = PortToast(workspaceID: workspaceID, port: port)
        activePortToast = toast
        portToastDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8.0))
            guard !Task.isCancelled else { return }
            if self?.activePortToast?.id == toast.id {
                self?.activePortToast = nil
            }
        }
    }

    func dismissPortToast() {
        portToastDismissTask?.cancel()
        activePortToast = nil
    }

    func previewPortToast(_ toast: PortToast) {
        selectWorkspace(toast.workspaceID)
        openBrowserInSplit(url: "http://localhost:\(toast.port)")
        dismissPortToast()
    }

    // MARK: - Personal Features: Focus Timer

    var formattedFocusTimer: String? {
        guard let rem = focusTimerRemainingSeconds else { return nil }
        let mins = rem / 60
        let secs = rem % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    func startFocusTimer(minutes: Int) {
        focusTimerRemainingSeconds = max(minutes, 1) * 60
        focusTimerRunning = true
        showFocusTimerPopover = false
    }

    func togglePauseFocusTimer() {
        guard focusTimerRemainingSeconds != nil else { return }
        focusTimerRunning.toggle()
    }

    func stopFocusTimer() {
        focusTimerRunning = false
        focusTimerRemainingSeconds = nil
        showFocusTimerPopover = false
    }

    private func startFocusTimerLoop() {
        focusTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.0))
                guard let self, self.focusTimerRunning, let rem = self.focusTimerRemainingSeconds else { continue }
                if rem <= 1 {
                    self.focusTimerRunning = false
                    self.focusTimerRemainingSeconds = nil
                    if let ws = self.selectedWorkspace, let pg = self.paneGroups[ws.focusedPaneID] {
                        self.triggerNotification(
                            workspaceID: ws.id,
                            paneID: pg.id,
                            surfaceID: pg.selectedSurfaceID,
                            title: "Focus Block Complete",
                            body: "Time for a quick break!",
                            source: "timer"
                        )
                    } else {
                        self.postSystemNotificationIfAvailable(title: "Focus Block Complete", body: "Time for a quick break!")
                    }
                } else {
                    self.focusTimerRemainingSeconds = rem - 1
                }
            }
        }
    }

    // MARK: - Telemetry Loop

    private func startTelemetryLoop() {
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

    // MARK: - Socket Server & Notifications

    private func startSocketServer() {
        let server = VmuxSocketServer(socketPath: VmuxDefaults.socketPath) { [weak self] request in
            guard let self else {
                return .failure(id: request.id, error: "App store deallocated")
            }
            return await self.handleIPCRequest(request)
        }
        self.socketServer = server
        do {
            try server.start()
            socketStatusText = VmuxDefaults.socketPath
        } catch {
            socketStatusText = "Socket error: \(error.localizedDescription)"
        }
    }

    func shutdown() {
        savePersistedState()
        telemetryTask?.cancel()
        focusTimerTask?.cancel()
        portToastDismissTask?.cancel()
        socketServer?.stop()
        sshTunnelManager.stopAll()
        for controller in terminalControllers.values {
            controller.terminate()
        }
    }

    private func setupNotificationsIfBundled() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    private func postSystemNotificationIfAvailable(title: String, body: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    // MARK: - IPC Command Router (Full cmux CLI parity)

    func handleIPCRequest(_ request: VmuxRequest) async -> VmuxResponse {
        switch request.command {
        case "ping":
            return .success(id: request.id, data: .object([
                "pong": .bool(true),
                "socket": .string(VmuxDefaults.socketPath)
            ]))

        case "status", "current_workspace":
            let ws = selectedWorkspace
            let primary = ws.flatMap { primarySurface(for: $0) }
            return .success(id: request.id, data: .object([
                "workspace_count": .int(workspaces.count),
                "pane_count": .int(paneGroups.count),
                "surface_count": .int(surfaces.count),
                "unread_notifications": .int(totalUnreadCount),
                "workspace_id": ws.map { .string($0.id.uuidString) } ?? .null,
                "workspace_ref": ws.map { .string("workspace:\($0.shortNumber)") } ?? .null,
                "workspace_name": ws.map { .string(workspaceDisplayTitle($0)) } ?? .null,
                "cwd": .string(primary?.cwd ?? ""),
                "git_branch": primary?.gitBranch.map { .string($0) } ?? .null,
                "today_tokens": .int(dailyTokensTotal),
                "today_input_tokens": .int(tokenSummary.todayInputTokens),
                "today_cached_tokens": .int(tokenSummary.todayCachedTokens),
                "today_output_tokens": .int(tokenSummary.todayOutputTokens),
                "socket": .string(VmuxDefaults.socketPath)
            ]))

        case "list_workspaces":
            let list: [JSONValue] = workspaces.enumerated().map { idx, ws in
                let primary = primarySurface(for: ws)
                let ports = listeningPorts(for: ws).map { JSONValue.int($0) }
                let paneArr: [JSONValue] = ws.paneIDs.compactMap { pid in
                    guard let pg = paneGroups[pid] else { return nil }
                    let surfArr: [JSONValue] = pg.surfaceIDs.compactMap { sid in
                        guard let s = surfaces[sid] else { return nil }
                        let viewInWindow: Bool
                        let isFirstResponder: Bool
                        let viewW: Int
                        let viewH: Int
                        if s.kind == .terminal, let term = terminalControllers[sid] {
                            viewInWindow = term.terminalView.window != nil
                            isFirstResponder = (term.terminalView.window?.firstResponder === term.terminalView)
                            viewW = Int(term.terminalView.bounds.width)
                            viewH = Int(term.terminalView.bounds.height)
                        } else if s.kind == .browser, let browser = browserControllers[sid] {
                            viewInWindow = browser.webView.window != nil
                            isFirstResponder = (browser.webView.window?.firstResponder === browser.webView)
                            viewW = Int(browser.webView.bounds.width)
                            viewH = Int(browser.webView.bounds.height)
                        } else {
                            viewInWindow = false
                            isFirstResponder = false
                            viewW = 0
                            viewH = 0
                        }
                        return .object([
                            "id": .string(s.id.uuidString),
                            "ref": .string("surface:\(s.shortNumber)"),
                            "kind": .string(s.kind.rawValue),
                            "title": .string(s.displayTitle),
                            "cwd": .string(s.cwd),
                            "url": .string(s.urlString),
                            "selected": .bool(pg.selectedSurfaceID == s.id),
                            "needs_attention": .bool(s.needsAttention),
                            "in_window": .bool(viewInWindow),
                            "is_first_responder": .bool(isFirstResponder),
                            "view_width": .int(viewW),
                            "view_height": .int(viewH)
                        ])
                    }
                    return .object([
                        "id": .string(pg.id.uuidString),
                        "ref": .string("pane:\(pg.shortNumber)"),
                        "focused": .bool(ws.focusedPaneID == pg.id),
                        "surfaces": .array(surfArr)
                    ])
                }
                return .object([
                    "index": .int(idx + 1),
                    "id": .string(ws.id.uuidString),
                    "ref": .string("workspace:\(ws.shortNumber)"),
                    "name": .string(workspaceDisplayTitle(ws)),
                    "subtitle": .string(workspaceSubtitle(ws)),
                    "selected": .bool(ws.id == selectedWorkspaceID),
                    "done": .bool(ws.isMarkedDone),
                    "cwd": .string(primary?.cwd ?? ""),
                    "git_branch": primary?.gitBranch.map { .string($0) } ?? .null,
                    "git_dirty": .bool(primary?.gitDirty ?? false),
                    "ports": .array(ports),
                    "unread": .int(unreadCount(for: ws)),
                    "panes": .array(paneArr)
                ])
            }
            return .success(id: request.id, data: .array(list))

        case "new_workspace":
            let name = request.params["name"]
            let cwd = request.params["cwd"] ?? NSHomeDirectory()
            let cmd = request.params["command"]
            let ws = createWorkspace(customName: name, cwd: cwd, command: cmd, select: true)
            let pg = paneGroups[ws.focusedPaneID]
            return .success(id: request.id, data: .object([
                "workspace_id": .string(ws.id.uuidString),
                "workspace_ref": .string("workspace:\(ws.shortNumber)"),
                "pane_id": .string(ws.focusedPaneID.uuidString),
                "surface_id": .string(pg?.selectedSurfaceID.uuidString ?? ""),
                "name": .string(workspaceDisplayTitle(ws))
            ]))

        case "ssh_workspace":
            guard let host = request.params["host"], !host.isEmpty else {
                return .failure(id: request.id, error: "Missing SSH destination (e.g. user@host)")
            }
            let remoteCmd = request.params["command"]
            let transport = request.params["transport"] ?? "ssh"
            let fwd = request.params["forward"].flatMap(Int.init)
            let ws = createSSHWorkspace(
                host: host,
                transport: transport,
                forwardPort: fwd,
                remoteCommand: remoteCmd
            )
            return .success(id: request.id, data: .object([
                "workspace_id": .string(ws.id.uuidString),
                "workspace_ref": .string("workspace:\(ws.shortNumber)"),
                "host": .string(host),
                "transport": .string(ws.sshTransport ?? "ssh"),
                "forwarded_ports": .array(ws.forwardedPorts.map { .int($0) })
            ]))

        case "ssh_forward":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            guard let host = ws.sshHost, !host.isEmpty else {
                return .failure(id: request.id, error: "Workspace is not an SSH workspace")
            }
            guard let portStr = request.params["port"], let port = Int(portStr), port > 0 && port <= 65535 else {
                return .failure(id: request.id, error: "Missing or invalid port")
            }
            let started = startSSHPortForward(workspaceID: ws.id, remotePort: port)
            if !started {
                return .failure(id: request.id, error: "Failed to start SSH tunnel on port \(port)")
            }
            return .success(id: request.id, data: .object([
                "workspace_ref": .string("workspace:\(ws.shortNumber)"),
                "host": .string(host),
                "port": .int(port)
            ]))

        case "local_tmux":
            let ws = resolveWorkspace(from: request.params, allowFallbackToSelected: false)
            let result = createLocalTmuxSurface(in: ws?.id, sessionName: request.params["session"])
            if let err = result.error {
                return .failure(id: request.id, error: err)
            }
            guard let surf = result.surface else {
                return .failure(id: request.id, error: "Failed to create local-tmux terminal surface")
            }
            return .success(id: request.id, data: .object([
                "surface_id": .string(surf.id.uuidString),
                "surface_ref": .string("surface:\(surf.shortNumber)"),
                "session": .string(result.session)
            ]))

        case "select_workspace":
            if let ws = resolveWorkspace(from: request.params, allowFallbackToSelected: false) {
                selectWorkspace(ws.id)
                return .success(id: request.id)
            }
            if let idxStr = request.params["index"], let idx = Int(idxStr) {
                selectWorkspace(at: idx - 1)
                return .success(id: request.id)
            }
            return .failure(id: request.id, error: "Workspace not found")

        case "rename_workspace":
            guard let ws = resolveWorkspace(from: request.params),
                  let name = request.params["name"] else {
                return .failure(id: request.id, error: "Missing workspace or name")
            }
            ws.customName = name.isEmpty ? nil : name
            return .success(id: request.id)

        case "close_workspace":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            closeWorkspace(ws.id)
            return .success(id: request.id)

        case "new_surface":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            let pid = resolvePaneID(from: request.params, in: ws)
            let kind: SurfaceKind = (request.params["type"] == "browser") ? .browser : .terminal
            guard let surf = addSurface(
                in: ws.id,
                paneID: pid,
                kind: kind,
                url: request.params["url"],
                command: request.params["command"],
                select: true
            ) else {
                return .failure(id: request.id, error: "Failed to create surface")
            }
            return .success(id: request.id, data: .object([
                "workspace_id": .string(ws.id.uuidString),
                "pane_id": .string(pid.uuidString),
                "surface_id": .string(surf.id.uuidString),
                "surface_ref": .string("surface:\(surf.shortNumber)")
            ]))

        case "close_surface":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            let sid = resolveSurfaceID(from: request.params, in: ws)
            guard let resolvedWSID = findWorkspaceID(forSurfaceID: sid),
                  let resolvedPaneID = findPaneID(forSurfaceID: sid, in: resolvedWSID) else {
                return .failure(id: request.id, error: "Surface not found")
            }
            closeSurface(sid, in: resolvedPaneID, workspaceID: resolvedWSID)
            return .success(id: request.id, data: .object([
                "closed_surface_id": .string(sid.uuidString),
                "workspace_id": .string(resolvedWSID.uuidString)
            ]))

        case "split":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            let dirStr = request.params["direction"] ?? "right"
            let dir: SplitDirection = (dirStr == "down" || dirStr == "vertical") ? .vertical : .horizontal
            let kind: SurfaceKind = (request.params["type"] == "browser") ? .browser : .terminal
            let targetPaneID = resolvePaneID(from: request.params, in: ws)
            let shouldSelect = request.params["select"] != "false"
            guard let surf = splitPane(
                workspaceID: ws.id,
                targetPaneID: targetPaneID,
                direction: dir,
                kind: kind,
                url: request.params["url"],
                command: request.params["command"],
                cwdOverride: request.params["cwd"],
                select: shouldSelect
            ) else {
                return .failure(id: request.id, error: "Failed to split pane")
            }
            let newPaneID = findPaneID(forSurfaceID: surf.id, in: ws.id) ?? ws.focusedPaneID
            return .success(id: request.id, data: .object([
                "workspace_id": .string(ws.id.uuidString),
                "pane_id": .string(newPaneID.uuidString),
                "surface_id": .string(surf.id.uuidString),
                "surface_ref": .string("surface:\(surf.shortNumber)"),
                "kind": .string(surf.kind.rawValue)
            ]))

        case "dock_surface":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            let sid = resolveSurfaceID(from: request.params, in: ws)
            guard let srcWSID = findWorkspaceID(forSurfaceID: sid),
                  let srcPaneID = findPaneID(forSurfaceID: sid, in: srcWSID) else {
                return .failure(id: request.id, error: "Source surface not found")
            }
            let targetWS: WorkspaceModel = {
                if let tw = request.params["target_workspace"] ?? request.params["target-workspace"] ?? request.params["target_workspace_id"],
                   let resolved = resolveWorkspace(from: ["workspace": tw], allowFallbackToSelected: false) {
                    return resolved
                }
                return workspaces.first(where: { $0.id == srcWSID }) ?? ws
            }()
            var targetPaneParams = request.params
            if let tp = request.params["target_pane"] ?? request.params["target-pane"] ?? request.params["target_pane_id"] {
                targetPaneParams["pane"] = tp
            }
            let targetPaneID = resolvePaneID(from: targetPaneParams, in: targetWS)
            let zoneStr = (request.params["zone"] ?? "right").lowercased()
            guard let zone = PaneDropZone(rawValue: zoneStr) else {
                return .failure(id: request.id, error: "Invalid zone '\(zoneStr)'; expected left|right|top|bottom|center")
            }
            guard let dockedPaneID = dockSurface(
                surfaceID: sid,
                sourcePaneID: srcPaneID,
                sourceWorkspaceID: srcWSID,
                targetPaneID: targetPaneID,
                targetWorkspaceID: targetWS.id,
                zone: zone
            ) else {
                return .failure(id: request.id, error: "Unable to dock surface into target zone")
            }
            let dockedPaneRef = paneGroups[dockedPaneID].map { "pane:\($0.shortNumber)" } ?? ""
            return .success(id: request.id, data: .object([
                "workspace_id": .string(targetWS.id.uuidString),
                "pane_id": .string(dockedPaneID.uuidString),
                "pane_ref": .string(dockedPaneRef),
                "surface_id": .string(sid.uuidString),
                "zone": .string(zone.rawValue),
                "pane_count": .int(targetWS.paneIDs.count)
            ]))

        case "simulate_drag":
            let phase = (request.params["phase"] ?? "move").lowercased()
            if phase == "cancel" {
                cancelTabDrag()
                return .success(id: request.id, data: .object(["active": .bool(false)]))
            }
            if phase == "commit" {
                commitTabDrop()
                return .success(id: request.id, data: .object([
                    "active": .bool(activeTabDrag != nil),
                    "pane_count": .int(selectedWorkspace?.paneIDs.count ?? 0)
                ]))
            }
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            let sid = resolveSurfaceID(from: request.params, in: ws)
            guard let surf = surfaces[sid],
                  let srcWSID = findWorkspaceID(forSurfaceID: sid),
                  let srcPaneID = findPaneID(forSurfaceID: sid, in: srcWSID) else {
                return .failure(id: request.id, error: "Surface not found")
            }
            let x = Double(request.params["x"] ?? "500") ?? 500
            let y = Double(request.params["y"] ?? "500") ?? 500
            updateTabDrag(
                surface: surf,
                sourcePaneID: srcPaneID,
                sourceWorkspaceID: srcWSID,
                pointInWindow: CGPoint(x: x, y: y)
            )
            return .success(id: request.id, data: .object([
                "active": .bool(activeTabDrag != nil),
                "target_pane_id": activeTabDrag?.targetPaneID.map { .string($0.uuidString) } ?? .null,
                "target_zone": activeTabDrag?.targetZone.map { .string($0.rawValue) } ?? .null
            ]))

        case "send":
            guard let ws = resolveWorkspace(from: request.params),
                  let text = request.params["text"] else {
                return .failure(id: request.id, error: "Missing text or workspace")
            }
            let sid = resolveSurfaceID(from: request.params, in: ws)
            guard let term = terminalControllers[sid] else {
                return .failure(id: request.id, error: "Target surface is not a terminal")
            }
            let appendNewline = request.params["newline"] != "false"
            term.sendText(appendNewline ? text + "\n" : text)
            return .success(id: request.id, data: .object(["surface_id": .string(sid.uuidString)]))

        case "send_key":
            guard let ws = resolveWorkspace(from: request.params),
                  let key = request.params["key"] else {
                return .failure(id: request.id, error: "Missing key")
            }
            let sid = resolveSurfaceID(from: request.params, in: ws)
            guard let term = terminalControllers[sid] else {
                return .failure(id: request.id, error: "Target surface is not a terminal")
            }
            term.sendKey(key)
            return .success(id: request.id, data: .object(["surface_id": .string(sid.uuidString)]))

        case "read_screen":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            let sid = resolveSurfaceID(from: request.params, in: ws)
            guard let term = terminalControllers[sid] else {
                return .failure(id: request.id, error: "Target surface is not a terminal")
            }
            let lines = Int(request.params["lines"] ?? "120") ?? 120
            let text = term.readScreenText(maxLines: lines)
            return .success(id: request.id, data: .object([
                "surface_id": .string(sid.uuidString),
                "text": .string(text)
            ]))

        case "notify":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            let pid = resolvePaneID(from: request.params, in: ws)
            let sid = resolveSurfaceID(from: request.params, in: ws)
            let title = request.params["title"] ?? workspaceDisplayTitle(ws)
            let body = request.params["body"] ?? "Needs your attention"
            triggerNotification(
                workspaceID: ws.id,
                paneID: pid,
                surfaceID: sid,
                title: title,
                body: body,
                source: "cli"
            )
            return .success(id: request.id)

        case "clear_notifications":
            clearAllNotifications()
            return .success(id: request.id)

        case "reopen_closed":
            let ok = reopenLastClosedItem()
            return ok
                ? .success(id: request.id, data: .object([
                    "workspace_count": .int(workspaces.count),
                    "pane_count": .int(selectedWorkspace?.paneIDs.count ?? 0)
                ]))
                : .failure(id: request.id, error: "Closed history stack is empty")

        case "git_diff":
            let ws = resolveWorkspace(from: request.params)
            let cwd = request.params["cwd"] ?? ws.flatMap { primarySurface(for: $0)?.cwd } ?? NSHomeDirectory()
            let files = await GitDiffService.shared.changedFiles(in: cwd)
            let arr: [JSONValue] = files.map { f in
                .object([
                    "status": .string(f.status),
                    "path": .string(f.path),
                    "added": .int(f.added),
                    "deleted": .int(f.deleted)
                ])
            }
            var firstDiff = ""
            if let targetPath = request.params["path"] {
                let st = files.first(where: { $0.path == targetPath })?.status ?? "M"
                firstDiff = await GitDiffService.shared.unifiedDiff(for: targetPath, status: st, in: cwd)
            } else if let first = files.first {
                firstDiff = await GitDiffService.shared.unifiedDiff(for: first.path, status: first.status, in: cwd)
            }
            return .success(id: request.id, data: .object([
                "cwd": .string(cwd),
                "changed_count": .int(files.count),
                "files": .array(arr),
                "diff": .string(firstDiff)
            ]))

        case "restore_session":
            if let exportPath = request.params["export"] {
                do {
                    try exportSession(to: exportPath)
                    return .success(id: request.id, data: .object(["exported": .string(exportPath)]))
                } catch {
                    return .failure(id: request.id, error: error.localizedDescription)
                }
            }
            if let fromPath = request.params["from"] {
                do {
                    let count = try importSession(from: fromPath)
                    return .success(id: request.id, data: .object(["imported_workspaces": .int(count)]))
                } catch {
                    return .failure(id: request.id, error: error.localizedDescription)
                }
            }
            return .failure(id: request.id, error: "Pass --export <path> or --from <path>")

        case "report_tokens":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            let sid = resolveSurfaceID(from: request.params, in: ws)
            guard let surf = surfaces[sid] else {
                return .failure(id: request.id, error: "Surface not found")
            }
            if let tokensStr = request.params["tokens"], let tokens = Int(tokensStr), tokens >= 0 {
                if tokens > surf.detectedTokens {
                    manualReportedTokens += (tokens - surf.detectedTokens)
                } else if surf.detectedTokens == 0 {
                    manualReportedTokens += tokens
                }
                dailyTokensTotal = tokenSummary.todayTotalTokens + manualReportedTokens
                surf.detectedTokens = tokens
            }
            if let ctxStr = request.params["context"], let ctx = Double(ctxStr), ctx >= 0 && ctx <= 100 {
                surf.contextPercent = ctx
            }
            if let model = request.params["model"], !model.isEmpty {
                surf.detectedModel = model
            }
            savePersistedState()
            return .success(id: request.id, data: .object([
                "surface_id": .string(sid.uuidString),
                "detected_tokens": .int(surf.detectedTokens),
                "context_percent": surf.contextPercent.map { .double($0) } ?? .null,
                "model": surf.detectedModel.map { .string($0) } ?? .null,
                "daily_tokens_total": .int(dailyTokensTotal)
            ]))

        case "screenshot":
            guard let window = NSApp.windows.first(where: { $0.isVisible }),
                  let targetView = window.contentView?.superview ?? window.contentView else {
                return .failure(id: request.id, error: "No visible window")
            }
            targetView.layoutSubtreeIfNeeded()
            let bounds = targetView.bounds
            guard let rep = targetView.bitmapImageRepForCachingDisplay(in: bounds) else {
                return .failure(id: request.id, error: "Failed to allocate bitmap")
            }
            targetView.cacheDisplay(in: bounds, to: rep)
            guard let png = rep.representation(using: .png, properties: [:]) else {
                return .failure(id: request.id, error: "Failed to encode PNG")
            }
            let outPath = request.params["path"] ?? "/tmp/vmux-window.png"
            do {
                try png.write(to: URL(fileURLWithPath: outPath))
                return .success(id: request.id, data: .object(["path": .string(outPath)]))
            } catch {
                return .failure(id: request.id, error: error.localizedDescription)
            }

        case "browser_open":
            guard let ws = resolveWorkspace(from: request.params),
                  let url = request.params["url"], !url.isEmpty else {
                return .failure(id: request.id, error: "Missing url")
            }
            if let existingID = findFirstBrowserSurface(in: ws),
               let browser = browserControllers[existingID] {
                browser.navigate(to: url)
                return .success(id: request.id, data: .object(["surface_id": .string(existingID.uuidString), "url": .string(url)]))
            }
            guard let newSurf = splitPane(
                workspaceID: ws.id,
                targetPaneID: ws.focusedPaneID,
                direction: .horizontal,
                kind: .browser,
                url: url
            ) else {
                return .failure(id: request.id, error: "Failed to open browser surface")
            }
            return .success(id: request.id, data: .object(["surface_id": .string(newSurf.id.uuidString), "url": .string(url)]))

        case "browser_reload":
            guard let ws = resolveWorkspace(from: request.params),
                  let bID = resolveBrowserSurfaceID(from: request.params, in: ws),
                  let browser = browserControllers[bID] else {
                return .failure(id: request.id, error: "No browser surface found")
            }
            browser.reload()
            return .success(id: request.id)

        case "browser_url":
            guard let ws = resolveWorkspace(from: request.params),
                  let bID = resolveBrowserSurfaceID(from: request.params, in: ws),
                  let browser = browserControllers[bID] else {
                return .failure(id: request.id, error: "No browser surface found")
            }
            return .success(id: request.id, data: .object(["url": .string(browser.currentURL)]))

        case "browser_eval":
            guard let ws = resolveWorkspace(from: request.params),
                  let js = request.params["js"],
                  let bID = resolveBrowserSurfaceID(from: request.params, in: ws),
                  let browser = browserControllers[bID] else {
                return .failure(id: request.id, error: "No browser surface or missing js")
            }
            do {
                let result = try await browser.evaluateJavaScript(js)
                return .success(id: request.id, data: .object(["result": .string(result)]))
            } catch {
                return .failure(id: request.id, error: error.localizedDescription)
            }

        case "browser_snapshot":
            guard let ws = resolveWorkspace(from: request.params),
                  let bID = resolveBrowserSurfaceID(from: request.params, in: ws),
                  let browser = browserControllers[bID] else {
                return .failure(id: request.id, error: "No browser surface found")
            }
            do {
                let tree = try await browser.domSnapshot()
                return .success(id: request.id, data: .object([
                    "url": .string(browser.currentURL),
                    "title": .string(browser.pageTitle),
                    "snapshot": .string(tree)
                ]))
            } catch {
                return .failure(id: request.id, error: error.localizedDescription)
            }

        case "browser_click":
            guard let ws = resolveWorkspace(from: request.params),
                  let target = request.params["target"], !target.isEmpty,
                  let bID = resolveBrowserSurfaceID(from: request.params, in: ws),
                  let browser = browserControllers[bID] else {
                return .failure(id: request.id, error: "No browser surface or missing target")
            }
            do {
                let res = try await browser.clickElement(target)
                return .success(id: request.id, data: .object(["status": .string(res)]))
            } catch {
                return .failure(id: request.id, error: error.localizedDescription)
            }

        case "browser_fill":
            guard let ws = resolveWorkspace(from: request.params),
                  let target = request.params["target"], !target.isEmpty,
                  let bID = resolveBrowserSurfaceID(from: request.params, in: ws),
                  let browser = browserControllers[bID] else {
                return .failure(id: request.id, error: "No browser surface or missing target")
            }
            let value = request.params["value"] ?? ""
            do {
                let res = try await browser.fillElement(target, value: value)
                return .success(id: request.id, data: .object(["status": .string(res)]))
            } catch {
                return .failure(id: request.id, error: error.localizedDescription)
            }

        case "browser_console":
            guard let ws = resolveWorkspace(from: request.params),
                  let bID = resolveBrowserSurfaceID(from: request.params, in: ws),
                  let browser = browserControllers[bID] else {
                return .failure(id: request.id, error: "No browser surface found")
            }
            if request.params["clear"] == "true" {
                browser.clearTelemetry()
                return .success(id: request.id, data: .object(["cleared": .bool(true)]))
            }
            let entries: [JSONValue] = browser.consoleLogs.map { item in
                .object(["level": .string(item.level), "message": .string(item.message)])
            }
            return .success(id: request.id, data: .object(["logs": .array(entries)]))

        case "browser_network":
            guard let ws = resolveWorkspace(from: request.params),
                  let bID = resolveBrowserSurfaceID(from: request.params, in: ws),
                  let browser = browserControllers[bID] else {
                return .failure(id: request.id, error: "No browser surface found")
            }
            if request.params["clear"] == "true" {
                browser.clearTelemetry()
                return .success(id: request.id, data: .object(["cleared": .bool(true)]))
            }
            let entries: [JSONValue] = browser.networkLogs.map { item in
                .object([
                    "method": .string(item.method),
                    "url": .string(item.url),
                    "status": .int(item.status),
                    "duration_ms": .int(item.durationMs)
                ])
            }
            return .success(id: request.id, data: .object(["requests": .array(entries)]))

        case "browser_screenshot":
            guard let ws = resolveWorkspace(from: request.params),
                  let bID = resolveBrowserSurfaceID(from: request.params, in: ws),
                  let browser = browserControllers[bID] else {
                return .failure(id: request.id, error: "No browser surface found")
            }
            let outPath = request.params["path"] ?? "/tmp/vmux-browser.png"
            do {
                try await browser.capturePNG(to: outPath)
                return .success(id: request.id, data: .object(["path": .string(outPath)]))
            } catch {
                return .failure(id: request.id, error: error.localizedDescription)
            }

        case "browser_back":
            guard let ws = resolveWorkspace(from: request.params),
                  let bID = resolveBrowserSurfaceID(from: request.params, in: ws),
                  let browser = browserControllers[bID] else {
                return .failure(id: request.id, error: "No browser surface found")
            }
            browser.goBack()
            return .success(id: request.id)

        case "browser_forward":
            guard let ws = resolveWorkspace(from: request.params),
                  let bID = resolveBrowserSurfaceID(from: request.params, in: ws),
                  let browser = browserControllers[bID] else {
                return .failure(id: request.id, error: "No browser surface found")
            }
            browser.goForward()
            return .success(id: request.id)

        case "spawn_agent":
            let role = request.params["role"] ?? "subagent-\(agentRuns.count + 1)"
            let cmd = request.params["command"]
            let cwd = request.params["cwd"]
            let placement = request.params["direction"] ?? request.params["placement"] ?? "right"
            let ws = resolveWorkspace(from: request.params)
            guard let surf = spawnSubagentPane(
                role: role,
                command: cmd,
                cwd: cwd,
                placement: placement,
                workspaceID: ws?.id
            ),
            let wsID = findWorkspaceID(forSurfaceID: surf.id),
            let pid = findPaneID(forSurfaceID: surf.id, in: wsID) else {
                return .failure(id: request.id, error: "Failed to spawn subagent pane")
            }
            return .success(id: request.id, data: .object([
                "role": .string(role),
                "workspace_id": .string(wsID.uuidString),
                "pane_id": .string(pid.uuidString),
                "surface_id": .string(surf.id.uuidString),
                "surface_ref": .string("surface:\(surf.shortNumber)")
            ]))

        case "list_agents":
            let items: [JSONValue] = agentRuns.map { run in
                let surf = surfaces[run.surfaceID]
                let term = terminalControllers[run.surfaceID]
                return .object([
                    "id": .string(run.id.uuidString),
                    "role": .string(run.role),
                    "cli": .string(run.cli),
                    "workspace_id": .string(run.workspaceID.uuidString),
                    "pane_id": .string(run.paneID.uuidString),
                    "surface_id": .string(run.surfaceID.uuidString),
                    "surface_ref": surf.map { .string("surface:\($0.shortNumber)") } ?? .null,
                    "running": .bool(surf?.isProcessRunning ?? false),
                    "in_window": .bool(term?.terminalView.window != nil),
                    "last_output": .string(surf?.lastOutputLine ?? ""),
                    "cwd": .string(surf?.cwd ?? "")
                ])
            }
            return .success(id: request.id, data: .object(["agents": .array(items)]))

        case "agent_msg":
            let action = (request.params["action"] ?? "inbox").lowercased()
            if action == "send" {
                let from = request.params["from"] ?? "coordinator"
                let to = request.params["to"] ?? "all"
                let body = request.params["body"] ?? ""
                guard !body.isEmpty else {
                    return .failure(id: request.id, error: "Missing message body")
                }
                let msg = AgentBusMessage(id: UUID(), from: from, to: to, body: body, timestamp: Date(), isRead: false)
                agentMessages.insert(msg, at: 0)
                if agentMessages.count > 200 { agentMessages.removeLast(agentMessages.count - 200) }
                recordEvent("agent.msg", detail: "\(from) → \(to): \(body)")

                if let targetRun = agentRuns.first(where: { $0.role.caseInsensitiveCompare(to) == .orderedSame }),
                   let term = terminalControllers[targetRun.surfaceID] {
                    if request.params["deliver"] == "true" {
                        term.sendText(body + "\n")
                    }
                    triggerNotification(
                        workspaceID: targetRun.workspaceID,
                        paneID: targetRun.paneID,
                        surfaceID: targetRun.surfaceID,
                        title: "Message from \(from)",
                        body: body,
                        source: "bus"
                    )
                }
                return .success(id: request.id, data: .object([
                    "id": .string(msg.id.uuidString),
                    "to": .string(to),
                    "delivered": .bool(true)
                ]))
            } else {
                let targetFilter = request.params["to"]
                let filtered = agentMessages.filter { m in
                    guard let targetFilter, !targetFilter.isEmpty else { return true }
                    return m.to.caseInsensitiveCompare(targetFilter) == .orderedSame || m.to == "all"
                }
                let arr: [JSONValue] = filtered.prefix(50).map { m in
                    .object([
                        "id": .string(m.id.uuidString),
                        "from": .string(m.from),
                        "to": .string(m.to),
                        "body": .string(m.body)
                    ])
                }
                return .success(id: request.id, data: .object(["messages": .array(arr)]))
            }

        case "list_events":
            let limit = Int(request.params["limit"] ?? "40") ?? 40
            let arr: [JSONValue] = eventLog.prefix(limit).map { ev in
                .object([
                    "kind": .string(ev.kind),
                    "detail": .string(ev.detail),
                    "workspace_id": ev.workspaceID.map { .string($0.uuidString) } ?? .null
                ])
            }
            return .success(id: request.id, data: .object(["events": .array(arr)]))

        case "fork_workspace":
            let ws = resolveWorkspace(from: request.params)
            let useWorktree = request.params["worktree"] == "true"
            let name = request.params["name"]
            guard let forked = forkWorkspace(ws?.id, newName: name, useGitWorktree: useWorktree) else {
                return .failure(id: request.id, error: "Failed to fork workspace")
            }
            return .success(id: request.id, data: .object([
                "workspace_id": .string(forked.id.uuidString),
                "workspace_ref": .string("workspace:\(forked.shortNumber)"),
                "name": .string(workspaceDisplayTitle(forked)),
                "cwd": .string(primarySurface(for: forked)?.cwd ?? "")
            ]))

        case "hooks_setup":
            let path = installHooksAndSkill()
            return .success(id: request.id, data: .object([
                "skill_path": .string(path),
                "default_agent": .string(agentCommand)
            ]))

        case "tmux_info":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            let sid = resolveSurfaceID(from: request.params, in: ws)
            let ownerWS = findWorkspaceID(forSurfaceID: sid).flatMap { wid in workspaces.first(where: { $0.id == wid }) } ?? ws
            let shortNum = surfaces[sid]?.shortNumber ?? 1
            return .success(id: request.id, data: .object([
                "pane_id": .string("%\(shortNum)"),
                "window_id": .string("@\(ownerWS.shortNumber)"),
                "window_name": .string(workspaceDisplayTitle(ownerWS)),
                "session_name": .string("vmux")
            ]))

        case "tmux_list_panes":
            let strict = request.params["strict"] == "true"
            guard let ws = resolveWorkspace(from: request.params, allowFallbackToSelected: !strict) else {
                return .failure(id: request.id, error: "Window not found")
            }
            let paneNums: [JSONValue] = ws.paneIDs.compactMap { pid in
                guard let pg = paneGroups[pid], let surf = surfaces[pg.selectedSurfaceID] else { return nil }
                return .string("%\(surf.shortNumber)")
            }
            return .success(id: request.id, data: .object([
                "window_id": .string("@\(ws.shortNumber)"),
                "window_name": .string(workspaceDisplayTitle(ws)),
                "session_name": .string("vmux"),
                "panes": .array(paneNums)
            ]))

        case "tmux_has_session":
            let target = (request.params["session"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if target.isEmpty || target == "vmux" || target == "current" {
                return .success(id: request.id, data: .object(["exists": .bool(true)]))
            }
            if resolveWorkspace(from: ["workspace": target], allowFallbackToSelected: false) != nil {
                return .success(id: request.id, data: .object(["exists": .bool(true)]))
            }
            return .failure(id: request.id, error: "Session not found: \(target)")

        case "tmux_respawn_pane":
            guard let ws = resolveWorkspace(from: request.params),
                  let cmd = request.params["command"], !cmd.isEmpty else {
                return .failure(id: request.id, error: "Missing surface or command")
            }
            let sid = resolveSurfaceID(from: request.params, in: ws)
            let ownerWSID = findWorkspaceID(forSurfaceID: sid) ?? ws.id
            let ownerPaneID = findPaneID(forSurfaceID: sid, in: ownerWSID) ?? ws.focusedPaneID
            var extraEnv: [String: String] = [:]
            if let envJSON = request.params["env_json"],
               let data = envJSON.data(using: .utf8),
               let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
                extraEnv = decoded
            }
            guard let controller = terminalControllers[sid] else {
                return .failure(id: request.id, error: "Target terminal controller not found")
            }
            controller.respawn(cwd: request.params["cwd"], command: cmd, extraEnv: extraEnv)
            surfaces[sid]?.isProcessRunning = true
            surfaces[sid]?.lastAgentProvider = "claude"
            let roleTitle = surfaces[sid]?.customTitle ?? "teammate"
            if let idx = agentRuns.firstIndex(where: { $0.surfaceID == sid }) {
                agentRuns[idx].status = "running"
            } else {
                agentRuns.insert(AgentRunItem(
                    id: UUID(),
                    role: roleTitle,
                    cli: "claude",
                    workspaceID: ownerWSID,
                    paneID: ownerPaneID,
                    surfaceID: sid,
                    status: "running",
                    startedAt: Date()
                ), at: 0)
            }
            recordEvent("agent.spawn", detail: "\(roleTitle) (claude-teams)", workspaceID: ownerWSID)
            savePersistedState()
            return .success(id: request.id, data: .object([
                "surface_ref": .string("surface:\(surfaces[sid]?.shortNumber ?? 1)")
            ]))

        case "tmux_select_pane":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            let sid = resolveSurfaceID(from: request.params, in: ws)
            if let title = request.params["title"], !title.isEmpty {
                surfaces[sid]?.customTitle = title
                if let idx = agentRuns.firstIndex(where: { $0.surfaceID == sid }) {
                    agentRuns[idx].role = title
                }
            }
            if request.params["focus"] == "true",
               let ownerWSID = findWorkspaceID(forSurfaceID: sid),
               let ownerPaneID = findPaneID(forSurfaceID: sid, in: ownerWSID) {
                selectSurface(sid, in: ownerPaneID, workspaceID: ownerWSID)
            }
            return .success(id: request.id)

        case "tmux_equalize":
            if let ws = resolveWorkspace(from: request.params) {
                ws.root = ws.root.equalizingRatios()
                savePersistedState()
            } else {
                equalizeFocusedSplits()
            }
            return .success(id: request.id)

        default:
            return .failure(id: request.id, error: "Unknown command: \(request.command)")
        }
    }

    // MARK: - Reference Resolvers (UUID, short ref `workspace:1` / `pane:2` / `surface:3`, or name)

    private func resolveWorkspace(from params: [String: String], allowFallbackToSelected: Bool = true) -> WorkspaceModel? {
        let candidate = params["workspace"] ?? params["workspace_id"]
        if let raw = candidate, !raw.isEmpty {
            if let uuid = UUID(uuidString: raw) {
                return workspaces.first(where: { $0.id == uuid })
            }
            if raw.hasPrefix("workspace:"), let num = Int(raw.dropFirst("workspace:".count)) {
                return workspaces.first(where: { $0.shortNumber == num })
            }
            if let idx = Int(raw), idx >= 1 && idx <= workspaces.count {
                return workspaces[idx - 1]
            }
            if let byName = workspaces.first(where: { workspaceDisplayTitle($0).caseInsensitiveCompare(raw) == .orderedSame }) {
                return byName
            }
        }
        if let surfRaw = params["surface"] ?? params["surface_id"], !surfRaw.isEmpty {
            var matchedSurfID: UUID?
            if let uuid = UUID(uuidString: surfRaw) {
                matchedSurfID = uuid
            } else if surfRaw.hasPrefix("surface:"), let num = Int(surfRaw.dropFirst("surface:".count)) {
                matchedSurfID = surfaces.values.first(where: { $0.shortNumber == num })?.id
            }
            if let sid = matchedSurfID,
               let wsID = findWorkspaceID(forSurfaceID: sid),
               let ws = workspaces.first(where: { $0.id == wsID }) {
                return ws
            }
        }
        return allowFallbackToSelected ? selectedWorkspace : nil
    }

    private func resolvePaneID(from params: [String: String], in workspace: WorkspaceModel) -> UUID {
        let raw = params["pane"] ?? params["pane_id"]
        if let raw, !raw.isEmpty {
            if let uuid = UUID(uuidString: raw), workspace.root.contains(paneID: uuid) {
                return uuid
            }
            if raw.hasPrefix("pane:"), let num = Int(raw.dropFirst("pane:".count)),
               let match = workspace.paneIDs.first(where: { paneGroups[$0]?.shortNumber == num }) {
                return match
            }
        }
        if let surfRaw = params["surface"] ?? params["surface_id"], !surfRaw.isEmpty {
            var matchedSurfID: UUID?
            if let uuid = UUID(uuidString: surfRaw) {
                matchedSurfID = uuid
            } else if surfRaw.hasPrefix("surface:"), let num = Int(surfRaw.dropFirst("surface:".count)) {
                matchedSurfID = surfaces.values.first(where: { $0.shortNumber == num })?.id
            }
            if let sid = matchedSurfID,
               let pid = findPaneID(forSurfaceID: sid, in: workspace.id) {
                return pid
            }
        }
        return workspace.focusedPaneID
    }

    private func resolveSurfaceID(from params: [String: String], in workspace: WorkspaceModel) -> UUID {
        let raw = params["surface"] ?? params["surface_id"]
        if let raw, !raw.isEmpty {
            if let uuid = UUID(uuidString: raw), surfaces[uuid] != nil {
                return uuid
            }
            if raw.hasPrefix("surface:"), let num = Int(raw.dropFirst("surface:".count)),
               let match = surfaces.values.first(where: { $0.shortNumber == num }) {
                return match.id
            }
        }
        let pid = resolvePaneID(from: params, in: workspace)
        return paneGroups[pid]?.selectedSurfaceID ?? surfaces.keys.first!
    }

    private func findFirstBrowserSurface(in workspace: WorkspaceModel) -> UUID? {
        for pid in workspace.paneIDs {
            if let pg = paneGroups[pid],
               let sid = pg.surfaceIDs.first(where: { surfaces[$0]?.kind == .browser }) {
                return sid
            }
        }
        return nil
    }

    private func resolveBrowserSurfaceID(from params: [String: String], in workspace: WorkspaceModel) -> UUID? {
        let candidate = resolveSurfaceID(from: params, in: workspace)
        if surfaces[candidate]?.kind == .browser {
            return candidate
        }
        return findFirstBrowserSurface(in: workspace)
    }
}
