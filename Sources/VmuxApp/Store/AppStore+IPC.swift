import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers
import UserNotifications
import VmuxProtocol

extension AppStore {
    // MARK: - IPC Command Router (Full cmux CLI parity)

    func handleIPCRequest(_ request: VmuxRequest) async -> VmuxResponse {
        if let problem = ExplicitReferenceCheck.firstUnresolved(
            in: request.params,
            workspaceExists: { self.resolveWorkspace(from: ["workspace": $0], allowFallbackToSelected: false) != nil },
            paneExists: { self.explicitPaneExists($0) },
            surfaceExists: { self.explicitSurfaceExists($0) }
        ) {
            return .failure(id: request.id, error: problem)
        }
        return await routeIPCRequest(request)
    }

    private func explicitPaneExists(_ raw: String) -> Bool {
        if let uuid = UUID(uuidString: raw) {
            return paneGroups[uuid] != nil
        }
        if raw.hasPrefix("pane:"), let num = Int(raw.dropFirst("pane:".count)) {
            return paneGroups.values.contains(where: { $0.shortNumber == num })
        }
        return false
    }

    private func explicitSurfaceExists(_ raw: String) -> Bool {
        if let uuid = UUID(uuidString: raw) {
            return surfaces[uuid] != nil
        }
        if raw.hasPrefix("surface:"), let num = Int(raw.dropFirst("surface:".count)) {
            return surfaces.values.contains(where: { $0.shortNumber == num })
        }
        return false
    }

