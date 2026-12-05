# vmux

A native macOS terminal & AI coding agent multiplexer inspired by `cmux`, built with **Swift, SwiftUI, AppKit, SwiftTerm, and WKWebView**.

## Key Features

- **Window → Workspace → Pane → Surface Hierarchy**: Vertical workspace sidebar, recursive horizontal/vertical splits with draggable dividers, and multi-tab panes for both terminals and embedded `WKWebView` browsers.
- **Universal Multi-CLI Token & Context Meter**: Automatically reads exact API-reported `input`, `cached`, and `output` tokens, active context `%`, and model names from local logs for **Antigravity (`agy`)**, **Gemini CLI (`gemini`)**, **Codex CLI (`codex`)**, and **Claude Code (`claude`)**—plus a `vmux report-tokens` CLI hook.
- **Notification Rings & Badges**: Detects BEL (`\a`), OSC 9 / 99 / 777 notifications, and `vmux notify`, highlighting ringing panes and jumping to the latest unread with `⇧⌘U`.
- **1-Click Agent Launcher & Saved Snippets**: Press `⇧⌘G` (or click the sparkles icon in any pane tab bar) to launch your preferred coding CLI, and `⇧⌘K` to run or save reusable commands.
- **Sidebar App Launcher Dock & Pinned Folders**: Launch or focus your favorite macOS apps directly from the sidebar, and pin project folders at the top for 1-click workspace switching.
- **Auto Port-Detected Toast & Embedded Browser**: Detects listening `localhost` ports (`:3000`, `:5173`, etc.) and surfaces a 1-click **Preview** toast to open them side-by-side in an embedded browser pane.
- **Session Persistence & Footer HUD**: Saves and restores workspaces, split layouts, pinned folders, snippets, and app dock across restarts (`~/Library/Application Support/Vmux/state.json`), alongside a live CPU `%` readout and built-in **Focus Timer**.
- **Ghostty Config Compatible**: Automatically reads `~/.config/ghostty/config` (`font-family`, `font-size`, `background`, `foreground`).
- **Scriptable Unix Socket & CLI (`vmux`)**: Listens on `/tmp/vmux.sock` and auto-exports `VMUX_SOCKET_PATH`, `VMUX_WORKSPACE_ID`, `VMUX_PANE_ID`, and `VMUX_SURFACE_ID`.

## Requirements

- macOS 14.0+ (Sonoma or newer)
- Xcode Command Line Tools (`xcode-select --install`)

## Build & Install

```bash
# Build release bundle & sign automatically (uses your Apple Development cert if present, or ad-hoc)
./scripts/build-app.sh release

# Install to /Applications and link the CLI
rm -rf /Applications/Vmux.app
cp -R dist/Vmux.app /Applications/Vmux.app
ln -sf /Applications/Vmux.app/Contents/Resources/bin/vmux /opt/homebrew/bin/vmux
open /Applications/Vmux.app
```

## Keyboard Shortcuts

| Shortcut | Action |
| --- | --- |
| `⇧⌘P` | Command Palette |
| `⌘P` | Switch Workspace |
| `⌘B` | Toggle Left Sidebar |
| `⇧⌘G` | New Agent CLI Tab |
| `⇧⌘K` | Saved Snippets & Commands |
| `⇧⌘I` | Notifications Inbox |
| `⇧⌘U` | Jump to Latest Unread |
| `⌥⌘U` | Toggle Read / Unread |
| `⌘N` | New Workspace |
| `⇧⌘O` | New Workspace in Folder… |
| `⌘1` – `⌘8` | Switch to Workspace 1–8 |
| `⇧⌘R` | Rename Workspace |
| `⌘;` | Mark Workspace Done |
| `⌘T` | New Terminal Tab |
| `⇧⌘]` / `⇧⌘[` | Next / Previous Tab |
| `⌘R` | Rename Tab |
| `⌘W` | Close Tab / Pane |
| `⇧⌘W` | Close Workspace |
| `⌘D` | Split Right |
| `⇧⌘D` | Split Down |
| `⌥⌘←` / `→` / `↑` / `↓` | Focus Pane Directionally |
| `⌃⇧H` / `J` / `K` / `L` | Resize Focused Split |
| `⇧⌘↩` | Toggle Pane Zoom |
| `⇧⌘L` | Open Browser in Split |
| `⌘L` | Focus Browser Address Bar |

## CLI Reference (`vmux`)

```bash
vmux list-workspaces --json
vmux current-workspace --json
vmux status
vmux new-workspace --name "API" --cwd ~/Projects/api
vmux select-workspace workspace:1
vmux ssh user@remote --command 'agy'
vmux new-surface --type terminal
vmux split right --type browser --url http://localhost:3000
vmux send "npm test" --surface surface:1
vmux send-key ctrl-c --surface surface:1
vmux read-screen --lines 80
vmux notify --title "Agent Done" --body "All tests passed"
vmux report-tokens --tokens 12400 --context 18 --model gemini-4
vmux browser open http://localhost:3000
vmux browser eval "document.title"
```

## License

MIT License — see [LICENSE](LICENSE) for details.
