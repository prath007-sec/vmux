import AppKit
import SwiftUI
import SwiftTerm
import WebKit

struct SplitContainerView: View {
    let store: AppStore
    let workspace: WorkspaceModel
    let node: SplitNode

    var body: some View {
        switch node {
        case .leaf(let paneID):
            if let paneGroup = store.paneGroups[paneID] {
                PaneGroupView(
                    store: store,
                    workspace: workspace,
                    paneGroup: paneGroup,
                    isPaneFocused: workspace.focusedPaneID == paneID,
                    isMultiplePanes: workspace.paneIDs.count > 1
                )
            } else {
                Color.clear
            }

        case .split(let splitID, let direction, let ratio, let first, let second):
            GeometryReader { geo in
                let totalSize = direction == .horizontal ? geo.size.width : geo.size.height
                let dividerVisual: CGFloat = 1
                let usable = max(totalSize - dividerVisual, 1)
                let firstSize = usable * ratio
                let secondSize = usable - firstSize

                if direction == .horizontal {
                    HStack(spacing: 0) {
                        SplitContainerView(store: store, workspace: workspace, node: first)
                            .frame(width: firstSize)

                        PaneSplitDivider(direction: .horizontal) { delta in
                            let newRatio = (firstSize + delta) / usable
                            store.updateSplitRatio(workspaceID: workspace.id, splitID: splitID, ratio: newRatio)
                        }

                        SplitContainerView(store: store, workspace: workspace, node: second)
                            .frame(width: secondSize)
                    }
                } else {
                    VStack(spacing: 0) {
                        SplitContainerView(store: store, workspace: workspace, node: first)
                            .frame(height: firstSize)

                        PaneSplitDivider(direction: .vertical) { delta in
                            let newRatio = (firstSize + delta) / usable
                            store.updateSplitRatio(workspaceID: workspace.id, splitID: splitID, ratio: newRatio)
                        }

                        SplitContainerView(store: store, workspace: workspace, node: second)
                            .frame(height: secondSize)
                    }
                }
            }
        }
    }
}

private struct PaneSplitDivider: View {
    let direction: SplitDirection
    let onDragDelta: (CGFloat) -> Void

    var body: some View {
        ZStack {
            Rectangle()
                .fill(VmuxTheme.divider)
                .frame(
                    width: direction == .horizontal ? 1 : nil,
                    height: direction == .vertical ? 1 : nil
                )
        }
        .frame(
            width: direction == .horizontal ? 5 : nil,
            height: direction == .vertical ? 5 : nil
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering {
                if direction == .horizontal {
                    NSCursor.resizeLeftRight.push()
                } else {
                    NSCursor.resizeUpDown.push()
                }
            } else {
                NSCursor.pop()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    let delta = direction == .horizontal ? value.translation.width : value.translation.height
                    onDragDelta(delta)
                }
        )
    }
}

/// Renders one Split Pane with its Bonsplit-style Tab Bar + mounted Surfaces
struct PaneGroupView: View {
    @Bindable var store: AppStore
    let workspace: WorkspaceModel
    let paneGroup: PaneGroupModel
    let isPaneFocused: Bool
    let isMultiplePanes: Bool

