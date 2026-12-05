# Swarm architecture

A native iPhone, iPad and Mac client for tmux sessions and the coding agents in them, on your machines over SSH. SwiftUI and Observation, no other app framework. Setup is in [README.md](README.md).

## Folders

Everything lives in `Swarm/`.

| Folder | Owns |
|---|---|
| `App/` | the iOS entry, `AppModel` (stores, selection, open terminals; `+Lifecycle`), the root layout |
| `Model/` | `Host` and `HostStore`, `Preferences`, `Machine`, `AgentState`, `AppConfig` (the build's `.env` values) |
| `SSH/` | `ConnectionPool` (a registry of `HostConnection`s, with the same API as before), `HostConnection` (one actor per host: the client, its SFTP channel, keepalive, reconnect backoff, a status), `ChannelBudget` (commands queue for a channel under sshd's per-connection limit), `Shell` (`shellQuoted`, `homebrewPATH`, `tmuxWithTimeout`), `DeviceKey` (this device's Secure Enclave key, `AccessLine`), `DeviceAccess` (devices with access, requests through iCloud Drive), `KeyStore` (the old shared key, until removed), `SyncedKeychain`, `PortForward` |
| `Tmux/` | `TmuxSession`, `TmuxCommand` (every tmux command), `HostScan` (the scan script and its parser), `HostMonitor` (one per host: its scan stream, polls and command watch), `ScanFrames` (cuts the stream into scans), `SessionStore` (takes in what the monitors find), `SessionOrdering` (the order, a pure function), `SessionCache`, `HostProvisioner` (once per connection: the host kit, push tokens, machine detection), `Marks` and `SessionMarks` (read, hidden, tags, one saved value), `StateLog` (marks shared across devices), `Sidebar` (the list's rows, worked out once per change), the session list |
| `Agents/` | `AgentPlugin` and `Agents.all`, `TranscriptSource` and `TranscriptReader` (parses off the main actor), `TranscriptFile` (byte-range reads), `TranscriptImage` (image bytes fetched when a row shows), `Conversation` (follows a transcript, keeps its blocks), `ChatItems`, `AgentScreen`, `AgentExtras`, `PaneInput`, `AgentInstalls` |
| `Agents/<Name>/` | one agent: spotting it, its scan, screen, transcript parser, keys and extras (`Claude/`, `Codex/`, `Pi/`) |
| `Conversation/` | the conversation UI: `ConversationView` and `UsageLine`; the thread (list, footer, overlays, find) in `Thread/`, the composer and its text field in `Composer/`, rows and cards in `Rows/` |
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

- **Sessions.** Each host has a `HostMonitor`. It follows a loop on the host that runs `HostScan`'s scan about every 1.5 seconds and sends it, framed, only when it changed, with a heartbeat every 15 seconds. When the stream fails or goes quiet, the monitor polls the same scan every few seconds and tries the stream again later. Either way it hands numbered scans to `SessionStore`, which keeps the newest and merges it. One scan returns the sessions, their panes, each agent's live runs and the state log's new bytes. The host caches each transcript's title and last reply by size, so an idle agent costs a `stat`. The parser and the state log run off the main actor, and `SessionStore` publishes `Sidebar` only when it changed.
- **Selection.** `AppModel` holds the selected session. `WorkspaceView` shows its conversation when the agent's plugin has a `TranscriptSource`, and its terminal otherwise.
- **Conversation.** `Conversation` reads the transcript's last window with `TranscriptFile`, then follows it and the pane's screen over one stream, polling when the stream is down. `TranscriptReader` parses new bytes off the main actor into `ChatItems`, and `Conversation` regroups only the blocks they touch. Earlier history and the first window come with images left out, as references `TranscriptImage` fetches when a row shows.
- **Agent commands.** The `swarm` command (`Tmux/HostKit`), which the app installs on each host, appends a line to `~/.cache/swarm/commands` for what an agent asks of the app, such as `swarm open <path>`. Each host's `HostMonitor` follows that file over a live SSH stream, so a command lands at once, and `AppModel+AgentCommands` runs it. Marks that sync between devices go through `StateLog` instead, read on each scan.
- **Notifications.** `Alerts` shows the app's own notifications from each scan; `NotifySettings` decides, per device and per session, what's worth one. Pushes come from the hosts, not a server: `Push` registers the phone and `SessionStore` writes its token and settings to `~/.cache/swarm/push/<token>` on each host. Claude Code's hooks run `swarm-push` (`Tmux/HostKit`, installed by the app; `scripts/install-host.sh` adds the hooks), which applies the phone's settings and sends to Apple with the APNs key in `~/.config/swarm/apns`, or through the host its config names as `RELAY`.
- **Files.** `FilePanels` keeps each session's open folders and files. `FileInspector` shows them, and the panes load through `RemoteFiles`.

## Rules

- **A slow command closes only its channel.** A connection is dropped only when the keepalive or a fresh check says it's gone, since every scan, terminal and file view on that host shares it.
- **Work out per change, not per body.** Grouping, unread, search text and sidebar rows are computed when their data changes and read by views, never recomputed in `body`.

- **Views never talk to SSH.** Stores are `@Observable @MainActor` classes owned by `AppModel`. Views read them and call methods. A view that needs a host goes through a store or a helper (`RemoteFiles`, `AgentInstalls`), never a raw command.
- **All tmux commands come from `TmuxCommand`.** They run on `tmuxWithTimeout`. Only plain resizes from the terminal, never `refresh-client`, never a server restart: tmux hosts every agent on the machine.
- **Shell values go through `shellQuoted`.** Every name, path and target, every time.
- **Agents are plugins.** Nothing outside `Agents/<Name>/` knows a particular agent. Adding one is a folder and a line in `Agents.all`.
- **Platform files use `+iOS` and `+Mac`.** Keep `#if` small: a modifier or two, not a second view.
- **The Mac file panel stays out of the window toolbar.**
- **Design values live in `DesignSystem/`.** No magic numbers for spacing, no ad-hoc colors. Every navigation screen calls `.floatingChrome()`.
- **Light and dark.** `.appAppearance()` at the root of every scene. The terminal follows `Theme.terminalPalette`.
