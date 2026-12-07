import AppKit
import SwiftUI

/// Windows. Every window shows a share of the same store's workspaces; a workspace is in
/// exactly one window at a time. "Selected" and "focused" without a window mean the
/// window that has keyboard focus.
extension AppStore {
    var activeWindowID: UUID { windowLayout.activeWindowID }

    private var workspaceOrder: [UUID] { workspaces.map(\.id) }

    func windowID(of workspaceID: UUID) -> UUID {
        windowLayout.window(of: workspaceID)
    }

    func workspaces(in windowID: UUID) -> [WorkspaceModel] {
        workspaces.filter { windowLayout.window(of: $0.id) == windowID }
    }

    func selectedWorkspace(in windowID: UUID) -> WorkspaceModel? {
        guard let id = windowLayout.selected(in: windowID, order: workspaceOrder) else { return nil }
        return workspaces.first { $0.id == id }
    }

    func focusedSurface(in windowID: UUID) -> SurfaceModel? {
        guard let ws = selectedWorkspace(in: windowID), let pg = paneGroups[ws.focusedPaneID] else { return nil }
        return surfaces[pg.selectedSurfaceID]
    }

    func isActiveWindow(_ windowID: UUID) -> Bool {
        windowLayout.activeWindowID == windowID
    }

    func isFullScreen(in windowID: UUID) -> Bool {
        fullScreenWindows.contains(windowID)
    }

    func setFullScreen(_ on: Bool, in windowID: UUID) {
        if on { fullScreenWindows.insert(windowID) } else { fullScreenWindows.remove(windowID) }
    }

    /// A flag such as "show the palette" that should only take effect in the window with
    /// keyboard focus, so one command does not open the same sheet in every window.
    func windowBinding(_ keyPath: ReferenceWritableKeyPath<AppStore, Bool>, in windowID: UUID) -> Binding<Bool> {
        Binding(
            get: { self.isActiveWindow(windowID) && self[keyPath: keyPath] },
            set: { self[keyPath: keyPath] = $0 }
        )
    }

    // MARK: - Window lifecycle

    /// Called when a window's view is on screen. Returns false when the window is not one
    /// the store knows and should close.
    @discardableResult
    func registerWindow(_ id: UUID, _ window: NSWindow) -> Bool {
        if !windowLayout.contains(window: id) {
            // The system reopened a window under an ID from an earlier run. If our first
            // window is not on screen yet this is it; otherwise there is nothing to show.
            let first = windowLayout.windowIDs[0]
            guard windowRefs[first] == nil else { return false }
            windowLayout.renameWindow(first, to: id)
            if let frame = savedWindowFrames.removeValue(forKey: first) { savedWindowFrames[id] = frame }
        }
        let isNew = windowRefs[id] !== window
        windowRefs[id] = window
        if isNew, let frame = savedWindowFrames.removeValue(forKey: id) {
            let rect = NSRectFromString(frame)
            if rect.width > 200, rect.height > 200 { window.setFrame(rect, display: true) }
        }
        if window.isKeyWindow || windowRefs.count == 1 {
            windowLayout.activate(id)
        }
        openMissingWindows()
        return true
    }

    /// Opens a window for every one in the layout that is not on screen. Safe to repeat.
    func openMissingWindows() {
        // Until one window is on screen there is nothing to compare against.
        guard let open = openWindowAction, !windowRefs.isEmpty else { return }
        for id in windowLayout.windowIDs where windowRefs[id] == nil && !requestedWindows.contains(id) {
            requestedWindows.insert(id)
            open(id)
        }
    }

    func windowBecameKey(_ id: UUID) {
        guard windowLayout.contains(window: id) else { return }
        windowLayout.activate(id)
    }

    func windowWillClose(_ id: UUID) {
        guard windowRefs.removeValue(forKey: id) != nil else { return }
        requestedWindows.remove(id)
        fullScreenWindows.remove(id)
        // On quit every window closes; the layout must be saved as it was. The same goes
        // for the last window, whose closing ends the app.
        guard !isTerminating, !windowRefs.isEmpty else { return }
        if let heir = windowLayout.removeWindow(id) {
            VmuxEventBus.shared.publish("window.closed", payload: ["moved_to": "window:\(windowLayout.number(of: heir) ?? 1)"])
            savePersistedState()
        }
    }

    // MARK: - Window commands

