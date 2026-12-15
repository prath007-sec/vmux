import AppKit
import SwiftUI
import VmuxProtocol
import WebKit

struct SplitContainerView: View {
    let store: AppStore
    let workspace: WorkspaceModel

    var body: some View {
        let coordName = "vmuxSplitStage-\(workspace.id.uuidString)"
        let collapsedLiftedPaneID: UUID? = {
            guard let drag = store.activeTabDrag,
                  drag.sourceWorkspaceID == workspace.id,
                  workspace.paneIDs.count > 1,
                  (store.paneGroups[drag.sourcePaneID]?.surfaceIDs.count ?? 0) <= 1 else {
                return nil
            }
            return drag.sourcePaneID
        }()
        let effectiveRoot: SplitNode = {
            if let liftedID = collapsedLiftedPaneID,
               let collapsed = workspace.root.removing(targetPaneID: liftedID) {
                return collapsed
            }
            return workspace.root
        }()

        GeometryReader { geo in
            let safeSize = CGSize(
                width: max(geo.size.width, 120),
                height: max(geo.size.height, 80)
            )
            let fullRect = CGRect(origin: .zero, size: safeSize)
            let computed = effectiveRoot.computeLayout(in: fullRect)
            let zoomedID = workspace.zoomedPaneID
            let isMultiple = (zoomedID == nil && computed.panes.count > 1)

            ZStack(alignment: .topLeading) {
                ForEach(workspace.paneIDs, id: \.self) { paneID in
                    if let paneGroup = store.paneGroups[paneID] {
                        let isLiftedHidden = (paneID == collapsedLiftedPaneID)
                        let layoutItem = computed.panes.first(where: { $0.paneID == paneID })
                        let isVisiblePane = !isLiftedHidden && layoutItem != nil && (zoomedID == nil || zoomedID == paneID)
                        let fallbackRect = CGRect(
                            x: 0,
                            y: 0,
                            width: max(fullRect.width * 0.5, 240),
                            height: max(fullRect.height * 0.5, 160)
                        )
                        let effectiveRect = isLiftedHidden
                            ? fallbackRect
                            : ((zoomedID == paneID) ? fullRect : (layoutItem?.rect ?? fallbackRect))

                        PaneGroupView(
                            store: store,
                            workspace: workspace,
                            paneGroup: paneGroup,
                            isPaneFocused: workspace.focusedPaneID == paneID,
                            isMultiplePanes: isMultiple
                        )
                        .frame(width: effectiveRect.width, height: effectiveRect.height)
                        .offset(x: effectiveRect.minX, y: effectiveRect.minY)
                        .opacity(isVisiblePane ? 1 : 0)
                        .allowsHitTesting(isVisiblePane)
                    }
                }

                if zoomedID == nil {
                    ForEach(computed.dividers) { div in
                        PaneSplitDivider(divider: div, coordinateSpaceName: coordName) { pointInStage in
                            let newRatio: CGFloat
                            if div.direction == .horizontal {
                                newRatio = (pointInStage.x - div.splitBounds.minX) / max(div.splitBounds.width, 1)
                            } else {
                                newRatio = (pointInStage.y - div.splitBounds.minY) / max(div.splitBounds.height, 1)
                            }
                            store.updateSplitRatio(workspaceID: workspace.id, splitID: div.id, ratio: newRatio)
                        }
                    }
                }
            }
            .frame(width: safeSize.width, height: safeSize.height, alignment: .topLeading)
            .coordinateSpace(name: coordName)
            .animation(.interactiveSpring(response: 0.20, dampingFraction: 0.86), value: collapsedLiftedPaneID)
        }
    }
}

private struct PaneSplitDivider: View {
    let divider: SplitDividerLayout
    let coordinateSpaceName: String
    let onDragToPoint: (CGPoint) -> Void

