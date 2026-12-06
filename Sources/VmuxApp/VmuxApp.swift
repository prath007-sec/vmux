import AppKit
import SwiftUI

final class VmuxAppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        onTerminate?()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct VmuxApp: App {
    @NSApplicationDelegateAdaptor(VmuxAppDelegate.self) var appDelegate
    private let store = AppStore()

    var body: some Scene {
        WindowGroup("vmux") {
            MainWindowView(store: store)
                .frame(minWidth: 900, minHeight: 580)
                .onAppear {
                    appDelegate.onTerminate = { [store] in
                        MainActor.assumeIsolated {
                            store.shutdown()
                        }
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 820)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Workspace") {
                    _ = store.createWorkspace()
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("New Workspace in Folder…") {
                    store.createWorkspaceChoosingFolder()
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])

                Button("New Terminal Tab") {
                    _ = store.addSurface(kind: .terminal)
                }
                .keyboardShortcut("t", modifiers: .command)

                Button("New Gemini (agy) Tab") {
                    store.launchGeminiInCurrentPane()
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])

                Button("Connect SSH Workspace…") {
                    store.showSSHConnectSheet = true
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])

                Button("New Immortal Terminal (local-tmux)") {
                    _ = store.createLocalTmuxSurface()
                }

                Divider()

                Button("Settings…") {
                    store.showSettingsSheet = true
                }
                .keyboardShortcut(",", modifiers: .command)

                Button("Reload Configuration") {
                    store.reloadConfiguration()
                }
                .keyboardShortcut(",", modifiers: [.command, .shift])

                Divider()

