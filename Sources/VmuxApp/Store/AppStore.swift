import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers
import UserNotifications
import VmuxProtocol

enum CommandPaletteMode: Sendable {
    case allCommands
    case workspacesOnly
    /// Searches the recent output of every terminal.
    case searchPanes
    /// Lists the saved checkpoints of the focused pane's repository.
    case checkpoints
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
    /// Which window each workspace is in, and each window's selection.
    var windowLayout = WindowLayout()
    var fullScreenWindows: Set<UUID> = []
    @ObservationIgnored var windowRefs: [UUID: NSWindow] = [:]
    @ObservationIgnored var requestedWindows: Set<UUID> = []
    /// Window positions read from the saved state, applied as each window appears.
    @ObservationIgnored var savedWindowFrames: [UUID: String] = [:]
    /// Opens a window for an ID; supplied by the first window's view.
    @ObservationIgnored var openWindowAction: ((UUID) -> Void)?
    /// True once the app has begun quitting, when closing windows must not rearrange anything.
    @ObservationIgnored var isTerminating = false

    /// The selected workspace of the window with keyboard focus. Assigning a workspace
    /// selects it in whichever window it lives in.
    var selectedWorkspaceID: UUID? {
        get { windowLayout.selected(in: windowLayout.activeWindowID, order: workspaces.map(\.id)) }
        set { if let newValue { windowLayout.select(newValue) } }
    }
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
    /// The pane whose tab bar a dragged workspace is over.
    var workspaceMergeTargetPaneID: UUID? = nil
    @ObservationIgnored var dockBadgeStarted = false
    @ObservationIgnored var autosaveTimer: Timer? = nil
    /// What the Dock badge shows; 0 means no badge.
    @ObservationIgnored var dockBadgeCount = 0
    /// The toolbar or footer control under the pointer, for its hover highlight.
    var hoveredControlID: String? = nil
    /// Checkpoints of the focused pane's repository, newest first; filled when the list opens.
    var checkpoints: [Checkpoint] = []
    var checkpointsRoot: String? = nil
    /// Notes left on diff lines, waiting to be sent to an agent.
    var reviewComments: [ReviewComment] = []
    /// The diff line (by index in the shown diff) a comment is being written for.
    var reviewDraftLine: Int? = nil
    var reviewDraftText: String = ""
    /// The sidebar row a dragged workspace is hovering over.
    var workspaceDropTargetID: UUID? = nil
    var socketIsUp: Bool = false
    var groupNameDraft: String = ""

    // Wave 2: Settings, Themes, vmux.json Config & Bookmarks
    var showSettingsSheet: Bool = false
    var themePreset: VmuxThemePreset = .charcoal
    var socketAccessMode: String = "sameUser"
    var autoCheckpoints: Bool = true
    var closeFinishedSubagents: Bool = true
    var subagentWorkspaces: Bool = false
    /// How long a finished subagent's pane stays up so its last words can be read.
    var autoResumeAgents: Bool = true
    var notifyMinSeconds: Int = 10 {
        didSet { TerminalPaneController.notifyMinSeconds = notifyMinSeconds }
    }
    var notificationCommand: String = ""
    /// Shortcut overrides from the config file, by action id.
    var shortcutOverrides: [String: String] = [:]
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
        VmuxTheme.palette.canvas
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
    var terminalControllers: [UUID: any TerminalEngine] = [:]
    /// The engine new terminal panes are created with (`terminalEngine` in the config).
    var terminalEngineKind: TerminalEngineKind = .fallback

    @ObservationIgnored
    var browserControllers: [UUID: BrowserPaneController] = [:]

    @ObservationIgnored
    var telemetryTask: Task<Void, Never>?

    @ObservationIgnored
    private var focusTimerTask: Task<Void, Never>?

    @ObservationIgnored
    private var portToastDismissTask: Task<Void, Never>?

    @ObservationIgnored
    var initializedPortBaseline: Set<UUID> = []
    /// Connection order of the last shell or agent message applied to each surface.
    var lastAppliedSequence: [UUID: UInt64] = [:]

    @ObservationIgnored
    var lastPersistenceSaveDate: Date = .distantPast
    /// Profile for the next browser pane to be created; consumed when it is.
    @ObservationIgnored var nextBrowserProfile: String? = nil
    @ObservationIgnored let stateWriter = StateFileWriter()
    @ObservationIgnored let scrollbackStore = ScrollbackStore(directory: VmuxPaths.scrollbackDirectory)

    @ObservationIgnored
    var socketServer: VmuxSocketServer?

    @ObservationIgnored
    private let sshTunnelManager = SSHTunnelManager()

    @ObservationIgnored
    private var isNavigatingHistory = false

