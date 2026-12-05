import Foundation
import Observation

enum SurfaceKind: String, Codable, Sendable {
    case terminal
    case browser
}

/// A Surface is an individual tab inside a Pane (either a Terminal or an embedded Browser).
@Observable
final class SurfaceModel: Identifiable {
    let id: UUID
    let shortNumber: Int
    var kind: SurfaceKind
    var customTitle: String?
    var terminalTitle: String?
    var cwd: String
    var gitBranch: String?
    var gitDirty: Bool = false
    var listeningPorts: [Int] = []
    var lastOutputLine: String = ""
    var urlString: String
    var pageTitle: String?
    var needsAttention: Bool = false
    var attentionReason: String?
    var childPID: pid_t?
    var isProcessRunning: Bool = true
    var customCommand: String?
    var detectedTokens: Int = 0
    var contextPercent: Double? = nil
    var detectedModel: String? = nil

    init(
        id: UUID = UUID(),
        shortNumber: Int,
        kind: SurfaceKind = .terminal,
        customTitle: String? = nil,
        cwd: String = NSHomeDirectory(),
        urlString: String = "https://www.google.com",
        customCommand: String? = nil
    ) {
        self.id = id
        self.shortNumber = shortNumber
        self.kind = kind
        self.customTitle = customTitle
        self.cwd = cwd
        self.urlString = urlString
        self.customCommand = customCommand
    }

    var shortCWD: String {
        let home = NSHomeDirectory()
        if cwd == home { return "~" }
        if cwd.hasPrefix(home + "/") {
            return "~" + cwd.dropFirst(home.count)
        }
        return cwd
    }

    var folderDisplayName: String {
        let home = NSHomeDirectory()
        if cwd == home { return "~" }
        let last = URL(fileURLWithPath: cwd).lastPathComponent
        return last.isEmpty ? cwd : last
    }

    var displayTitle: String {
        if let customTitle, !customTitle.isEmpty {
            return customTitle
        }
        switch kind {
        case .terminal:
            return folderDisplayName
        case .browser:
            if let pageTitle, !pageTitle.isEmpty {
                return pageTitle
            }
            if let host = URL(string: urlString)?.host, !host.isEmpty {
                if let port = URL(string: urlString)?.port {
                    return "\(host):\(port)"
                }
                return host
            }
            return "Browser"
        }
    }
}

/// A Pane is a split container inside a Workspace that holds one or more Surfaces (tabs).
@Observable
final class PaneGroupModel: Identifiable {
    let id: UUID
    let shortNumber: Int
    var surfaceIDs: [UUID]
    var selectedSurfaceID: UUID

    init(id: UUID = UUID(), shortNumber: Int, initialSurfaceID: UUID) {
        self.id = id
        self.shortNumber = shortNumber
        self.surfaceIDs = [initialSurfaceID]
        self.selectedSurfaceID = initialSurfaceID
    }
}

struct VmuxNotification: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let workspaceID: UUID
    let paneID: UUID
    let surfaceID: UUID
    let title: String
    let body: String
    let timestamp: Date
    var isRead: Bool
    let source: String

    init(
        id: UUID = UUID(),
        workspaceID: UUID,
        paneID: UUID,
        surfaceID: UUID,
        title: String,
        body: String,
        timestamp: Date = Date(),
        isRead: Bool = false,
        source: String = "osc"
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.paneID = paneID
        self.surfaceID = surfaceID
        self.title = title
        self.body = body
        self.timestamp = timestamp
        self.isRead = isRead
        self.source = source
    }
}

struct FocusHistoryEntry: Equatable {
    let workspaceID: UUID
    let paneID: UUID
    let surfaceID: UUID
}

@Observable
final class WorkspaceModel: Identifiable {
    let id: UUID
    let shortNumber: Int
    var customName: String?
    var isMarkedDone: Bool = false
    var root: SplitNode
    var focusedPaneID: UUID
    var zoomedPaneID: UUID?
    let createdAt: Date

    init(
        id: UUID = UUID(),
        shortNumber: Int,
        customName: String? = nil,
        initialPaneID: UUID,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.shortNumber = shortNumber
        self.customName = customName
        self.root = .leaf(paneID: initialPaneID)
        self.focusedPaneID = initialPaneID
        self.createdAt = createdAt
    }

    var paneIDs: [UUID] {
        root.allPaneIDs
    }
}
