import Foundation
import CoreGraphics

struct PinnedFolderItem: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    var path: String

    init(id: UUID = UUID(), name: String? = nil, path: String) {
        self.id = id
        self.path = path
        if let name, !name.isEmpty {
            self.name = name
        } else {
            let last = URL(fileURLWithPath: path).lastPathComponent
            self.name = last.isEmpty ? path : last
        }
    }

    var shortPath: String {
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}

struct DockAppItem: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    var appPath: String
    var bundleIdentifier: String?

    init(id: UUID = UUID(), name: String, appPath: String, bundleIdentifier: String? = nil) {
        self.id = id
        self.name = name
        self.appPath = appPath
        self.bundleIdentifier = bundleIdentifier
    }
}

struct CommandSnippet: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var title: String
    var command: String

    init(id: UUID = UUID(), title: String, command: String) {
        self.id = id
        self.title = title
        self.command = command
    }
}

struct PortToast: Identifiable, Equatable, Sendable {
    let id: UUID
    let workspaceID: UUID
    let port: Int
    let detectedAt: Date

    init(id: UUID = UUID(), workspaceID: UUID, port: Int, detectedAt: Date = Date()) {
        self.id = id
        self.workspaceID = workspaceID
        self.port = port
        self.detectedAt = detectedAt
    }
}

struct SystemResourceSnapshot: Equatable, Sendable {
    let cpuPercent: Int
    let memoryUsedGB: Double
    let memoryTotalGB: Double
}

struct DraggedTabState: Equatable, Sendable {
    let surfaceID: UUID
    let sourcePaneID: UUID
    let sourceWorkspaceID: UUID
    let title: String
    let kind: SurfaceKind
    let previewText: String
    var currentPoint: CGPoint
    var targetPaneID: UUID?
    var targetZone: PaneDropZone?
    var targetWorkspaceID: UUID?
    /// Over the empty part of the sidebar: dropping makes a new workspace for the tab.
    var targetNewWorkspace: Bool = false
}

struct PersistedSurface: Codable, Equatable, Sendable {
    let id: UUID
    let kind: SurfaceKind
    let customTitle: String?
    let cwd: String
    let urlString: String
    var scrollbackSnapshot: String? = nil
    var lastAgentProvider: String? = nil
    var lastAgentSessionID: String? = nil
    var autoResumeCommand: String? = nil
    /// Whether an agent was open in the pane when this was saved; decides if it is resumed.
    var agentActiveAtSave: Bool? = nil
    var browserProfile: String? = nil
    /// The options the agent session was started with.
    var lastAgentLaunchArgs: [String]? = nil
}

extension PersistedSurface {
    /// The single place a live surface is turned into its saved form.
    init(surface s: SurfaceModel, scrollbackSnapshot: String?) {
        self.init(
            id: s.id,
            kind: s.kind,
            customTitle: s.customTitle,
            cwd: s.cwd,
            urlString: s.urlString,
            scrollbackSnapshot: scrollbackSnapshot,
            lastAgentProvider: s.lastAgentProvider,
            lastAgentSessionID: s.lastAgentSessionID,
            autoResumeCommand: s.autoResumeCommand,
            // Only known for agents that report through hooks (those have a session ID).
            agentActiveAtSave: s.lastAgentSessionID == nil ? nil : (s.agentState != nil),
            browserProfile: s.browserProfile,
            lastAgentLaunchArgs: s.lastAgentLaunchArgs
        )
    }
}

struct PersistedPaneGroup: Codable, Equatable, Sendable {
    let id: UUID
    let selectedSurfaceID: UUID
    var surfaces: [PersistedSurface]
}

extension PersistedSurface {
    /// The same surface without its output text, which is stored in a file of its own.
    var withoutScrollback: PersistedSurface {
        var copy = self
        copy.scrollbackSnapshot = nil
        return copy
    }
}

extension PersistedWorkspace {
    /// Removes each pane's output text, handing it to `collect` on the way.
    func strippingScrollback(_ collect: (UUID, String) -> Void = { _, _ in }) -> PersistedWorkspace {
        var copy = self
        copy.panes = panes.map { pane in
            var p = pane
            p.surfaces = pane.surfaces.map { surface in
                if let text = surface.scrollbackSnapshot { collect(surface.id, text) }
                return surface.withoutScrollback
            }
            return p
        }
        return copy
    }
}

struct PersistedWorkspace: Codable, Equatable, Sendable {
    let id: UUID
    let customName: String?
    let isMarkedDone: Bool
    var groupName: String? = nil
    var notes: String? = nil
    var todos: [WorkspaceTodoItem]? = nil
    var sshHost: String? = nil
    var sshTransport: String? = nil
    let root: SplitNode
    let focusedPaneID: UUID
    var panes: [PersistedPaneGroup]
    /// The window this workspace was in; absent in files from before there were several.
    var windowID: UUID? = nil
}

struct PersistedAppState: Codable, Equatable, Sendable {
    var sidebarWidth: CGFloat
    var showSidebar: Bool
    var showRightSidebar: Bool? = nil
    var rightSidebarWidth: CGFloat? = nil
    var collapsedGroups: [String]? = nil
    var agentCommand: String
    var pinnedFolders: [PinnedFolderItem]
    var dockApps: [DockAppItem]
    var snippets: [CommandSnippet]
    var dailyTokensDate: String
    var dailyTokensTotal: Int
    var tokenResetCutoffTimestamp: Double?
    var selectedWorkspaceID: UUID?
    var workspaces: [PersistedWorkspace]
    /// Recently closed tabs and workspaces, so "reopen closed" still works after a restart.
    var closedHistory: [ClosedItemEntry]? = nil
    /// Open windows with their selection and position; absent in older files.
    var windows: [WindowLayout.Saved]? = nil
}

enum RightSidebarTab: String, CaseIterable, Sendable {
    case changes = "Changes"
    case files = "Files"
    case notes = "Notes"
    case agents = "Agents"
}

struct AgentRunItem: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var role: String
    var cli: String
    var workspaceID: UUID
    var paneID: UUID
    var surfaceID: UUID
    var status: String
    let startedAt: Date
}

struct AgentBusMessage: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let from: String
    let to: String
    let body: String
    let timestamp: Date
    var isRead: Bool
}

struct VmuxEventEntry: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let kind: String
    let detail: String
    let workspaceID: UUID?
    let timestamp: Date
}

enum ClosedItemEntry: Codable, Equatable, Sendable {
    case surface(PersistedSurface, workspaceID: UUID, paneID: UUID)
    case workspace(PersistedWorkspace)
}