    @ObservationIgnored
    var nextWorkspaceNum = 1

    @ObservationIgnored
    var nextPaneNum = 1

    @ObservationIgnored
    var nextSurfaceNum = 1

    @ObservationIgnored
    private var paneFramesInWindow: [UUID: CGRect] = [:]

    @ObservationIgnored
    private var workspaceRowFramesInWindow: [UUID: CGRect] = [:]

    @ObservationIgnored
    private var dragEventMonitor: Any? = nil

    init() {
        setupNotificationsIfBundled()
        dailyTokensDate = Self.todayDateString()
        // Settings first: restoring panes depends on some of them (auto-resume, for one).
        reloadConfiguration()
        if !loadPersistedState() {
            setupDefaultsForFreshLaunch()
            _ = createWorkspace(customName: nil, cwd: NSHomeDirectory(), select: true)
        }
        reloadConfiguration()
        if !VmuxPaths.isIsolatedProfile { _ = installHooksAndSkill() }
        refreshRunningApps()
        startTelemetryLoop()
        startFocusTimerLoop()
        startSocketServer()
    }

    // MARK: - Computed Selections

    var selectedWorkspace: WorkspaceModel? {
        guard let id = selectedWorkspaceID else { return nil }
        return workspaces.first(where: { $0.id == id })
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

    func terminalController(for surfaceID: UUID) -> (any TerminalEngine)? {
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
        select: Bool = true,
        inWindow: UUID? = nil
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
        windowLayout.assign(workspaceID, to: inWindow ?? windowLayout.activeWindowID)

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
        let home = windowLayout.window(of: ws.id)
        if home != windowLayout.activeWindowID { focusWindow(home) }
        if let pg = paneGroups[ws.focusedPaneID] {
            clearAttention(forSurfaceID: pg.selectedSurfaceID)
            recordFocusHistory(workspaceID: ws.id, paneID: pg.id, surfaceID: pg.selectedSurfaceID)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
                self?.focusNativeView(forSurfaceID: pg.selectedSurfaceID)
            }
        }
    }

