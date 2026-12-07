import SwiftUI

/// Arrow-key movement through the palette list, kept inside its bounds.
enum PaletteSelection {
    static func moved(from index: Int, by delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(index + delta, 0), count - 1)
    }
}

struct CommandPaletteOverlayView: View {
    @Bindable var store: AppStore

    var body: some View {
        let items = store.paletteItems()

        ZStack(alignment: .top) {
            Color.black.opacity(0.42)
                .ignoresSafeArea()
                .onTapGesture {
                    store.showCommandPalette = false
                }

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(VmuxTheme.iconSecondary)

                    TextField(
                        store.commandPaletteMode == .checkpoints
                            ? (store.checkpoints.isEmpty ? "No checkpoints yet for this project" : "Choose a checkpoint to restore…")
                            : store.commandPaletteMode == .searchPanes
                            ? "Search the output of every terminal…"
                            : (store.commandPaletteMode == .workspacesOnly
                                ? "Switch to workspace…"
                                : "Type a command or workspace…"),
                        text: $store.commandPaletteQuery,
                        onCommit: {
                            let clamped = min(max(store.commandPaletteSelectedIndex, 0), max(items.count - 1, 0))
                            if clamped < items.count {
                                let chosen = items[clamped]
                                store.showCommandPalette = false
                                chosen.action()
                            }
                        }
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
                    .foregroundStyle(VmuxTheme.textPrimary)
                    .onKeyPress(.downArrow) {
                        store.commandPaletteSelectedIndex = PaletteSelection.moved(
                            from: store.commandPaletteSelectedIndex, by: 1, count: items.count)
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        store.commandPaletteSelectedIndex = PaletteSelection.moved(
                            from: store.commandPaletteSelectedIndex, by: -1, count: items.count)
                        return .handled
                    }
                    .onKeyPress(.escape) {
                        store.showCommandPalette = false
                        return .handled
                    }
                    .onChange(of: store.commandPaletteQuery) { _, _ in
                        // A new filter means a new list; start from its first row.
                        store.commandPaletteSelectedIndex = 0
                    }

                    Button("Esc") {
                        store.showCommandPalette = false
                    }
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(VmuxTheme.textMuted)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(VmuxTheme.footerPillBg))
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)

                Rectangle().fill(VmuxTheme.divider).frame(height: 1)

                ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                            let isHighlighted = (idx == store.commandPaletteSelectedIndex)
                            Button {
                                store.showCommandPalette = false
                                item.action()
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: item.icon)
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(isHighlighted ? .white : VmuxTheme.iconSecondary)
                                        .frame(width: 18)

                                    VStack(alignment: .leading, spacing: 1.5) {
                                        Text(item.title)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundStyle(isHighlighted ? .white : VmuxTheme.textPrimary)
                                        if let subtitle = item.subtitle, !subtitle.isEmpty {
                                            Text(subtitle)
                                                .font(.system(size: 11))
                                                .foregroundStyle(isHighlighted ? .white.opacity(0.8) : VmuxTheme.textSecondary)
                                                .lineLimit(1)
                                        }
                                    }

                                    Spacer()

                                    if let shortcut = item.shortcut {
                                        Text(shortcut)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(isHighlighted ? .white.opacity(0.9) : VmuxTheme.textMuted)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(isHighlighted ? VmuxTheme.activeWorkspaceBlue : Color.clear)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .id(idx)
                        }
                    }
                    .padding(6)
                }
                .onChange(of: store.commandPaletteSelectedIndex) { _, newIndex in
                    proxy.scrollTo(newIndex)
                }
                }
                .frame(maxHeight: 330)
            }
            .frame(width: 520)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(VmuxTheme.panelBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(VmuxTheme.ink.opacity(0.14), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.55), radius: 24, y: 10)
            .padding(.top, 64)
        }
    }
}

struct ShortcutsReferenceSheet: View {
    let store: AppStore