                Button("Command Palette…") {
                    store.openCommandPalette(mode: .allCommands)
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])

                Button("Saved Snippets & Commands…") {
                    store.snippetSearchQuery = ""
                    store.showSnippetsOverlay = true
                }
                .keyboardShortcut("k", modifiers: [.command, .shift])

                Button("Go to Workspace…") {
                    store.openCommandPalette(mode: .workspacesOnly)
                }
                .keyboardShortcut("p", modifiers: .command)

                Divider()

                Button("Close Tab / Pane") {
                    store.closeFocusedSurface()
                }
                .keyboardShortcut("w", modifiers: .command)

                Button("Close Workspace") {
                    if let id = store.selectedWorkspaceID {
                        store.closeWorkspace(id)
                    }
                }
                .keyboardShortcut("w", modifiers: [.command, .shift])
            }

            CommandMenu("Workspaces") {
                Button("Toggle Left Sidebar") {
                    store.showSidebar.toggle()
                }
                .keyboardShortcut("b", modifiers: .command)

                Button("Toggle Right Diff & Inspector Sidebar") {
                    store.toggleRightSidebar()
                }
                .keyboardShortcut("b", modifiers: [.command, .option])

                Button("Workspace Notes & Todos") {
                    store.toggleRightSidebar(tab: .notes)
                }
                .keyboardShortcut("e", modifiers: [.command, .option])

                Button("Agent Inbox & Subagents") {
                    store.toggleRightSidebar(tab: .agents)
                }
                .keyboardShortcut("a", modifiers: [.command, .option])

                Button("Fork Workspace") {
                    _ = store.forkWorkspace(store.selectedWorkspaceID, useGitWorktree: false)
                }

                Button("Reopen Closed Tab / Workspace") {
                    _ = store.reopenLastClosedItem()
                }
                .keyboardShortcut("t", modifiers: [.command, .shift])

                Button("Rename Workspace…") {
                    store.startRenamingSelectedWorkspace()
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])

                Button("Toggle Mark Workspace Done") {
                    store.toggleMarkSelectedWorkspaceDone()
                }
                .keyboardShortcut(";", modifiers: .command)

                Button("Pin Current Folder") {
                    store.pinCurrentWorkspaceFolder()
                }

                Divider()

                Button("Back in Focus History") {
                    store.navigateBack()
                }
                .keyboardShortcut("[", modifiers: [.command, .control])

                Button("Forward in Focus History") {
                    store.navigateForward()
                }
                .keyboardShortcut("]", modifiers: [.command, .control])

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
                .keyboardShortcut("d", modifiers: .command)

                Button("Split Down") {
                    _ = store.splitFocusedPane(direction: .vertical)
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])

                Button("Open Browser in Split") {
                    store.openBrowserInSplit()
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])

                Button("Focus Browser Address Bar") {
                    store.focusAddressBarIfBrowser()
                }
                .keyboardShortcut("l", modifiers: .command)

                Button("Browser Back") {
                    store.browserBackIfFocused()
                }
                .keyboardShortcut("[", modifiers: .command)

                Button("Browser Forward") {
                    store.browserForwardIfFocused()
                }
                .keyboardShortcut("]", modifiers: .command)

                Divider()

                Button("Next Tab") {
                    store.cycleSurfaceInFocusedPane(delta: 1)
                }
                .keyboardShortcut("]", modifiers: [.command, .shift])

                Button("Previous Tab") {
                    store.cycleSurfaceInFocusedPane(delta: -1)
                }
                .keyboardShortcut("[", modifiers: [.command, .shift])

                Button("Rename Tab…") {
                    store.startRenamingFocusedSurface()
                }
                .keyboardShortcut("r", modifiers: .command)

                Divider()

                Button("Focus Pane Left") {
                    store.moveFocusDirectionally(.left)
                }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])

                Button("Focus Pane Right") {
                    store.moveFocusDirectionally(.right)
                }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])

                Button("Focus Pane Up") {
                    store.moveFocusDirectionally(.up)
                }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])

                Button("Focus Pane Down") {
                    store.moveFocusDirectionally(.down)
                }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])

                Divider()

                Button("Resize Pane Left") {
                    store.resizeFocusedSplit(axis: .horizontal, delta: -0.05)
                }
                .keyboardShortcut("h", modifiers: [.control, .shift])

                Button("Resize Pane Right") {
                    store.resizeFocusedSplit(axis: .horizontal, delta: 0.05)
                }
                .keyboardShortcut("l", modifiers: [.control, .shift])

                Button("Resize Pane Up") {
                    store.resizeFocusedSplit(axis: .vertical, delta: -0.05)
                }
                .keyboardShortcut("k", modifiers: [.control, .shift])

                Button("Resize Pane Down") {
                    store.resizeFocusedSplit(axis: .vertical, delta: 0.05)
                }
                .keyboardShortcut("j", modifiers: [.control, .shift])

                Button("Toggle Pane Zoom") {
                    store.toggleZoomFocusedPane()
                }
                .keyboardShortcut(.return, modifiers: [.command, .shift])

                Button("Equalize Splits") {
                    store.equalizeFocusedSplits()
                }
                .keyboardShortcut("=", modifiers: [.command, .control])

                Button("Flash Focused Panel") {
                    store.flashFocusedPane()
                }
                .keyboardShortcut("h", modifiers: [.command, .shift])

                Divider()

                Button("Find in Terminal / Browser") {
                    store.openFindBar()
                }
                .keyboardShortcut("f", modifiers: .command)

                Button("Find Next") {
                    if store.showFindBar {
                        store.runFindSearch(forward: true)
                    }
                }
                .keyboardShortcut("g", modifiers: .command)

                Button("Find Previous") {
                    if store.showFindBar {
                        store.runFindSearch(forward: false)
                    }
                }
                .keyboardShortcut("g", modifiers: [.command, .option])

                Divider()

                Button("Clear Scrollback") {
                    store.clearFocusedScrollback()
                }
                .keyboardShortcut("k", modifiers: .command)

                Button("Increase Font Size") {
                    store.adjustFontSize(delta: 1)
                }
                .keyboardShortcut("=", modifiers: .command)

                Button("Decrease Font Size") {
                    store.adjustFontSize(delta: -1)
                }
                .keyboardShortcut("-", modifiers: .command)

                Button("Reset Font Size") {
                    store.resetFontSize()
                }
                .keyboardShortcut("0", modifiers: .command)
            }

            CommandMenu("Notifications") {
                Button("Show Notifications") {
                    store.showNotificationsPopover.toggle()
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])

                Button("Jump to Latest Unread") {
                    store.jumpToLatestUnreadNotification()
                }
                .keyboardShortcut("u", modifiers: [.command, .shift])

                Button("Toggle Read / Unread") {
                    store.toggleUnreadOnFocusedSurface()
                }
                .keyboardShortcut("u", modifiers: [.command, .option])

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