    var body: some View {
        let hitThickness: CGFloat = 6
        let frameW = divider.direction == .horizontal ? hitThickness : divider.dividerFrame.width
        let frameH = divider.direction == .vertical ? hitThickness : divider.dividerFrame.height
        let offsetX = divider.direction == .horizontal ? divider.dividerFrame.minX - (hitThickness - 1) * 0.5 : divider.dividerFrame.minX
        let offsetY = divider.direction == .vertical ? divider.dividerFrame.minY - (hitThickness - 1) * 0.5 : divider.dividerFrame.minY

        ZStack {
            Rectangle()
                .fill(VmuxTheme.divider)
                .frame(
                    width: divider.direction == .horizontal ? 1 : nil,
                    height: divider.direction == .vertical ? 1 : nil
                )
        }
        .frame(width: frameW, height: frameH)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering {
                if divider.direction == .horizontal {
                    NSCursor.resizeLeftRight.push()
                } else {
                    NSCursor.resizeUpDown.push()
                }
            } else {
                NSCursor.pop()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named(coordinateSpaceName))
                .onChanged { value in
                    onDragToPoint(value.location)
                }
        )
        .offset(x: offsetX, y: offsetY)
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
        let attention = store.paneNeedsAttention(paneGroup) || store.paneAgentNeedsInput(paneGroup)

