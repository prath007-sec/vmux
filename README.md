# vmux

A native macOS terminal & AI coding agent multiplexer built with **Swift, SwiftUI, AppKit, SwiftTerm, and WKWebView** — designed for orchestrating Claude Code (`claude`), Antigravity (`agy`), Gemini CLI (`gemini`), and Codex CLI (`codex`) across parallel split panes, worktrees, SSH hosts, and an integrated browser.

## Key Features

- **Premiere-Style Drag & Dock Panes**: Lift any tab out of its pane and dock it left, right, top, bottom, or into another pane/workspace with live drop-zone previews.
- **Window → Workspace → Pane → Surface Hierarchy**: Vertical sidebar with workspace groups, GitHub PR & CI status badges, recursive splits with draggable dividers, and multi-tab terminal + `WKWebView` browser surfaces.
- **Right Inspector Sidebar (`⌥⌘B` / `⌥⌘E`)**: Diff Sidecar (`git diff` & changed files), File Tree explorer, Workspace Notes & Todos, and an **Agents Inbox (`⌥⌘A`)**.
- **Native Multi-Agent Subagents & `tmux` Compatibility Shim**:
  - `vmux spawn-agent` opens subagents directly into visible split panes or workspaces.
  - Bundled Mach-O `tmux` shim (`vmux agent-teams claude`) intercepts `tmux split-window` / `send-keys` / `capture-pane` and turns them into native `vmux` panes.
  - Built-in inter-agent message bus (`vmux msg send/inbox`) and activity feed (`vmux events`).
- **Universal Multi-CLI Token & Context Meter**: Reads API-reported `input`, `cached`, and `output` tokens, context `%`, and model names from local session logs for **Claude Code (`claude`)**, **Antigravity (`agy`)**, **Gemini CLI (`gemini`)**, and **Codex CLI (`codex`)** — plus `vmux report-tokens`.
- **Agent-Controllable Browser (`agent-browser`)**: Open split previews (`⇧⌘L`), automate DOM snapshots/clicks/fills/eval/screenshots (`vmux browser ...`), inspect console & network logs in a collapsible DevTools drawer, and import HTML bookmarks.
- **Supercharged SSH, Mosh & `local-tmux` (`⇧⌘S`)**: `~/.ssh/config` host picker, `mosh` transport option, managed `ssh -N -L` port tunnels (`vmux ssh-forward`), drag-and-drop local path pasting or remote SCP `/tmp/` upload, and persistent `local-tmux` sessions.
- **Session Recovery & Configuration (`⌘,`)**: Reopen closed tabs/workspaces (`⇧⌘T`), `vmux fork [--worktree]`, theme presets, `~/.config/vmux/vmux.json` + project `vmux.json` commands, Ghostty config compatibility (`~/.config/ghostty/config`), and `vmux completion zsh|bash|fish`.

## Requirements

- macOS 14.0+ (Sonoma or newer)
- Xcode Command Line Tools (`xcode-select --install`) for building from source

## Install

### Option 1: 1-Line Terminal Install (Recommended for Claude Code / CLI Users)

Installs `/Applications/Vmux.app`, links the `vmux` CLI, clears Gatekeeper quarantine, and configures subagent skills for Claude Code, Antigravity, and Codex automatically:

```bash
curl -fsSL https://raw.githubusercontent.com/prath007-sec/vmux/main/scripts/install.sh | bash
```

### Option 2: Download `.dmg` Installer

