import AppKit
import SwiftUI

struct MainWindowView: View {
    @Bindable var store: AppStore
    /// The window this view fills; it shows that window's workspaces only.
    let windowID: UUID

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                if store.showSidebar {
                    SidebarView(store: store)
                        .frame(width: store.sidebarWidth)

                    SidebarResizeDivider(
                        width: $store.sidebarWidth,
                        minWidth: VmuxTheme.minSidebarWidth,
                        maxWidth: VmuxTheme.maxSidebarWidth,
                        deltaSign: 1
                    )
                }

                // Center Main Column: Unified Titlebar ([folder] ~) + Workspace Canvas
                VStack(spacing: 0) {
                    mainTitlebar

                    Rectangle()
                        .fill(VmuxTheme.divider)
                        .frame(height: 1)

                    workspacesStage
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                if store.showRightSidebar {
                    SidebarResizeDivider(
                        width: $store.rightSidebarWidth,
                        minWidth: 260,
                        maxWidth: 540,
                        deltaSign: -1
                    )

                    RightSidebarView(store: store)
                        .frame(width: store.rightSidebarWidth)
                }
            }

            // Overlays and sheets belong to the window with keyboard focus.
            if store.isActiveWindow(windowID) && store.showCommandPalette {
                CommandPaletteOverlayView(store: store)
            }

            if store.isActiveWindow(windowID) && store.showSnippetsOverlay {
                SnippetsOverlayView(store: store)
            }

            if store.isActiveWindow(windowID), let toast = store.activePortToast {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        HStack(spacing: 10) {
                            Circle()
                                .fill(VmuxTheme.green)
                                .frame(width: 7, height: 7)

                            Text(verbatim: "localhost:\(toast.port) listening")
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                .foregroundStyle(VmuxTheme.textPrimary)

                            Button("Preview") {
                                store.previewPortToast(toast)
                            }
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 5).fill(VmuxTheme.activeWorkspaceBlue))
                            .buttonStyle(.plain)

                            Button {
                                store.dismissPortToast()
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(VmuxTheme.textMuted)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(VmuxTheme.panelBg))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(VmuxTheme.activeWorkspaceBlue.opacity(0.45), lineWidth: 1))
                        .shadow(color: .black.opacity(0.45), radius: 12, y: 4)
                    }
                    .padding(.trailing, 16)
                    .padding(.bottom, 16)
                }
            }

            if let drag = store.activeTabDrag, store.windowID(of: drag.sourceWorkspaceID) == windowID {
                FloatingDraggedTabOverlay(store: store, drag: drag)
                    .allowsHitTesting(false)
            }
        }
        .coordinateSpace(name: "vmuxWindow")
        .background(
            WindowConfigurator { isFS in
                store.setFullScreen(isFS, in: windowID)
            }
        )
        .background(VmuxTheme.canvasBg)
        .ignoresSafeArea(.container, edges: .top)
        .preferredColorScheme(VmuxTheme.palette.isDark ? .dark : .light)
        .sheet(isPresented: store.windowBinding(\.showShortcutsSheet, in: windowID)) {
            ShortcutsReferenceSheet(store: store)
        }
        .sheet(isPresented: store.windowBinding(\.showSettingsSheet, in: windowID)) {
            SettingsSheetView(store: store)
        }
        .sheet(isPresented: store.windowBinding(\.showSSHConnectSheet, in: windowID)) {
            SSHConnectSheetView(store: store)
        }
    }

    /// Top bar above the terminal/pane area: `[📁 ~]` (plus leading controls if sidebar is hidden)
    private var mainTitlebar: some View {
        let activeCWD = store.focusedSurface(in: windowID)?.cwd ?? NSHomeDirectory()
        let titleText = store.focusedSurface(in: windowID)?.displayTitle ?? "~"

        return ZStack(alignment: .leading) {
            WindowDragStripView()

            HStack(spacing: 7) {
                if !store.showSidebar {
                    Color.clear
                        .frame(width: store.isFullScreen(in: windowID) ? 8 : 74, height: VmuxTheme.titlebarHeight)
                        .allowsHitTesting(false)

                    TitlebarLeadingControlsView(store: store)
                        .padding(.trailing, 4)
                }

                NativeFolderIconView(path: activeCWD)

                Text(titleText)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(VmuxTheme.textPrimary)
                    .lineLimit(1)
                    .allowsHitTesting(false)

                Spacer(minLength: 8)

                if let branch = store.focusedSurface(in: windowID)?.gitBranch {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 10))
                        Text(branch + (store.focusedSurface(in: windowID)?.gitDirty == true ? "*" : ""))
                            .font(.system(size: 11, design: .monospaced))
                    }
                    .foregroundStyle(store.focusedSurface(in: windowID)?.gitDirty == true ? VmuxTheme.amber : VmuxTheme.textSecondary)
                    .allowsHitTesting(false)
                }

                if let pr = store.focusedSurface(in: windowID)?.prInfo {
                    Button {
                        if let url = URL(string: pr.url) {
                            NSWorkspace.shared.open(url)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(prColor(pr.ciStatus))
                                .frame(width: 6, height: 6)
                            Text("#\(pr.number)")
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        }
                        .foregroundStyle(prColor(pr.ciStatus))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(RoundedRectangle(cornerRadius: 4).fill(prColor(pr.ciStatus).opacity(0.14)))
                    }
                    .buttonStyle(.plain)
                    .help("Open Pull Request #\(pr.number) (\(pr.state))")
                }

                Button {
                    store.toggleRightSidebar()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "sidebar.right")
                            .font(.system(size: 12.5))
                            .foregroundStyle(store.showRightSidebar ? VmuxTheme.activeWorkspaceBlue : VmuxTheme.iconSecondary)
                    }
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Toggle Diff & Inspector Sidebar (⌥⌘B)")
            }
            .padding(.leading, store.showSidebar ? 12 : 0)
            .padding(.trailing, 12)
        }
        .frame(height: VmuxTheme.titlebarHeight)
        .background(VmuxTheme.titlebarBg)
    }

    private func prColor(_ status: PRCIStatus) -> Color {
        switch status {
        case .passing: return VmuxTheme.green
        case .failing: return VmuxTheme.red
        case .pending: return VmuxTheme.amber
        case .none: return VmuxTheme.activeWorkspaceBlue
        }
    }

    /// Keeps every workspace mounted in a ZStack (just like manaflow-ai/cmux ContentView) so switching is instant
    private var workspacesStage: some View {
        ZStack {
            ForEach(store.workspaces(in: windowID)) { workspace in
                let isSelected = (store.selectedWorkspace(in: windowID)?.id == workspace.id)
                SplitContainerView(store: store, workspace: workspace)
                    .opacity(isSelected ? 1 : 0)
                    .allowsHitTesting(isSelected)
                    .accessibilityHidden(!isSelected)
            }
        }
        .background(Color(hex: store.activeCanvasHex))
    }
}