        VStack(spacing: 0) {
            // Exact cmux Bonsplit Tab Bar: [ >_ ~ x ] ... [>_] [globe] [split-r] [split-d]
            paneTabBar

            Rectangle()
                .fill(VmuxTheme.divider)
                .frame(height: 1)

            if isPaneFocused && store.showFindBar && store.isActiveWindow(store.windowID(of: workspace.id)) {
                FindBarView(store: store)
                Rectangle()
                    .fill(VmuxTheme.divider)
                    .frame(height: 1)
            }

            // Keep all surfaces in this pane mounted so tab switching is 0ms instant
            let draggedSurfaceID = store.activeTabDrag?.surfaceID
            let visibleSurfaceID: UUID = (draggedSurfaceID == paneGroup.selectedSurfaceID && paneGroup.surfaceIDs.count > 1)
                ? (paneGroup.surfaceIDs.first(where: { $0 != draggedSurfaceID }) ?? paneGroup.selectedSurfaceID)
                : paneGroup.selectedSurfaceID

            ZStack {
                ForEach(paneGroup.surfaceIDs, id: \.self) { surfaceID in
                    if let surface = store.surfaces[surfaceID] {
                        let isSelectedSurface = (visibleSurfaceID == surfaceID)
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
            .background(Color(hex: store.activeCanvasHex))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            GeometryReader { geo in
                let frame = geo.frame(in: .named("vmuxWindow"))
                Color.clear
                    .onAppear { store.reportPaneFrame(frame, for: paneGroup.id) }
                    .onChange(of: frame) { _, newFrame in store.reportPaneFrame(newFrame, for: paneGroup.id) }
                    .onDisappear { store.clearPaneFrame(for: paneGroup.id) }
            }
        }
        .overlay {
            if store.flashingPaneID == paneGroup.id {
                RoundedRectangle(cornerRadius: 5)
                    .stroke(Color(hex: "#3CA0FF"), lineWidth: 3)
                    .shadow(color: VmuxTheme.activeWorkspaceBlue.opacity(0.9), radius: 10)
                    .padding(1)
                    .allowsHitTesting(false)
            } else if let drag = store.activeTabDrag,
               drag.targetPaneID == paneGroup.id,
               let zone = drag.targetZone {
                PremiereDropZoneOverlay(zone: zone)
                    .allowsHitTesting(false)
            } else if attention {
                // A ring around panes that want attention: amber when an agent is waiting
                // for an answer, blue for any other notification.
                RoundedRectangle(cornerRadius: 4)
                    .stroke(store.paneAgentNeedsInput(paneGroup) ? VmuxTheme.amber : VmuxTheme.attentionRing, lineWidth: 2)
                    .padding(1)
                    .allowsHitTesting(false)
            } else if isMultiplePanes && isPaneFocused {
                Rectangle()
                    .stroke(VmuxTheme.ink.opacity(0.10), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
    }

    /// The tab bar, which also takes a workspace dragged from the sidebar: its tabs join
    /// this pane.
    private var paneTabBar: some View {
        paneTabBarContent
            .overlay {
                if store.workspaceMergeTargetPaneID == paneGroup.id {
                    ZStack {
                        Rectangle().fill(VmuxTheme.activeWorkspaceBlue.opacity(0.16))
                        Rectangle().strokeBorder(VmuxTheme.activeWorkspaceBlue, lineWidth: 1.5)
                        Text("Drop to add its tabs here")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(VmuxTheme.activeWorkspaceBlue)
                    }
                    .allowsHitTesting(false)
                }
            }
            .dropDestination(for: String.self) { items, _ in
                guard let dragged = items.first.flatMap(UUID.init(uuidString:)), dragged != workspace.id,
                      store.workspaces.contains(where: { $0.id == dragged }) else { return false }
                return store.mergeWorkspace(dragged, into: workspace.id, pane: paneGroup.id) > 0
            } isTargeted: { targeted in
                if targeted {
                    store.workspaceMergeTargetPaneID = paneGroup.id
                } else if store.workspaceMergeTargetPaneID == paneGroup.id {
                    store.workspaceMergeTargetPaneID = nil
                }
            }
    }

    private var paneTabBarContent: some View {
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
                                isSelected: paneGroup.selectedSurfaceID == surfaceID,
                                isPaneFocused: isPaneFocused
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
                .foregroundStyle(store.hoveredControlID == "\(paneGroup.id)-\(icon)" ? VmuxTheme.iconPrimary : VmuxTheme.iconSecondary)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 5).fill(store.hoveredControlID == "\(paneGroup.id)-\(icon)" ? VmuxTheme.rowHoverBg : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .onHover { inside in
            let id = "\(paneGroup.id)-\(icon)"
            if inside { store.hoveredControlID = id } else if store.hoveredControlID == id { store.hoveredControlID = nil }
        }
    }
}

private struct SurfaceTabChip: View {
    @Bindable var store: AppStore
    let workspace: WorkspaceModel
    let paneGroup: PaneGroupModel
    let surface: SurfaceModel
    let isSelected: Bool
    var isPaneFocused: Bool = true

    private var isHovering: Bool {
        store.hoveredSurfaceID == surface.id
    }

    private var isRenaming: Bool {
        store.renamingSurfaceID == surface.id
    }

    private var isBeingDragged: Bool {
        store.activeTabDrag?.surfaceID == surface.id
    }

    var body: some View {
        let hideCollapsedChip = (isBeingDragged && paneGroup.surfaceIDs.count > 1)

        HStack(spacing: 6) {
            HStack(spacing: 6) {
                if surface.kind == .terminal, let brand = surface.agentBrand, let icon = AgentIcons.image(for: brand) {
                    // A pane with an agent in it wears that agent's own icon.
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 15, height: 15)
                        .help(brand.title)
                        .accessibilityLabel(brand.title)
                } else if surface.kind == .terminal, surface.agentState != nil || surface.agentBrand != nil {
                    // No app to borrow an icon from: a plain agent mark.
                    Image(systemName: "asterisk")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(VmuxTheme.agentMark)
                        .accessibilityLabel("Agent")
                } else {
                    Image(systemName: surface.kind == .terminal ? "apple.terminal" : "globe")
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(isSelected ? VmuxTheme.iconPrimary : VmuxTheme.iconSecondary)
                }

                if isRenaming {
                    TextField("Tab title", text: $store.renameSurfaceDraft, onCommit: {
                        store.commitSurfaceRename(surface.id)
                    })
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(VmuxTheme.textPrimary)
                    .frame(minWidth: 40, maxWidth: 140)
                } else {
                    // An idle agent needs no light; the mark in front already says it is there.
                    if let agent = surface.agentState, agent != .idle {
                        AgentStateDot(state: agent)
                    }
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
            }
            .contentShape(Rectangle())
            .overlay {
                if !isRenaming {
                    TabDragRegionView { initialPointInWindow in
                        store.beginPotentialTabDrag(
                            surface: surface,
                            sourcePaneID: paneGroup.id,
                            sourceWorkspaceID: workspace.id,
                            initialPointInWindow: initialPointInWindow
                        )
                    }
                }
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
        .padding(.leading, hideCollapsedChip ? 0 : 10)
        .padding(.trailing, hideCollapsedChip ? 0 : 7)
        .frame(width: hideCollapsedChip ? 0 : nil, height: VmuxTheme.tabBarHeight)
        .clipped()
        .background(
            isSelected
                ? VmuxTheme.tabActiveBg
                : (isHovering ? VmuxTheme.tabHoverBg : VmuxTheme.tabBarBg)
        )
        .overlay(alignment: .trailing) {
            if !hideCollapsedChip {
                Rectangle()
                    .fill(VmuxTheme.divider)
                    .frame(width: 1)
            }
        }
        .overlay(alignment: .top) {
            // The tab in front is underlined along its top edge: in blue where the keyboard
            // is, in grey in the other panes.
            if isSelected && !hideCollapsedChip {
                Rectangle()
                    .fill(isPaneFocused ? VmuxTheme.activeWorkspaceBlue : VmuxTheme.ink.opacity(0.22))
                    .frame(height: 2)
            }
        }
        .opacity(isBeingDragged ? 0 : 1)
        .allowsHitTesting(!hideCollapsedChip)
        .onHover { hovering in
            if hovering {
                store.hoveredSurfaceID = surface.id
            } else if store.hoveredSurfaceID == surface.id {
                store.hoveredSurfaceID = nil
            }
        }
        .contextMenu {
            Button("Move Tab to New Workspace") {
                store.moveSurfaceToNewWorkspace(surfaceID: surface.id, fromPaneID: paneGroup.id, fromWorkspaceID: workspace.id)
            }
            .disabled(store.tabCount(in: workspace.id) < 2)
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

private struct TabDragRegionView: NSViewRepresentable {
    let onMouseDown: (CGPoint) -> Void

    func makeNSView(context: Context) -> TabDragRegionNSView {
        let view = TabDragRegionNSView(frame: .zero)
        view.onMouseDown = onMouseDown
        return view
    }

    func updateNSView(_ nsView: TabDragRegionNSView, context: Context) {
        nsView.onMouseDown = onMouseDown
    }
}

private final class TabDragRegionNSView: NSView {
    var onMouseDown: ((CGPoint) -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else {
            super.mouseDown(with: event)
            return
        }
        let winH = window.contentView?.bounds.height ?? window.frame.height
        let pt = CGPoint(x: event.locationInWindow.x, y: winH - event.locationInWindow.y)
        onMouseDown?(pt)
    }

    override func rightMouseDown(with event: NSEvent) {
        super.rightMouseDown(with: event)
    }
}

private struct PremiereDropZoneOverlay: View {
    let zone: PaneDropZone

    private var zoneLabel: String {
        switch zone {
        case .left: return "Place Left"
        case .right: return "Place Right"
        case .top: return "Place Top"
        case .bottom: return "Place Bottom"
        case .center: return "Add as Tab"
        }
    }

    private var zoneIcon: String {
        switch zone {
        case .left: return "rectangle.lefthalf.inset.filled"
        case .right: return "rectangle.righthalf.inset.filled"
        case .top: return "rectangle.tophalf.inset.filled"
        case .bottom: return "rectangle.bottomhalf.inset.filled"
        case .center: return "plus.rectangle.on.rectangle"
        }
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let rect: CGRect = {
                switch zone {
                case .left:
                    return CGRect(x: 0, y: 0, width: w * 0.5, height: h)
                case .right:
                    return CGRect(x: w * 0.5, y: 0, width: w * 0.5, height: h)
                case .top:
                    return CGRect(x: 0, y: 0, width: w, height: h * 0.5)
                case .bottom:
                    return CGRect(x: 0, y: h * 0.5, width: w, height: h * 0.5)
                case .center:
                    return CGRect(x: 0, y: 0, width: w, height: h)
                }
            }()

            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(VmuxTheme.activeWorkspaceBlue.opacity(0.16))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(Color(hex: "#3CA0FF"), lineWidth: 2)
                    )
                    .shadow(color: VmuxTheme.activeWorkspaceBlue.opacity(0.95), radius: 9)
                    .shadow(color: VmuxTheme.activeWorkspaceBlue.opacity(0.50), radius: 20)

                HStack(spacing: 6) {
                    Image(systemName: zoneIcon)
                        .font(.system(size: 12, weight: .semibold))
                    Text(zoneLabel)
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    Capsule()
                        .fill(Color(hex: "#0D1726").opacity(0.88))
                )
                .overlay(
                    Capsule()
                        .stroke(Color(hex: "#3CA0FF").opacity(0.85), lineWidth: 1)
                )
                .shadow(color: VmuxTheme.activeWorkspaceBlue.opacity(0.6), radius: 8)
            }
            .padding(4)
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
            .animation(.interactiveSpring(response: 0.16, dampingFraction: 0.84), value: zone)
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
                TerminalHostView(controller: controller, expectedPaneID: paneGroup.id)
            }
        case .browser:
            if let controller = store.browserController(for: surface.id) {
                BrowserSurfaceView(
                    store: store,
                    workspace: workspace,
                    controller: controller,
                    expectedPaneID: paneGroup.id
                )
            }
        }
    }
}

final class TerminalBackdropNSView: NSView {
    var fillColor: NSColor = NSColor.fromHex("#141414")
    weak var hostedTerminalView: NSView?
    var isDismantled: Bool = false
    var onFilesDropped: (([URL]) -> Void)?
    /// Text or a link dropped on the pane; pasted as it is.
    var onTextDropped: ((String) -> Void)?
    var isDropHighlighted: Bool = false {
        didSet {
            // A layer border is drawn above the terminal, which covers most of this view.
            wantsLayer = true
            layer?.borderWidth = isDropHighlighted ? 2 : 0
            layer?.borderColor = NSColor.fromHex("#3CA0FF").cgColor
            layer?.cornerRadius = isDropHighlighted ? 4 : 0
        }
    }

    override var isOpaque: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes(TerminalDrop.acceptedTypes)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes(TerminalDrop.acceptedTypes)
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        isDropHighlighted = true
        TerminalDrop.log?("over a pane: \(TerminalDrop.describe(sender.draggingPasteboard))")
        return TerminalDrop.operation(for: sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { TerminalDrop.operation(for: sender) }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        isDropHighlighted = false
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) {
        isDropHighlighted = false
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        true
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        isDropHighlighted = false
        let pb = sender.draggingPasteboard
        switch TerminalDrop.read(pb) {
        case .files(let urls):
            TerminalDrop.log?("dropped \(urls.count) file\(urls.count == 1 ? "" : "s")")
            onFilesDropped?(urls)
            return true
        case .text(let text):
            TerminalDrop.log?("dropped text (\(text.count) characters)")
            onTextDropped?(text)
            return true
        case nil:
            let promised = TerminalDrop.receivePromises(pb) { [weak self] urls in
                TerminalDrop.log?("received \(urls.count) promised file\(urls.count == 1 ? "" : "s")")
                self?.onFilesDropped?(urls)
            }
            TerminalDrop.log?(promised ? "waiting for promised files" : "nothing usable in: \(TerminalDrop.describe(pb))")
            return promised
        }
    }

    override func layout() {
        super.layout()
        guard !isDismantled, let tv = hostedTerminalView, tv.superview === self else { return }
        guard bounds.width > 16, bounds.height > 12 else { return }
        let targetFrame = NSRect(
            x: 6,
            y: 2,
            width: max(bounds.width - 8, 40),
            height: max(bounds.height - 6, 20)
        )
        if tv.frame != targetFrame {
            tv.frame = targetFrame
        }
        tv.needsDisplay = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            needsLayout = true
            hostedTerminalView?.needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        fillColor.setFill()
        bounds.intersection(dirtyRect).fill()
        if isDropHighlighted {
            NSColor.fromHex("#3CA0FF").setStroke()
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 4, yRadius: 4)
            path.lineWidth = 2
            path.stroke()
        }
    }
}

struct TerminalHostView: NSViewRepresentable {
    let controller: any TerminalEngine
    let expectedPaneID: UUID

    func makeNSView(context: Context) -> TerminalBackdropNSView {
        let tv = controller.hostView
        let bg = controller.backgroundColor.withAlphaComponent(1.0)
        let container = TerminalBackdropNSView(frame: .zero)
        container.clipsToBounds = true
        container.fillColor = bg
        container.wantsLayer = true
        container.layer?.backgroundColor = bg.cgColor
        container.onFilesDropped = { [weak controller] urls in
            controller?.onFilesDropped?(urls)
        }
        container.onTextDropped = { [weak controller] text in
            controller?.pasteText(text)
        }
        if controller.paneID == expectedPaneID {
            attachTerminal(tv, to: container)
        }
        return container
    }

    func updateNSView(_ nsView: TerminalBackdropNSView, context: Context) {
        guard !nsView.isDismantled, controller.paneID == expectedPaneID else { return }
        let tv = controller.hostView
        let bg = controller.backgroundColor.withAlphaComponent(1.0)
        nsView.fillColor = bg
        nsView.layer?.backgroundColor = bg.cgColor
        nsView.onFilesDropped = { [weak controller] urls in
            controller?.onFilesDropped?(urls)
        }
        nsView.onTextDropped = { [weak controller] text in
            controller?.pasteText(text)
        }
        if tv.superview !== nsView && (nsView.window != nil || tv.window == nil) {
            attachTerminal(tv, to: nsView)
        } else if tv.superview === nsView {
            nsView.needsLayout = true
        }
    }

    static func dismantleNSView(_ nsView: TerminalBackdropNSView, coordinator: ()) {
        nsView.isDismantled = true
        if let tv = nsView.hostedTerminalView, tv.superview === nsView {
            tv.removeFromSuperview()
        }
        nsView.hostedTerminalView = nil
    }

    private func attachTerminal(_ terminalView: NSView, to container: TerminalBackdropNSView) {
        container.hostedTerminalView = terminalView
        terminalView.removeFromSuperview()
        terminalView.translatesAutoresizingMaskIntoConstraints = true
        if container.bounds.width > 16 && container.bounds.height > 12 {
            terminalView.frame = NSRect(
                x: 6,
                y: 2,
                width: max(container.bounds.width - 8, 40),
                height: max(container.bounds.height - 6, 20)
            )
        }
        container.addSubview(terminalView)
        container.needsLayout = true
        terminalView.needsLayout = true
        terminalView.setNeedsDisplay(terminalView.bounds)
    }
}

struct BrowserSurfaceView: View {
    let store: AppStore
    let workspace: WorkspaceModel
    @Bindable var controller: BrowserPaneController
    let expectedPaneID: UUID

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

                Menu {
                    if store.browserBookmarks.isEmpty {
                        Button("Import HTML Bookmarks…") {
                            store.importBookmarksViaPicker()
                        }
                    } else {
                        ForEach(store.browserBookmarks.prefix(20)) { bm in
                            Button(bm.title) {
                                controller.navigate(to: bm.url)
                            }
                        }
                        Divider()
                        Button("Import More Bookmarks…") {
                            store.importBookmarksViaPicker()
                        }
                    }
                } label: {
                    Image(systemName: "bookmark")
                        .font(.system(size: 11.5))
                        .foregroundStyle(VmuxTheme.iconSecondary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Bookmarks")

                Button {
                    controller.showDevDrawer.toggle()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "ladybug")
                            .font(.system(size: 11))
                        if !controller.consoleLogs.isEmpty || !controller.networkLogs.isEmpty {
                            Text("\(controller.consoleLogs.count + controller.networkLogs.count)")
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        }
                    }
                    .foregroundStyle(controller.showDevDrawer ? VmuxTheme.activeWorkspaceBlue : VmuxTheme.iconSecondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(controller.showDevDrawer ? VmuxTheme.activeWorkspaceBlue.opacity(0.18) : Color.clear))
                }
                .buttonStyle(.plain)
                .help("Toggle Browser Console & Network Inspector")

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

            WebViewHostView(controller: controller, expectedPaneID: expectedPaneID)

            if controller.showDevDrawer {
                Rectangle().fill(VmuxTheme.divider).frame(height: 1)
                VStack(spacing: 0) {
                    HStack {
                        Text("Console (\(controller.consoleLogs.count)) · Network (\(controller.networkLogs.count))")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(VmuxTheme.textSecondary)
                        Spacer()
                        Button("Clear") {
                            controller.clearTelemetry()
                        }
                        .font(.system(size: 10.5))
                        .buttonStyle(.plain)
                        .foregroundStyle(VmuxTheme.activeWorkspaceBlue)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(VmuxTheme.tabBarBg)

                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(controller.consoleLogs.suffix(40)) { entry in
                                Text("[\(entry.level)] \(entry.message)")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(entry.level == "error" ? VmuxTheme.red : (entry.level == "warn" ? VmuxTheme.amber : VmuxTheme.textPrimary))
                                    .textSelection(.enabled)
                            }
                            ForEach(controller.networkLogs.suffix(30)) { req in
                                Text("[\(req.method) \(req.status)] \(req.url) (\(req.durationMs)ms)")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(req.status >= 400 || req.status == 0 ? VmuxTheme.red : VmuxTheme.textMuted)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6)
                    }
                    .frame(height: 125)
                    .background(VmuxTheme.canvasBg)
                }
            }
        }
    }
}

final class WebBackdropNSView: NSView {
    weak var hostedWebView: WKWebView?
    var isDismantled: Bool = false

    override func layout() {
        super.layout()
        guard !isDismantled, let wv = hostedWebView, wv.superview === self else { return }
        if bounds.width > 1 && bounds.height > 1 && wv.frame != bounds {
            wv.frame = bounds
        }
    }
}

struct WebViewHostView: NSViewRepresentable {
    let controller: BrowserPaneController
    let expectedPaneID: UUID

    func makeNSView(context: Context) -> WebBackdropNSView {
        let container = WebBackdropNSView(frame: .zero)
        container.clipsToBounds = true
        if controller.paneID == expectedPaneID {
            attachWebView(controller.webView, to: container)
        }
        return container
    }

    func updateNSView(_ nsView: WebBackdropNSView, context: Context) {
        guard !nsView.isDismantled, controller.paneID == expectedPaneID else { return }
        let wv = controller.webView
        if wv.superview !== nsView && (nsView.window != nil || wv.window == nil) {
            attachWebView(wv, to: nsView)
        } else if wv.superview === nsView {
            nsView.needsLayout = true
        }
    }

    static func dismantleNSView(_ nsView: WebBackdropNSView, coordinator: ()) {
        nsView.isDismantled = true
        if let wv = nsView.hostedWebView, wv.superview === nsView {
            wv.removeFromSuperview()
        }
        nsView.hostedWebView = nil
    }

    private func attachWebView(_ webView: WKWebView, to container: WebBackdropNSView) {
        container.hostedWebView = webView
        webView.removeFromSuperview()
        webView.translatesAutoresizingMaskIntoConstraints = true
        if container.bounds.width > 1 && container.bounds.height > 1 {
            webView.frame = container.bounds
        }
        container.addSubview(webView)
        container.needsLayout = true
    }
}

private struct FindBarView: View {
    @Bindable var store: AppStore

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(VmuxTheme.iconSecondary)

            TextField("Find in pane…", text: $store.findQuery, onCommit: {
                store.runFindSearch(forward: true)
            })
            .textFieldStyle(.plain)
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(VmuxTheme.textPrimary)
            .frame(width: 190)
            .onChange(of: store.findQuery) { _, _ in
                store.runFindSearch(forward: true, resetIndex: true)
            }

            if !store.findQuery.isEmpty {
                Text(store.findMatchCount > 0 ? "\(store.findCurrentIndex)/\(store.findMatchCount)" : "0/0")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(store.findMatchCount > 0 ? VmuxTheme.textSecondary : VmuxTheme.red)
            }

            if !store.findPreviewLine.isEmpty {
                Text(store.findPreviewLine)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(VmuxTheme.textMuted)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 4)

            Button {
                store.runFindSearch(forward: false)
            } label: {
                Image(systemName: "chevron.up")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(VmuxTheme.iconSecondary)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .help("Find Previous (⌥⌘G)")

            Button {
                store.runFindSearch(forward: true)
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(VmuxTheme.iconSecondary)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .help("Find Next (⌘G)")

            Button {
                store.closeFindBar()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(VmuxTheme.iconSecondary)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .help("Close Find Bar")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(VmuxTheme.tabBarBg)
    }
}