Download [**`Vmux.dmg`**](https://github.com/prath007-sec/vmux/releases/latest/download/Vmux.dmg) from [GitHub Releases](https://github.com/prath007-sec/vmux/releases/latest), open it, and drag **Vmux** into **Applications**.

Since public builds are currently ad-hoc signed (without Apple Developer ID notarization), clear the quarantine attribute once in Terminal before first launch (or use **System Settings → Privacy & Security → Open Anyway**):

```bash
xattr -cr /Applications/Vmux.app
ln -sf /Applications/Vmux.app/Contents/MacOS/vmux-cli /opt/homebrew/bin/vmux
open -a /Applications/Vmux.app
```

*(Note: replace `/opt/homebrew/bin/vmux` with `/usr/local/bin/vmux` on Intel Macs.)*

### Option 3: Build from Source

Building on your own Mac signs the app locally so macOS Gatekeeper opens it directly:

```bash
./scripts/build-app.sh release

rm -rf /Applications/Vmux.app
cp -R dist/Vmux.app /Applications/Vmux.app
ln -sf /Applications/Vmux.app/Contents/MacOS/vmux-cli /opt/homebrew/bin/vmux
open -a /Applications/Vmux.app
```

*(Or run `./scripts/build-dmg.sh` to create `dist/Vmux.dmg` and `dist/Vmux-macos-arm64.zip`.)*

## Using with Claude Code (`claude`), Antigravity (`agy`), Gemini & Codex

1. **Set Default CLI**: Open Settings (`⌘,`) and set **Default Agent CLI (`⇧⌘G`)** to `claude`, `agy`, `gemini`, or `codex` (auto-detected on first launch).
2. **Install Agent Subagent Skill**: Click **Install Subagent Skill & Hooks** in `⌘,` Settings or run:
   ```bash
   vmux hooks setup
   ```
   This installs `vmux-subagents/SKILL.md` to `~/.claude/skills/`, `~/.gemini/config/skills/`, and `~/.agents/skills/` so Claude Code and other CLIs know how to spawn split panes via `vmux spawn-agent` when running inside `vmux`.
3. **Run Claude Agent Teams with Native Panes**: Launch Claude with the `tmux` shim + `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1` pre-wired:
   ```bash
   vmux agent-teams claude
   ```

## Keyboard Shortcuts

| Shortcut | Action |
| --- | --- |
| `⇧⌘P` | Command Palette |
| `⌘P` | Switch Workspace |
| `⌘,` | Settings (`vmux.json`, theme, CLI, bookmarks) |
| `⌘B` / `⌥⌘B` | Toggle Left Sidebar / Right Inspector Sidebar |
| `⌥⌘E` / `⌥⌘A` | Open Notes & Todos / Agent Inbox |
| `⇧⌘G` | New Default Agent CLI Tab |
| `⇧⌘K` | Saved Snippets & Commands |
| `⇧⌘I` / `⇧⌘U` | Notifications Inbox / Jump to Latest Unread |
| `⇧⌘S` | Connect SSH / Mosh Workspace… |
| `⌘N` / `⇧⌘O` | New Workspace / New Workspace in Folder… |
| `⌘1` – `⌘8` | Switch to Workspace 1–8 |
| `⇧⌘R` / `⌘;` | Rename Workspace / Mark Workspace Done |
| `⌘T` / `⇧⌘T` | New Terminal Tab / Reopen Closed Tab or Workspace |
| `⌘F` / `⌘=` / `⌘-` | Find in Pane / Zoom In / Zoom Out |
| `⌘K` | Clear Scrollback |
| `⌘D` / `⇧⌘D` | Split Right / Split Down |
| `⌃⌘=` / `⇧⌘↩` | Equalize Splits / Toggle Pane Zoom |
| `⌥⌘←` / `→` / `↑` / `↓` | Focus Pane Directionally |
| `⇧⌘L` / `⌘L` | Open Browser in Split / Focus Browser Address Bar |

## CLI Reference (`vmux`)

```bash
vmux list-workspaces --json
vmux current-workspace --json
vmux status
vmux new-workspace --name "API" --cwd ~/Projects/api
vmux fork --worktree --name "feature-x"
vmux spawn-agent researcher --direction right --command "claude"
vmux agent-teams claude
vmux hooks setup
vmux msg send --to researcher "Check failing tests"
vmux events
vmux ssh user@host --transport mosh --forward 3000
vmux ssh-forward 5173
vmux local-tmux dev-session
vmux diff
vmux reopen-closed
vmux browser snapshot
vmux browser fill @e1 "hello"
vmux browser click @e2
vmux browser console
vmux completion zsh
```

## License

MIT License — see [LICENSE](LICENSE) for details.