    private func routeIPCRequest(_ request: VmuxRequest) async -> VmuxResponse {
        switch request.command {
        case ShellReport.command:
            guard let report = ShellReport(params: request.params) else {
                return .failure(id: request.id, error: "Malformed shell report")
            }
            guard applyShellReport(report) else {
                return .failure(id: request.id, error: "Unknown surface")
            }
            return .success(id: request.id)

        case AgentHookEvent.command:
            var params = request.params
            if let raw = params["surface_number"], let number = Int(raw) {
                // A teammate reporting from its own pane; see AgentHookEvent.paneNumberOverride.
                // The number is only sent for vmux's own panes, so one that matches nothing is
                // a pane that has been closed (its agent saying goodbye as it is killed). Drop
                // it: the pane named by the environment is the lead's, and must not take it.
                guard let surf = surfaces.values.first(where: { $0.shortNumber == number && $0.kind == .terminal }) else {
                    return .success(id: request.id)
                }
                params["surface_id"] = surf.id.uuidString
            }
            guard let event = AgentHookEvent(params: params) else {
                return .failure(id: request.id, error: "Malformed agent event")
            }
            if let reason = shutdownRequestForLead(event) {
                // The lead is sent back to work, so it has not stopped: its status, the
                // "finished" notification and the checkpoint wait for the real stop. Its
                // answer is kept, since the stop that follows will have nothing to add.
                if let message = event.message { surfaces[event.surfaceID]?.agentMessage = message }
                recordEvent("agent.shutdown_requested", detail: reason, workspaceID: findWorkspaceID(forSurfaceID: event.surfaceID))
                return .success(id: request.id, data: .object(["block_reason": .string(reason)]))
            }
            guard applyAgentEvent(event) else {
                return .failure(id: request.id, error: "Unknown surface")
            }
            return .success(id: request.id)

        case "find":
            // Searches the focused pane, as the find bar does, and reports where it landed.
            if request.params["close"] == "true" {
                closeFindBar()
                return .success(id: request.id)
            }
            let previous = findQuery
            if let query = request.params["query"] { findQuery = query }
            guard !findQuery.trimmingCharacters(in: .whitespaces).isEmpty else {
                return .failure(id: request.id, error: "Missing query")
            }
            let isNewSearch = !showFindBar || findQuery != previous
            showFindBar = true
            runFindSearch(forward: request.params["direction"] != "previous", resetIndex: isNewSearch)
            return .success(id: request.id, data: .object([
                "query": .string(findQuery), "matches": .int(findMatchCount), "current": .int(findCurrentIndex)
            ]))

        case "list_windows":
            let entries: [JSONValue] = windowLayout.windowIDs.enumerated().map { index, id in
                .object([
                    "ref": .string("window:\(index + 1)"),
                    "id": .string(id.uuidString),
                    "active": .bool(id == activeWindowID),
                    "open": .bool(windowRefs[id] != nil),
                    "selected_workspace": selectedWorkspace(in: id).map { .string("workspace:\($0.shortNumber)") } ?? .null,
                    "workspaces": .array(workspaces(in: id).map { .string("workspace:\($0.shortNumber)") })
                ])
            }
            return .success(id: request.id, data: .array(entries))

        case "new_window":
            let id = newWindow(cwd: request.params["cwd"])
            return .success(id: request.id, data: .object([
                "window": .string("window:\(windowLayout.number(of: id) ?? 0)"),
                "workspace": selectedWorkspace(in: id).map { .string("workspace:\($0.shortNumber)") } ?? .null
            ]))

        case "move_workspace_to_window":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            let raw = request.params["window"] ?? ""
            if raw == "new" {
                guard let id = moveWorkspaceToNewWindow(ws.id) else {
                    return .failure(id: request.id, error: "Invalid move: the workspace is already alone in its window")
                }
                return .success(id: request.id, data: .object(["window": .string("window:\(windowLayout.number(of: id) ?? 0)")]))
            }
            guard !raw.isEmpty, let target = resolveWindow(raw) else {
                return .failure(id: request.id, error: "Window not found; give window:N or new")
            }
            moveWorkspace(ws.id, toWindow: target)
            return .success(id: request.id, data: .object(["window": .string("window:\(windowLayout.number(of: windowID(of: ws.id)) ?? 0)")]))

        case "focus_window":
            guard let raw = request.params["window"], let id = resolveWindow(raw) else {
                return .failure(id: request.id, error: "Window not found")
            }
            focusWindow(id)
            return .success(id: request.id)

        case "close_window":
            guard let id = resolveWindow(request.params["window"]) else {
                return .failure(id: request.id, error: "Window not found")
            }
            guard closeWindow(id) else {
                return .failure(id: request.id, error: "Invalid: the last window cannot be closed this way")
            }
            return .success(id: request.id)

        case "move_workspace":
            guard let ws = resolveWorkspace(from: request.params),
                  let from = workspaces.firstIndex(where: { $0.id == ws.id }) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            if let onto = request.params["onto"] {
                // What dropping this workspace's sidebar row on another one does.
                guard let target = resolveWorkspace(from: ["workspace": onto], allowFallbackToSelected: false),
                      dropWorkspace(ws.id, onto: target.id) else {
                    return .failure(id: request.id, error: "Invalid 'onto' workspace")
                }
                return .success(id: request.id)
            }
            // Positions count the workspaces of the same window, as the sidebar shows them.
            let siblings = workspaces(in: windowID(of: ws.id))
            guard let to = request.params["to"],
                  let current = siblings.firstIndex(where: { $0.id == ws.id }),
                  let index = WorkspaceOrder.targetIndex(for: to, current: current, count: siblings.count),
                  let target = workspaces.firstIndex(where: { $0.id == siblings[index].id }) else {
                return .failure(id: request.id, error: "Missing or invalid 'to': a position, first, last, up or down")
            }
            _ = from
            moveWorkspace(ws.id, toIndex: target)
            return .success(id: request.id, data: .object(["index": .int(index + 1)]))

        case "set_group":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            setWorkspaceGroup(ws.id, name: request.params["name"])
            return .success(id: request.id, data: .object(["group": ws.groupName.map { .string($0) } ?? .null]))

        case "theme":
            if let name = request.params["name"], !name.isEmpty {
                guard let preset = VmuxThemePreset.named(name) else {
                    let names = VmuxThemePreset.allCases.map(\.rawValue).joined(separator: ", ")
                    return .failure(id: request.id, error: "Unknown theme. Choose one of: \(names)")
                }
                setThemePreset(preset)
            }
            return .success(id: request.id, data: .object([
                "theme": .string(themePreset.rawValue),
                "light": .bool(themePreset.isLight),
                "available": .array(VmuxThemePreset.allCases.map { .string($0.rawValue) })
            ]))

        case "checkpoint":
            let path = request.params["cwd"]
                ?? resolveWorkspace(from: request.params).flatMap { primarySurface(for: $0)?.cwd }
                ?? focusedSurface?.cwd ?? NSHomeDirectory()
            let action = request.params["action"] ?? "list"
            let label = request.params["label"] ?? "saved by hand"
            let wanted = request.params["id"] ?? "latest"
            if action == "restore", (request.params["id"] ?? "").isEmpty {
                return .failure(id: request.id, error: "Say which checkpoint: vmux checkpoint restore <id> (ids are in vmux checkpoint list)")
            }
            let json: @Sendable (Checkpoint) -> JSONValue = { c in
                .object(["id": .string(c.id), "commit": .string(String(c.commit.prefix(10))),
                         "label": .string(c.label), "seconds_ago": .int(Int(Date().timeIntervalSince(c.date)))])
            }
            let response: VmuxResponse = await Task.detached(priority: .userInitiated) {
                guard let root = CheckpointService.repositoryRoot(for: path) else {
                    return VmuxResponse.failure(id: request.id, error: "Not inside a git repository")
                }
                switch action {
                case "create", "save":
                    let result = CheckpointService.create(in: root, label: label)
                    return .success(id: request.id, data: .object([
                        "saved": .bool(result.checkpoint != nil), "message": .string(result.message),
                        "checkpoint": result.checkpoint.map(json) ?? .null
                    ]))
                case "restore":
                    let result = CheckpointService.restore(wanted, in: root)
                    guard let restored = result.checkpoint else {
                        return .failure(id: request.id, error: result.message)
                    }
                    return .success(id: request.id, data: json(restored))
                case "changed":
                    guard let target = Checkpoint.find(wanted, in: CheckpointService.list(in: root)) else {
                        return .failure(id: request.id, error: "No such checkpoint")
                    }
                    return .success(id: request.id, data: .array(CheckpointService.changedFiles(since: target, in: root).map { .string($0) }))
                default:
                    return .success(id: request.id, data: .array(CheckpointService.list(in: root).map(json)))
                }
            }.value
            if action == "restore" { refreshDiffInspector() }
            return response

        case "setup":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            guard let line = runWorkspaceSetup(in: ws) else {
                return .failure(id: request.id, error: "No setup or run command in this project's vmux.json")
            }
            return .success(id: request.id, data: .object(["ran": .string(line)]))

        case "inspector":
            // Shows a tab of the right sidebar, or hides the sidebar.
            let wanted = (request.params["tab"] ?? "").lowercased()
            if wanted == "hide" || wanted == "close" {
                showRightSidebar = false
            } else if let tab = RightSidebarTab.allCases.first(where: { $0.rawValue.lowercased() == wanted }) {
                rightSidebarTab = tab
                showRightSidebar = true
                if tab == .changes { refreshDiffInspector() }
            } else {
                let names = RightSidebarTab.allCases.map { $0.rawValue.lowercased() }.joined(separator: ", ")
                return .failure(id: request.id, error: "Choose one of: \(names), hide")
            }
            return .success(id: request.id)

        case "review":
            let json: ([ReviewComment]) -> JSONValue = { comments in
                .array(comments.map { c in
                    .object(["file": .string(c.file), "line": c.line.map { .int($0) } ?? .null,
                             "code": .string(c.code), "comment": .string(c.comment)])
                })
            }
            switch request.params["action"] ?? "list" {
            case "add":
                guard let file = request.params["file"], let comment = request.params["comment"],
                      !comment.trimmingCharacters(in: .whitespaces).isEmpty else {
                    return .failure(id: request.id, error: "review add needs --file and --comment")
                }
                reviewComments.append(ReviewComment(
                    file: file, line: request.params["line"].flatMap(Int.init), removed: false,
                    code: request.params["code"] ?? "", comment: comment
                ))
                return .success(id: request.id, data: json(reviewComments))
            case "clear":
                reviewComments.removeAll()
                return .success(id: request.id)
            case "send":
                guard !reviewComments.isEmpty else { return .failure(id: request.id, error: "No review comments to send") }
                if let ws = resolveWorkspace(from: request.params) { selectedWorkspaceID = ws.id }
                guard sendReviewComments() else {
                    return .failure(id: request.id, error: "No pane to send to. An agent that is waiting on a question is skipped: answer it first.")
                }
                return .success(id: request.id)
            case "ci":
                guard let ws = resolveWorkspace(from: request.params), sendCIFailureToAgent(in: ws) else {
                    return .failure(id: request.id, error: "This workspace has no pull request with failing checks")
                }
                return .success(id: request.id)
            default:
                return .success(id: request.id, data: json(reviewComments))
            }

        case "search_panes":
            guard let query = request.params["query"], !query.trimmingCharacters(in: .whitespaces).isEmpty else {
                return .failure(id: request.id, error: "Missing query")
            }
            let hits = searchAllPanes(query, limit: Int(request.params["limit"] ?? "") ?? 60)
            if request.params["jump"] == "true", let first = hits.first { jumpToSearchHit(first) }
            return .success(id: request.id, data: .array(hits.map { hit in
                .object([
                    "workspace": .string("workspace:\(hit.workspaceNumber)"),
                    "surface": .string("surface:\(hit.surfaceNumber)"),
                    "where": .string(hit.place),
                    "text": .string(hit.text)
                ])
            }))

        case "agent_overview":
            return .success(id: request.id, data: .array(agentEntries.map(agentEntryJSON)))

        case "next_agent":
            guard let entry = jumpToNextAgentNeedingInput() else {
                return .failure(id: request.id, error: "No agent is waiting for input")
            }
            return .success(id: request.id, data: agentEntryJSON(entry))

        case "list_shortcuts":
            let conflicts = ShortcutResolver.conflicts(defaults: ShortcutCatalog.defaults, overrides: shortcutOverrides)
            let entries: [JSONValue] = ShortcutCatalog.all.map { entry in
                let current = ShortcutResolver.resolve(id: entry.id, defaultText: entry.defaultText, overrides: shortcutOverrides)
                return .object([
                    "id": .string(entry.id),
                    "title": .string(entry.title),
                    "default": .string(entry.defaultText),
                    "shortcut": current.map { .string($0.text) } ?? .null,
                    "conflict": .bool(current.map { conflicts[$0.text] != nil } ?? false)
                ])
            }
            return .success(id: request.id, data: .object([
                "shortcuts": .array(entries),
                "unknown_ids": .array(ShortcutResolver.unknownIDs(defaults: ShortcutCatalog.defaults, overrides: shortcutOverrides).map { .string($0) })
            ]))

        case "capabilities":
            return .success(id: request.id, data: .object([
                "protocols": .array([.int(1), .int(2)]),
                "events": .object(["protocol": .string("vmux-events"), "version": .int(1),
                                   "boot_id": .string(VmuxEventBus.shared.bootID),
                                   "latest_seq": .int(Int(VmuxEventBus.shared.latestSeq))]),
                "access": .string(VmuxSocketServer.accessMode.rawValue),
                "persistent_connections": .bool(true),
                "terminal_engine": .string(terminalEngineKind.rawValue)
            ]))

        case "set_status":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            guard let key = request.params["key"], !key.isEmpty else {
                return .failure(id: request.id, error: "Missing key")
            }
            ws.statusEntries[key] = String((request.params["value"] ?? "").prefix(80))
            VmuxEventBus.shared.publish("sidebar.status.updated", workspaceID: ws.id, payload: ["key": key])
            return .success(id: request.id)

        case "clear_status":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            if let key = request.params["key"], !key.isEmpty {
                ws.statusEntries.removeValue(forKey: key)
            } else {
                ws.statusEntries.removeAll()
            }
            VmuxEventBus.shared.publish("sidebar.status.cleared", workspaceID: ws.id)
            return .success(id: request.id)

        case "set_progress":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            guard let raw = request.params["value"], let value = Double(raw), value.isFinite else {
                return .failure(id: request.id, error: "Missing or invalid value (expected 0 to 1)")
            }
            ws.progress = min(max(value, 0), 1)
            ws.progressLabel = request.params["label"].flatMap { $0.isEmpty ? nil : String($0.prefix(40)) }
            VmuxEventBus.shared.publish("sidebar.progress.updated", workspaceID: ws.id, payload: ["value": "\(ws.progress ?? 0)"])
            return .success(id: request.id)

        case "clear_progress":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            ws.progress = nil
            ws.progressLabel = nil
            VmuxEventBus.shared.publish("sidebar.progress.cleared", workspaceID: ws.id)
            return .success(id: request.id)

        case "log":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            guard let message = request.params["message"], !message.isEmpty else {
                return .failure(id: request.id, error: "Missing message")
            }
            let level = request.params["level"] ?? "info"
            recordEvent("log.\(level)", detail: String(message.prefix(500)), workspaceID: ws.id)
            return .success(id: request.id)

        case "ping":
            return .success(id: request.id, data: .object([
                "pong": .bool(true),
                "socket": .string(VmuxDefaults.socketPath)
            ]))

        case "status", "current_workspace":
            let ws = selectedWorkspace
            let primary = ws.flatMap { primarySurface(for: $0) }
            return .success(id: request.id, data: .object([
                "workspace_count": .int(workspaces.count),
                "pane_count": .int(paneGroups.count),
                "surface_count": .int(surfaces.count),
                "unread_notifications": .int(totalUnreadCount),
                "dock_badge": .int(dockBadgeCount),
                "workspace_id": ws.map { .string($0.id.uuidString) } ?? .null,
                "workspace_ref": ws.map { .string("workspace:\($0.shortNumber)") } ?? .null,
                "workspace_name": ws.map { .string(workspaceDisplayTitle($0)) } ?? .null,
                "cwd": .string(primary?.cwd ?? ""),
                "git_branch": primary?.gitBranch.map { .string($0) } ?? .null,
                "today_tokens": .int(dailyTokensTotal),
                "today_input_tokens": .int(tokenSummary.todayInputTokens),
                "today_cached_tokens": .int(tokenSummary.todayCachedTokens),
                "today_output_tokens": .int(tokenSummary.todayOutputTokens),
                "socket": .string(VmuxDefaults.socketPath)
            ]))

        case "list_workspaces":
            let list: [JSONValue] = workspaces.enumerated().map { idx, ws in
                let primary = primarySurface(for: ws)
                let ports = listeningPorts(for: ws).map { JSONValue.int($0) }
                let paneArr: [JSONValue] = ws.paneIDs.compactMap { pid in
                    guard let pg = paneGroups[pid] else { return nil }
                    let surfArr: [JSONValue] = pg.surfaceIDs.compactMap { sid in
                        guard let s = surfaces[sid] else { return nil }
                        let viewInWindow: Bool
                        let isFirstResponder: Bool
                        let viewW: Int
                        let viewH: Int
                        if s.kind == .terminal, let term = terminalControllers[sid] {
                            viewInWindow = term.isInWindow
                            isFirstResponder = term.isFirstResponder
                            viewW = Int(term.hostView.bounds.width)
                            viewH = Int(term.hostView.bounds.height)
                        } else if s.kind == .browser, let browser = browserControllers[sid] {
                            viewInWindow = browser.webView.window != nil
                            isFirstResponder = (browser.webView.window?.firstResponder === browser.webView)
                            viewW = Int(browser.webView.bounds.width)
                            viewH = Int(browser.webView.bounds.height)
                        } else {
                            viewInWindow = false
                            isFirstResponder = false
                            viewW = 0
                            viewH = 0
                        }
                        return .object([
                            "id": .string(s.id.uuidString),
                            "ref": .string("surface:\(s.shortNumber)"),
                            "kind": .string(s.kind.rawValue),
                            "title": .string(s.displayTitle),
                            "cwd": .string(s.cwd),
                            "url": .string(s.urlString),
                            "selected": .bool(pg.selectedSurfaceID == s.id),
                            "needs_attention": .bool(s.needsAttention),
                            "in_window": .bool(viewInWindow),
                            "is_first_responder": .bool(isFirstResponder),
                            "view_width": .int(viewW),
                            "view_height": .int(viewH)
                        ])
                    }
                    return .object([
                        "id": .string(pg.id.uuidString),
                        "ref": .string("pane:\(pg.shortNumber)"),
                        "focused": .bool(ws.focusedPaneID == pg.id),
                        "surfaces": .array(surfArr)
                    ])
                }
                return .object([
                    "index": .int(idx + 1),
                    "id": .string(ws.id.uuidString),
                    "ref": .string("workspace:\(ws.shortNumber)"),
                    "name": .string(workspaceDisplayTitle(ws)),
                    "subtitle": .string(workspaceSubtitle(ws)),
                    "message": workspaceMessage(ws).map { .string($0) } ?? .null,
                    "parent": ws.parentWorkspaceID.flatMap { id in workspaces.first { $0.id == id } }.map { .string("workspace:\($0.shortNumber)") } ?? .null,
                    "selected": .bool(ws.id == selectedWorkspace(in: windowID(of: ws.id))?.id),
                    "window": .string("window:\(windowLayout.number(of: windowID(of: ws.id)) ?? 1)"),
                    "done": .bool(ws.isMarkedDone),
                    "cwd": .string(primary?.cwd ?? ""),
                    "git_branch": primary?.gitBranch.map { .string($0) } ?? .null,
                    "git_dirty": .bool(primary?.gitDirty ?? false),
                    "ports": .array(ports),
                    "unread": .int(unreadCount(for: ws)),
                    "panes": .array(paneArr)
                ])
            }
            return .success(id: request.id, data: .array(list))

        case "new_workspace":
            let name = request.params["name"]
            let cwd = request.params["cwd"] ?? NSHomeDirectory()
            let cmd = request.params["command"]
            // A workspace asked for from inside a pane opens in that pane's window, not in
            // whichever window happens to have focus.
            let callerWindow = (request.params["workspace_id"] ?? request.params["workspace"])
                .flatMap { UUID(uuidString: $0) }
                .flatMap { id in workspaces.contains(where: { $0.id == id }) ? windowID(of: id) : nil }
            let targetWindow = request.params["window"].flatMap { resolveWindow($0) } ?? callerWindow
            let ws = createWorkspace(customName: name, cwd: cwd, command: cmd, select: true, inWindow: targetWindow)
            let pg = paneGroups[ws.focusedPaneID]
            return .success(id: request.id, data: .object([
                "workspace_id": .string(ws.id.uuidString),
                "workspace_ref": .string("workspace:\(ws.shortNumber)"),
                "pane_id": .string(ws.focusedPaneID.uuidString),
                "surface_id": .string(pg?.selectedSurfaceID.uuidString ?? ""),
                "name": .string(workspaceDisplayTitle(ws))
            ]))

        case "ssh_workspace":
            guard let host = request.params["host"], !host.isEmpty else {
                return .failure(id: request.id, error: "Missing SSH destination (e.g. user@host)")
            }
            let remoteCmd = request.params["command"]
            let transport = request.params["transport"] ?? "ssh"
            let fwd = request.params["forward"].flatMap(Int.init)
            let ws = createSSHWorkspace(
                host: host,
                transport: transport,
                forwardPort: fwd,
                remoteCommand: remoteCmd
            )
            return .success(id: request.id, data: .object([
                "workspace_id": .string(ws.id.uuidString),
                "workspace_ref": .string("workspace:\(ws.shortNumber)"),
                "host": .string(host),
                "transport": .string(ws.sshTransport ?? "ssh"),
                "forwarded_ports": .array(ws.forwardedPorts.map { .int($0) })
            ]))

        case "ssh_forward":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            guard let host = ws.sshHost, !host.isEmpty else {
                return .failure(id: request.id, error: "Workspace is not an SSH workspace")
            }
            guard let portStr = request.params["port"], let port = Int(portStr), port > 0 && port <= 65535 else {
                return .failure(id: request.id, error: "Missing or invalid port")
            }
            let started = startSSHPortForward(workspaceID: ws.id, remotePort: port)
            if !started {
                return .failure(id: request.id, error: "Failed to start SSH tunnel on port \(port)")
            }
            return .success(id: request.id, data: .object([
                "workspace_ref": .string("workspace:\(ws.shortNumber)"),
                "host": .string(host),
                "port": .int(port)
            ]))

        case "local_tmux":
            let ws = resolveWorkspace(from: request.params, allowFallbackToSelected: false)
            let result = createLocalTmuxSurface(in: ws?.id, sessionName: request.params["session"])
            if let err = result.error {
                return .failure(id: request.id, error: err)
            }
            guard let surf = result.surface else {
                return .failure(id: request.id, error: "Failed to create local-tmux terminal surface")
            }
            return .success(id: request.id, data: .object([
                "surface_id": .string(surf.id.uuidString),
                "surface_ref": .string("surface:\(surf.shortNumber)"),
                "session": .string(result.session)
            ]))

        case "select_workspace":
            if let ws = resolveWorkspace(from: request.params, allowFallbackToSelected: false) {
                selectWorkspace(ws.id)
                return .success(id: request.id)
            }
            if let idxStr = request.params["index"], let idx = Int(idxStr) {
                selectWorkspace(at: idx - 1)
                return .success(id: request.id)
            }
            return .failure(id: request.id, error: "Workspace not found")

        case "rename_workspace":
            guard let ws = resolveWorkspace(from: request.params),
                  let name = request.params["name"] else {
                return .failure(id: request.id, error: "Missing workspace or name")
            }
            ws.customName = name.isEmpty ? nil : name
            return .success(id: request.id)

        case "close_workspace":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            closeWorkspace(ws.id)
            return .success(id: request.id)

        case "new_surface":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            let pid = resolvePaneID(from: request.params, in: ws)
            let kind: SurfaceKind = (request.params["type"] == "browser") ? .browser : .terminal
            guard let surf = addSurface(
                in: ws.id,
                paneID: pid,
                kind: kind,
                url: request.params["url"],
                command: request.params["command"],
                select: true
            ) else {
                return .failure(id: request.id, error: "Failed to create surface")
            }
            return .success(id: request.id, data: .object([
                "workspace_id": .string(ws.id.uuidString),
                "pane_id": .string(pid.uuidString),
                "surface_id": .string(surf.id.uuidString),
                "surface_ref": .string("surface:\(surf.shortNumber)")
            ]))

        case "close_surface":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            let sid = resolveSurfaceID(from: request.params, in: ws)
            guard let resolvedWSID = findWorkspaceID(forSurfaceID: sid),
                  let resolvedPaneID = findPaneID(forSurfaceID: sid, in: resolvedWSID) else {
                return .failure(id: request.id, error: "Surface not found")
            }
            // A pane closed by a command (an agent shutting a subagent down, most often) must
            // not move the user to that pane's workspace.
            let selectedBefore = selectedWorkspaceID
            let typingIn = focusedSurface?.id
            closeSurface(sid, in: resolvedPaneID, workspaceID: resolvedWSID)
            if let before = selectedBefore, before != resolvedWSID, workspaces.contains(where: { $0.id == before }) {
                if selectedWorkspaceID != before { selectedWorkspaceID = before }
                // Closing moved the keyboard to a pane of the other workspace; give it back.
                if let typingIn, surfaces[typingIn] != nil { focusNativeView(forSurfaceID: typingIn) }
            }
            return .success(id: request.id, data: .object([
                "closed_surface_id": .string(sid.uuidString),
                "workspace_id": .string(resolvedWSID.uuidString)
            ]))

        case "split":
            // An agent asking for a pane beside one that has since closed: open it beside
            // the agent's own pane, not beside whatever happens to be in front.
            var splitParams = request.params
            if let lead = splitParams["spawned_by"].flatMap(UUID.init(uuidString:)), surfaces[lead] != nil,
               let named = splitParams["surface"], !explicitSurfaceExists(named) {
                for key in ["surface", "pane", "workspace"] { splitParams.removeValue(forKey: key) }
                splitParams["surface_id"] = lead.uuidString
            }
            let request = VmuxRequest(id: request.id, command: request.command, params: splitParams)
            // With sub-workspaces on, an agent's subagents go in one nested under its workspace.
            if subagentWorkspaces, request.params["type"] != "browser",
               let lead = request.params["spawned_by"].flatMap(UUID.init(uuidString:)), surfaces[lead] != nil,
               let leadWSID = findWorkspaceID(forSurfaceID: lead),
               let leadWS = workspaces.first(where: { $0.id == leadWSID }) {
                // An agent that itself lives in a sub-workspace keeps its helpers there.
                let home = leadWS.parentWorkspaceID.flatMap { id in workspaces.first { $0.id == id } } ?? leadWS
                let named = resolveWorkspace(from: request.params).map { resolveSurfaceID(from: request.params, in: $0) }
                guard let surf = openSubagentPaneInSubWorkspace(
                    leadWorkspace: home, beside: named, command: request.params["command"], cwd: request.params["cwd"]
                ), let wsID = findWorkspaceID(forSurfaceID: surf.id) else {
                    return .failure(id: request.id, error: "Failed to open a pane for the subagent")
                }
                if lead != surf.id { surf.subagentOf = lead }
                return .success(id: request.id, data: .object([
                    "workspace_id": .string(wsID.uuidString),
                    "pane_id": .string((findPaneID(forSurfaceID: surf.id, in: wsID) ?? UUID()).uuidString),
                    "surface_id": .string(surf.id.uuidString),
                    "surface_ref": .string("surface:\(surf.shortNumber)"),
                    "kind": .string(surf.kind.rawValue)
                ]))
            }
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            let dirStr = request.params["direction"] ?? "right"
            let dir: SplitDirection = (dirStr == "down" || dirStr == "vertical") ? .vertical : .horizontal
            let kind: SurfaceKind = (request.params["type"] == "browser") ? .browser : .terminal
            let targetPaneID = resolvePaneID(from: request.params, in: ws)
            let shouldSelect = request.params["select"] != "false"
            guard let surf = splitPane(
                workspaceID: ws.id,
                targetPaneID: targetPaneID,
                direction: dir,
                kind: kind,
                url: request.params["url"],
                command: request.params["command"],
                cwdOverride: request.params["cwd"],
                select: shouldSelect
            ) else {
                return .failure(id: request.id, error: "Failed to split pane")
            }
            let newPaneID = findPaneID(forSurfaceID: surf.id, in: ws.id) ?? ws.focusedPaneID
            if let lead = request.params["spawned_by"].flatMap(UUID.init(uuidString:)), lead != surf.id, surfaces[lead] != nil {
                surf.subagentOf = lead
            }
            return .success(id: request.id, data: .object([
                "workspace_id": .string(ws.id.uuidString),
                "pane_id": .string(newPaneID.uuidString),
                "surface_id": .string(surf.id.uuidString),
                "surface_ref": .string("surface:\(surf.shortNumber)"),
                "kind": .string(surf.kind.rawValue)
            ]))

        case "dock_surface":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            let sid = resolveSurfaceID(from: request.params, in: ws)
            guard let srcWSID = findWorkspaceID(forSurfaceID: sid),
                  let srcPaneID = findPaneID(forSurfaceID: sid, in: srcWSID) else {
                return .failure(id: request.id, error: "Source surface not found")
            }
            if (request.params["target_workspace"] ?? request.params["target-workspace"])?.lowercased() == "new" {
                guard let made = moveSurfaceToNewWorkspace(surfaceID: sid, fromPaneID: srcPaneID, fromWorkspaceID: srcWSID) else {
                    return .failure(id: request.id, error: "That tab is its workspace's only tab, so it has a workspace of its own already")
                }
                return .success(id: request.id, data: .object([
                    "workspace_id": .string(made.id.uuidString), "workspace_ref": .string("workspace:\(made.shortNumber)"),
                    "surface_id": .string(sid.uuidString)
                ]))
            }
            let targetWS: WorkspaceModel = {
                if let tw = request.params["target_workspace"] ?? request.params["target-workspace"] ?? request.params["target_workspace_id"],
                   let resolved = resolveWorkspace(from: ["workspace": tw], allowFallbackToSelected: false) {
                    return resolved
                }
                return workspaces.first(where: { $0.id == srcWSID }) ?? ws
            }()
            var targetPaneParams = request.params
            if let tp = request.params["target_pane"] ?? request.params["target-pane"] ?? request.params["target_pane_id"] {
                targetPaneParams["pane"] = tp
            }
            let targetPaneID = resolvePaneID(from: targetPaneParams, in: targetWS)
            let zoneStr = (request.params["zone"] ?? "right").lowercased()
            guard let zone = PaneDropZone(rawValue: zoneStr) else {
                return .failure(id: request.id, error: "Invalid zone '\(zoneStr)'; expected left|right|top|bottom|center")
            }
            guard let dockedPaneID = dockSurface(
                surfaceID: sid,
                sourcePaneID: srcPaneID,
                sourceWorkspaceID: srcWSID,
                targetPaneID: targetPaneID,
                targetWorkspaceID: targetWS.id,
                zone: zone
            ) else {
                return .failure(id: request.id, error: "Unable to dock surface into target zone")
            }
            let dockedPaneRef = paneGroups[dockedPaneID].map { "pane:\($0.shortNumber)" } ?? ""
            return .success(id: request.id, data: .object([
                "workspace_id": .string(targetWS.id.uuidString),
                "pane_id": .string(dockedPaneID.uuidString),
                "pane_ref": .string(dockedPaneRef),
                "surface_id": .string(sid.uuidString),
                "zone": .string(zone.rawValue),
                "pane_count": .int(targetWS.paneIDs.count)
            ]))

        case "simulate_drag":
            let phase = (request.params["phase"] ?? "move").lowercased()
            if phase == "cancel" {
                cancelTabDrag()
                return .success(id: request.id, data: .object(["active": .bool(false)]))
            }
            if phase == "commit" {
                commitTabDrop()
                return .success(id: request.id, data: .object([
                    "active": .bool(activeTabDrag != nil),
                    "pane_count": .int(selectedWorkspace?.paneIDs.count ?? 0)
                ]))
            }
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            let sid = resolveSurfaceID(from: request.params, in: ws)
            guard let surf = surfaces[sid],
                  let srcWSID = findWorkspaceID(forSurfaceID: sid),
                  let srcPaneID = findPaneID(forSurfaceID: sid, in: srcWSID) else {
                return .failure(id: request.id, error: "Surface not found")
            }
            let x = Double(request.params["x"] ?? "500") ?? 500
            let y = Double(request.params["y"] ?? "500") ?? 500
            updateTabDrag(
                surface: surf,
                sourcePaneID: srcPaneID,
                sourceWorkspaceID: srcWSID,
                pointInWindow: CGPoint(x: x, y: y)
            )
            return .success(id: request.id, data: .object([
                "active": .bool(activeTabDrag != nil),
                "target_pane_id": activeTabDrag?.targetPaneID.map { .string($0.uuidString) } ?? .null,
                "target_zone": activeTabDrag?.targetZone.map { .string($0.rawValue) } ?? .null
            ]))

        case "send":
            guard let ws = resolveWorkspace(from: request.params),
                  let text = request.params["text"] else {
                return .failure(id: request.id, error: "Missing text or workspace")
            }
            let sid = resolveSurfaceID(from: request.params, in: ws)
            guard let term = terminalControllers[sid] else {
                return .failure(id: request.id, error: "Target surface is not a terminal")
            }
            let appendNewline = request.params["newline"] != "false"
            term.sendText(text)
            if appendNewline {
                // Enter goes separately, a moment later. Full-screen programs such as Claude
                // treat text and a newline arriving together as a paste and do not submit it.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                    self?.terminalControllers[sid]?.sendText("\r")
                }
            }
            return .success(id: request.id, data: .object(["surface_id": .string(sid.uuidString)]))

        case "send_key":
            guard let ws = resolveWorkspace(from: request.params),
                  let key = request.params["key"] else {
                return .failure(id: request.id, error: "Missing key")
            }
            let sid = resolveSurfaceID(from: request.params, in: ws)
            guard let term = terminalControllers[sid] else {
                return .failure(id: request.id, error: "Target surface is not a terminal")
            }
            term.sendKey(key)
            return .success(id: request.id, data: .object(["surface_id": .string(sid.uuidString)]))

        case "read_screen":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            let sid = resolveSurfaceID(from: request.params, in: ws)
            guard let term = terminalControllers[sid] else {
                return .failure(id: request.id, error: "Target surface is not a terminal")
            }
            let lines = Int(request.params["lines"] ?? "120") ?? 120
            // --visible reads the screen as drawn, which is what full-screen programs need.
            let text = request.params["visible"] == "true" ? term.visibleText() : term.readScreenText(maxLines: lines)
            return .success(id: request.id, data: .object([
                "surface_id": .string(sid.uuidString),
                "text": .string(text)
            ]))

        case "notify":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            let pid = resolvePaneID(from: request.params, in: ws)
            let sid = resolveSurfaceID(from: request.params, in: ws)
            let title = request.params["title"] ?? workspaceDisplayTitle(ws)
            let body = request.params["body"] ?? "Needs your attention"
            triggerNotification(
                workspaceID: ws.id,
                paneID: pid,
                surfaceID: sid,
                title: title,
                body: body,
                source: "cli"
            )
            return .success(id: request.id)

        case "clear_notifications":
            clearAllNotifications()
            return .success(id: request.id)

        case "reopen_closed":
            let ok = reopenLastClosedItem()
            return ok
                ? .success(id: request.id, data: .object([
                    "workspace_count": .int(workspaces.count),
                    "pane_count": .int(selectedWorkspace?.paneIDs.count ?? 0)
                ]))
                : .failure(id: request.id, error: "Closed history stack is empty")

        case "git_diff":
            let ws = resolveWorkspace(from: request.params)
            let cwd = request.params["cwd"] ?? ws.flatMap { primarySurface(for: $0)?.cwd } ?? NSHomeDirectory()
            let files = await GitDiffService.shared.changedFiles(in: cwd)
            let arr: [JSONValue] = files.map { f in
                .object([
                    "status": .string(f.status),
                    "path": .string(f.path),
                    "added": .int(f.added),
                    "deleted": .int(f.deleted)
                ])
            }
            var firstDiff = ""
            if let targetPath = request.params["path"] {
                let st = files.first(where: { $0.path == targetPath })?.status ?? "M"
                firstDiff = await GitDiffService.shared.unifiedDiff(for: targetPath, status: st, in: cwd)
            } else if let first = files.first {
                firstDiff = await GitDiffService.shared.unifiedDiff(for: first.path, status: first.status, in: cwd)
            }
            return .success(id: request.id, data: .object([
                "cwd": .string(cwd),
                "changed_count": .int(files.count),
                "files": .array(arr),
                "diff": .string(firstDiff)
            ]))

        case "restore_session":
            if let exportPath = request.params["export"] {
                do {
                    try exportSession(to: exportPath)
                    return .success(id: request.id, data: .object(["exported": .string(exportPath)]))
                } catch {
                    return .failure(id: request.id, error: error.localizedDescription)
                }
            }
            if let fromPath = request.params["from"] {
                do {
                    let count = try importSession(from: fromPath)
                    return .success(id: request.id, data: .object(["imported_workspaces": .int(count)]))
                } catch {
                    return .failure(id: request.id, error: error.localizedDescription)
                }
            }
            return .failure(id: request.id, error: "Pass --export <path> or --from <path>")

        case "report_tokens":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            let sid = resolveSurfaceID(from: request.params, in: ws)
            guard let surf = surfaces[sid] else {
                return .failure(id: request.id, error: "Surface not found")
            }
            if let tokensStr = request.params["tokens"], let tokens = Int(tokensStr), tokens >= 0 {
                if tokens > surf.detectedTokens {
                    manualReportedTokens += (tokens - surf.detectedTokens)
                } else if surf.detectedTokens == 0 {
                    manualReportedTokens += tokens
                }
                dailyTokensTotal = tokenSummary.todayTotalTokens + manualReportedTokens
                surf.detectedTokens = tokens
            }
            if let ctxStr = request.params["context"], let ctx = Double(ctxStr), ctx >= 0 && ctx <= 100 {
                surf.contextPercent = ctx
            }
            if let model = request.params["model"], !model.isEmpty {
                surf.detectedModel = model
            }
            savePersistedState()
            return .success(id: request.id, data: .object([
                "surface_id": .string(sid.uuidString),
                "detected_tokens": .int(surf.detectedTokens),
                "context_percent": surf.contextPercent.map { .double($0) } ?? .null,
                "model": surf.detectedModel.map { .string($0) } ?? .null,
                "daily_tokens_total": .int(dailyTokensTotal)
            ]))

        case "screenshot":
            // The window the app is working in, not whichever visible window is listed first.
            guard let window = windowRefs[activeWindowID] ?? NSApp.windows.first(where: { $0.isVisible }),
                  let targetView = window.contentView?.superview ?? window.contentView else {
                return .failure(id: request.id, error: "No visible window")
            }
            targetView.layoutSubtreeIfNeeded()
            let bounds = targetView.bounds
            guard let rep = targetView.bitmapImageRepForCachingDisplay(in: bounds) else {
                return .failure(id: request.id, error: "Failed to allocate bitmap")
            }
            targetView.cacheDisplay(in: bounds, to: rep)
            guard let png = rep.representation(using: .png, properties: [:]) else {
                return .failure(id: request.id, error: "Failed to encode PNG")
            }
            let outPath = request.params["path"] ?? "/tmp/vmux-window.png"
            do {
                try png.write(to: URL(fileURLWithPath: outPath))
                return .success(id: request.id, data: .object(["path": .string(outPath)]))
            } catch {
                return .failure(id: request.id, error: error.localizedDescription)
            }

        case "browser_open":
            guard let ws = resolveWorkspace(from: request.params),
                  let url = request.params["url"], !url.isEmpty else {
                return .failure(id: request.id, error: "Missing url")
            }
            let wantedProfile = request.params["profile"].flatMap { BrowserProfile.isDefault($0) ? nil : $0 }
            if let existingID = findFirstBrowserSurface(in: ws),
               let browser = browserControllers[existingID],
               request.params["profile"] == nil || browser.profile == wantedProfile {
                browser.navigate(to: url)
                return .success(id: request.id, data: .object(["surface_id": .string(existingID.uuidString), "url": .string(url)]))
            }
            nextBrowserProfile = wantedProfile
            defer { nextBrowserProfile = nil }
            guard let newSurf = splitPane(
                workspaceID: ws.id,
                targetPaneID: ws.focusedPaneID,
                direction: .horizontal,
                kind: .browser,
                url: url
            ) else {
                return .failure(id: request.id, error: "Failed to open browser surface")
            }
            return .success(id: request.id, data: .object(["surface_id": .string(newSurf.id.uuidString), "url": .string(url)]))

        case "browser_wait", "browser_text", "browser_html", "browser_press", "browser_select", "browser_check",
             "browser_hover", "browser_scroll", "browser_title", "browser_dialog":
            guard let ws = resolveWorkspace(from: request.params),
                  let bID = resolveBrowserSurfaceID(from: request.params, in: ws),
                  let browser = browserControllers[bID] else {
                return .failure(id: request.id, error: "No browser surface found")
            }
            return await handleBrowserAutomation(request, browser: browser)

        case "browser_reload":
            guard let ws = resolveWorkspace(from: request.params),
                  let bID = resolveBrowserSurfaceID(from: request.params, in: ws),
                  let browser = browserControllers[bID] else {
                return .failure(id: request.id, error: "No browser surface found")
            }
            browser.reload()
            return .success(id: request.id)

        case "browser_url":
            guard let ws = resolveWorkspace(from: request.params),
                  let bID = resolveBrowserSurfaceID(from: request.params, in: ws),
                  let browser = browserControllers[bID] else {
                return .failure(id: request.id, error: "No browser surface found")
            }
            return .success(id: request.id, data: .object(["url": .string(browser.currentURL)]))

        case "browser_eval":
            guard let ws = resolveWorkspace(from: request.params),
                  let js = request.params["js"],
                  let bID = resolveBrowserSurfaceID(from: request.params, in: ws),
                  let browser = browserControllers[bID] else {
                return .failure(id: request.id, error: "No browser surface or missing js")
            }
            do {
                let result = try await browser.evaluateJavaScript(js)
                return .success(id: request.id, data: .object(["result": .string(result)]))
            } catch {
                return .failure(id: request.id, error: error.localizedDescription)
            }

        case "browser_snapshot":
            guard let ws = resolveWorkspace(from: request.params),
                  let bID = resolveBrowserSurfaceID(from: request.params, in: ws),
                  let browser = browserControllers[bID] else {
                return .failure(id: request.id, error: "No browser surface found")
            }
            do {
                let tree = try await browser.domSnapshot()
                return .success(id: request.id, data: .object([
                    "url": .string(browser.currentURL),
                    "title": .string(browser.pageTitle),
                    "snapshot": .string(tree)
                ]))
            } catch {
                return .failure(id: request.id, error: error.localizedDescription)
            }

        case "browser_click":
            guard let ws = resolveWorkspace(from: request.params),
                  let target = request.params["target"], !target.isEmpty,
                  let bID = resolveBrowserSurfaceID(from: request.params, in: ws),
                  let browser = browserControllers[bID] else {
                return .failure(id: request.id, error: "No browser surface or missing target")
            }
            do {
                let res = try await browser.clickElement(target)
                if let failure = Self.browserElementFailure(res) {
                    return .failure(id: request.id, error: failure, code: "not_found")
                }
                return .success(id: request.id, data: .object(["status": .string(res)]))
            } catch {
                return .failure(id: request.id, error: error.localizedDescription)
            }

        case "browser_fill":
            guard let ws = resolveWorkspace(from: request.params),
                  let target = request.params["target"], !target.isEmpty,
                  let bID = resolveBrowserSurfaceID(from: request.params, in: ws),
                  let browser = browserControllers[bID] else {
                return .failure(id: request.id, error: "No browser surface or missing target")
            }
            let value = request.params["value"] ?? ""
            do {
                let res = try await browser.fillElement(target, value: value)
                if let failure = Self.browserElementFailure(res) {
                    return .failure(id: request.id, error: failure, code: "not_found")
                }
                return .success(id: request.id, data: .object(["status": .string(res)]))
            } catch {
                return .failure(id: request.id, error: error.localizedDescription)
            }

        case "browser_console":
            guard let ws = resolveWorkspace(from: request.params),
                  let bID = resolveBrowserSurfaceID(from: request.params, in: ws),
                  let browser = browserControllers[bID] else {
                return .failure(id: request.id, error: "No browser surface found")
            }
            if request.params["clear"] == "true" {
                browser.clearTelemetry()
                return .success(id: request.id, data: .object(["cleared": .bool(true)]))
            }
            let entries: [JSONValue] = browser.consoleLogs.map { item in
                .object(["level": .string(item.level), "message": .string(item.message)])
            }
            return .success(id: request.id, data: .object(["logs": .array(entries)]))

        case "browser_network":
            guard let ws = resolveWorkspace(from: request.params),
                  let bID = resolveBrowserSurfaceID(from: request.params, in: ws),
                  let browser = browserControllers[bID] else {
                return .failure(id: request.id, error: "No browser surface found")
            }
            if request.params["clear"] == "true" {
                browser.clearTelemetry()
                return .success(id: request.id, data: .object(["cleared": .bool(true)]))
            }
            let entries: [JSONValue] = browser.networkLogs.map { item in
                .object([
                    "method": .string(item.method),
                    "url": .string(item.url),
                    "status": .int(item.status),
                    "duration_ms": .int(item.durationMs)
                ])
            }
            return .success(id: request.id, data: .object(["requests": .array(entries)]))

        case "browser_screenshot":
            guard let ws = resolveWorkspace(from: request.params),
                  let bID = resolveBrowserSurfaceID(from: request.params, in: ws),
                  let browser = browserControllers[bID] else {
                return .failure(id: request.id, error: "No browser surface found")
            }
            let outPath = request.params["path"] ?? "/tmp/vmux-browser.png"
            do {
                try await browser.capturePNG(to: outPath)
                return .success(id: request.id, data: .object(["path": .string(outPath)]))
            } catch {
                return .failure(id: request.id, error: error.localizedDescription)
            }

        case "browser_back":
            guard let ws = resolveWorkspace(from: request.params),
                  let bID = resolveBrowserSurfaceID(from: request.params, in: ws),
                  let browser = browserControllers[bID] else {
                return .failure(id: request.id, error: "No browser surface found")
            }
            browser.goBack()
            return .success(id: request.id)

        case "browser_forward":
            guard let ws = resolveWorkspace(from: request.params),
                  let bID = resolveBrowserSurfaceID(from: request.params, in: ws),
                  let browser = browserControllers[bID] else {
                return .failure(id: request.id, error: "No browser surface found")
            }
            browser.goForward()
            return .success(id: request.id)

        case "spawn_agent":
            let role = request.params["role"] ?? "subagent-\(agentRuns.count + 1)"
            let cmd = request.params["command"]
            let cwd = request.params["cwd"]
            let placement = request.params["direction"] ?? request.params["placement"] ?? "right"
            let ws = resolveWorkspace(from: request.params)
            guard let surf = spawnSubagentPane(
                role: role,
                command: cmd,
                cwd: cwd,
                placement: placement,
                workspaceID: ws?.id
            ),
            let wsID = findWorkspaceID(forSurfaceID: surf.id),
            let pid = findPaneID(forSurfaceID: surf.id, in: wsID) else {
                return .failure(id: request.id, error: "Failed to spawn subagent pane")
            }
            return .success(id: request.id, data: .object([
                "role": .string(role),
                "workspace_id": .string(wsID.uuidString),
                "pane_id": .string(pid.uuidString),
                "surface_id": .string(surf.id.uuidString),
                "surface_ref": .string("surface:\(surf.shortNumber)")
            ]))

        case "list_agents":
            let items: [JSONValue] = agentRuns.map { run in
                let surf = surfaces[run.surfaceID]
                let term = terminalControllers[run.surfaceID]
                return .object([
                    "id": .string(run.id.uuidString),
                    "role": .string(run.role),
                    "cli": .string(run.cli),
                    "workspace_id": .string(run.workspaceID.uuidString),
                    "pane_id": .string(run.paneID.uuidString),
                    "surface_id": .string(run.surfaceID.uuidString),
                    "surface_ref": surf.map { .string("surface:\($0.shortNumber)") } ?? .null,
                    "running": .bool(surf?.isProcessRunning ?? false),
                    "in_window": .bool(term?.isInWindow ?? false),
                    "last_output": .string(surf?.lastOutputLine ?? ""),
                    "cwd": .string(surf?.cwd ?? "")
                ])
            }
            return .success(id: request.id, data: .object(["agents": .array(items)]))

        case "agent_msg":
            let action = (request.params["action"] ?? "inbox").lowercased()
            if action == "send" {
                let from = request.params["from"] ?? "coordinator"
                let to = request.params["to"] ?? "all"
                let body = request.params["body"] ?? ""
                guard !body.isEmpty else {
                    return .failure(id: request.id, error: "Missing message body")
                }
                let msg = AgentBusMessage(id: UUID(), from: from, to: to, body: body, timestamp: Date(), isRead: false)
                agentMessages.insert(msg, at: 0)
                if agentMessages.count > 200 { agentMessages.removeLast(agentMessages.count - 200) }
                recordEvent("agent.msg", detail: "\(from) → \(to): \(body)")

                if let targetRun = agentRuns.first(where: { $0.role.caseInsensitiveCompare(to) == .orderedSame }),
                   let term = terminalControllers[targetRun.surfaceID] {
                    if request.params["deliver"] == "true" {
                        term.sendText(body + "\n")
                    }
                    triggerNotification(
                        workspaceID: targetRun.workspaceID,
                        paneID: targetRun.paneID,
                        surfaceID: targetRun.surfaceID,
                        title: "Message from \(from)",
                        body: body,
                        source: "bus"
                    )
                }
                return .success(id: request.id, data: .object([
                    "id": .string(msg.id.uuidString),
                    "to": .string(to),
                    "delivered": .bool(true)
                ]))
            } else {
                let targetFilter = request.params["to"]
                let filtered = agentMessages.filter { m in
                    guard let targetFilter, !targetFilter.isEmpty else { return true }
                    return m.to.caseInsensitiveCompare(targetFilter) == .orderedSame || m.to == "all"
                }
                let arr: [JSONValue] = filtered.prefix(50).map { m in
                    .object([
                        "id": .string(m.id.uuidString),
                        "from": .string(m.from),
                        "to": .string(m.to),
                        "body": .string(m.body)
                    ])
                }
                return .success(id: request.id, data: .object(["messages": .array(arr)]))
            }

        case "drop_diagnostics":
            // Which view a drag over the middle of each terminal would meet, and which views
            // along the way take drops.
            guard let window = windowRefs[activeWindowID], let content = window.contentView else {
                return .failure(id: request.id, error: "No window")
            }
            var lines: [JSONValue] = []
            for controller in terminalControllers.values where controller.hostView.window === window {
                let view = controller.hostView
                let centre = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
                let hit = content.superview?.hitTest(content.superview!.convert(centre, from: nil)) ?? content.hitTest(content.convert(centre, from: nil))
                var chain: [String] = []
                var v: NSView? = hit
                while let current = v {
                    let types = current.registeredDraggedTypes.count
                    chain.append("\(type(of: current))\(types > 0 ? "[drops:\(types)]" : "")\(current === view ? "<terminal>" : "")")
                    v = current.superview
                }
                lines.append(.string(chain.joined(separator: " > ")))
            }
            var registered: [JSONValue] = []
            func walk(_ v: NSView) {
                if !v.registeredDraggedTypes.isEmpty {
                    registered.append(.string("\(type(of: v)) \(Int(v.frame.width))x\(Int(v.frame.height)): \(v.registeredDraggedTypes.prefix(4).map(\.rawValue).joined(separator: ","))"))
                }
                v.subviews.forEach(walk)
            }
            walk(content.superview ?? content)
            return .success(id: request.id, data: .object(["hit_chains": .array(lines), "registered": .array(registered)]))

        case "drop_files":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            let sid = resolveSurfaceID(from: request.params, in: ws)
            let paths = (request.params["paths"] ?? "").split(separator: "\n").map(String.init)
                .filter { FileManager.default.fileExists(atPath: $0) }
            guard !paths.isEmpty else { return .failure(id: request.id, error: "No such file") }
            guard terminalControllers[sid] != nil else { return .failure(id: request.id, error: "That tab is not a terminal") }
            handleDroppedFiles(paths.map { URL(fileURLWithPath: $0) }, onSurfaceID: sid)
            return .success(id: request.id, data: .object(["dropped": .int(paths.count), "surface_ref": .string("surface:\(surfaces[sid]?.shortNumber ?? 0)")]))

        case "merge_workspace":
            guard let source = resolveWorkspace(from: request.params, allowFallbackToSelected: false) else {
                return .failure(id: request.id, error: "Say which workspace to merge: vmux merge-workspace <workspace> --into <workspace>")
            }
            guard let intoRaw = request.params["into"],
                  let target = resolveWorkspace(from: ["workspace": intoRaw], allowFallbackToSelected: false) else {
                return .failure(id: request.id, error: "Say where to merge it: --into <workspace>")
            }
            let pane = request.params["pane"].flatMap { raw in target.paneIDs.first { paneGroups[$0].map { "pane:\($0.shortNumber)" } == raw } }
            let moved = mergeWorkspace(source.id, into: target.id, pane: pane)
            guard moved > 0 else { return .failure(id: request.id, error: "Nothing was merged (a workspace cannot be merged into itself)") }
            return .success(id: request.id, data: .object(["moved_tabs": .int(moved), "workspace_ref": .string("workspace:\(target.shortNumber)")]))

        case "clear_events":
            let cleared = eventLog.count
            clearEventLog()
            return .success(id: request.id, data: .object(["cleared": .int(cleared)]))

        case "list_events":
            let limit = Int(request.params["limit"] ?? "40") ?? 40
            let arr: [JSONValue] = eventLog.prefix(limit).map { ev in
                .object([
                    "kind": .string(ev.kind),
                    "detail": .string(ev.detail),
                    "workspace_id": ev.workspaceID.map { .string($0.uuidString) } ?? .null
                ])
            }
            return .success(id: request.id, data: .object(["events": .array(arr)]))

        case "fork_workspace":
            let ws = resolveWorkspace(from: request.params)
            let useWorktree = request.params["worktree"] == "true"
            let name = request.params["name"]
            guard let forked = forkWorkspace(ws?.id, newName: name, useGitWorktree: useWorktree) else {
                return .failure(id: request.id, error: "Failed to fork workspace")
            }
            return .success(id: request.id, data: .object([
                "workspace_id": .string(forked.id.uuidString),
                "workspace_ref": .string("workspace:\(forked.shortNumber)"),
                "name": .string(workspaceDisplayTitle(forked)),
                "cwd": .string(primarySurface(for: forked)?.cwd ?? "")
            ]))

        case "hooks_setup":
            let path = installHooksAndSkill()
            return .success(id: request.id, data: .object([
                "skill_path": .string(path),
                "default_agent": .string(agentCommand)
            ]))

        case "tmux_info":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            let sid = resolveSurfaceID(from: request.params, in: ws)
            let ownerWS = findWorkspaceID(forSurfaceID: sid).flatMap { wid in workspaces.first(where: { $0.id == wid }) } ?? ws
            let shortNum = surfaces[sid]?.shortNumber ?? 1
            return .success(id: request.id, data: .object([
                "pane_id": .string("%\(shortNum)"),
                "window_id": .string("@\(ownerWS.shortNumber)"),
                "window_name": .string(workspaceDisplayTitle(ownerWS)),
                "session_name": .string("vmux")
            ]))

        case "tmux_list_panes":
            let strict = request.params["strict"] == "true"
            guard let ws = resolveWorkspace(from: request.params, allowFallbackToSelected: !strict) else {
                return .failure(id: request.id, error: "Window not found")
            }
            // Panes in a sub-workspace count as the parent's: to the agent that opened them
            // they are still its panes.
            let nested = workspaces.filter { $0.parentWorkspaceID == ws.id }.flatMap(\.paneIDs)
            let paneNums: [JSONValue] = (ws.paneIDs + nested).compactMap { pid in
                guard let pg = paneGroups[pid], let surf = surfaces[pg.selectedSurfaceID] else { return nil }
                return .string("%\(surf.shortNumber)")
            }
            return .success(id: request.id, data: .object([
                "window_id": .string("@\(ws.shortNumber)"),
                "window_name": .string(workspaceDisplayTitle(ws)),
                "session_name": .string("vmux"),
                "panes": .array(paneNums)
            ]))

        case "tmux_has_session":
            let target = (request.params["session"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if target.isEmpty || target == "vmux" || target == "current" {
                return .success(id: request.id, data: .object(["exists": .bool(true)]))
            }
            if resolveWorkspace(from: ["workspace": target], allowFallbackToSelected: false) != nil {
                return .success(id: request.id, data: .object(["exists": .bool(true)]))
            }
            return .failure(id: request.id, error: "Session not found: \(target)")

        case "tmux_respawn_pane":
            guard let ws = resolveWorkspace(from: request.params),
                  let cmd = request.params["command"], !cmd.isEmpty else {
                return .failure(id: request.id, error: "Missing surface or command")
            }
            let sid = resolveSurfaceID(from: request.params, in: ws)
            let ownerWSID = findWorkspaceID(forSurfaceID: sid) ?? ws.id
            let ownerPaneID = findPaneID(forSurfaceID: sid, in: ownerWSID) ?? ws.focusedPaneID
            var extraEnv: [String: String] = [:]
            if let envJSON = request.params["env_json"],
               let data = envJSON.data(using: .utf8),
               let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
                extraEnv = decoded
            }
            guard let controller = terminalControllers[sid] else {
                return .failure(id: request.id, error: "Target terminal controller not found")
            }
            controller.respawn(cwd: request.params["cwd"], command: cmd, extraEnv: extraEnv)
            surfaces[sid]?.resetReportedState()
            surfaces[sid]?.isProcessRunning = true
            surfaces[sid]?.lastAgentProvider = "claude"
            let roleTitle = surfaces[sid]?.customTitle ?? "teammate"
            if let idx = agentRuns.firstIndex(where: { $0.surfaceID == sid }) {
                agentRuns[idx].status = "running"
            } else {
                agentRuns.insert(AgentRunItem(
                    id: UUID(),
                    role: roleTitle,
                    cli: "claude",
                    workspaceID: ownerWSID,
                    paneID: ownerPaneID,
                    surfaceID: sid,
                    status: "running",
                    startedAt: Date()
                ), at: 0)
            }
            recordEvent("agent.spawn", detail: "\(roleTitle) (claude-teams)", workspaceID: ownerWSID)
            savePersistedState()
            return .success(id: request.id, data: .object([
                "surface_ref": .string("surface:\(surfaces[sid]?.shortNumber ?? 1)")
            ]))

        case "tmux_select_pane":
            guard let ws = resolveWorkspace(from: request.params) else {
                return .failure(id: request.id, error: "Workspace not found")
            }
            let sid = resolveSurfaceID(from: request.params, in: ws)
            if let title = request.params["title"], !title.isEmpty {
                surfaces[sid]?.customTitle = title
                if let idx = agentRuns.firstIndex(where: { $0.surfaceID == sid }) {
                    agentRuns[idx].role = title
                }
            }
            if request.params["focus"] == "true",
               let ownerWSID = findWorkspaceID(forSurfaceID: sid),
               let ownerPaneID = findPaneID(forSurfaceID: sid, in: ownerWSID) {
                selectSurface(sid, in: ownerPaneID, workspaceID: ownerWSID)
            }
            return .success(id: request.id)

        case "tmux_equalize":
            if let ws = resolveWorkspace(from: request.params) {
                ws.root = ws.root.equalizingRatios()
                savePersistedState()
            } else {
                equalizeFocusedSplits()
            }
            return .success(id: request.id)

        default:
            return .failure(id: request.id, error: "Unknown command: \(request.command)", code: "unknown_method")
        }
    }