    var body: some View {
        let attention = store.paneNeedsAttention(paneGroup)

        VStack(spacing: 0) {
            // Exact cmux Bonsplit Tab Bar: [ >_ ~ x ] ... [>_] [globe] [split-r] [split-d]
            paneTabBar

            Rectangle()
                .fill(VmuxTheme.divider)
                .frame(height: 1)

            // Keep all surfaces in this pane mounted so tab switching is 0ms instant
            ZStack {
                ForEach(paneGroup.surfaceIDs, id: \.self) { surfaceID in
                    if let surface = store.surfaces[surfaceID] {
                        let isSelectedSurface = (paneGroup.selectedSurfaceID == surfaceID)
                        SurfaceContentView(
                            store: store,
                            workspace: workspace,
                            paneGroup: paneGroup,
                            surface: surface
                        )
                        .opacity(isSelectedSurface ? 1 : 0)
                        .allowsHitTesting(isSelectedSurface)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(hex: store.ghosttyConfig.backgroundHex))
        }
        .overlay {
            if attention {
                // Notification Ring! (cmux's signature blue ring around panes needing attention)
                RoundedRectangle(cornerRadius: 4)
                    .stroke(VmuxTheme.attentionRing, lineWidth: 2)
                    .padding(1)
                    .allowsHitTesting(false)
            } else if isMultiplePanes && isPaneFocused {
                Rectangle()
                    .stroke(Color.white.opacity(0.10), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
    }

    private var paneTabBar: some View {
        HStack(spacing: 0) {
            // Left: Horizontal Surface Tabs
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(paneGroup.surfaceIDs, id: \.self) { surfaceID in
                        if let surface = store.surfaces[surfaceID] {
                            SurfaceTabChip(
                                store: store,
                                workspace: workspace,
                                paneGroup: paneGroup,
                                surface: surface,
                                isSelected: paneGroup.selectedSurfaceID == surfaceID
                            )
                        }
                    }
                }
            }

            Spacer(minLength: 8)

            // Right: Pane Tab Bar Icons [sparkles] [>_] [globe] [split-right] [split-down]
            HStack(spacing: 4) {
                paneToolbarButton(icon: "sparkles", help: "New Gemini (agy) Tab (⇧⌘G)") {
                    store.selectSurface(paneGroup.selectedSurfaceID, in: paneGroup.id, workspaceID: workspace.id)
                    store.launchGeminiInCurrentPane()
                }

                paneToolbarButton(icon: "apple.terminal", help: "New Terminal Tab (⌘T)") {
                    _ = store.addSurface(in: workspace.id, paneID: paneGroup.id, kind: .terminal)
                }

                paneToolbarButton(icon: "globe", help: "New Browser Tab") {
                    _ = store.addSurface(in: workspace.id, paneID: paneGroup.id, kind: .browser)
                }

                paneToolbarButton(icon: "rectangle.split.2x1", help: "Split Right (⌘D)") {
                    _ = store.splitPane(workspaceID: workspace.id, targetPaneID: paneGroup.id, direction: .horizontal)
                }

                paneToolbarButton(icon: "rectangle.split.1x2", help: "Split Down (⇧⌘D)") {
                    _ = store.splitPane(workspaceID: workspace.id, targetPaneID: paneGroup.id, direction: .vertical)
                }
            }
            .padding(.trailing, 8)
        }
        .frame(height: VmuxTheme.tabBarHeight)
        .background(VmuxTheme.tabBarBg)
    }

    private func paneToolbarButton(icon: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(VmuxTheme.iconSecondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

private struct SurfaceTabChip: View {
    @Bindable var store: AppStore
    let workspace: WorkspaceModel
    let paneGroup: PaneGroupModel
    let surface: SurfaceModel
    let isSelected: Bool

    private var isHovering: Bool {
        store.hoveredSurfaceID == surface.id
    }

    private var isRenaming: Bool {
        store.renamingSurfaceID == surface.id
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: surface.kind == .terminal ? "apple.terminal" : "globe")
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(isSelected ? VmuxTheme.iconPrimary : VmuxTheme.iconSecondary)

            if isRenaming {
                TextField("Tab title", text: $store.renameSurfaceDraft, onCommit: {
                    store.commitSurfaceRename(surface.id)
                })
                .textFieldStyle(.plain)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(VmuxTheme.textPrimary)
                .frame(minWidth: 40, maxWidth: 140)
            } else {
                Text(surface.displayTitle)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(isSelected ? VmuxTheme.textPrimary : VmuxTheme.textSecondary)
                    .lineLimit(1)
            }

            if surface.needsAttention && !isSelected {
                Circle()
                    .fill(VmuxTheme.activeWorkspaceBlue)
                    .frame(width: 6, height: 6)
            }

            Button {
                store.closeSurface(surface.id, in: paneGroup.id, workspaceID: workspace.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(
                        (isSelected || isHovering)
                            ? VmuxTheme.iconSecondary
                            : Color.clear
                    )
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Close Tab (⌘W)")
        }
        .padding(.leading, 10)
        .padding(.trailing, 7)
        .frame(height: VmuxTheme.tabBarHeight)
        .background(
            isSelected
                ? VmuxTheme.tabActiveBg
                : (isHovering ? VmuxTheme.tabHoverBg : VmuxTheme.tabBarBg)
        )
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(VmuxTheme.divider)
                .frame(width: 1)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            store.selectSurface(surface.id, in: paneGroup.id, workspaceID: workspace.id)
        }
        .onHover { hovering in
            if hovering {
                store.hoveredSurfaceID = surface.id
            } else if store.hoveredSurfaceID == surface.id {
                store.hoveredSurfaceID = nil
            }
        }
        .contextMenu {
            Button("Rename Tab (⌘R)") {
                store.renamingSurfaceID = surface.id
                store.renameSurfaceDraft = surface.displayTitle
            }
            Button("Split Right (⌘D)") {
                _ = store.splitPane(workspaceID: workspace.id, targetPaneID: paneGroup.id, direction: .horizontal)
            }
            Button("Split Down (⇧⌘D)") {
                _ = store.splitPane(workspaceID: workspace.id, targetPaneID: paneGroup.id, direction: .vertical)
            }
            Divider()
            Button("Close Tab (⌘W)", role: .destructive) {
                store.closeSurface(surface.id, in: paneGroup.id, workspaceID: workspace.id)
            }
        }
    }
}

private struct SurfaceContentView: View {
    let store: AppStore
    let workspace: WorkspaceModel
    let paneGroup: PaneGroupModel
    let surface: SurfaceModel

    var body: some View {
        switch surface.kind {
        case .terminal:
            if let controller = store.terminalController(for: surface.id) {
                TerminalHostView(terminalView: controller.terminalView)
            }
        case .browser:
            if let controller = store.browserController(for: surface.id) {
                BrowserSurfaceView(store: store, workspace: workspace, controller: controller)
            }
        }
    }
}

final class TerminalBackdropNSView: NSView {
    var fillColor: NSColor = NSColor.fromHex("#141414")

    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        fillColor.setFill()
        bounds.intersection(dirtyRect).fill()
    }
}

struct TerminalHostView: NSViewRepresentable {
    let terminalView: TerminalView

    func makeNSView(context: Context) -> TerminalBackdropNSView {
        let bg = terminalView.nativeBackgroundColor.withAlphaComponent(1.0)
        let container = TerminalBackdropNSView(frame: .zero)
        container.clipsToBounds = true
        container.fillColor = bg
        container.wantsLayer = true
        container.layer?.backgroundColor = bg.cgColor
        attachTerminal(to: container)
        return container
    }

    func updateNSView(_ nsView: TerminalBackdropNSView, context: Context) {
        let bg = terminalView.nativeBackgroundColor.withAlphaComponent(1.0)
        nsView.fillColor = bg
        nsView.layer?.backgroundColor = bg.cgColor
        if terminalView.superview !== nsView {
            attachTerminal(to: nsView)
        }
    }

    private func attachTerminal(to container: NSView) {
        terminalView.removeFromSuperview()
        terminalView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(terminalView)
        NSLayoutConstraint.activate([
            terminalView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 6),
            terminalView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -2),
            terminalView.topAnchor.constraint(equalTo: container.topAnchor, constant: 4),
            terminalView.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -2),
        ])
    }
}

struct BrowserSurfaceView: View {
    let store: AppStore
    let workspace: WorkspaceModel
    @Bindable var controller: BrowserPaneController

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button { controller.goBack() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.plain)
                .disabled(!controller.canGoBack)
                .foregroundStyle(controller.canGoBack ? VmuxTheme.iconPrimary : VmuxTheme.textMuted)