    private let rows: [(String, String)] = [
        ("Command Palette", "⇧⌘P"),
        ("Saved Snippets & Commands", "⇧⌘K"),
        ("New Gemini (agy) Tab", "⇧⌘G"),
        ("Switch Workspace", "⌘P"),
        ("Toggle Left Sidebar", "⌘B"),
        ("Toggle Right Diff / Inspector", "⌥⌘B"),
        ("Workspace Notes & Todos", "⌥⌘E"),
        ("Reopen Closed Tab / Workspace", "⇧⌘T"),
        ("Find in Terminal / Browser", "⌘F"),
        ("Find Next / Previous", "⌘G / ⌥⌘G"),
        ("Clear Scrollback", "⌘K"),
        ("Zoom Font (+ / - / Reset)", "⌘= / ⌘- / ⌘0"),
        ("Equalize Splits", "⌃⌘="),
        ("Flash Focused Panel", "⇧⌘H"),
        ("Notifications Inbox", "⇧⌘I"),
        ("Jump to Latest Unread", "⇧⌘U"),
        ("Toggle Read / Unread", "⌥⌘U"),
        ("New Workspace", "⌘N"),
        ("Workspace 1–8", "⌘1 – ⌘8"),
        ("Rename Workspace", "⇧⌘R"),
        ("Mark Workspace Done", "⌘;"),
        ("New Terminal Tab", "⌘T"),
        ("Next / Previous Tab", "⇧⌘] / ⇧⌘["),
        ("Rename Tab", "⌘R"),
        ("Close Tab / Pane", "⌘W"),
        ("Close Workspace", "⇧⌘W"),
        ("Split Right", "⌘D"),
        ("Split Down", "⇧⌘D"),
        ("Focus Pane Directionally", "⌥⌘←/→/↑/↓"),
        ("Resize Focused Split", "⌃⇧H / J / K / L"),
        ("Toggle Pane Zoom", "⇧⌘↩"),
        ("Open Browser in Split", "⇧⌘L"),
        ("Focus Browser Address Bar", "⌘L"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("vmux Keyboard Shortcuts")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(VmuxTheme.textPrimary)
                Spacer()
                Button("Done") {
                    store.showShortcutsSheet = false
                }
                .buttonStyle(.plain)
                .foregroundStyle(VmuxTheme.activeWorkspaceBlue)
            }
            .padding(14)

            Rectangle().fill(VmuxTheme.divider).frame(height: 1)

            ScrollView {
                VStack(spacing: 4) {
                    ForEach(rows, id: \.0) { label, keys in
                        HStack {
                            Text(label)
                                .font(.system(size: 12.5))
                                .foregroundStyle(VmuxTheme.textPrimary)
                            Spacer()
                            Text(keys)
                                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(VmuxTheme.textSecondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(RoundedRectangle(cornerRadius: 4).fill(VmuxTheme.footerPillBg))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                    }
                }
                .padding(.vertical, 8)
            }
        }
        .frame(width: 420, height: 460)
        .background(VmuxTheme.sidebarBg)
    }
}

struct SnippetsOverlayView: View {
    @Bindable var store: AppStore

    var body: some View {
        let items = store.filteredSnippets()

        ZStack(alignment: .top) {
            Color.black.opacity(0.42)
                .ignoresSafeArea()
                .onTapGesture {
                    store.showSnippetsOverlay = false
                }

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "text.badge.star")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(VmuxTheme.activeWorkspaceBlue)

                    TextField("Filter saved snippets or commands…", text: $store.snippetSearchQuery, onCommit: {
                        if let first = items.first {
                            store.runSnippet(first)
                        }
                    })
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
                    .foregroundStyle(VmuxTheme.textPrimary)

                    Button("Esc") {
                        store.showSnippetsOverlay = false
                    }
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(VmuxTheme.textMuted)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(VmuxTheme.footerPillBg))
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)