    // MARK: - Reference Resolvers (UUID, short ref `workspace:1` / `pane:2` / `surface:3`, or name)

    private func resolveWorkspace(from params: [String: String], allowFallbackToSelected: Bool = true) -> WorkspaceModel? {
        let candidate = params["workspace"] ?? params["workspace_id"]
        if let raw = candidate, !raw.isEmpty {
            if let uuid = UUID(uuidString: raw) {
                return workspaces.first(where: { $0.id == uuid })
            }
            if raw.hasPrefix("workspace:"), let num = Int(raw.dropFirst("workspace:".count)) {
                return workspaces.first(where: { $0.shortNumber == num })
            }
            if let idx = Int(raw), idx >= 1 && idx <= workspaces.count {
                return workspaces[idx - 1]
            }
            if let byName = workspaces.first(where: { workspaceDisplayTitle($0).caseInsensitiveCompare(raw) == .orderedSame }) {
                return byName
            }
        }
        if let surfRaw = params["surface"] ?? params["surface_id"], !surfRaw.isEmpty {
            var matchedSurfID: UUID?
            if let uuid = UUID(uuidString: surfRaw) {
                matchedSurfID = uuid
            } else if surfRaw.hasPrefix("surface:"), let num = Int(surfRaw.dropFirst("surface:".count)) {
                matchedSurfID = surfaces.values.first(where: { $0.shortNumber == num })?.id
            }
            if let sid = matchedSurfID,
               let wsID = findWorkspaceID(forSurfaceID: sid),
               let ws = workspaces.first(where: { $0.id == wsID }) {
                return ws
            }
        }
        return allowFallbackToSelected ? selectedWorkspace : nil
    }

