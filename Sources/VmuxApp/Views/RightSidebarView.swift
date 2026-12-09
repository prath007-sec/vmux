import SwiftUI
import VmuxProtocol

struct RightSidebarView: View {
    @Bindable var store: AppStore
    @Environment(\.vmuxWindowID) private var windowID

    var body: some View {
        VStack(spacing: 0) {
            // Top bar aligned with mainTitlebar
            HStack(spacing: 6) {
                ForEach(RightSidebarTab.allCases, id: \.self) { tab in
                    let isSelected = (store.rightSidebarTab == tab)
                    Button {
                        store.rightSidebarTab = tab
                        if tab == .changes {
                            store.refreshDiffInspector()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(tab.rawValue)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                            if tab == .changes && !store.gitChangedFiles.isEmpty {
                                Text("\(store.gitChangedFiles.count)")
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .padding(.horizontal, 4.5)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(isSelected ? Color.white.opacity(0.22) : VmuxTheme.activeWorkspaceBlue.opacity(0.25)))
                            }
                        }
                        .foregroundStyle(isSelected ? .white : VmuxTheme.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(isSelected ? VmuxTheme.activeWorkspaceBlue : Color.clear)
                        )
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 4)

                Button {
                    store.refreshDiffInspector()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(VmuxTheme.iconSecondary)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help("Refresh Inspector")
            }
            .padding(.horizontal, 10)
            .frame(height: VmuxTheme.titlebarHeight)
            .background(VmuxTheme.titlebarBg)

            Rectangle().fill(VmuxTheme.divider).frame(height: 1)

            switch store.rightSidebarTab {
            case .changes:
                diffChangesView
            case .files:
                fileTreeInspectorView
            case .notes:
                notesAndTodosView
            case .agents:
                agentsInboxView
            }
        }
        .background(VmuxTheme.sidebarBg)
    }

    // MARK: - Changes / Diff Sidecar

    private var diffChangesView: some View {
        VStack(spacing: 0) {
            if store.gitChangedFiles.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 22))
                        .foregroundStyle(VmuxTheme.green.opacity(0.8))
                    Text("Working tree clean")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(VmuxTheme.textPrimary)
                    Text("Modified, staged, or untracked files in this workspace appear here for instant review.")
                        .font(.system(size: 11))
                        .foregroundStyle(VmuxTheme.textMuted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 18)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(store.gitChangedFiles) { file in
                            let isSelected = (store.selectedDiffFilePath == file.path)
                            Button {
                                store.selectDiffFile(file)
                            } label: {
                                HStack(spacing: 7) {
                                    Text(file.status)
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .foregroundStyle(badgeColor(for: file.status))
                                        .frame(width: 14)

                                    Text(file.path)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(VmuxTheme.textPrimary)
                                        .lineLimit(1)
                                        .truncationMode(.head)

                                    Spacer(minLength: 4)

                                    if file.added > 0 {
                                        Text("+\(file.added)")
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(VmuxTheme.green)
                                    }
                                    if file.deleted > 0 {
                                        Text("-\(file.deleted)")
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(VmuxTheme.red)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 5)
                                        .fill(isSelected ? VmuxTheme.activeWorkspaceBlue.opacity(0.35) : VmuxTheme.rowHoverBg.opacity(0.6))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(8)
                }
                .frame(maxHeight: 190)

                Rectangle().fill(VmuxTheme.divider).frame(height: 1)

                ScrollView([.horizontal, .vertical]) {
                    VStack(alignment: .leading, spacing: 0) {
                        let file = store.selectedDiffFilePath ?? ""
                        ForEach(DiffLine.parse(store.selectedDiffText), id: \.index) { diffLine in
                            let line = diffLine.text
                            Text(line.isEmpty ? " " : line)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(diffLineTextColor(line))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 1)
                                .background(diffLineBgColor(line))
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if diffLine.isCommentable { store.beginReviewComment(onLine: diffLine.index) }
                                }
                                .help(diffLine.isCommentable ? "Click to comment on this line" : "")

                            let number = diffLine.newLine ?? diffLine.oldLine
                            ForEach(store.reviewComments.filter { $0.file == file && $0.line == number && $0.removed == (diffLine.kind == .removed) && diffLine.isCommentable }) { comment in
                                HStack(alignment: .top, spacing: 6) {
                                    Image(systemName: "text.bubble.fill")
                                        .font(.system(size: 10))
                                        .foregroundStyle(VmuxTheme.amber)
                                    Text(comment.comment)
                                        .font(.system(size: 11))
                                        .foregroundStyle(VmuxTheme.textPrimary)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 4)
                                    Button {
                                        store.removeReviewComment(comment.id)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 8.5, weight: .bold))
                                            .foregroundStyle(VmuxTheme.textMuted)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Remove comment")
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .frame(width: 300, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 5).fill(VmuxTheme.amber.opacity(0.14)))
                                .padding(.leading, 18)
                                .padding(.vertical, 2)
                            }

                            if store.reviewDraftLine == diffLine.index {
                                HStack(spacing: 6) {
                                    TextField("Comment for the agent…", text: $store.reviewDraftText, onCommit: {
                                        store.commitReviewComment()
                                    })
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 11))
                                    .foregroundStyle(VmuxTheme.textPrimary)
                                    Button("Add") { store.commitReviewComment() }
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(VmuxTheme.activeWorkspaceBlue)
                                        .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .frame(width: 300)
                                .background(RoundedRectangle(cornerRadius: 5).fill(VmuxTheme.panelBg))
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(VmuxTheme.activeWorkspaceBlue.opacity(0.7), lineWidth: 1))
                                .padding(.leading, 18)
                                .padding(.vertical, 2)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
                }
                .background(VmuxTheme.canvasBg)

