import AppKit
import SwiftUI
import VmuxProtocol

/// Top-left titlebar controls: [sidebar.left] [bell] [+ v] [<-] [->]
struct TitlebarLeadingControlsView: View {
    @Bindable var store: AppStore
    @Environment(\.vmuxWindowID) private var windowID

    var body: some View {
        HStack(spacing: 4) {
            // 1. Toggle Sidebar (Cmd+B)
            Button {
                store.showSidebar.toggle()
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(VmuxTheme.iconPrimary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Toggle Sidebar (⌘B)")

            // 2. Notifications Bell (Shift+Cmd+I)
            Button {
                store.showNotificationsPopover.toggle()
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "bell")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(store.totalUnreadCount > 0 ? VmuxTheme.activeWorkspaceBlue : VmuxTheme.iconPrimary)
                        .frame(width: 24, height: 24)

                    if store.totalUnreadCount > 0 {
                        Circle()
                            .fill(VmuxTheme.activeWorkspaceBlue)
                            .frame(width: 7, height: 7)
                            .offset(x: -2, y: 3)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Notifications (⇧⌘I)")
            .popover(isPresented: store.windowBinding(\.showNotificationsPopover, in: windowID), arrowEdge: .bottom) {
                NotificationsPopoverView(store: store)
            }

            // 3. Split New Workspace [+ v] button
            HStack(spacing: 1) {
                Button {
                    _ = store.createWorkspace()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(VmuxTheme.iconPrimary)
                        .frame(width: 20, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("New Workspace (⌘N)")

                Menu {
                    Button("New Workspace") { _ = store.createWorkspace() }
                    Button("New Workspace in Folder…") { store.createWorkspaceChoosingFolder() }
                    Button("New Gemini (agy) Workspace") { store.createGeminiWorkspace() }
                    Button("Connect SSH / Mosh Workspace… (⇧⌘S)") { store.showSSHConnectSheet = true }
                    Divider()
                    Button("New Terminal Tab") { _ = store.addSurface(kind: .terminal) }
                    Button("New Immortal Terminal (local-tmux)") { _ = store.createLocalTmuxSurface() }
                    Button("New Gemini (agy) Tab (⇧⌘G)") { store.launchGeminiInCurrentPane() }
                    Button("New Browser Tab") { _ = store.addSurface(kind: .browser) }
                    Button("Open Browser in Split") { store.openBrowserInSplit() }
                    Divider()
                    Button("Pin Current Folder") { store.pinCurrentWorkspaceFolder() }
                    Button("Saved Snippets… (⇧⌘K)") {
                        store.snippetSearchQuery = ""
                        store.showSnippetsOverlay = true
                    }
                    Button("Command Palette…") { store.openCommandPalette(mode: .allCommands) }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(VmuxTheme.iconSecondary)
                        .frame(width: 12, height: 24)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }

            // 4. Focus History Back (<-)
            Button {
                store.navigateBack()
            } label: {
                Image(systemName: "arrow.left")
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(store.canNavigateBack ? VmuxTheme.iconPrimary : VmuxTheme.textMuted.opacity(0.65))
                    .frame(width: 22, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!store.canNavigateBack)
            .help("Back in Focus History")

            // 5. Focus History Forward (->)
            Button {
                store.navigateForward()
            } label: {
                Image(systemName: "arrow.right")
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(store.canNavigateForward ? VmuxTheme.iconPrimary : VmuxTheme.textMuted.opacity(0.65))
                    .frame(width: 22, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!store.canNavigateForward)
            .help("Forward in Focus History")
        }
    }
}

struct SidebarView: View {
    @Bindable var store: AppStore
    @Environment(\.vmuxWindowID) private var windowID

    var body: some View {
        VStack(spacing: 0) {
            // Unified top toolbar aligned with macOS traffic lights
            ZStack(alignment: .leading) {
                WindowDragStripView()

                HStack(spacing: 0) {
                    // Reserve space for native macOS traffic lights when windowed
                    Color.clear
                        .frame(width: store.isFullScreen(in: windowID) ? 10 : 76, height: VmuxTheme.titlebarHeight)
                        .allowsHitTesting(false)

                    TitlebarLeadingControlsView(store: store)
                    Spacer(minLength: 0)
                }
            }
            .frame(height: VmuxTheme.titlebarHeight)

            // Pinned Project Folders + Vertical Workspace Tabs
            ScrollView {
                LazyVStack(spacing: 4) {
                    if !store.pinnedFolders.isEmpty {
                        HStack {
                            Text("PINNED")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(VmuxTheme.textMuted)
                            Spacer()
                            Button {
                                store.pinFolderViaPicker()
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(VmuxTheme.textMuted)
                            }
                            .buttonStyle(.plain)
                            .help("Pin Folder")
                        }
                        .padding(.horizontal, 6)
                        .padding(.top, 2)
                        .padding(.bottom, 2)

                        ForEach(store.pinnedFolders) { folder in
                            Button {
                                store.openPinnedFolder(folder)
                            } label: {
                                HStack(spacing: 6) {
                                    NativeFolderIconView(path: folder.path)
                                        .scaleEffect(0.85)
                                    Text(folder.name)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(VmuxTheme.textPrimary)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text(folder.shortPath)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(VmuxTheme.textMuted)
                                        .lineLimit(1)
                                        .truncationMode(.head)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: 6).fill(VmuxTheme.rowHoverBg))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Open Workspace") { store.openPinnedFolder(folder) }
                                Button("Open with Gemini (agy)") { store.createGeminiWorkspace(cwd: folder.path) }
                                Divider()
                                Button("Unpin Folder", role: .destructive) { store.unpinFolder(folder.id) }
                            }
                        }

                        Rectangle()
                            .fill(VmuxTheme.divider)
                            .frame(height: 1)
                            .padding(.vertical, 4)
                    }

                    // This window's workspaces, numbered as its ⌘1…⌘8 shortcuts count them.
                    let windowWorkspaces = store.workspaces(in: windowID)
                    let selectedID = store.selectedWorkspace(in: windowID)?.id
                    let ungrouped = windowWorkspaces.filter { ($0.groupName?.isEmpty ?? true) }
                    ForEach(ungrouped) { workspace in
                        let idx = windowWorkspaces.firstIndex(where: { $0.id == workspace.id }) ?? 0
                        SidebarWorkspaceRow(
                            store: store,
                            workspace: workspace,
                            index: idx,
                            isSelected: selectedID == workspace.id
                        )
                        .padding(.leading, workspace.parentWorkspaceID != nil ? 14 : 0)
                    }

                    let groupNames: [String] = {
                        var seen: Set<String> = []
                        var ordered: [String] = []
                        for ws in windowWorkspaces {
                            if let g = ws.groupName, !g.isEmpty, !seen.contains(g) {
                                seen.insert(g)
                                ordered.append(g)
                            }
                        }
                        return ordered
                    }()

                    ForEach(groupNames, id: \.self) { groupName in
                        let isCollapsed = store.collapsedGroups.contains(groupName)
                        let members = windowWorkspaces.filter { $0.groupName == groupName }
                        Button {
                            withAnimation(.easeOut(duration: 0.15)) { store.toggleGroupCollapsed(groupName) }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(VmuxTheme.textMuted)
                                Text(groupName.uppercased())
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(VmuxTheme.textMuted)
                                Spacer()
                                Text("\(members.count)")
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(VmuxTheme.textMuted)
                            }
                            .padding(.horizontal, 6)
                            .padding(.top, 8)
                            .padding(.bottom, 2)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if !isCollapsed {
                            ForEach(members) { workspace in
                                let idx = windowWorkspaces.firstIndex(where: { $0.id == workspace.id }) ?? 0
                                SidebarWorkspaceRow(
                                    store: store,
                                    workspace: workspace,
                                    index: idx,
                                    isSelected: selectedID == workspace.id
                                )
                                .padding(.leading, workspace.parentWorkspaceID != nil ? 14 : 0)
                            }
                        }
                    }

                    // While a tab is being dragged: dropping it here gives it a workspace of its own.
                    if let drag = store.activeTabDrag, store.windowID(of: drag.sourceWorkspaceID) == windowID,
                       store.tabCount(in: drag.sourceWorkspaceID) > 1 {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.rectangle.on.rectangle")
                            Text("Drop here for a new workspace")
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(drag.targetNewWorkspace ? VmuxTheme.activeWorkspaceBlue : VmuxTheme.textMuted)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 7)
                                .strokeBorder(drag.targetNewWorkspace ? VmuxTheme.activeWorkspaceBlue : VmuxTheme.divider,
                                              style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                                .background(RoundedRectangle(cornerRadius: 7).fill(drag.targetNewWorkspace ? VmuxTheme.activeWorkspaceBlue.opacity(0.12) : .clear))
                        )
                        .padding(.top, 6)
                        .allowsHitTesting(false)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 4)
                .padding(.bottom, 8)
            }

            Spacer(minLength: 0)

            // Live Token & Context Meter Bar
            tokenUsageBar

            Rectangle()
                .fill(VmuxTheme.divider)
                .frame(height: 1)

            // 1-Click App Launcher Dock
            SidebarAppDockView(store: store)

            Rectangle()
                .fill(VmuxTheme.divider)
                .frame(height: 1)

            // Footer: [Account] [?] [Cloud] [vmux]  ...  [Timer] [CPU%]
            sidebarFooter
        }
        .background(VmuxTheme.sidebarBg)
    }

    private var tokenUsageBar: some View {
        let displayTokens = max(store.dailyTokensTotal, store.sessionTotalTokens)
        let activeCtx = store.focusedSurface?.contextPercent ?? store.tokenSummary.latestActiveContextPercent
        let activeModel = store.focusedSurface?.detectedModel ?? store.tokenSummary.latestActiveModel

        return Button {
            store.showTokenPopover.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(VmuxTheme.activeWorkspaceBlue)

                Text("\(store.formattedTokenCount(displayTokens)) tok")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(VmuxTheme.textPrimary)

                if let activeCtx, activeCtx > 0 {
                    Text(String(format: "· %.1f%% ctx", activeCtx))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(activeCtx >= 80 ? VmuxTheme.amber : VmuxTheme.textSecondary)
                } else if let activeModel {
                    Text("· \(activeModel)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(VmuxTheme.textMuted)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8.5))
                    .foregroundStyle(VmuxTheme.textMuted)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Token Usage & Agent CLI Settings")
        .popover(isPresented: store.windowBinding(\.showTokenPopover, in: windowID), arrowEdge: .top) {
            TokenUsagePopoverView(store: store)
        }
    }

    private var sidebarFooter: some View {
        HStack(spacing: 4) {
            HStack(spacing: 2) {
                // 1. Account
                Button {
                    store.showAccountPopover.toggle()
                } label: {
                    Image(systemName: "person.crop.circle")
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundStyle(VmuxTheme.iconSecondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Account")
                .popover(isPresented: store.windowBinding(\.showAccountPopover, in: windowID), arrowEdge: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(NSFullUserName().isEmpty ? NSUserName() : NSFullUserName())
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(VmuxTheme.textPrimary)
                        Text("@\(NSUserName()) · Local Mode")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(VmuxTheme.textSecondary)
                        Divider().background(VmuxTheme.divider)
                        Text("Ghostty config: ~/.config/ghostty/config")
                            .font(.system(size: 10.5))
                            .foregroundStyle(VmuxTheme.textMuted)
                    }
                    .padding(12)
                    .frame(width: 240)
                    .background(VmuxTheme.sidebarBg)
                }

                // 2. Help Menu (?)
                Menu {
                    Button("Keyboard Shortcuts…") { store.showShortcutsSheet = true }
                    Button("Command Palette… (⇧⌘P)") { store.openCommandPalette(mode: .allCommands) }
                    Button("Saved Snippets… (⇧⌘K)") {
                        store.snippetSearchQuery = ""
                        store.showSnippetsOverlay = true
                    }
                    Divider()
                    Button("vmux Docs") {
                        if let url = URL(string: "https://github.com/prath007-sec/vmux#readme") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    Button("GitHub Repository") {
                        if let url = URL(string: "https://github.com/prath007-sec/vmux") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                } label: {
                    Image(systemName: "questionmark.circle")
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundStyle(VmuxTheme.iconSecondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Help & Shortcuts")

                // 3. Cloud / Socket Status
                Button {
                    store.showCloudPopover.toggle()
                } label: {
                    Image(systemName: "cloud")
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundStyle(VmuxTheme.iconSecondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("IPC Socket & SSH Workspaces")
                .popover(isPresented: store.windowBinding(\.showCloudPopover, in: windowID), arrowEdge: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Circle().fill(store.socketIsUp ? VmuxTheme.green : VmuxTheme.red).frame(width: 7, height: 7)
                            Text(store.socketIsUp ? "Unix Socket Active" : "Unix Socket Unavailable")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(VmuxTheme.textPrimary)
                        }
                        Text(store.socketStatusText)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(VmuxTheme.textSecondary)
                        Divider().background(VmuxTheme.divider)
                        Text("Tip: Run `vmux list-workspaces` or `vmux ssh user@host` from any terminal.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(VmuxTheme.textMuted)
                    }
                    .padding(12)
                    .frame(width: 270)
                    .background(VmuxTheme.sidebarBg)
                }
            }

            // 4. "vmux" pill badge
            if !store.isUpgradeDismissed {
                HStack(spacing: 4) {
                    Button {
                        store.openCommandPalette(mode: .allCommands)
                    } label: {
                        Text("vmux")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(VmuxTheme.textPrimary)
                    }
                    .buttonStyle(.plain)

                    if store.isHoveringUpgrade {
                        Button {
                            store.isUpgradeDismissed = true
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(VmuxTheme.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .help("Hide badge")
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(VmuxTheme.footerPillBg))
                .overlay(Capsule().stroke(VmuxTheme.footerPillBorder, lineWidth: 1))
                .onHover { hovering in
                    store.isHoveringUpgrade = hovering
                }
            }

            Button {
                store.showSettingsSheet = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 12.5))
                    .foregroundStyle(VmuxTheme.iconSecondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Settings (⌘,)")

            Spacer(minLength: 2)

            // 5. Focus Timer + Compact CPU Readout
            HStack(spacing: 6) {
                Button {
                    store.showFocusTimerPopover.toggle()
                } label: {
                    if let timerStr = store.formattedFocusTimer {
                        HStack(spacing: 3) {
                            Image(systemName: store.focusTimerRunning ? "timer" : "pause.circle")
                                .font(.system(size: 10))
                            Text(timerStr)
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        }
                        .foregroundStyle(store.focusTimerRunning ? VmuxTheme.activeWorkspaceBlue : VmuxTheme.amber)
                    } else {
                        Image(systemName: "timer")
                            .font(.system(size: 12))
                            .foregroundStyle(VmuxTheme.iconSecondary)
                    }
                }
                .buttonStyle(.plain)
                .help("Focus Timer")
                .popover(isPresented: store.windowBinding(\.showFocusTimerPopover, in: windowID), arrowEdge: .top) {
                    FocusTimerPopoverView(store: store)
                }

                Text("\(store.systemResources.cpuPercent)%")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(VmuxTheme.textMuted)
                    .help(String(format: "CPU %d%% · RAM %.1f/%.0f GB", store.systemResources.cpuPercent, store.systemResources.memoryUsedGB, store.systemResources.memoryTotalGB))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
    }
}

private struct SidebarWorkspaceRow: View {
    @Bindable var store: AppStore
    let workspace: WorkspaceModel
    let index: Int
    let isSelected: Bool

    private var isHovering: Bool {
        store.hoveredWorkspaceID == workspace.id
    }

    private var isRenaming: Bool {
        store.renamingWorkspaceID == workspace.id
    }

    private var isDropTarget: Bool {
        store.activeTabDrag?.targetWorkspaceID == workspace.id
    }

    var body: some View {
        let title = store.workspaceDisplayTitle(workspace)
        let message = store.workspaceMessage(workspace)
        let agent = store.agentState(for: workspace)
        let statusDetail = store.workspaceStatusDetail(workspace)
        let location = store.workspaceLocation(workspace)
        let unread = store.unreadCount(for: workspace)
        let attention = store.workspaceNeedsAttention(workspace)
        let ports = store.listeningPorts(for: workspace)

        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if workspace.parentWorkspaceID != nil {
                    Image(systemName: "arrow.turn.down.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.8) : VmuxTheme.textMuted)
                        .accessibilityLabel("Sub-workspace")
                }
                if workspace.isMarkedDone {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(isSelected ? .white : VmuxTheme.green)
                }

                if isRenaming {
                    TextField("Workspace name", text: $store.renameWorkspaceDraft, onCommit: {
                        store.commitWorkspaceRename(workspace.id)
                    })
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                } else {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(
                            isSelected
                                ? Color.white
                                : (workspace.isMarkedDone ? VmuxTheme.textMuted : VmuxTheme.textPrimary)
                        )
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if let sshHost = workspace.sshHost, !sshHost.isEmpty {
                    Text((workspace.sshTransport ?? "ssh").uppercased())
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(isSelected ? .white : VmuxTheme.link)
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1)
                        .background(
                            RoundedRectangle(cornerRadius: 3.5)
                                .fill(isSelected ? Color.white.opacity(0.18) : VmuxTheme.link.opacity(0.18))
                        )
                }

                if unread > 0 && !isSelected {
                    Text("\(unread)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1)
                        .background(VmuxTheme.activeWorkspaceBlue)
                        .clipShape(Capsule())
                } else if isHovering && store.workspaces.count > 1 {
                    Button {
                        store.closeWorkspace(workspace.id)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(isSelected ? Color.white.opacity(0.85) : VmuxTheme.textSecondary)
                            .frame(width: 16, height: 16)
                    }
                    .buttonStyle(.plain)
                }
            }

            // What the agent last said, in full enough to act on without opening the workspace.
            if let message, !message.isEmpty {
                Text(verbatim: message)
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(
                        isSelected
                            ? Color.white.opacity(0.9)
                            : (attention ? VmuxTheme.activeWorkspaceBlue : VmuxTheme.textSecondary)
                    )
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if agent != nil || statusDetail != nil {
                HStack(spacing: 5) {
                    if let agent {
                        AgentStateDot(state: agent, onAccent: isSelected)
                        Text(AgentOverview.label(agent))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(isSelected ? Color.white : VmuxTheme.textSecondary)
                    }
                    if let statusDetail {
                        Text(verbatim: agent == nil ? statusDetail : "· " + statusDetail)
                            .font(.system(size: 11.5))
                            .foregroundStyle(isSelected ? Color.white.opacity(0.82) : VmuxTheme.textSecondary)
                            .lineLimit(1)
                    }
                }
            }

            // Which tabs the workspace holds, when there is more than one.
            let tabTitles = store.workspaceTabTitles(workspace)
            if tabTitles.count > 1 {
                HStack(spacing: 5) {
                    Image(systemName: "rectangle.stack")
                        .font(.system(size: 9.5, weight: .medium))
                    Text(verbatim: "\(tabTitles.count) tabs · " + tabTitles.joined(separator: " · "))
                        .font(.system(size: 11))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .foregroundStyle(isSelected ? Color.white.opacity(0.8) : VmuxTheme.textSecondary)
                .help(tabTitles.joined(separator: "\n"))
            }

            HStack(spacing: 6) {
                Text(verbatim: location)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(isSelected ? Color.white.opacity(0.75) : VmuxTheme.textMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 0)

                if !workspace.todos.isEmpty {
                    let doneCount = workspace.todos.filter(\.isDone).count
                    Text("✓ \(doneCount)/\(workspace.todos.count)")
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.9) : VmuxTheme.textMuted)
                }

                if let pr = store.primarySurface(for: workspace)?.prInfo {
                    let prBadgeColor: Color = {
                        switch pr.ciStatus {
                        case .passing: return VmuxTheme.green
                        case .failing: return VmuxTheme.red
                        case .pending: return VmuxTheme.amber
                        case .none: return VmuxTheme.link
                        }
                    }()
                    Text("#\(pr.number)")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(isSelected ? .white : prBadgeColor)
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1)
                        .background(
                            RoundedRectangle(cornerRadius: 3.5)
                                .fill(isSelected ? Color.white.opacity(0.18) : prBadgeColor.opacity(0.16))
                        )
                }

                if !ports.isEmpty {
                    ForEach(ports.prefix(2), id: \.self) { port in
                        Button {
                            store.selectWorkspace(workspace.id)
                            store.openBrowserInSplit(url: "http://localhost:\(port)")
                        } label: {
                            // verbatim: a port is not a quantity, so no thousands separator.
                            Text(verbatim: ":\(port)")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(isSelected ? Color.white : VmuxTheme.green)
                                .padding(.horizontal, 4.5)
                                .padding(.vertical, 1)
                                .background(
                                    RoundedRectangle(cornerRadius: 3.5)
                                        .fill(isSelected ? Color.white.opacity(0.18) : VmuxTheme.green.opacity(0.14))
                                )
                        }
                        .buttonStyle(.plain)
                        .help("Open http://localhost:\(port) in browser split")
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background {
            GeometryReader { geo in
                let frame = geo.frame(in: .named("vmuxWindow"))
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        isDropTarget
                            ? VmuxTheme.activeWorkspaceBlue.opacity(0.24)
                            : (isSelected
                                ? VmuxTheme.activeWorkspaceBlue
                                : (isHovering ? VmuxTheme.rowHoverBg : Color.clear))
                    )
                    .onAppear { store.reportWorkspaceRowFrame(frame, for: workspace.id) }
                    .onChange(of: frame) { _, newFrame in store.reportWorkspaceRowFrame(newFrame, for: workspace.id) }
                    .onDisappear { store.clearWorkspaceRowFrame(for: workspace.id) }
            }
        }
        .overlay(alignment: .bottom) {
            if let progress = workspace.progress {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(isSelected ? Color.white.opacity(0.25) : VmuxTheme.ink.opacity(0.10))
                        Capsule()
                            .fill(isSelected ? Color.white.opacity(0.9) : VmuxTheme.activeWorkspaceBlue)
                            .frame(width: geo.size.width * min(max(progress, 0), 1))
                    }
                }
                .frame(height: 2)
                .padding(.horizontal, 8)
                .padding(.bottom, 2)
                .animation(.easeOut(duration: 0.25), value: progress)
                .accessibilityLabel("Progress \(Int((min(max(progress, 0), 1) * 100).rounded())) percent")
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(
                    isDropTarget
                        ? Color(hex: "#3CA0FF")
                        : (!isSelected && store.agentState(for: workspace) == .needsInput
                            ? VmuxTheme.amber
                            : ((!isSelected && attention) ? VmuxTheme.attentionRing : Color.clear)),
                    lineWidth: isDropTarget ? 2 : 1.5
                )
        )
        .overlay(alignment: .top) {
            if store.workspaceDropTargetID == workspace.id {
                Capsule().fill(VmuxTheme.activeWorkspaceBlue).frame(height: 2).offset(y: -2)
            }
        }
        .draggable(workspace.id.uuidString)
        .dropDestination(for: String.self) { items, _ in
            guard let dragged = items.first.flatMap(UUID.init(uuidString:)) else { return false }
            return store.dropWorkspace(dragged, onto: workspace.id)
        } isTargeted: { targeted in
            if targeted {
                store.workspaceDropTargetID = workspace.id
            } else if store.workspaceDropTargetID == workspace.id {
                store.workspaceDropTargetID = nil
            }
        }
        .animation(.easeOut(duration: 0.12), value: isSelected)
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .shadow(
            color: isDropTarget ? VmuxTheme.activeWorkspaceBlue.opacity(0.85) : .clear,
            radius: isDropTarget ? 8 : 0
        )
        .contentShape(Rectangle())
        .onTapGesture {
            store.selectWorkspace(workspace.id)
        }
        .onHover { hovering in
            if hovering {
                store.hoveredWorkspaceID = workspace.id
            } else if store.hoveredWorkspaceID == workspace.id {
                store.hoveredWorkspaceID = nil
            }
        }
        .contextMenu {
            Button("Rename Workspace (⇧⌘R)") {
                store.renamingWorkspaceID = workspace.id
                store.renameWorkspaceDraft = store.workspaceDisplayTitle(workspace)
            }
            Button("Fork Workspace") {
                _ = store.forkWorkspace(workspace.id, useGitWorktree: false)
            }
            Button("Fork Workspace (New Git Worktree)") {
                _ = store.forkWorkspace(workspace.id, useGitWorktree: true)
            }
            Button("Workspace Notes & Todos (⌥⌘E)") {
                store.selectWorkspace(workspace.id)
                store.rightSidebarTab = .notes
                store.showRightSidebar = true
            }
            Menu("Workspace Group") {
                ForEach(store.workspaceGroupChoices, id: \.self) { name in
                    Button(name) { store.setWorkspaceGroup(workspace.id, name: name) }
                }
                Divider()
                Button("New Group…") { store.promptForWorkspaceGroup(workspace.id) }
                if workspace.groupName != nil {
                    Divider()
                    Button("Clear Group") { store.setWorkspaceGroup(workspace.id, name: nil) }
                }
            }
            if store.primarySurface(for: workspace)?.prInfo?.ciStatus == .failing {
                Button("Send Failing CI to Agent") { store.sendCIFailureToAgent(in: workspace) }
            }
            Button(workspace.isMarkedDone ? "Unmark Done (⌘;)" : "Mark as Done (⌘;)") {
                workspace.isMarkedDone.toggle()
            }
            Divider()
            Button("New Terminal Tab (⌘T)") {
                store.selectWorkspace(workspace.id)
                _ = store.addSurface(in: workspace.id, kind: .terminal)
            }
            Button("Launch Gemini (agy) Tab (⇧⌘G)") {
                store.selectWorkspace(workspace.id)
                store.launchGeminiInCurrentPane()
            }
            Button("Pin Folder to Sidebar") {
                if let cwd = store.primarySurface(for: workspace)?.cwd {
                    store.pinFolder(path: cwd)
                }
            }
            Button("Split Right (⌘D)") {
                store.selectWorkspace(workspace.id)
                _ = store.splitFocusedPane(direction: .horizontal)
            }
            Button("Split Down (⇧⌘D)") {
                store.selectWorkspace(workspace.id)
                _ = store.splitFocusedPane(direction: .vertical)
            }
            Button("Open Browser Split (⇧⌘L)") {
                store.selectWorkspace(workspace.id)
                store.openBrowserInSplit()
            }
            Divider()
            Button("Close Workspace (⇧⌘W)", role: .destructive) {
                store.closeWorkspace(workspace.id)
            }
        }
    }
}

struct NotificationsPopoverView: View {
    let store: AppStore

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Notifications")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(VmuxTheme.textPrimary)
                Spacer()
                if !store.notifications.isEmpty {
                    Button("Clear All") {
                        store.clearAllNotifications()
                    }
                    .font(.system(size: 11))
                    .buttonStyle(.plain)
                    .foregroundStyle(VmuxTheme.activeWorkspaceBlue)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider().background(VmuxTheme.divider)

            if store.notifications.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "bell.slash")
                        .font(.system(size: 20))
                        .foregroundStyle(VmuxTheme.textMuted)
                    Text("No unread notifications")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(VmuxTheme.textSecondary)
                    Text("Coding agent bells & OSC alerts appear here.\nPress ⇧⌘U anytime to jump to the latest unread.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(VmuxTheme.textMuted)
                        .multilineTextAlignment(.center)
                }
                .padding(24)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(store.notifications) { item in
                            Button {
                                store.jumpToNotification(item)
                            } label: {
                                HStack(alignment: .top, spacing: 8) {
                                    Circle()
                                        .fill(item.isRead ? VmuxTheme.textMuted.opacity(0.35) : VmuxTheme.activeWorkspaceBlue)
                                        .frame(width: 7, height: 7)
                                        .padding(.top, 4)

                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack {
                                            Text(item.title)
                                                .font(.system(size: 12, weight: .medium))
                                                .foregroundStyle(VmuxTheme.textPrimary)
                                            Spacer()
                                            Text(item.timestamp, style: .time)
                                                .font(.system(size: 10, design: .monospaced))
                                                .foregroundStyle(VmuxTheme.textMuted)
                                        }
                                        Text(item.body)
                                            .font(.system(size: 11))
                                            .foregroundStyle(VmuxTheme.textSecondary)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                    }
                                }
                                .padding(8)
                                .background(RoundedRectangle(cornerRadius: 6).fill(VmuxTheme.rowHoverBg))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(8)
                }
                .frame(maxHeight: 340)
            }
        }
        .frame(width: 320)
        .background(VmuxTheme.sidebarBg)
    }
}

private struct SidebarAppDockView: View {
    @Bindable var store: AppStore

    var body: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(store.dockApps) { app in
                        let isRunning = store.isDockAppRunning(app)
                        Button {
                            store.launchOrActivateApp(app)
                        } label: {
                            VStack(spacing: 2) {
                                NativeAppIconView(appPath: app.appPath)
                                    .frame(width: 20, height: 20)
                                    .frame(width: 28, height: 26)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(isRunning ? VmuxTheme.ink.opacity(0.08) : Color.clear)
                                    )

                                Circle()
                                    .fill(isRunning ? VmuxTheme.green : Color.clear)
                                    .frame(width: 3.5, height: 3.5)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Open \(app.name)")
                        .contextMenu {
                            Button("Open \(app.name)") {
                                store.launchOrActivateApp(app)
                            }
                            Button("Reveal in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.appPath)])
                            }
                            Divider()
                            Button("Remove from Sidebar", role: .destructive) {
                                store.removeDockApp(app.id)
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            Button {
                store.addDockAppViaPicker()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(VmuxTheme.iconSecondary)
                    .frame(width: 24, height: 24)
                    .background(RoundedRectangle(cornerRadius: 6).fill(VmuxTheme.rowHoverBg))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Add Application to Sidebar Launcher")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
    }
}

private struct NativeAppIconView: View {
    let appPath: String

    var body: some View {
        let icon: NSImage = {
            let img = NSWorkspace.shared.icon(forFile: appPath)
            img.size = NSSize(width: 24, height: 24)
            return img
        }()

        Image(nsImage: icon)
            .resizable()
            .interpolation(.high)
    }
}

private struct TokenUsagePopoverView: View {
    @Bindable var store: AppStore

    var body: some View {
        let activeCtx = store.focusedSurface?.contextPercent ?? store.tokenSummary.latestActiveContextPercent
        let activeModel = store.focusedSurface?.detectedModel ?? store.tokenSummary.latestActiveModel

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12))
                        .foregroundStyle(VmuxTheme.activeWorkspaceBlue)
                    Text("Token & Agent Usage")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(VmuxTheme.textPrimary)
                }
                Spacer()
                Button("Reset Today") {
                    store.resetDailyTokens()
                }
                .font(.system(size: 11))
                .buttonStyle(.plain)
                .foregroundStyle(VmuxTheme.activeWorkspaceBlue)
            }

            Rectangle().fill(VmuxTheme.divider).frame(height: 1)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Today's Total")
                        .font(.system(size: 10.5))
                        .foregroundStyle(VmuxTheme.textMuted)
                    Text("\(store.formattedTokenCount(max(store.dailyTokensTotal, store.sessionTotalTokens))) tokens")
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        .foregroundStyle(VmuxTheme.textPrimary)
                }
                Spacer()
                if let ctx = activeCtx, ctx > 0 {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Active Context")
                            .font(.system(size: 10.5))
                            .foregroundStyle(VmuxTheme.textMuted)
                        Text(String(format: "%.1f%%", ctx))
                            .font(.system(size: 14, weight: .semibold, design: .monospaced))
                            .foregroundStyle(ctx >= 80 ? VmuxTheme.amber : VmuxTheme.green)
                    }
                }
            }

            // 3-column exact API breakdown: Input / Cached / Output
            HStack(spacing: 8) {
                tokenStatBox(label: "Input", value: store.formattedTokenCount(store.tokenSummary.todayInputTokens))
                tokenStatBox(label: "Cached", value: store.formattedTokenCount(store.tokenSummary.todayCachedTokens))
                tokenStatBox(label: "Output", value: store.formattedTokenCount(store.tokenSummary.todayOutputTokens))
            }

            if !store.tokenSummary.byProvider.isEmpty {
                HStack(spacing: 6) {
                    ForEach(store.tokenSummary.byProvider.sorted(by: { $0.value > $1.value }), id: \.key) { provider, tok in
                        HStack(spacing: 4) {
                            Text(provider)
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(VmuxTheme.activeWorkspaceBlue)
                            Text(store.formattedTokenCount(tok))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(VmuxTheme.textSecondary)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(RoundedRectangle(cornerRadius: 4).fill(VmuxTheme.rowHoverBg))
                    }
                    Spacer(minLength: 0)
                }
            }

            if let model = activeModel {
                Text("Model: \(model)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(VmuxTheme.textSecondary)
            }

            Rectangle().fill(VmuxTheme.divider).frame(height: 1)

            Text("Workspaces")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(VmuxTheme.textMuted)

            VStack(spacing: 4) {
                ForEach(store.workspaces) { ws in
                    let tok = store.workspaceTokens(ws)
                    HStack {
                        Text(store.workspaceDisplayTitle(ws))
                            .font(.system(size: 11.5))
                            .foregroundStyle(VmuxTheme.textPrimary)
                            .lineLimit(1)
                        Spacer()
                        Text("\(store.formattedTokenCount(tok)) tok")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(tok > 0 ? VmuxTheme.activeWorkspaceBlue : VmuxTheme.textMuted)
                    }
                }
            }

            Rectangle().fill(VmuxTheme.divider).frame(height: 1)

            VStack(alignment: .leading, spacing: 4) {
                Text("Agent CLI Command (⇧⌘G)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(VmuxTheme.textMuted)
                TextField("agy", text: $store.agentCommand, onCommit: {
                    store.savePersistedState()
                })
                .textFieldStyle(.plain)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(VmuxTheme.textPrimary)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 5).fill(VmuxTheme.canvasBg))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(VmuxTheme.divider, lineWidth: 1))
            }
        }
        .padding(12)
        .frame(width: 295)
        .background(VmuxTheme.sidebarBg)
    }

    private func tokenStatBox(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 9.5))
                .foregroundStyle(VmuxTheme.textMuted)
            Text(value)
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .foregroundStyle(VmuxTheme.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 5).fill(VmuxTheme.rowHoverBg))
    }
}

private struct FocusTimerPopoverView: View {
    @Bindable var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Focus Timer & System")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(VmuxTheme.textPrimary)
                Spacer()
                Text(String(format: "RAM %.1f/%.0f GB", store.systemResources.memoryUsedGB, store.systemResources.memoryTotalGB))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(VmuxTheme.textMuted)
            }

            Rectangle().fill(VmuxTheme.divider).frame(height: 1)

            if let timerStr = store.formattedFocusTimer {
                HStack {
                    Text(timerStr)
                        .font(.system(size: 20, weight: .semibold, design: .monospaced))
                        .foregroundStyle(VmuxTheme.textPrimary)
                    Spacer()
                    Button(store.focusTimerRunning ? "Pause" : "Resume") {
                        store.togglePauseFocusTimer()
                    }
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 5).fill(VmuxTheme.footerPillBg))
                    .buttonStyle(.plain)

                    Button("Stop") {
                        store.stopFocusTimer()
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(VmuxTheme.red)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 5).fill(VmuxTheme.footerPillBg))
                    .buttonStyle(.plain)
                }
            } else {
                Text("Start a focus block (notifies you when done):")
                    .font(.system(size: 11))
                    .foregroundStyle(VmuxTheme.textSecondary)
            }

            HStack(spacing: 6) {
                ForEach([15, 25, 50], id: \.self) { mins in
                    Button("\(mins)m") {
                        store.startFocusTimer(minutes: mins)
                    }
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(VmuxTheme.textPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 5).fill(VmuxTheme.footerPillBg))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(VmuxTheme.footerPillBorder, lineWidth: 1))
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .frame(width: 250)
        .background(VmuxTheme.sidebarBg)
    }
}

/// The small status light for an agent. Amber and pulsing when it is waiting on the user.
struct AgentStateDot: View {
    let state: AgentState
    var onAccent: Bool = false

    private var color: Color {
        switch state {
        case .needsInput: return VmuxTheme.amber
        case .working: return onAccent ? .white : VmuxTheme.green
        case .idle: return onAccent ? Color.white.opacity(0.6) : VmuxTheme.textSecondary.opacity(0.6)
        }
    }

    var body: some View {
        Group {
            if state == .needsInput {
                TimelineView(.periodic(from: .now, by: 0.9)) { context in
                    let dim = Int(context.date.timeIntervalSinceReferenceDate / 0.9) % 2 == 0
                    Circle().fill(color).opacity(dim ? 0.45 : 1)
                        .animation(.easeInOut(duration: 0.9), value: dim)
                }
            } else {
                Circle().fill(color)
            }
        }
        .frame(width: 7, height: 7)
        .help("Agent: \(AgentOverview.label(state).lowercased())")
        .accessibilityLabel("Agent \(AgentOverview.label(state).lowercased())")
    }
}