    private func resolvePaneID(from params: [String: String], in workspace: WorkspaceModel) -> UUID {
        let raw = params["pane"] ?? params["pane_id"]
        if let raw, !raw.isEmpty {
            if let uuid = UUID(uuidString: raw), workspace.root.contains(paneID: uuid) {
                return uuid
            }
            if raw.hasPrefix("pane:"), let num = Int(raw.dropFirst("pane:".count)),
               let match = workspace.paneIDs.first(where: { paneGroups[$0]?.shortNumber == num }) {
                return match
            }
        }
        if let surfRaw = params["surface"] ?? params["surface_id"], !surfRaw.isEmpty {
            var matchedSurfID: UUID?
            if let uuid = UUID(uuidString: surfRaw) {
                matchedSurfID = uuid
            } else if surfRaw.hasPrefix("surface:"), let num = Int(surfRaw.dropFirst("surface:".count)) {
                matchedSurfID = surfaces.values.first(where: { $0.shortNumber == num })?.id
            }
            if let sid = matchedSurfID,
               let pid = findPaneID(forSurfaceID: sid, in: workspace.id) {
                return pid
            }
        }
        return workspace.focusedPaneID
    }

    private func resolveSurfaceID(from params: [String: String], in workspace: WorkspaceModel) -> UUID {
        let raw = params["surface"] ?? params["surface_id"]
        if let raw, !raw.isEmpty {
            if let uuid = UUID(uuidString: raw), surfaces[uuid] != nil {
                return uuid
            }
            if raw.hasPrefix("surface:"), let num = Int(raw.dropFirst("surface:".count)),
               let match = surfaces.values.first(where: { $0.shortNumber == num }) {
                return match.id
            }
        }
        let pid = resolvePaneID(from: params, in: workspace)
        // With nothing to fall back on, an ID that matches no surface makes the caller
        // answer "not found" rather than crash.
        return paneGroups[pid]?.selectedSurfaceID ?? surfaces.keys.first ?? UUID()
    }