    func selectWorkspace(at index: Int) {
        // Numbered within the window that has focus.
        let mine = workspaces(in: windowLayout.activeWindowID)
        guard index >= 0 && index < mine.count else { return }
        selectWorkspace(mine[index].id)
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
        // What is nested under it goes first: subagents do not outlive their agent's workspace.
        for child in workspaces.filter({ $0.parentWorkspaceID == id }) { closeWorkspace(child.id) }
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
        let home = windowLayout.window(of: id)
        let wasSelected = windowLayout.selected(in: home, order: workspaces.map(\.id)) == id
        windowLayout.removeWorkspace(id, order: workspaces.map(\.id))
        workspaces.remove(at: idx)

        if workspaces(in: home).isEmpty {
            // A window with nothing left closes, unless it is the only one.
            if windowLayout.windowIDs.count > 1 {
                closeWindow(home)
            } else {
                _ = createWorkspace(cwd: NSHomeDirectory(), select: true, inWindow: home)
            }
        } else if wasSelected, let next = selectedWorkspace(in: home), let pg = paneGroups[next.focusedPaneID] {
            // The layout already picked the neighbour in the same window.
            clearAttention(forSurfaceID: pg.selectedSurfaceID)
            if home == windowLayout.activeWindowID {
                recordFocusHistory(workspaceID: next.id, paneID: pg.id, surfaceID: pg.selectedSurfaceID)
                focusNativeView(forSurfaceID: pg.selectedSurfaceID)
            }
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
        if let surf = focusedSurface, let term = terminalControllers[surf.id] {
            term.clearSearch()
        }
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
        // Search the terminal itself, scrollback included.
        let result = term.search(q, forward: forward, restart: resetIndex)
        findMatchCount = result.total
        findCurrentIndex = result.current
        findPreviewLine = result.found ? "" : "No matches"
    }

    // MARK: - Workspace order and groups

    /// Moves a workspace to `index` in the sidebar order (clamped to the list).
    @discardableResult
    func moveWorkspace(_ id: UUID, toIndex index: Int) -> Bool {
        guard let from = workspaces.firstIndex(where: { $0.id == id }) else { return false }
        let target = WorkspaceOrder.clamped(index, count: workspaces.count)
        guard target != from else { return true }
        let ws = workspaces.remove(at: from)
        workspaces.insert(ws, at: target)
        VmuxEventBus.shared.publish("workspace.reordered", workspaceID: id, payload: ["index": "\(target + 1)"])
        savePersistedState()
        return true
    }

    func moveSelectedWorkspace(by delta: Int) {
        // Up and down mean among the workspaces of the same window.
        guard let id = selectedWorkspaceID,
              let target = windowLayout.moveTarget(for: id, by: delta, order: workspaces.map(\.id)) else { return }
        moveWorkspace(id, toIndex: target)
    }

    func adjustFontSize(delta: CGFloat) {
        fontSizeOffset = min(max(fontSizeOffset + delta, -4), 14)
        let targetSize = ghosttyConfig.fontSize + fontSizeOffset
        for controller in terminalControllers.values {
            controller.setFontSize(targetSize)
        }
        saveSettings()
    }

    func resetFontSize() {
        fontSizeOffset = 0
        for controller in terminalControllers.values {
            controller.setFontSize(ghosttyConfig.fontSize)
        }
        saveSettings()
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
        return PersistedSurface(surface: s, scrollbackSnapshot: snapshot)
    }

    func makePersistedWorkspaceSnapshot(_ ws: WorkspaceModel) -> PersistedWorkspace? {
        // A sub-workspace holds subagents, which cannot be brought back once gone.
        guard ws.parentWorkspaceID == nil else { return nil }
        let persistedPanes: [PersistedPaneGroup] = ws.paneIDs.compactMap { pid in
            guard let pg = paneGroups[pid] else { return nil }
            // A subagent's pane is left out: its agent belongs to a team that will not exist
            // when the app next opens.
            let persistedSurfaces = pg.surfaceIDs.compactMap { sid in
                surfaces[sid].flatMap { $0.subagentOf == nil ? makePersistedSurfaceSnapshot($0) : nil }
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
        windowLayout.assign(ws.id, to: windowLayout.activeWindowID)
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

        // Frames are in window coordinates, so only the window the drag began in is tested.
        let dragWindow = windowLayout.window(of: sourceWorkspaceID)
        if showSidebar,
           let matchedWS = workspaces(in: dragWindow).first(where: { ws in
               ws.id != sourceWorkspaceID && (workspaceRowFramesInWindow[ws.id]?.contains(pointInWindow) == true)
           }) {
            drag.targetWorkspaceID = matchedWS.id
            drag.targetNewWorkspace = false
            drag.targetPaneID = nil
            drag.targetZone = nil
            activeTabDrag = drag
            return
        }

        // Anywhere else over the sidebar: the tab becomes a workspace of its own. Not when it
        // is its workspace's only tab, which is a workspace of its own already.
        if showSidebar, pointInWindow.x >= 0, pointInWindow.x <= sidebarWidth,
           pointInWindow.y > VmuxTheme.titlebarHeight,
           tabCount(in: sourceWorkspaceID) > 1 {
            drag.targetWorkspaceID = nil
            drag.targetNewWorkspace = true
            drag.targetPaneID = nil
            drag.targetZone = nil
            activeTabDrag = drag
            return
        }
        drag.targetNewWorkspace = false

        drag.targetWorkspaceID = nil
        drag.targetPaneID = nil
        drag.targetZone = nil

        if let ws = selectedWorkspace(in: dragWindow) {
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

        if drag.targetNewWorkspace {
            moveSurfaceToNewWorkspace(surfaceID: drag.surfaceID, fromPaneID: drag.sourcePaneID, fromWorkspaceID: drag.sourceWorkspaceID)
            return
        }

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

    /// How many tabs a workspace has, over all its panes.
    func tabCount(in workspaceID: UUID) -> Int {
        workspaces.first { $0.id == workspaceID }?.paneIDs.reduce(0) { $0 + (paneGroups[$1]?.surfaceIDs.count ?? 0) } ?? 0
    }

    /// The titles of a workspace's tabs, pane by pane.
    func workspaceTabTitles(_ workspace: WorkspaceModel) -> [String] {
        workspace.paneIDs.flatMap { paneGroups[$0]?.surfaceIDs ?? [] }.compactMap { surfaces[$0]?.displayTitle }
    }

    /// Moves a tab into a new workspace of its own, listed after the one it came from.
    @discardableResult
    func moveSurfaceToNewWorkspace(surfaceID: UUID, fromPaneID: UUID, fromWorkspaceID: UUID) -> WorkspaceModel? {
        guard surfaces[surfaceID] != nil, tabCount(in: fromWorkspaceID) > 1,
              let sourceWS = workspaces.first(where: { $0.id == fromWorkspaceID }),
              detachSurfaceFromSource(surfaceID: surfaceID, sourcePaneID: fromPaneID, sourceWS: sourceWS,
                                      allowCollapseSinglePaneWorkspace: false) else { return nil }
        let wsNum = nextWorkspaceNum; nextWorkspaceNum += 1
        let paneNum = nextPaneNum; nextPaneNum += 1
        let pane = PaneGroupModel(shortNumber: paneNum, initialSurfaceID: surfaceID)
        paneGroups[pane.id] = pane
        let ws = WorkspaceModel(id: UUID(), shortNumber: wsNum, initialPaneID: pane.id)
        ws.groupName = sourceWS.groupName
        let at = SubWorkspaces.insertionIndex(order: workspaces.map(\.id), parents: workspaces.map(\.parentWorkspaceID), parent: sourceWS.id) ?? workspaces.count
        workspaces.insert(ws, at: at)
        windowLayout.assign(ws.id, to: windowLayout.window(of: sourceWS.id))
        updateSurfaceOwnership(surfaceID: surfaceID, paneID: pane.id, workspaceID: ws.id)
        selectedWorkspaceID = ws.id
        recordFocusHistory(workspaceID: ws.id, paneID: pane.id, surfaceID: surfaceID)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in self?.focusNativeView(forSurfaceID: surfaceID) }
        savePersistedState()
        return ws
    }

    /// Puts every tab of workspace `sourceID` into a pane of workspace `targetID` (its
    /// focused pane unless one is named), then removes the emptied workspace. Returns how
    /// many tabs moved.
    @discardableResult
    func mergeWorkspace(_ sourceID: UUID, into targetID: UUID, pane targetPaneID: UUID? = nil) -> Int {
        guard sourceID != targetID,
              let source = workspaces.first(where: { $0.id == sourceID }),
              let target = workspaces.first(where: { $0.id == targetID }),
              let targetPG = paneGroups[targetPaneID ?? target.focusedPaneID],
              target.paneIDs.contains(targetPG.id) else { return 0 }
        let frontTab = paneGroups[source.focusedPaneID]?.selectedSurfaceID
        var moved = 0
        for pid in source.paneIDs {
            guard let pg = paneGroups[pid] else { continue }
            for sid in pg.surfaceIDs where surfaces[sid] != nil {
                targetPG.surfaceIDs.append(sid)
                updateSurfaceOwnership(surfaceID: sid, paneID: targetPG.id, workspaceID: target.id)
                moved += 1
            }
            paneGroups.removeValue(forKey: pid)
            paneFramesInWindow.removeValue(forKey: pid)
        }
        guard moved > 0 else { return 0 }
        // What was nested under the old workspace now belongs to the new one.
        for child in workspaces where child.parentWorkspaceID == source.id { child.parentWorkspaceID = target.id }
        workspaceRowFramesInWindow.removeValue(forKey: source.id)
        focusHistory.removeAll { $0.workspaceID == source.id }
        focusHistoryIndex = min(focusHistoryIndex, focusHistory.count - 1)
        windowLayout.removeWorkspace(source.id, order: workspaces.map(\.id))
        workspaces.removeAll { $0.id == source.id }
        if let frontTab, targetPG.surfaceIDs.contains(frontTab) { targetPG.selectedSurfaceID = frontTab }
        target.focusedPaneID = targetPG.id
        selectedWorkspaceID = target.id
        recordFocusHistory(workspaceID: target.id, paneID: targetPG.id, surfaceID: targetPG.selectedSurfaceID)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            if let id = self?.paneGroups[targetPG.id]?.selectedSurfaceID { self?.focusNativeView(forSurfaceID: id) }
        }
        recordEvent("workspace.merged", detail: "\(moved) tab\(moved == 1 ? "" : "s") into \(workspaceDisplayTitle(target))", workspaceID: target.id)
        savePersistedState()
        return moved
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
        if let presetRaw = cfg.themePreset, let preset = VmuxThemePreset.named(presetRaw) {
            themePreset = preset
        }
        if let offset = cfg.fontSizeOffset {
            fontSizeOffset = min(max(CGFloat(offset), -4), 14)
        }
        autoCheckpoints = cfg.autoCheckpoints ?? true
        closeFinishedSubagents = cfg.closeFinishedSubagents ?? true
        subagentWorkspaces = cfg.subagentWorkspaces ?? false
        socketAccessMode = cfg.socketAccess ?? VmuxSocketServer.AccessMode.sameUser.rawValue
        if let cmd = cfg.agentCommand, !cmd.isEmpty {
            agentCommand = cmd
        }
        if let autoRes = cfg.autoResumeAgents {
            autoResumeAgents = autoRes
        }
        if let minSec = cfg.notifyMinSeconds, minSec >= 1 {
            notifyMinSeconds = minSec
        }
        if let cmd = cfg.notificationCommand {
            notificationCommand = cmd
        }
        if let raw = cfg.socketAccess, let mode = VmuxSocketServer.AccessMode(rawValue: raw) {
            VmuxSocketServer.accessMode = mode
        }
        if let url = cfg.defaultBrowserURL, !url.isEmpty {
            defaultBrowserURL = url
        }
        if let transport = cfg.defaultSSHTransport, !transport.isEmpty {
            defaultSSHTransport = transport
        }
        globalUserCommands = cfg.commands ?? []
        shortcutOverrides = cfg.shortcuts ?? [:]
        let engine = TerminalEngineKind.resolve(cfg.terminalEngine)
        terminalEngineKind = engine.kind
        if let warning = engine.warning {
            recordEvent("config.warning", detail: warning)
        }
        applyTheme()
        let size = ghosttyConfig.fontSize + fontSizeOffset
        for controller in terminalControllers.values { controller.setFontSize(size) }
    }

    func setThemePreset(_ preset: VmuxThemePreset) {
        themePreset = preset
        applyTheme()
        saveSettings()
    }

    /// Puts the current theme into force everywhere: chrome colours, light or dark window
    /// appearance, and every open terminal.
    func applyTheme() {
        let palette = ThemePalette.make(
            themePreset,
            terminalBackground: ghosttyConfig.backgroundHex,
            terminalForeground: ghosttyConfig.foregroundHex
        )
        if palette != VmuxTheme.palette { VmuxTheme.palette = palette }
        let appearance = NSAppearance(named: palette.isDark ? .darkAqua : .aqua)
        NSApp?.appearance = appearance
        for window in windowRefs.values {
            window.appearance = appearance
            window.backgroundColor = NSColor.fromHex(palette.canvas)
        }
        for controller in terminalControllers.values {
            controller.applyColors(palette)
            controller.refreshSizeAndDisplay()
        }
    }

    /// The settings the Settings sheet edits, as they go into the config file.
    var settingsSnapshot: [String: Any?] {
        [
            // Left out while it is the default, so a later change of default reaches people
            // who never chose a theme.
            "themePreset": themePreset == .charcoal ? nil : themePreset.rawValue,
            "agentCommand": agentCommand,
            "autoResumeAgents": autoResumeAgents ? nil : false,
            "notifyMinSeconds": notifyMinSeconds,
            "notificationCommand": notificationCommand.isEmpty ? nil : notificationCommand,
            "socketAccess": socketAccessMode == VmuxSocketServer.AccessMode.sameUser.rawValue ? nil : socketAccessMode,
            "defaultBrowserURL": defaultBrowserURL,
            "defaultSSHTransport": defaultSSHTransport,
            "fontSizeOffset": fontSizeOffset == 0 ? nil : Double(fontSizeOffset),
            "autoCheckpoints": autoCheckpoints ? nil : false,
            "closeFinishedSubagents": closeFinishedSubagents ? nil : false,
            "subagentWorkspaces": subagentWorkspaces ? true : nil,
            "shortcuts": shortcutOverrides.isEmpty ? nil : shortcutOverrides
        ]
    }

    /// One string that changes whenever a saved setting does.
    var settingsFingerprint: String {
        settingsSnapshot.keys.sorted().map { "\($0)=\(settingsSnapshot[$0].flatMap { $0 }.map { "\($0)" } ?? "")" }.joined(separator: "|")
    }

    /// Writes the settings to the config file, so they are still there after a relaunch.
    func saveSettings() {
        if let mode = VmuxSocketServer.AccessMode(rawValue: socketAccessMode) { VmuxSocketServer.accessMode = mode }
        if !VmuxConfigService.saveGlobalSettings(settingsSnapshot) {
            recordEvent("config.warning", detail: "Settings not saved: \(VmuxConfigService.globalConfigURL.path) is not valid JSON")
        }
    }

    /// Sets or clears one shortcut override from the Settings sheet.
    /// `keepEmpty` stores an empty override, which removes the shortcut altogether.
    func setShortcutOverride(_ id: String, text: String, keepEmpty: Bool = false) {
        let trimmed = text.trimmingCharacters(in: .whitespaces).lowercased()
        let isDefault = ShortcutCatalog.all.first(where: { $0.id == id })?.defaultText == trimmed
        if keepEmpty {
            shortcutOverrides[id] = ""
        } else if trimmed.isEmpty || isDefault {
            shortcutOverrides.removeValue(forKey: id)
        } else {
            shortcutOverrides[id] = trimmed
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

    /// Empties the event list shown in the inspector's Agents tab.
    func clearEventLog() {
        eventLog.removeAll()
    }

    func recordEvent(_ kind: String, detail: String, workspaceID: UUID? = nil) {
        eventLog.insert(VmuxEventEntry(id: UUID(), kind: kind, detail: detail, workspaceID: workspaceID, timestamp: Date()), at: 0)
        if eventLog.count > 200 {
            eventLog.removeLast(eventLog.count - 200)
        }
        VmuxEventBus.shared.publish(kind, workspaceID: workspaceID, payload: ["detail": detail])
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

        var madeWorktree = false
        if useGitWorktree, let baseCWD = primarySurface(for: sourceWS)?.cwd {
            let shortToken = String(UUID().uuidString.prefix(4)).lowercased()
            if let rootPath = gitTopLevelSync(at: baseCWD) {
                let worktreePath = "\(rootPath)-fork-\(shortToken)"
                let branchName = "fork/\(shortToken)"
                if createGitWorktreeSync(repoRoot: rootPath, worktreePath: worktreePath, branchName: branchName) {
                    madeWorktree = true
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
        if madeWorktree { runWorkspaceSetup(in: forked) }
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

    func recordFocusHistory(workspaceID: UUID, paneID: UUID, surfaceID: UUID) {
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

        // Pasted rather than typed, so a program such as Claude Code sees a pasted path and
        // attaches the image or file.
        controller.pasteText(TerminalPaste.dropped(paths: urls.map(\.path)))
        recordEvent("drop", detail: urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) files", workspaceID: wsID)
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
        if commandPaletteMode == .checkpoints {
            let q = commandPaletteQuery.trimmingCharacters(in: .whitespaces).lowercased()
            let formatter = DateFormatter()
            formatter.dateFormat = "MMM d, HH:mm:ss"
            return checkpoints.filter { q.isEmpty || $0.label.lowercased().contains(q) }.map { checkpoint in
                PaletteItem(
                    id: "cp-\(checkpoint.id)",
                    title: "\(AgentOverview.age(since: checkpoint.date)) ago — \(checkpoint.label)",
                    subtitle: "\(formatter.string(from: checkpoint.date)) · restore the project's files to this point",
                    shortcut: nil, icon: "clock.arrow.circlepath",
                    action: { [weak self] in self?.confirmAndRestoreCheckpoint(checkpoint) }
                )
            }
        }
        if commandPaletteMode == .searchPanes {
            return searchAllPanes(commandPaletteQuery).enumerated().map { index, hit in
                PaletteItem(
                    id: "hit-\(index)", title: hit.text, subtitle: hit.place, shortcut: nil,
                    icon: "text.magnifyingglass",
                    action: { [weak self] in self?.jumpToSearchHit(hit) }
                )
            }
        }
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
                PaletteItem(id: "jump-agent", title: "Jump to Next Agent Needing Input", subtitle: "Cycle through agents waiting on you, in any window", shortcut: "⌃⌘U", icon: "person.fill.questionmark", action: { [weak self] in self?.jumpToNextAgentNeedingInput() }),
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
                PaletteItem(id: "clear-events", title: "Clear Events", subtitle: "Empty the event list in the Agents tab", shortcut: nil, icon: "trash", action: { [weak self] in self?.clearEventLog() }),
                PaletteItem(id: "checkpoints", title: "Checkpoints…", subtitle: "Roll the project's files back to before an agent's turn", shortcut: nil, icon: "clock.arrow.circlepath", action: { [weak self] in self?.openCheckpoints() }),
                PaletteItem(id: "checkpoint-now", title: "Save Checkpoint Now", subtitle: "Save a copy of the project's files as they are", shortcut: nil, icon: "camera", action: { [weak self] in self?.saveCheckpoint(at: self?.focusedSurface?.cwd ?? "", label: "saved by hand") }),
                PaletteItem(id: "run-setup", title: "Run Project Setup", subtitle: "Run the setup and run commands from this project's vmux.json in a new tab", shortcut: nil, icon: "shippingbox", action: { [weak self] in if let ws = self?.selectedWorkspace { self?.runWorkspaceSetup(in: ws) } }),
                PaletteItem(id: "send-review", title: "Send Review Comments to Agent", subtitle: "Send the comments left on diff lines as one message", shortcut: nil, icon: "text.bubble", action: { [weak self] in self?.sendReviewComments() }),
                PaletteItem(id: "send-ci", title: "Send Failing CI to Agent", subtitle: "Ask this workspace's agent to fix its failing pull request checks", shortcut: nil, icon: "xmark.seal", action: { [weak self] in if let ws = self?.selectedWorkspace { self?.sendCIFailureToAgent(in: ws) } }),
                PaletteItem(id: "search-panes", title: "Search All Panes…", subtitle: "Find text in the output of every terminal, in any window", shortcut: "⇧⌘F", icon: "text.magnifyingglass", action: { [weak self] in self?.openCommandPalette(mode: .searchPanes) }),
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

        let now = Date()
        let isRepeat = notifications.prefix(8).contains {
            $0.surfaceID == surfaceID && $0.title == title && $0.body == body
                && now.timeIntervalSince($0.timestamp) < 3
        }
        let effects = NotificationPolicy.effects(for: .init(
            source: source,
            isFocused: isFocusedNow,
            appIsActive: NSApp.isActive,
            agentIsReporting: surfaces[surfaceID]?.agentState != nil,
            isRepeat: isRepeat
        ))
        guard effects.record else { return }

        if let surf = surfaces[surfaceID] {
            surf.needsAttention = effects.markUnread
            surf.attentionReason = body.isEmpty ? title : body
        }

        let item = VmuxNotification(
            workspaceID: workspaceID,
            paneID: paneID,
            surfaceID: surfaceID,
            title: title,
            body: body,
            isRead: !effects.markUnread,
            source: source
        )
        notifications.insert(item, at: 0)
        if notifications.count > 100 {
            notifications.removeLast(notifications.count - 100)
        }
        // Lengths only: notification text can hold anything an agent or program printed.
        VmuxEventBus.shared.publish("notification.created", workspaceID: workspaceID, surfaceID: surfaceID, payload: [
            "source": source, "unread": effects.markUnread ? "true" : "false",
            "title_length": "\(title.count)", "body_length": "\(body.count)"
        ])

        if effects.requestAttention {
            NSApp.requestUserAttention(.informationalRequest)
        }
        if effects.banner {
            postSystemNotificationIfAvailable(title: title, body: body)
            runNotificationCommand(title: title, body: body, source: source)
        }
    }

    /// Runs the user's own notification command, if they set one, without waiting for it.
    private func runNotificationCommand(title: String, body: String, source: String) {
        let command = notificationCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else { return }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = ["-c", command]
        var env = ProcessInfo.processInfo.environment
        env["VMUX_NOTIFICATION_TITLE"] = title
        env["VMUX_NOTIFICATION_BODY"] = body
        env["VMUX_NOTIFICATION_SOURCE"] = source
        proc.environment = env
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try? proc.run()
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
        var parts: [String] = []
        if let label = agentStatusLabel(for: workspace) {
            parts.append(label)
        }
        if let progress = workspace.progress {
            let percent = "\(Int((min(max(progress, 0), 1) * 100).rounded()))%"
            parts.append(workspace.progressLabel.map { "\($0) \(percent)" } ?? percent)
        }
        for key in workspace.statusEntries.keys.sorted() {
            if let value = workspace.statusEntries[key], !value.isEmpty { parts.append(value) }
        }
        parts.append(primary.shortCWD)
        if let branch = primary.gitBranch {
            parts.append(branch + (primary.gitDirty ? "*" : ""))
        }
        let ports = listeningPorts(for: workspace)
        if !ports.isEmpty {
            parts.append(ports.prefix(2).map { ":\($0)" }.joined(separator: " "))
        }
        return parts.joined(separator: " · ")
    }

    /// Sidebar: what the workspace's agent last said, or an unread notification.
    func workspaceMessage(_ workspace: WorkspaceModel) -> String? {
        // The lead's own latest words come first: a subagent's, or an older notification,
        // would go stale as soon as the lead says something newer.
        let panes = workspace.paneIDs.flatMap { paneGroups[$0]?.surfaceIDs ?? [] }.compactMap { surfaces[$0] }
        let speaking = panes.filter { $0.agentState != nil && !($0.agentMessage ?? "").isEmpty }
        if let asking = speaking.first(where: { $0.agentState == .needsInput }) { return asking.agentMessage.map(AgentOverview.plainMessage) }
        if let lead = speaking.first(where: { $0.subagentOf == nil }) ?? speaking.first { return lead.agentMessage.map(AgentOverview.plainMessage) }
        if let unread = notifications.first(where: { $0.workspaceID == workspace.id && !$0.isRead }) {
            return unread.body.isEmpty ? unread.title : unread.body
        }
        return nil
    }

    /// Sidebar: progress and status entries set through the CLI, on one line.
    func workspaceStatusDetail(_ workspace: WorkspaceModel) -> String? {
        var parts: [String] = []
        if let progress = workspace.progress {
            let percent = "\(Int((min(max(progress, 0), 1) * 100).rounded()))%"
            parts.append(workspace.progressLabel.map { "\($0) \(percent)" } ?? percent)
        }
        for key in workspace.statusEntries.keys.sorted() {
            if let value = workspace.statusEntries[key], !value.isEmpty { parts.append(value) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Sidebar: the folder and branch.
    func workspaceLocation(_ workspace: WorkspaceModel) -> String {
        // A sub-workspace says who is in it.
        if workspace.parentWorkspaceID != nil {
            let names = workspace.paneIDs.compactMap { paneGroups[$0] }.compactMap { surfaces[$0.selectedSurfaceID]?.displayTitle }
            if !names.isEmpty { return names.joined(separator: " · ") }
        }
        guard let primary = primarySurface(for: workspace) else { return "~" }
        return primary.shortCWD + (primary.gitBranch.map { " · " + $0 + (primary.gitDirty ? "*" : "") } ?? "")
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
        return WorkspacePorts.worthShowing(Array(all))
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

    func focusNativeView(forSurfaceID surfaceID: UUID) {
        applyNativeFocusNow(forSurfaceID: surfaceID)
        for delay in [0.04, 0.12] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.focusedSurface?.id == surfaceID else { return }
                self.applyNativeFocusNow(forSurfaceID: surfaceID)
            }
        }
    }

    func createTerminalController(
        for surface: SurfaceModel,
        paneID: UUID,
        workspaceID: UUID,
        restoredScrollback: String? = nil
    ) {
        let controller = TerminalEngineFactory.make(terminalEngineKind, TerminalEngineRequest(
            surfaceID: surface.id,
            surfaceShortNumber: surface.shortNumber,
            paneID: paneID,
            workspaceID: workspaceID,
            initialCWD: surface.cwd,
            ghosttyConfig: ghosttyConfig,
            customCommand: surface.customCommand,
            restoredScrollback: restoredScrollback,
            extraEnvironment: WorkspacePorts.environment(
                forWorkspace: workspaces.first(where: { $0.id == workspaceID })?.shortNumber ?? max(nextWorkspaceNum - 1, 1),
                setPORT: VmuxConfigService.loadProjectConfig(in: surface.cwd)?.usePort == true
            ).merging(closeFinishedSubagents ? [:] : [AgentWrapper.keepSubagentsEnvVar: "1"]) { $1 }
        ))
        if fontSizeOffset != 0 { controller.setFontSize(ghosttyConfig.fontSize + fontSizeOffset) }
        controller.onTitleChange = { [weak self] title in
            // Agents redraw the title many times a second (a spinner in front); only a change
            // of the words is worth a redraw here.
            let cleaned = AgentOverview.title(fromTerminalTitle: title)
            if let surf = self?.surfaces[surface.id], surf.terminalTitle != cleaned { surf.terminalTitle = cleaned }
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
            self?.surfaces[surface.id]?.resetReportedState()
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

    func createBrowserController(for surface: SurfaceModel, paneID: UUID, workspaceID: UUID) {
        if let pending = nextBrowserProfile {
            surface.browserProfile = BrowserProfile.isDefault(pending) ? nil : pending
            nextBrowserProfile = nil
        }
        let controller = BrowserPaneController(
            surfaceID: surface.id, paneID: paneID, initialURL: surface.urlString, profile: surface.browserProfile
        )
        controller.onOpenInNewTab = { [weak self] url in
            guard let self else { return }
            // A page that opens a window gets a new tab beside it, in the same profile.
            let wsID = self.findWorkspaceID(forSurfaceID: surface.id) ?? workspaceID
            let targetPane = self.findPaneID(forSurfaceID: surface.id, in: wsID) ?? paneID
            self.nextBrowserProfile = surface.browserProfile
            _ = self.addSurface(in: wsID, paneID: targetPane, kind: .browser, url: url)
            self.nextBrowserProfile = nil
        }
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

    func findPaneID(forSurfaceID surfaceID: UUID, in workspaceID: UUID) -> UUID? {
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
        lastAppliedSequence.removeValue(forKey: surfaceID)
    }

    func findWorkspaceID(forSurfaceID surfaceID: UUID) -> UUID? {
        for ws in workspaces {
            for pid in ws.paneIDs {
                if paneGroups[pid]?.surfaceIDs.contains(surfaceID) == true {
                    return ws.id
                }
            }
        }
        return nil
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

    func showPortToast(workspaceID: UUID, port: Int) {
        // Not for the private ports agents open to talk to their helpers.
        guard !WorkspacePorts.worthShowing([port]).isEmpty else { return }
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

    // MARK: - Socket Server & Notifications

    func startSocketServer() {
        let server = VmuxSocketServer(socketPath: VmuxDefaults.socketPath, eventBus: .shared) { [weak self] request in
            guard let self else {
                return .failure(id: request.id, error: "App store deallocated")
            }
            return await self.handleIPCRequest(request)
        }
        self.socketServer = server
        do {
            try server.start()
            socketStatusText = VmuxDefaults.socketPath
            socketIsUp = true
        } catch {
            socketStatusText = "Socket error: \(error.localizedDescription)"
            socketIsUp = false
        }
    }

    func shutdown() {
        isTerminating = true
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

}