                if !store.reviewComments.isEmpty {
                    Rectangle().fill(VmuxTheme.divider).frame(height: 1)
                    HStack(spacing: 8) {
                        Text(store.reviewComments.count == 1 ? "1 comment" : "\(store.reviewComments.count) comments")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(VmuxTheme.textSecondary)
                        Spacer()
                        Button("Clear") { store.reviewComments.removeAll() }
                            .font(.system(size: 11))
                            .foregroundStyle(VmuxTheme.textSecondary)
                            .buttonStyle(.plain)
                        Button("Send to Agent") { store.sendReviewComments() }
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 5).fill(VmuxTheme.activeWorkspaceBlue))
                            .buttonStyle(.plain)
                            .help("Sends every comment to this workspace's agent as one message")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(VmuxTheme.sidebarBg)
                }
            }
        }
    }

    private func badgeColor(for status: String) -> Color {
        switch status {
        case "A", "?": return VmuxTheme.green
        case "D": return VmuxTheme.red
        default: return VmuxTheme.amber
        }
    }

    private func diffLineTextColor(_ line: String) -> Color {
        if line.hasPrefix("+") && !line.hasPrefix("+++") {
            return VmuxTheme.palette.isDark ? Color(hex: "#8CE99A") : Color(hex: "#116329")
        }
        if line.hasPrefix("-") && !line.hasPrefix("---") {
            return VmuxTheme.palette.isDark ? Color(hex: "#FFA8A8") : Color(hex: "#A40E26")
        }
        if line.hasPrefix("@@") {
            return VmuxTheme.palette.isDark ? Color(hex: "#74C0FC") : Color(hex: "#0550AE")
        }
        if line.hasPrefix("diff ") || line.hasPrefix("---") || line.hasPrefix("+++") {
            return VmuxTheme.textMuted
        }
        return VmuxTheme.textPrimary
    }

    private func diffLineBgColor(_ line: String) -> Color {
        if line.hasPrefix("+") && !line.hasPrefix("+++") {
            return VmuxTheme.palette.isDark ? Color(hex: "#183320").opacity(0.7) : Color(hex: "#DAFBE1")
        }
        if line.hasPrefix("-") && !line.hasPrefix("---") {
            return VmuxTheme.palette.isDark ? Color(hex: "#381B1E").opacity(0.7) : Color(hex: "#FFEBE9")
        }
        if line.hasPrefix("@@") {
            return VmuxTheme.palette.isDark ? Color(hex: "#1A273B").opacity(0.65) : Color(hex: "#DDF4FF")
        }
        return Color.clear
    }

    // MARK: - Files Explorer

    private var fileTreeInspectorView: some View {
        let rootPath = store.focusedSurface(in: windowID)?.cwd ?? NSHomeDirectory()
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                NativeFolderIconView(path: rootPath)
                    .scaleEffect(0.85)
                Text(store.focusedSurface(in: windowID)?.shortCWD ?? "~")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(VmuxTheme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)

            Rectangle().fill(VmuxTheme.divider).frame(height: 1)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    DirectoryBranchView(store: store, path: rootPath, depth: 0)
                }
                .padding(6)
            }
            .frame(maxHeight: store.previewedFilePath == nil ? .infinity : 230)

            if let previewPath = store.previewedFilePath {
                Rectangle().fill(VmuxTheme.divider).frame(height: 1)

                HStack {
                    Text(URL(fileURLWithPath: previewPath).lastPathComponent)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(VmuxTheme.textPrimary)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        store.previewedFilePath = nil
                        store.previewedFileText = ""
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(VmuxTheme.textMuted)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(VmuxTheme.tabBarBg)

                ScrollView([.horizontal, .vertical]) {
                    Text(store.previewedFileText)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(VmuxTheme.textPrimary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .background(VmuxTheme.canvasBg)
            }
        }
    }

    // MARK: - Workspace Notes & Checklist

    private var notesAndTodosView: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let ws = store.selectedWorkspace(in: windowID) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("WORKSPACE NOTES")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(VmuxTheme.textMuted)

                    TextEditor(text: Binding(
                        get: { ws.notes },
                        set: { newVal in
                            ws.notes = newVal
                            store.savePersistedState()
                        }
                    ))
                    .font(.system(size: 12))
                    .scrollContentBackground(.hidden)
                    .foregroundStyle(VmuxTheme.textPrimary)
                    .padding(6)
                    .frame(height: 140)
                    .background(RoundedRectangle(cornerRadius: 6).fill(VmuxTheme.canvasBg))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(VmuxTheme.divider, lineWidth: 1))
                }

                Rectangle().fill(VmuxTheme.divider).frame(height: 1)

                VStack(alignment: .leading, spacing: 6) {
                    Text("CHECKLIST")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(VmuxTheme.textMuted)

                    HStack(spacing: 6) {
                        TextField("Add todo item…", text: $store.newTodoDraft, onCommit: {
                            store.addTodoToSelectedWorkspace()
                        })
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(VmuxTheme.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 5).fill(VmuxTheme.canvasBg))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(VmuxTheme.divider, lineWidth: 1))

                        Button("Add") {
                            store.addTodoToSelectedWorkspace()
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 5).fill(VmuxTheme.activeWorkspaceBlue))
                        .buttonStyle(.plain)
                    }

                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(ws.todos) { item in
                                HStack(spacing: 7) {
                                    Button {
                                        store.toggleTodo(item.id, in: ws.id)
                                    } label: {
                                        Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 13))
                                            .foregroundStyle(item.isDone ? VmuxTheme.green : VmuxTheme.textMuted)
                                    }
                                    .buttonStyle(.plain)

                                    Text(item.text)
                                        .font(.system(size: 12))
                                        .strikethrough(item.isDone)
                                        .foregroundStyle(item.isDone ? VmuxTheme.textMuted : VmuxTheme.textPrimary)
                                        .frame(maxWidth: .infinity, alignment: .leading)

                                    Button {
                                        store.deleteTodo(item.id, in: ws.id)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(VmuxTheme.textMuted)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 4)
                                .background(RoundedRectangle(cornerRadius: 5).fill(VmuxTheme.rowHoverBg.opacity(0.5)))
                            }
                        }
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Agents Inbox & Events Feed

    private var agentsInboxView: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text("SPAWN SUBAGENT SPLIT")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(VmuxTheme.textMuted)

                HStack(spacing: 6) {
                    TextField("Role (e.g. tester, auth)", text: $store.newSubagentRoleDraft, onCommit: {
                        store.spawnSubagentFromUI()
                    })
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(VmuxTheme.textPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 5).fill(VmuxTheme.canvasBg))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(VmuxTheme.divider, lineWidth: 1))

                    Button("Split Right") {
                        store.spawnSubagentFromUI()
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 5).fill(VmuxTheme.activeWorkspaceBlue))
                    .buttonStyle(.plain)
                }
            }

            Rectangle().fill(VmuxTheme.divider).frame(height: 1)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    let agents = store.agentEntries
                    let waiting = agents.filter { $0.state == .needsInput }.count
                    HStack(spacing: 6) {
                        Text("AGENTS (\(agents.count))")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(VmuxTheme.textMuted)
                        Spacer()
                        if waiting > 0 {
                            Button("Next waiting (\(waiting))") { store.jumpToNextAgentNeedingInput() }
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(VmuxTheme.amber)
                                .buttonStyle(.plain)
                                .help("Jump to the next agent waiting for input (⌃⌘U)")
                        }
                    }

                    if agents.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: "person.2.slash")
                                .font(.system(size: 20))
                                .foregroundStyle(VmuxTheme.textMuted)
                            Text("No agents running")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(VmuxTheme.textSecondary)
                            Text("Run `claude` in any pane, or spawn one with ⇧⌘G. Agents from every workspace and window show up here.")
                                .font(.system(size: 11))
                                .foregroundStyle(VmuxTheme.textMuted)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                    } else {
                        ForEach(agents) { agent in
                            AgentOverviewRow(agent: agent) { store.jumpToAgent(agent) }
                        }
                    }

                    if !store.agentMessages.isEmpty {
                        Text("MESSAGES (\(store.agentMessages.count))")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(VmuxTheme.textMuted)
                            .padding(.top, 4)

                        ForEach(store.agentMessages.prefix(15)) { msg in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(msg.from) → \(msg.to)")
                                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(VmuxTheme.link)
                                Text(msg.body)
                                    .font(.system(size: 11))
                                    .foregroundStyle(VmuxTheme.textPrimary)
                            }
                            .padding(7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 5).fill(VmuxTheme.canvasBg))
                        }
                    }

                    if !store.eventLog.isEmpty {
                        HStack {
                            Text("EVENTS")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(VmuxTheme.textMuted)
                            Spacer()
                            Button("Clear") { store.clearEventLog() }
                                .buttonStyle(.plain)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(VmuxTheme.link)
                                .help("Clear the event list (vmux events clear)")
                        }
                        .padding(.top, 4)

                        ForEach(store.eventLog.prefix(20)) { ev in
                            HStack(spacing: 6) {
                                Text(ev.kind)
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .foregroundStyle(VmuxTheme.amber)
                                Text(ev.detail)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(VmuxTheme.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct DirectoryBranchView: View {
    @Bindable var store: AppStore
    let path: String
    let depth: Int

    var body: some View {
        let entries = GitDiffService.listDirectory(at: path)
        ForEach(entries) { entry in
            let isExpanded = store.expandedDirectoryPaths.contains(entry.path)
            Button {
                if entry.isDirectory {
                    if isExpanded {
                        store.expandedDirectoryPaths.remove(entry.path)
                    } else {
                        store.expandedDirectoryPaths.insert(entry.path)
                    }
                } else {
                    store.previewFile(at: entry.path)
                }
            } label: {
                HStack(spacing: 5) {
                    if entry.isDirectory {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(VmuxTheme.textMuted)
                            .frame(width: 10)
                        Image(systemName: "folder.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(VmuxTheme.link)
                    } else {
                        Spacer().frame(width: 10)
                        Image(systemName: "doc.text")
                            .font(.system(size: 11))
                            .foregroundStyle(VmuxTheme.iconSecondary)
                    }
                    Text(entry.name)
                        .font(.system(size: 11.5))
                        .foregroundStyle(
                            store.previewedFilePath == entry.path ? Color.white : VmuxTheme.textPrimary
                        )
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.leading, CGFloat(depth * 12) + 6)
                .padding(.trailing, 6)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(store.previewedFilePath == entry.path ? VmuxTheme.activeWorkspaceBlue.opacity(0.35) : Color.clear)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if entry.isDirectory && isExpanded && depth < 4 {
                DirectoryBranchView(store: store, path: entry.path, depth: depth + 1)
            }
        }
    }
}

/// One agent in the overview; the whole row jumps to its pane.
private struct AgentOverviewRow: View {
    let agent: AgentEntry
    let jump: () -> Void

    private var color: Color {
        switch agent.state {
        case .needsInput: return VmuxTheme.amber
        case .working: return VmuxTheme.green
        case .idle, nil: return VmuxTheme.textMuted
        }
    }

    private var place: String {
        var text = agent.workspaceName
        if let window = agent.windowNumber { text += " · window \(window)" }
        return text
    }

    var body: some View {
        Button(action: jump) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Circle().fill(color).frame(width: 7, height: 7)
                    Text(agent.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(VmuxTheme.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(AgentOverview.label(agent.state))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(color)
                    TimelineView(.periodic(from: .now, by: 15)) { context in
                        Text(AgentOverview.age(since: agent.since, now: context.date))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(VmuxTheme.textMuted)
                    }
                }
                Text(place)
                    .font(.system(size: 10.5))
                    .foregroundStyle(VmuxTheme.textSecondary)
                    .lineLimit(1)
                if !agent.detail.isEmpty {
                    Text(agent.detail)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(VmuxTheme.textMuted)
                        .lineLimit(1)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(VmuxTheme.rowHoverBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(agent.state == .needsInput ? VmuxTheme.amber.opacity(0.55) : .clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(agent.title), \(AgentOverview.label(agent.state)), in \(place)")
    }
}