private struct FloatingDraggedTabOverlay: View {
    let store: AppStore
    let drag: DraggedTabState

    private var destinationBadge: String? {
        if let wsID = drag.targetWorkspaceID,
           let ws = store.workspaces.first(where: { $0.id == wsID }) {
            return "→ \(store.workspaceDisplayTitle(ws))"
        }
        switch drag.targetZone {
        case .left: return "Split Left"
        case .right: return "Split Right"
        case .top: return "Split Top"
        case .bottom: return "Split Bottom"
        case .center: return "Merge Tab"
        case nil: return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Mini Tab Header Bar
            HStack(spacing: 6) {
                Image(systemName: drag.kind == .terminal ? "apple.terminal" : "globe")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color(hex: "#3CA0FF"))

                Text(drag.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(VmuxTheme.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if let badge = destinationBadge {
                    Text(badge)
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule()
                                .fill(VmuxTheme.activeWorkspaceBlue)
                        )
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(VmuxTheme.tabActiveBg)

            Rectangle()
                .fill(Color(hex: "#3CA0FF").opacity(0.35))
                .frame(height: 1)

            // Mini Live Content Preview Body
            Text(drag.previewText)
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(VmuxTheme.textSecondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(VmuxTheme.canvasBg)
        }
        .frame(width: 240)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(VmuxTheme.panelBg.opacity(0.96))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(Color(hex: "#3CA0FF"), lineWidth: 1.5)
        )
        .scaleEffect(1.02)
        .shadow(color: VmuxTheme.activeWorkspaceBlue.opacity(0.55), radius: 14)
        .shadow(color: .black.opacity(0.65), radius: 22, y: 12)
        .fixedSize()
        .position(x: drag.currentPoint.x, y: max(drag.currentPoint.y + 26, 32))
    }
}

private struct SidebarResizeDivider: View {
    @Binding var width: CGFloat
    let minWidth: CGFloat
    let maxWidth: CGFloat
    let deltaSign: CGFloat

    var body: some View {
        Rectangle()
            .fill(VmuxTheme.divider)
            .frame(width: 1)
            .overlay {
                Color.clear
                    .frame(width: 6)
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        if hovering {
                            NSCursor.resizeLeftRight.push()
                        } else {
                            NSCursor.pop()
                        }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { value in
                                let proposed = width + (value.translation.width * deltaSign)
                                width = min(max(proposed, minWidth), maxWidth)
                            }
                    )
            }
    }
}
