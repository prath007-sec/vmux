import AppKit
import SwiftUI
import VmuxProtocol

struct SettingsSheetView: View {
    @Bindable var store: AppStore

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(VmuxTheme.activeWorkspaceBlue)
                    Text("vmux Settings")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(VmuxTheme.textPrimary)
                }
                Spacer()
                Button("Done") {
                    store.showSettingsSheet = false
                }
                .buttonStyle(.plain)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(VmuxTheme.activeWorkspaceBlue)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(VmuxTheme.titlebarBg)

            Rectangle().fill(VmuxTheme.divider).frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    settingsCard(title: "APPEARANCE") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Theme")
                                    .font(.system(size: 12))
                                    .foregroundStyle(VmuxTheme.textPrimary)
                                Spacer()
                                Picker("", selection: Binding(
                                    get: { store.themePreset },
                                    set: { store.setThemePreset($0) }
                                )) {
                                    ForEach(VmuxThemePreset.allCases, id: \.self) { preset in
                                        Text(preset.rawValue).tag(preset)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 190)
                            }

                            HStack {
                                Text("Terminal Font Size (\(Int(store.ghosttyConfig.fontSize + store.fontSizeOffset)) pt)")
                                    .font(.system(size: 12))
                                    .foregroundStyle(VmuxTheme.textPrimary)
                                Spacer()
                                HStack(spacing: 6) {
                                    Button("-") { store.adjustFontSize(delta: -1) }
                                        .buttonStyle(.bordered)
                                    Button("Reset") { store.resetFontSize() }
                                        .buttonStyle(.bordered)
                                    Button("+") { store.adjustFontSize(delta: 1) }
                                        .buttonStyle(.bordered)
                                }
                            }
                        }
                    }

                    settingsCard(title: "AGENTS & TERMINAL") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Default Agent CLI (⇧⌘G)")
                                    .font(.system(size: 12))
                                    .foregroundStyle(VmuxTheme.textPrimary)
                                Spacer()
                                TextField("agy", text: $store.agentCommand)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12, design: .monospaced))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .frame(width: 140)
                                    .background(RoundedRectangle(cornerRadius: 5).fill(VmuxTheme.canvasBg))
                                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(VmuxTheme.divider, lineWidth: 1))
                            }

                            Toggle("Auto-Resume Saved Agent Sessions on Reopen", isOn: $store.autoResumeAgents)
                                .font(.system(size: 12))
                                .foregroundStyle(VmuxTheme.textPrimary)
                                .toggleStyle(.switch)

                            HStack {
                                Text("Background Command Alert Threshold (sec)")
                                    .font(.system(size: 12))
                                    .foregroundStyle(VmuxTheme.textPrimary)
                                Spacer()
                                TextField("10", value: $store.notifyMinSeconds, format: .number)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12, design: .monospaced))
                                    .multilineTextAlignment(.trailing)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .frame(width: 70)
                                    .background(RoundedRectangle(cornerRadius: 5).fill(VmuxTheme.canvasBg))
                                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(VmuxTheme.divider, lineWidth: 1))
                            }

                            Toggle("Save a Checkpoint of the Project Around Each Agent Turn", isOn: $store.autoCheckpoints)
                                .font(.system(size: 12))
                                .foregroundStyle(VmuxTheme.textPrimary)
                                .toggleStyle(.switch)
                                .help("Lets you roll the files back from Checkpoints… in the command palette. Kept inside the repository, out of your branches and stashes.")

                            Toggle("Open Subagents in a Sub-Workspace Under the Agent's Workspace", isOn: $store.subagentWorkspaces)
                                .font(.system(size: 12))
                                .foregroundStyle(VmuxTheme.textPrimary)
                                .toggleStyle(.switch)
                                .help("Off: subagents open as split panes beside the agent. On: they open in a workspace nested under the agent's in the sidebar, which you can click to watch them.")

                            Toggle("Have Agents Shut Their Subagents Down When Done", isOn: $store.closeFinishedSubagents)
                                .font(.system(size: 12))
                                .foregroundStyle(VmuxTheme.textPrimary)
                                .toggleStyle(.switch)
                                .help("The agent is asked to shut each subagent down once it has reported back, which closes its pane. Applies to agents started after the change.")

                            HStack {
                                Text("Run on Each Notification")
                                    .font(.system(size: 12))
                                    .foregroundStyle(VmuxTheme.textPrimary)
                                    .help("A shell command. It gets VMUX_NOTIFICATION_TITLE, _BODY and _SOURCE in its environment.")
                                Spacer()
                                TextField("e.g. afplay /System/Library/Sounds/Glass.aiff", text: $store.notificationCommand)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12, design: .monospaced))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .frame(width: 260)
                                    .background(RoundedRectangle(cornerRadius: 5).fill(VmuxTheme.canvasBg))
                                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(VmuxTheme.divider, lineWidth: 1))
                            }

                            HStack {
                                Text("Who May Control vmux")
                                    .font(.system(size: 12))
                                    .foregroundStyle(VmuxTheme.textPrimary)
                                    .help("Which programs may use the vmux command and socket.")
                                Spacer()
                                Picker("", selection: $store.socketAccessMode) {
                                    Text("Any of my programs").tag("sameUser")
                                    Text("Only programs started in vmux").tag("descendants")
                                }
                                .labelsHidden()
                                .frame(width: 260)
                            }

                            HStack(spacing: 8) {
                                Button("Install Subagent Skill & Hooks") {
                                    let skillPath = store.installHooksAndSkill()
                                    store.statusBannerMessage = "Installed skill: \(skillPath)"
                                }
                                .buttonStyle(.bordered)

                                if !store.statusBannerMessage.isEmpty {
                                    Text(store.statusBannerMessage)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(VmuxTheme.green)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }

                    settingsCard(title: "BROWSER & SSH") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Default Browser URL")
                                    .font(.system(size: 12))
                                    .foregroundStyle(VmuxTheme.textPrimary)
                                Spacer()
                                TextField("https://www.google.com", text: $store.defaultBrowserURL)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .frame(width: 210)
                                    .background(RoundedRectangle(cornerRadius: 5).fill(VmuxTheme.canvasBg))
                                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(VmuxTheme.divider, lineWidth: 1))
                            }

                            HStack {
                                Text("Default SSH Transport")
                                    .font(.system(size: 12))
                                    .foregroundStyle(VmuxTheme.textPrimary)
                                Spacer()
                                Picker("", selection: $store.defaultSSHTransport) {
                                    Text("ssh").tag("ssh")
                                    Text("mosh").tag("mosh")
                                }
                                .pickerStyle(.segmented)
                                .frame(width: 140)
                            }

                            HStack(spacing: 8) {
                                Button("Import HTML Bookmarks…") {
                                    store.importBookmarksViaPicker()
                                }
                                .buttonStyle(.bordered)

                                if !store.browserBookmarks.isEmpty {
                                    Text("\(store.browserBookmarks.count) bookmarks saved")
                                        .font(.system(size: 11))
                                        .foregroundStyle(VmuxTheme.textSecondary)
                                }
                            }
                        }
                    }

                    settingsCard(title: "KEYBOARD SHORTCUTS") {
                        let conflicts = ShortcutResolver.conflicts(defaults: ShortcutCatalog.defaults, overrides: store.shortcutOverrides)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Type a shortcut such as cmd+shift+t. Leave a field empty for the default; type none to remove the shortcut.")
                                .font(.system(size: 10.5))
                                .foregroundStyle(VmuxTheme.textMuted)
                            ForEach(ShortcutCatalog.all, id: \.id) { entry in
                                let override = store.shortcutOverrides[entry.id]
                                let invalid = override.map { !$0.isEmpty && ShortcutSpec.parse($0) == nil } ?? false
                                let clash = conflicts[entry.id] != nil
                                HStack {
                                    Text(entry.title)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(VmuxTheme.textPrimary)
                                        .lineLimit(1)
                                    Spacer()
                                    if invalid || clash {
                                        Text(invalid ? "not a shortcut" : "already used")
                                            .font(.system(size: 10))
                                            .foregroundStyle(VmuxTheme.red)
                                    }
                                    TextField(entry.defaultText, text: Binding(
                                        get: { override.map { $0.isEmpty ? "none" : $0 } ?? "" },
                                        set: { store.setShortcutOverride(entry.id, text: $0 == "none" ? " " : $0, keepEmpty: $0 == "none") }
                                    ))
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .frame(width: 150)
                                    .background(RoundedRectangle(cornerRadius: 5).fill(VmuxTheme.canvasBg))
                                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(invalid || clash ? VmuxTheme.red : VmuxTheme.divider, lineWidth: 1))
                                    .accessibilityLabel("Shortcut for \(entry.title)")
                                }
                            }
                        }
                    }

                    settingsCard(title: "CUSTOM CONFIG (vmux.json)") {
                        HStack(spacing: 8) {
                            Button("Open ~/.config/vmux/vmux.json") {
                                store.openOrCreateGlobalConfig()
                            }
                            .buttonStyle(.bordered)

                            Button("Create Project vmux.json") {
                                store.createProjectConfigInFocusedWorkspace()
                            }
                            .buttonStyle(.bordered)

                            Button("Reload (⌘⇧,)") {
                                store.reloadConfiguration()
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                }
                .padding(16)
            }
        }
        .frame(width: 560, height: 560)
        .background(VmuxTheme.sidebarBg)
        .preferredColorScheme(VmuxTheme.palette.isDark ? .dark : .light)
        .onChange(of: store.settingsFingerprint) { _, _ in store.saveSettings() }
    }

    private func settingsCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(VmuxTheme.textMuted)

            content()
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(VmuxTheme.ink.opacity(0.035)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(VmuxTheme.divider, lineWidth: 1))
        }
    }
}