                Button { controller.goForward() } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.plain)
                .disabled(!controller.canGoForward)
                .foregroundStyle(controller.canGoForward ? VmuxTheme.iconPrimary : VmuxTheme.textMuted)

                Button { controller.reload() } label: {
                    Image(systemName: controller.isLoading ? "xmark" : "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(VmuxTheme.iconSecondary)

                TextField("Search or enter URL (e.g. localhost:3000)", text: $controller.urlDraft, onCommit: {
                    controller.navigate(to: controller.urlDraft)
                })
                .textFieldStyle(.plain)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(VmuxTheme.textPrimary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 5).fill(VmuxTheme.canvasBg))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(VmuxTheme.divider, lineWidth: 1))

                ForEach(store.listeningPorts(for: workspace).prefix(3), id: \.self) { port in
                    Button(":\(port)") {
                        controller.navigate(to: "http://localhost:\(port)")
                    }
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(VmuxTheme.green)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 4).fill(VmuxTheme.green.opacity(0.14)))
                    .buttonStyle(.plain)
                }

                Button {
                    if let url = URL(string: controller.currentURL) {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Image(systemName: "safari")
                        .font(.system(size: 12))
                        .foregroundStyle(VmuxTheme.iconSecondary)
                }
                .buttonStyle(.plain)
                .help("Open in default browser")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(VmuxTheme.tabBarBg)

            Rectangle().fill(VmuxTheme.divider).frame(height: 1)

            WebViewHostView(webView: controller.webView)
        }
    }
}

struct WebViewHostView: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> NSView {
        let container = NSView(frame: .zero)
        attachWebView(to: container)
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if webView.superview !== nsView {
            attachWebView(to: nsView)
        }
    }

    private func attachWebView(to container: NSView) {
        webView.removeFromSuperview()
        webView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            webView.topAnchor.constraint(equalTo: container.topAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
    }
}
