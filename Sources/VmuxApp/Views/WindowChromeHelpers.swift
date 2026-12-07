import AppKit
import SwiftUI

struct WindowConfigurator: NSViewRepresentable {
    let onFullScreenChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onFullScreenChange: onFullScreenChange)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async { [weak view] in
            guard let window = view?.window else { return }
            context.coordinator.attach(to: window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { [weak nsView] in
            guard let window = nsView?.window else { return }
            context.coordinator.attach(to: window)
        }
    }

    final class Coordinator: NSObject {
        let onFullScreenChange: (Bool) -> Void
        private weak var configuredWindow: NSWindow?

        init(onFullScreenChange: @escaping (Bool) -> Void) {
            self.onFullScreenChange = onFullScreenChange
        }

        func attach(to window: NSWindow) {
            guard configuredWindow !== window else { return }
            configuredWindow = window

            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.styleMask.insert(.fullSizeContentView)
            window.isMovableByWindowBackground = false
            window.appearance = NSAppearance(named: VmuxTheme.palette.isDark ? .darkAqua : .aqua)
            window.backgroundColor = NSColor.fromHex(VmuxTheme.palette.canvas)

            let isFS = window.styleMask.contains(.fullScreen)
            onFullScreenChange(isFS)

            NotificationCenter.default.addObserver(
                self,
                selector: #selector(didEnterFS),
                name: NSWindow.didEnterFullScreenNotification,
                object: window
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(didExitFS),
                name: NSWindow.didExitFullScreenNotification,
                object: window
            )
        }

        @objc private func didEnterFS() {
            onFullScreenChange(true)
        }

        @objc private func didExitFS() {
            onFullScreenChange(false)
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }
    }
}

/// Draggable titlebar background strip (supports dragging window & double-clicking to zoom)
struct WindowDragStripView: NSViewRepresentable {
    func makeNSView(context: Context) -> DragStripNSView {
        DragStripNSView(frame: .zero)
    }

    func updateNSView(_ nsView: DragStripNSView, context: Context) {}
}

final class DragStripNSView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            window?.performZoom(nil)
            return
        }
        window?.performDrag(with: event)
    }
}

/// Renders the exact macOS native folder icon for a filesystem directory
struct NativeFolderIconView: View {
    let path: String

    var body: some View {
        let icon: NSImage = {
            let safePath = FileManager.default.fileExists(atPath: path) ? path : NSHomeDirectory()
            let img = NSWorkspace.shared.icon(forFile: safePath)
            img.size = NSSize(width: 16, height: 16)
            return img
        }()

        Image(nsImage: icon)
            .resizable()
            .interpolation(.high)
            .frame(width: 16, height: 16)
    }
}
