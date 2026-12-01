# Agent instructions

Swarm is a SwiftUI app for iPhone, iPad, and Mac that shows the tmux sessions on your machines and the coding agents in them, over SSH. Read [README.md](README.md) for what it does and [ARCHITECTURE.md](ARCHITECTURE.md) for the folders and the data flow before you change code.

## Building

- Build both platforms after every change: `scripts/build.sh mac` and `scripts/build.sh sim`. A change isn't done until both print `BUILD SUCCEEDED`.
- To run several builds at once, give each its own folder: `DERIVED=.build/dd-ios scripts/build.sh sim`.
- `project.yml` is the project. XcodeGen generates `Swarm.xcodeproj` from it, so change targets and settings in `project.yml`, never in Xcode.
- `scripts/install.sh mac` replaces `~/Applications/Swarm.app` and restarts it. `scripts/install.sh device` installs on the iPhone or iPad in `.env`.
- Shared code builds for both platforms. `X+iOS.swift` and `X+Mac.swift` hold the platform-only halves, and `Mac/` is Mac only.

## Machines and tmux

One tmux server on each machine runs every agent there, so a wrong command stops every session on that machine.

- Never run `tmux refresh-client`, and never kill or restart a tmux server.
- Send every remote command through `ConnectionPool` with values quoted by `shellQuoted`, or as a script through `runScript`. Never build a shell command from unquoted input.
- Read-only checks on a machine (`tmux capture-pane`, `ls`, `cat`) are fine. Anything that writes on a machine needs a reason in the change.

## The user's running app

The person you work for usually has Swarm open. Don't click, type in, raise, or quit their windows.

- To see a change, capture the window without bringing it forward (`screencapture -l <window>`), or run the app in demo mode.
- Demo mode (`SWARM_DEMO=1`) shows made-up sessions, a conversation, and files, with no SSH. `scripts/screenshots.sh` uses it for the README screenshots. See `Swarm/Debug/DemoMode.swift`.
- A hidden copy of the Mac app (`SWARM_OFFSCREEN=1`) shares the real app's settings. Demo mode saves and restores them; any other hidden run must leave them as it found them.

## Security

- Never commit `.env`, `Local.xcconfig`, `Swarm/Resources/HostKeys.txt`, fonts, keys, or screenshots of real sessions. `.gitignore` covers them; keep it that way.
- Never print secrets, keys, or tokens in output or logs.
- Device keys are restricted in `authorized_keys` (`AccessLine.options` in `Swarm/SSH/DeviceKey.swift`, mirrored in `scripts/keys.sh`). Keep the two in step, and test a change to the options against a real `sshd` before shipping it.

## Writing

- All copy follows the Desert Ant voice: plain, literal, US spelling, no em or en dashes, no hype words. That covers UI strings, comments, the README, and commit messages.
- UI copy is minimal. A title carries the state; a second line stays only when it adds a fact.
- Code comments explain why: a constraint, a quirk, or a past bug. Don't restate the code.
- A commit message says what changed and why, in a line or two.
