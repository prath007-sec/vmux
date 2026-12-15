import AppKit
import SwiftUI

final class VmuxAppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (() -> Void)?
    var onShouldTerminate: (() -> Void)?
    private var signalSources: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.appearance = NSAppearance(named: VmuxTheme.palette.isDark ? .darkAqua : .aqua)
        NSApp.activate(ignoringOtherApps: true)
        // `kill` and Ctrl-C quit the normal way, so state is saved and the socket file removed.
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signalSources.append(source)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Windows close during quit; the store must know not to rearrange them.
        onShouldTerminate?()
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        onTerminate?()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

/// One window: the main view, told which window it is.
struct WindowRootView: View {
    let store: AppStore
    let windowID: UUID
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        MainWindowView(store: store, windowID: windowID)
            .environment(\.vmuxWindowID, windowID)
            .background(WindowTracker(store: store, windowID: windowID))
            .onAppear {
                store.openWindowAction = { id in openWindow(id: "main", value: id) }
                store.openMissingWindows()
                store.startDockBadge()
                store.startAutosave()
                TerminalDrop.log = { [weak store] text in store?.recordEvent("drop", detail: text) }
            }
    }
}

@main
struct VmuxApp: App {
    @NSApplicationDelegateAdaptor(VmuxAppDelegate.self) var appDelegate
    private let store = AppStore()

    var body: some Scene {
        WindowGroup("vmux", id: "main", for: UUID.self) { $windowID in
            WindowRootView(store: store, windowID: windowID ?? store.windowLayout.windowIDs[0])
                .frame(minWidth: 900, minHeight: 580)
                .onAppear {
                    appDelegate.onShouldTerminate = { [store] in
                        MainActor.assumeIsolated { store.isTerminating = true }
                    }
                    appDelegate.onTerminate = { [store] in
                        MainActor.assumeIsolated {
                            store.shutdown()
                        }
                    }
                }
        } defaultValue: {
            store.windowLayout.windowIDs[0]
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 820)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Workspace") {
                    _ = store.createWorkspace()
                }
                .keyboardShortcut(store.keyboardShortcut("new-workspace"))

                Button("New Workspace in Folder…") {
                    store.createWorkspaceChoosingFolder()
                }
                .keyboardShortcut(store.keyboardShortcut("new-workspace-in-folder"))

                Button("New Window") {
                    store.newWindow()
                }
                .keyboardShortcut(store.keyboardShortcut("new-window"))

                Button("Move Workspace to New Window") {
                    if let id = store.selectedWorkspaceID { store.moveWorkspaceToNewWindow(id) }
                }
                .keyboardShortcut(store.keyboardShortcut("move-workspace-to-new-window"))

                Button("New Terminal Tab") {
                    _ = store.addSurface(kind: .terminal)
                }
                .keyboardShortcut(store.keyboardShortcut("new-terminal-tab"))

                Button("New Gemini (agy) Tab") {
                    store.launchGeminiInCurrentPane()
                }
                .keyboardShortcut(store.keyboardShortcut("new-gemini-agy-tab"))

                Button("Connect SSH Workspace…") {
                    store.showSSHConnectSheet = true
                }
                .keyboardShortcut(store.keyboardShortcut("connect-ssh-workspace"))

                Button("New Immortal Terminal (local-tmux)") {
                    _ = store.createLocalTmuxSurface()
                }

                Divider()

                Button("Settings…") {
                    store.showSettingsSheet = true
                }
                .keyboardShortcut(store.keyboardShortcut("settings"))

                Button("Reload Configuration") {
                    store.reloadConfiguration()
                }
                .keyboardShortcut(store.keyboardShortcut("reload-configuration"))

                Divider()

                Button("Command Palette…") {
                    store.openCommandPalette(mode: .allCommands)
                }
                .keyboardShortcut(store.keyboardShortcut("command-palette"))

                Button("Saved Snippets & Commands…") {
                    store.snippetSearchQuery = ""
                    store.showSnippetsOverlay = true
                }
                .keyboardShortcut(store.keyboardShortcut("saved-snippets-commands"))

                Button("Go to Workspace…") {
                    store.openCommandPalette(mode: .workspacesOnly)
                }
                .keyboardShortcut(store.keyboardShortcut("go-to-workspace"))

                Divider()

                Button("Close Tab / Pane") {
                    store.closeFocusedSurface()
                }
                .keyboardShortcut(store.keyboardShortcut("close-tab-pane"))