                Rectangle().fill(VmuxTheme.divider).frame(height: 1)

                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(items) { item in
                            HStack(spacing: 8) {
                                Button {
                                    store.runSnippet(item, executeImmediately: true)
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "apple.terminal")
                                            .font(.system(size: 12))
                                            .foregroundStyle(VmuxTheme.iconSecondary)
                                            .frame(width: 18)

                                        VStack(alignment: .leading, spacing: 1.5) {
                                            Text(item.title)
                                                .font(.system(size: 12.5, weight: .medium))
                                                .foregroundStyle(VmuxTheme.textPrimary)
                                            Text(item.command)
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundStyle(VmuxTheme.textSecondary)
                                                .lineLimit(1)
                                        }

                                        Spacer()
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    store.runSnippet(item, executeImmediately: false)
                                } label: {
                                    Image(systemName: "square.and.arrow.down")
                                        .font(.system(size: 11))
                                        .foregroundStyle(VmuxTheme.textMuted)
                                        .frame(width: 22, height: 22)
                                }
                                .buttonStyle(.plain)
                                .help("Insert without pressing Enter")

                                Button {
                                    store.deleteSnippet(item.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11))
                                        .foregroundStyle(VmuxTheme.textMuted)
                                        .frame(width: 22, height: 22)
                                }
                                .buttonStyle(.plain)
                                .help("Delete Snippet")
                            }
                            .padding(.horizontal, 4)
                            .background(RoundedRectangle(cornerRadius: 6).fill(VmuxTheme.rowHoverBg))
                        }
                    }
                    .padding(8)
                }
                .frame(maxHeight: 260)

                Rectangle().fill(VmuxTheme.divider).frame(height: 1)

                // Add new snippet inline form
                HStack(spacing: 6) {
                    TextField("Title", text: $store.newSnippetTitle)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(VmuxTheme.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .frame(width: 130)
                        .background(RoundedRectangle(cornerRadius: 5).fill(VmuxTheme.canvasBg))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(VmuxTheme.divider, lineWidth: 1))

                    TextField("Command (e.g. agy --help)", text: $store.newSnippetCommand, onCommit: {
                        store.addSnippet()
                    })
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(VmuxTheme.textPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 5).fill(VmuxTheme.canvasBg))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(VmuxTheme.divider, lineWidth: 1))

                    Button("Save") {
                        store.addSnippet()
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 5).fill(VmuxTheme.activeWorkspaceBlue))
                    .buttonStyle(.plain)
                }
                .padding(10)
                .background(VmuxTheme.sidebarBg)
            }
            .frame(width: 540)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(VmuxTheme.panelBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(VmuxTheme.ink.opacity(0.14), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.55), radius: 24, y: 10)
            .padding(.top, 64)
        }
    }
}

struct SSHConnectSheetView: View {
    @Bindable var store: AppStore

    var body: some View {
        let hosts = SSHWorkspaceService.parseSSHConfig()

        VStack(spacing: 0) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "network")
                        .font(.system(size: 13))
                        .foregroundStyle(VmuxTheme.activeWorkspaceBlue)
                    Text("Connect SSH / Mosh Workspace")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(VmuxTheme.textPrimary)
                }
                Spacer()
                Button("Close") {
                    store.showSSHConnectSheet = false
                }
                .buttonStyle(.plain)
                .foregroundStyle(VmuxTheme.textSecondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(VmuxTheme.titlebarBg)

            Rectangle().fill(VmuxTheme.divider).frame(height: 1)

            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("DESTINATION")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(VmuxTheme.textMuted)

                    HStack(spacing: 8) {
                        TextField("user@host or ~/.ssh/config alias", text: $store.sshHostDraft, onCommit: {
                            store.submitSSHConnectSheet()
                        })
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundStyle(VmuxTheme.textPrimary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(VmuxTheme.canvasBg))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(VmuxTheme.divider, lineWidth: 1))

                        Picker("", selection: $store.sshTransportDraft) {
                            Text("ssh").tag("ssh")
                            Text("mosh").tag("mosh")
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 120)
                    }
                }

                HStack(spacing: 8) {
                    Text("Forward Remote Port (optional):")
                        .font(.system(size: 11.5))
                        .foregroundStyle(VmuxTheme.textSecondary)

                    TextField("e.g. 3000", text: $store.sshForwardPortDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .frame(width: 90)
                        .background(RoundedRectangle(cornerRadius: 5).fill(VmuxTheme.canvasBg))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(VmuxTheme.divider, lineWidth: 1))

                    Spacer()

                    Button("Connect") {
                        store.submitSSHConnectSheet()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.sshHostDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if !hosts.isEmpty {
                    Rectangle().fill(VmuxTheme.divider).frame(height: 1)

                    Text("~/.ssh/config HOSTS")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(VmuxTheme.textMuted)

                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(hosts) { h in
                                Button {
                                    store.sshHostDraft = h.alias
                                    store.submitSSHConnectSheet()
                                } label: {
                                    HStack {
                                        Text(h.alias)
                                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(VmuxTheme.textPrimary)
                                        if let hn = h.hostName {
                                            Text("\(h.user.map { "\($0)@" } ?? "")\(hn)")
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundStyle(VmuxTheme.textMuted)
                                        }
                                        Spacer()
                                        Text("Connect")
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundStyle(VmuxTheme.activeWorkspaceBlue)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(VmuxTheme.rowHoverBg))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(maxHeight: 190)
                }
            }
            .padding(16)
        }
        .frame(width: 470)
        .background(VmuxTheme.sidebarBg)
    }
}
