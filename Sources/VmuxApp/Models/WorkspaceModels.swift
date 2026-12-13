import Foundation
import VmuxProtocol
import Observation

enum SurfaceKind: String, Codable, Sendable {
    case terminal
    case browser
}

enum PRCIStatus: String, Codable, Equatable, Sendable {
    case none, passing, failing, pending
}

struct WorkspacePRInfo: Codable, Equatable, Sendable {
    let number: Int
    let state: String
    let url: String
    let ciStatus: PRCIStatus
    /// Names of the checks that failed; nil in state saved by older versions.
    var failingChecks: [String]? = nil
}

struct WorkspaceTodoItem: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var text: String
    var isDone: Bool

    init(id: UUID = UUID(), text: String, isDone: Bool = false) {
        self.id = id
        self.text = text
        self.isDone = isDone
    }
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
    /// Browser panes only: the named profile whose cookies and storage the pane uses.
    var browserProfile: String? = nil
    var needsAttention: Bool = false
    var attentionReason: String?
    var childPID: pid_t?
    var isProcessRunning: Bool = true
    var customCommand: String?
    var detectedTokens: Int = 0
    var contextPercent: Double? = nil
    var detectedModel: String? = nil
    var prInfo: WorkspacePRInfo? = nil
    var lastAgentProvider: String? = nil
    var lastAgentSessionID: String? = nil
    var autoResumeCommand: String? = nil
    /// True once this pane's shell has reported in; its cwd is then pushed, not polled.
    var shellReportsActive: Bool = false
    /// Whether the shell is running a command (true) or waiting at its prompt (false).
    var isCommandRunning: Bool = false
    var ttyName: String? = nil
    var lastExitCode: Int? = nil
    /// What the agent running in this pane is doing; nil when no agent has reported in.
    var agentState: AgentState? = nil
    /// Set on a pane an agent opened for a teammate: the pane of the agent that opened it.
    var subagentOf: UUID? = nil {
        didSet { if subagentOf != nil, oldValue == nil { subagentSince = Date() } }
    }
    /// When the pane was opened for a subagent.
    var subagentSince: Date? = nil
    /// A subagent pane whose agent has ended at least one turn.
    var subagentFinishedATurn: Bool = false
    /// The options the pane's agent session was started with, for resuming it.
    var lastAgentLaunchArgs: [String]? = nil
    /// Which agent is running in the pane, when one is recognised.
    var agentBrand: AgentBrand? = nil
    /// The agent's latest words to the user (its closing message, or what it is asking).
    var agentMessage: String? = nil
    /// When `agentState` last changed.
    var agentStateSince: Date? = nil
    func setAgentState(_ state: AgentState?) {
        guard state != agentState else { return }
        agentState = state
        agentStateSince = state == nil ? nil : Date()
    }
    /// Forgets everything the shell and agent pushed; used when the pane's process is replaced
    /// or exits, because nothing will report for it again.
    func resetReportedState() {
        shellReportsActive = false
        isCommandRunning = false
        setAgentState(nil)
    }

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
        // A pane started straight into an agent (New Agent Tab, a resumed session) never
        // reports a command from a shell, so recognise it here.
        self.agentBrand = customCommand.flatMap(AgentBrand.identify(commandLine:))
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
            // An agent names its terminal after the task in hand; show that while it runs.
            if agentState != nil || agentBrand != nil, let terminalTitle, !terminalTitle.isEmpty { return terminalTitle }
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
    var groupName: String? = nil
    var notes: String = ""
    var todos: [WorkspaceTodoItem] = []
    var sshHost: String? = nil
    var sshTransport: String? = nil
    var forwardedPorts: [Int] = []
    /// Short labelled values set by scripts and agents (`vmux set-status`), shown in the sidebar.
    var statusEntries: [String: String] = [:]
    /// 0...1 while a script reports progress (`vmux set-progress`), otherwise nil.
    var progress: Double? = nil
    var progressLabel: String? = nil
    /// Set on a sub-workspace: the workspace it is nested under.
    var parentWorkspaceID: UUID? = nil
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