                Button("Close Workspace") {
                    if let id = store.selectedWorkspaceID {
                        store.closeWorkspace(id)
                    }
                }
                .keyboardShortcut(store.keyboardShortcut("close-workspace"))
            }

            CommandMenu("Workspaces") {
                Button("Toggle Left Sidebar") {
                    store.showSidebar.toggle()
                }
                .keyboardShortcut(store.keyboardShortcut("toggle-left-sidebar"))

                Button("Toggle Right Diff & Inspector Sidebar") {
                    store.toggleRightSidebar()
                }
                .keyboardShortcut(store.keyboardShortcut("toggle-right-diff-inspector-sidebar"))

                Button("Workspace Notes & Todos") {
                    store.toggleRightSidebar(tab: .notes)
                }
                .keyboardShortcut(store.keyboardShortcut("workspace-notes-todos"))

                Button("Agent Inbox & Subagents") {
                    store.toggleRightSidebar(tab: .agents)
                }
                .keyboardShortcut(store.keyboardShortcut("agent-inbox-subagents"))

                Button("Fork Workspace") {
                    _ = store.forkWorkspace(store.selectedWorkspaceID, useGitWorktree: false)
                }

                Button("Reopen Closed Tab / Workspace") {
                    _ = store.reopenLastClosedItem()
                }
                .keyboardShortcut(store.keyboardShortcut("reopen-closed-tab-workspace"))

                Button("Rename Workspace…") {
                    store.startRenamingSelectedWorkspace()
                }
                .keyboardShortcut(store.keyboardShortcut("rename-workspace"))

                Button("Toggle Mark Workspace Done") {
                    store.toggleMarkSelectedWorkspaceDone()
                }
                .keyboardShortcut(store.keyboardShortcut("toggle-mark-workspace-done"))

                Button("Move Workspace Up") {
                    store.moveSelectedWorkspace(by: -1)
                }
                .keyboardShortcut(store.keyboardShortcut("move-workspace-up"))

                Button("Move Workspace Down") {
                    store.moveSelectedWorkspace(by: 1)
                }
                .keyboardShortcut(store.keyboardShortcut("move-workspace-down"))

                Button("Pin Current Folder") {
                    store.pinCurrentWorkspaceFolder()
                }

                Divider()

                Button("Back in Focus History") {
                    store.navigateBack()
                }
                .keyboardShortcut(store.keyboardShortcut("back-in-focus-history"))

                Button("Forward in Focus History") {
                    store.navigateForward()
                }
                .keyboardShortcut(store.keyboardShortcut("forward-in-focus-history"))

                Divider()

                ForEach(1...8, id: \.self) { num in
                    Button("Workspace \(num)") {
                        store.selectWorkspace(at: num - 1)
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(num)")), modifiers: .command)
                }
            }

            CommandMenu("Panes & Tabs") {
                Button("Split Right") {
                    _ = store.splitFocusedPane(direction: .horizontal)
                }
                .keyboardShortcut(store.keyboardShortcut("split-right"))

                Button("Split Down") {
                    _ = store.splitFocusedPane(direction: .vertical)
                }
                .keyboardShortcut(store.keyboardShortcut("split-down"))

                Button("Open Browser in Split") {
                    store.openBrowserInSplit()
                }
                .keyboardShortcut(store.keyboardShortcut("open-browser-in-split"))

                Button("Focus Browser Address Bar") {
                    store.focusAddressBarIfBrowser()
                }
                .keyboardShortcut(store.keyboardShortcut("focus-browser-address-bar"))

                Button("Browser Back") {
                    store.browserBackIfFocused()
                }
                .keyboardShortcut(store.keyboardShortcut("browser-back"))

                Button("Browser Forward") {
                    store.browserForwardIfFocused()
                }
                .keyboardShortcut(store.keyboardShortcut("browser-forward"))

                Divider()

                Button("Next Tab") {
                    store.cycleSurfaceInFocusedPane(delta: 1)
                }
                .keyboardShortcut(store.keyboardShortcut("next-tab"))

                Button("Previous Tab") {
                    store.cycleSurfaceInFocusedPane(delta: -1)
                }
                .keyboardShortcut(store.keyboardShortcut("previous-tab"))

                Button("Rename Tab…") {
                    store.startRenamingFocusedSurface()
                }
                .keyboardShortcut(store.keyboardShortcut("rename-tab"))

                Divider()

                Button("Focus Pane Left") {
                    store.moveFocusDirectionally(.left)
                }
                .keyboardShortcut(store.keyboardShortcut("focus-pane-left"))

                Button("Focus Pane Right") {
                    store.moveFocusDirectionally(.right)
                }
                .keyboardShortcut(store.keyboardShortcut("focus-pane-right"))

                Button("Focus Pane Up") {
                    store.moveFocusDirectionally(.up)
                }
                .keyboardShortcut(store.keyboardShortcut("focus-pane-up"))

                Button("Focus Pane Down") {
                    store.moveFocusDirectionally(.down)
                }
                .keyboardShortcut(store.keyboardShortcut("focus-pane-down"))

                Divider()

                Button("Resize Pane Left") {
                    store.resizeFocusedSplit(axis: .horizontal, delta: -0.05)
                }
                .keyboardShortcut(store.keyboardShortcut("resize-pane-left"))

                Button("Resize Pane Right") {
                    store.resizeFocusedSplit(axis: .horizontal, delta: 0.05)
                }
                .keyboardShortcut(store.keyboardShortcut("resize-pane-right"))

                Button("Resize Pane Up") {
                    store.resizeFocusedSplit(axis: .vertical, delta: -0.05)
                }
                .keyboardShortcut(store.keyboardShortcut("resize-pane-up"))

                Button("Resize Pane Down") {
                    store.resizeFocusedSplit(axis: .vertical, delta: 0.05)
                }
                .keyboardShortcut(store.keyboardShortcut("resize-pane-down"))

                Button("Toggle Pane Zoom") {
                    store.toggleZoomFocusedPane()
                }
                .keyboardShortcut(store.keyboardShortcut("toggle-pane-zoom"))

                Button("Equalize Splits") {
                    store.equalizeFocusedSplits()
                }
                .keyboardShortcut(store.keyboardShortcut("equalize-splits"))

                Button("Flash Focused Panel") {
                    store.flashFocusedPane()
                }
                .keyboardShortcut(store.keyboardShortcut("flash-focused-panel"))

                Divider()

                Button("Find in Terminal / Browser") {
                    store.openFindBar()
                }
                .keyboardShortcut(store.keyboardShortcut("find-in-terminal-browser"))

                Button("Search All Panes…") {
                    store.openCommandPalette(mode: .searchPanes)
                }
                .keyboardShortcut(store.keyboardShortcut("search-all-panes"))

                Button("Find Next") {
                    if store.showFindBar {
                        store.runFindSearch(forward: true)
                    }
                }
                .keyboardShortcut(store.keyboardShortcut("find-next"))

                Button("Find Previous") {
                    if store.showFindBar {
                        store.runFindSearch(forward: false)
                    }
                }
                .keyboardShortcut(store.keyboardShortcut("find-previous"))

                Divider()

                Button("Clear Scrollback") {
                    store.clearFocusedScrollback()
                }
                .keyboardShortcut(store.keyboardShortcut("clear-scrollback"))

                Button("Increase Font Size") {
                    store.adjustFontSize(delta: 1)
                }
                .keyboardShortcut(store.keyboardShortcut("increase-font-size"))

                Button("Decrease Font Size") {
                    store.adjustFontSize(delta: -1)
                }
                .keyboardShortcut(store.keyboardShortcut("decrease-font-size"))

                Button("Reset Font Size") {
                    store.resetFontSize()
                }
                .keyboardShortcut(store.keyboardShortcut("reset-font-size"))
            }

            CommandMenu("Notifications") {
                Button("Show Notifications") {
                    store.showNotificationsPopover.toggle()
                }
                .keyboardShortcut(store.keyboardShortcut("show-notifications"))

                Button("Jump to Latest Unread") {
                    store.jumpToLatestUnreadNotification()
                }
                .keyboardShortcut(store.keyboardShortcut("jump-to-latest-unread"))

                Button("Jump to Next Agent Needing Input") {
                    store.jumpToNextAgentNeedingInput()
                }
                .keyboardShortcut(store.keyboardShortcut("jump-to-next-agent-needing-input"))

                Button("Toggle Read / Unread") {
                    store.toggleUnreadOnFocusedSurface()
                }
                .keyboardShortcut(store.keyboardShortcut("toggle-read-unread"))

                Button("Clear All Notifications") {
                    store.clearAllNotifications()
                }
            }

            CommandGroup(replacing: .help) {
                Button("vmux Keyboard Shortcuts") {
                    store.showShortcutsSheet = true
                }
            }
        }
    }
}
