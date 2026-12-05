# Swarm architecture

A native iPhone, iPad and Mac client for tmux sessions and the coding agents in them, on your machines over SSH. SwiftUI and Observation, no other app framework. Setup is in [README.md](README.md).

## Folders

Everything lives in `Swarm/`.

| Folder | Owns |
|---|---|
| `App/` | the iOS entry, `AppModel` (stores, selection, open terminals; `+Lifecycle`), the root layout |
| `Model/` | `Host` and `HostStore`, `Preferences`, `Machine`, `AgentState`, `AppConfig` (the build's `.env` values) |
| `SSH/` | `ConnectionPool` (one pooled connection per host), `Shell` (`shellQuoted`, `homebrewPATH`, `tmuxWithTimeout`), `DeviceKey` (this device's Secure Enclave key, `AccessLine`), `DeviceAccess` (devices with access, requests through iCloud Drive), `KeyStore` (the old shared key, until removed), `SyncedKeychain`, `PortForward` |
| `Tmux/` | `TmuxSession`, `TmuxCommand` (every tmux command), `HostScan` (the scan script and its parser), `SessionStore` (polling, order), `SessionMarks` and `StateLog` (read, hidden, tags, shared across devices), the session list |
| `Agents/` | `AgentPlugin` and `Agents.all`, `TranscriptSource`, `TranscriptFile` (byte-range reads), `Conversation` (follows a transcript), `ChatItems`, `AgentScreen`, `AgentExtras`, `PaneInput`, `AgentInstalls` |
| `Agents/<Name>/` | one agent: spotting it, its scan, screen, transcript parser, keys and extras (`Claude/`, `Codex/`, `Pi/`) |
| `Conversation/` | the conversation UI: `ConversationView`, the composer, `UsageLine`; its rows and cards in `Rows/` |
| `Workspace/` | one session's screen (conversation or terminal), its toolbar, `FilePanels` and `FileInspector`, `NewSessionView` |
| `Files/` | remote files over SFTP (`RemoteFiles`, `RemoteEntry`, `RemoteDocument`, `FileKind`), the browser, `PaneChrome`; one pane per file kind in `Panes/`; git status, diffs and worktrees in `Git/` |
| `Terminal/` | `TerminalSession` (SwiftTerm over SSH) and its host view |
| `Screen/` | a host's screen over VNC (`ScreenSession`, `ScreenRegistry`, the canvas) |
| `Settings/` | hosts, the SSH key, appearance |
| `Status/` | alerts, push registration and notification settings, the Live Activity, background refresh |
| `Commands/` | menu commands, the ⌘K panel, the shortcuts sheet |
| `Attachments/` | images going to an agent: fitting, pasting, the camera, markup |
| `Pins/` | pinned messages, as Markdown files in iCloud Drive |
| `Voice/` | on-device dictation with Voz |
| `DesignSystem/` | tokens (`Space`, `Radius`, `Size`, `Motion`), `Theme`, `Loading`, `EmptyState`, `StatusIndicator`, `floatingChrome()` |
| `Platform/` | UIKit and AppKit differences behind one name, `Log`, `DefaultsKey`, `TemporaryFiles` |
| `Mac/` | the Mac's entry, its Settings and Git windows, `LocalFolders` |
| `Shared/` | what the app shares with the Live Activity widget |
| `Debug/` | debug builds only: `DebugFlag` (the `SWARM_*` launch variables), `DebugLaunch` |

## Targets

`Swarm` (iPhone, iPad), `SwarmWidgets` (the Live Activity) and `SwarmMac` build from the same folder. `X+iOS.swift` is iOS-only and `X+Mac.swift` Mac-only, side by side with the same name and interface. `project.yml` excludes them by those patterns, and `Mac/` from iOS. Everything else is shared.

## Data flow

- **Sessions.** `SessionStore` runs `HostScan`'s script on each host through `ConnectionPool`. One round trip returns the sessions, their panes and each agent's live runs. The parser turns them into `TmuxSession` rows.
- **Selection.** `AppModel` holds the selected session. `WorkspaceView` shows its conversation when the agent's plugin has a `TranscriptSource`, and its terminal otherwise.
- **Conversation.** `Conversation` polls the transcript with `TranscriptFile`, hands new bytes to the plugin's parser, which writes into a `TranscriptBuilder`. Out come `ChatItems`, which `ConversationView` and its rows draw.
- **Agent commands.** The `swarm` command (`Tmux/HostKit`), which the app installs on each host, appends a line to `~/.cache/swarm/commands` for what an agent asks of the app, such as `swarm open <path>`. `HostCommands` follows that file on each host over a live SSH stream, so a command lands at once, and `AppModel+AgentCommands` runs it. Marks that sync between devices go through `StateLog` instead, read on each scan.
- **Notifications.** `Alerts` shows the app's own notifications from each scan; `NotifySettings` decides, per device and per session, what's worth one. Pushes come from the hosts, not a server: `Push` registers the phone and `SessionStore` writes its token and settings to `~/.cache/swarm/push/<token>` on each host. Claude Code's hooks run `swarm-push` (`Tmux/HostKit`, installed by the app; `scripts/install-host.sh` adds the hooks), which applies the phone's settings and sends to Apple with the APNs key in `~/.config/swarm/apns`, or through the host its config names as `RELAY`.
- **Files.** `FilePanels` keeps each session's open folders and files. `FileInspector` shows them, and the panes load through `RemoteFiles`.

## Rules

- **Views never talk to SSH.** Stores are `@Observable @MainActor` classes owned by `AppModel`. Views read them and call methods. A view that needs a host goes through a store or a helper (`RemoteFiles`, `AgentInstalls`), never a raw command.
- **All tmux commands come from `TmuxCommand`.** They run on `tmuxWithTimeout`. Only plain resizes from the terminal, never `refresh-client`, never a server restart: tmux hosts every agent on the machine.
- **Shell values go through `shellQuoted`.** Every name, path and target, every time.
- **Agents are plugins.** Nothing outside `Agents/<Name>/` knows a particular agent. Adding one is a folder and a line in `Agents.all`.
- **Platform files use `+iOS` and `+Mac`.** Keep `#if` small: a modifier or two, not a second view.
- **The Mac file panel stays out of the window toolbar.**
- **Design values live in `DesignSystem/`.** No magic numbers for spacing, no ad-hoc colors. Every navigation screen calls `.floatingChrome()`.
- **Light and dark.** `.appAppearance()` at the root of every scene. The terminal follows `Theme.terminalPalette`.