    private func findFirstBrowserSurface(in workspace: WorkspaceModel) -> UUID? {
        for pid in workspace.paneIDs {
            if let pg = paneGroups[pid],
               let sid = pg.surfaceIDs.first(where: { surfaces[$0]?.kind == .browser }) {
                return sid
            }
        }
        return nil
    }

    private func resolveBrowserSurfaceID(from params: [String: String], in workspace: WorkspaceModel) -> UUID? {
        let candidate = resolveSurfaceID(from: params, in: workspace)
        if surfaces[candidate]?.kind == .browser {
            return candidate
        }
        return findFirstBrowserSurface(in: workspace)
    }

    /// Turns a script's failure token (`STALE_REF:@e5`, `NOT_FOUND:#x`, ...) into an error
    /// message; nil when the script succeeded.
    static func browserElementFailure(_ result: String) -> String? {
        for failure in ["STALE_REF:", "NOT_FOUND:", "NOT_A_SELECT:", "NO_SUCH_OPTION:", "NOT_CHECKABLE:"] where result.hasPrefix(failure) {
            let hint = failure == "STALE_REF:" ? " (the page changed; take a new snapshot)" : ""
            return "Element not found or unusable: \(result)\(hint)"
        }
        return nil
    }

    /// The automation commands that act on one browser pane.
    private func handleBrowserAutomation(_ request: VmuxRequest, browser: BrowserPaneController) async -> VmuxResponse {
        let p = request.params
        let target = p["target"].flatMap { $0.isEmpty ? nil : $0 }

        /// Scripts answer `KIND:detail`; a failure kind becomes an error reply.
        func reply(_ script: String) async -> VmuxResponse {
            do {
                let result = try await browser.evaluateJavaScript(script)
                if let failure = Self.browserElementFailure(result) {
                    return .failure(id: request.id, error: failure, code: "not_found")
                }
                return .success(id: request.id, data: .object(["status": .string(result)]))
            } catch {
                return .failure(id: request.id, error: error.localizedDescription)
            }
        }

        switch request.command {
        case "browser_wait":
            guard let condition = BrowserScripts.WaitCondition(params: p) else {
                return .failure(id: request.id, error: "Missing condition: give selector, gone, text, url_contains or load")
            }
            let millis = Double(p["timeout"] ?? "") ?? 10_000
            let timeout = min(max(millis, 0), 120_000) / 1000
            let started = Date()
            let met = await browser.wait(for: condition, timeout: timeout)
            let waited = Int(Date().timeIntervalSince(started) * 1000)
            guard met else {
                return .failure(id: request.id, error: "Timed out after \(waited) ms waiting for the condition", code: "timeout")
            }
            return .success(id: request.id, data: .object(["waited_ms": .int(waited), "url": .string(browser.currentURL)]))

        case "browser_text":
            do {
                let raw = try await browser.evaluateJavaScript(BrowserScripts.text(target))
                if target != nil, !raw.hasPrefix("TEXT:") {
                    return .failure(id: request.id, error: "Element not found: \(raw)", code: "not_found")
                }
                let text = target == nil ? raw : String(raw.dropFirst("TEXT:".count))
                return .success(id: request.id, data: .object(["text": .string(String(text.prefix(200_000)))]))
            } catch {
                return .failure(id: request.id, error: error.localizedDescription)
            }

        case "browser_html":
            do {
                let raw = try await browser.evaluateJavaScript(BrowserScripts.html(target))
                if target != nil, !raw.hasPrefix("HTML:") {
                    return .failure(id: request.id, error: "Element not found: \(raw)", code: "not_found")
                }
                let html = target == nil ? raw : String(raw.dropFirst("HTML:".count))
                return .success(id: request.id, data: .object(["html": .string(String(html.prefix(1_000_000)))]))
            } catch {
                return .failure(id: request.id, error: error.localizedDescription)
            }

        case "browser_press":
            guard let key = p["key"], !key.isEmpty else {
                return .failure(id: request.id, error: "Missing key")
            }
            return await reply(BrowserScripts.press(key, target: target))

        case "browser_select":
            guard let target, let value = p["value"] else {
                return .failure(id: request.id, error: "Missing target or value")
            }
            return await reply(BrowserScripts.select(target, value: value))

        case "browser_check":
            guard let target else {
                return .failure(id: request.id, error: "Missing target")
            }
            return await reply(BrowserScripts.setChecked(target, p["checked"] != "false"))

        case "browser_hover":
            guard let target else {
                return .failure(id: request.id, error: "Missing target")
            }
            return await reply(BrowserScripts.hover(target))

        case "browser_scroll":
            return await reply(BrowserScripts.scroll(target, dy: Int(p["dy"] ?? "") ?? 600))

        case "browser_title":
            return .success(id: request.id, data: .object([
                "title": .string(browser.webView.title ?? browser.pageTitle),
                "url": .string(browser.webView.url?.absoluteString ?? browser.currentURL),
                "loading": .bool(browser.isLoading),
                "profile": .string(browser.profile ?? "default")
            ]))

        case "browser_dialog":
            // `accept` / `dismiss` queue an answer for the next dialog; with no action this
            // reports the last dialog the page raised.
            switch p["action"] ?? "status" {
            case "accept":
                browser.queuedDialogAnswers.append(.init(accept: true, text: p["text"]))
            case "dismiss":
                browser.queuedDialogAnswers.append(.init(accept: false, text: nil))
            case "clear":
                browser.queuedDialogAnswers.removeAll()
            case "status":
                break
            default:
                return .failure(id: request.id, error: "Invalid action: use accept, dismiss, clear or status")
            }
            var data: [String: JSONValue] = ["queued_answers": .int(browser.queuedDialogAnswers.count)]
            if let last = browser.lastDialog {
                data["last"] = .object(["kind": .string(last.kind), "message": .string(last.message), "answer": .string(last.answer)])
            }
            return .success(id: request.id, data: .object(data))

        default:
            return .failure(id: request.id, error: "Unknown command: \(request.command)", code: "unknown_method")
        }
    }
}
