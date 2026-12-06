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
}

struct PersistedSurface: Codable, Equatable, Sendable {
    let id: UUID
    let kind: SurfaceKind
    let customTitle: String?
    let cwd: String
    let urlString: String
    var scrollbackSnapshot: String? = nil
}

struct PersistedPaneGroup: Codable, Equatable, Sendable {
    let id: UUID
    let selectedSurfaceID: UUID
    let surfaces: [PersistedSurface]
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
    let panes: [PersistedPaneGroup]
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
}

enum RightSidebarTab: String, CaseIterable, Sendable {
    case changes = "Changes"
    case files = "Files"
    case notes = "Notes"
}

enum ClosedItemEntry: Sendable {
    case surface(PersistedSurface, workspaceID: UUID, paneID: UUID)
    case workspace(PersistedWorkspace)
}