    /// Opens a new window with a fresh workspace in it.
    @discardableResult
    func newWindow(cwd: String? = nil) -> UUID {
        let startDirectory = cwd ?? focusedSurface?.cwd
        let id = windowLayout.addWindow()
        _ = createWorkspace(cwd: startDirectory, select: true, inWindow: id)
        // The new window takes focus; say so now instead of waiting for AppKit to report it,
        // which it does not do while the app is in the background.
        windowLayout.activate(id)
        openMissingWindows()
        VmuxEventBus.shared.publish("window.opened", payload: ["window": "window:\(windowLayout.number(of: id) ?? 0)"])
        savePersistedState()
        return id
    }

    /// Moves a workspace into another window. A window left with nothing closes.
    @discardableResult
    func moveWorkspace(_ workspaceID: UUID, toWindow target: UUID) -> Bool {
        guard workspaces.contains(where: { $0.id == workspaceID }), windowLayout.contains(window: target) else { return false }
        let source = windowLayout.window(of: workspaceID)
        guard source != target else { return true }
        windowLayout.removeWorkspace(workspaceID, order: workspaceOrder)
        windowLayout.assign(workspaceID, to: target)
        windowLayout.select(workspaceID)
        if workspaces(in: source).isEmpty {
            closeWindow(source)
        }
        VmuxEventBus.shared.publish("workspace.moved", workspaceID: workspaceID, payload: ["window": "window:\(windowLayout.number(of: target) ?? 0)"])
        savePersistedState()
        return true
    }

    /// Moves a workspace into a window of its own. Does nothing when it is already alone.
    @discardableResult
    func moveWorkspaceToNewWindow(_ workspaceID: UUID) -> UUID? {
        guard workspaces.contains(where: { $0.id == workspaceID }) else { return nil }
        let source = windowLayout.window(of: workspaceID)
        guard workspaces(in: source).count > 1 else { return nil }
        let id = windowLayout.addWindow()
        moveWorkspace(workspaceID, toWindow: id)
        openMissingWindows()
        return id
    }

    func focusWindow(_ id: UUID) {
        guard windowLayout.contains(window: id) else { return }
        windowLayout.activate(id)
        windowRefs[id]?.makeKeyAndOrderFront(nil)
    }

    /// Closes a window; its workspaces move to the first one left. The last window stays.
    @discardableResult
    func closeWindow(_ id: UUID) -> Bool {
        guard windowLayout.windowIDs.count > 1, windowLayout.contains(window: id) else { return false }
        if let window = windowRefs[id] {
            window.close()   // windowWillClose does the rest
        } else {
            requestedWindows.remove(id)
            windowLayout.removeWindow(id)
        }
        return true
    }

    /// Reads `window:2`, a bare number, or a window ID.
    func resolveWindow(_ raw: String?) -> UUID? {
        guard let raw, !raw.isEmpty else { return activeWindowID }
        if let id = UUID(uuidString: raw) { return windowLayout.contains(window: id) ? id : nil }
        let digits = raw.hasPrefix("window:") ? String(raw.dropFirst("window:".count)) : raw
        return Int(digits).flatMap { windowLayout.window(numbered: $0) }
    }

    func currentWindowFrames() -> [UUID: String] {
        var frames = savedWindowFrames
        for (id, window) in windowRefs { frames[id] = NSStringFromRect(window.frame) }
        return frames
    }
}

private struct VmuxWindowIDKey: EnvironmentKey {
    static let defaultValue = UUID()
}

extension EnvironmentValues {
    /// The window a view is in.
    var vmuxWindowID: UUID {
        get { self[VmuxWindowIDKey.self] }
        set { self[VmuxWindowIDKey.self] = newValue }
    }
}

/// Tells the store which NSWindow shows a given window ID, and when it gains focus or closes.
struct WindowTracker: NSViewRepresentable {
    let store: AppStore
    let windowID: UUID

    func makeCoordinator() -> Coordinator { Coordinator(store: store, windowID: windowID) }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async { [weak view] in
            if let window = view?.window { context.coordinator.attach(to: window) }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { [weak nsView] in
            if let window = nsView?.window { context.coordinator.attach(to: window) }
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        let store: AppStore
        let windowID: UUID
        private weak var window: NSWindow?

        init(store: AppStore, windowID: UUID) {
            self.store = store
            self.windowID = windowID
        }

        func attach(to window: NSWindow) {
            guard self.window !== window else { return }
            self.window = window
            guard store.registerWindow(windowID, window) else {
                window.close()
                return
            }
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(becameKey), name: NSWindow.didBecomeKeyNotification, object: window)
            center.addObserver(self, selector: #selector(willClose), name: NSWindow.willCloseNotification, object: window)
        }

        @objc private func becameKey() { store.windowBecameKey(windowID) }
        @objc private func willClose() {
            NotificationCenter.default.removeObserver(self)
            store.windowWillClose(windowID)
        }
    }
}
