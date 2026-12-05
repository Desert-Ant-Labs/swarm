# Agent instructions

Swarm is a SwiftUI app for iPhone, iPad, and Mac that shows the tmux sessions on your machines and the coding agents in them, over SSH. Read [README.md](README.md) for what it does and [ARCHITECTURE.md](ARCHITECTURE.md) for the folders and the data flow before you change code.

## Building

- Build both platforms after every change: `scripts/build.sh mac` and `scripts/build.sh sim`. A change isn't done until both print `BUILD SUCCEEDED`.
- To run several builds at once, give each its own folder: `DERIVED=.build/dd-ios scripts/build.sh sim`.
- `scripts/test.sh` runs the unit tests in `SwarmTests/` (Swift Testing) on the iOS simulator. Pure logic, such as parsing, grouping, ordering and the state log, gets a test when it changes.
- `scripts/linux-check/run.sh` runs the host scripts (scan, stream, follow, transcript reads) in Debian, Ubuntu and Alpine containers and on this Mac with BSD tools only, then parses their output with the app's parsers. Run it after changing any script text.
- `project.yml` is the project. XcodeGen generates `Swarm.xcodeproj` from it, so change targets and settings in `project.yml`, never in Xcode.
- `scripts/install.sh mac` replaces `~/Applications/Swarm.app` and restarts it. `scripts/install.sh device` installs on the iPhone or iPad in `.env`.
- Shared code builds for both platforms. `X+iOS.swift` and `X+Mac.swift` hold the platform-only halves, and `Mac/` is Mac only.

## Machines and tmux

One tmux server on each machine runs every agent there, so a wrong command stops every session on that machine.

- Never run `tmux refresh-client`, and never kill or restart a tmux server.
- Send every remote command through `ConnectionPool` as a `RemoteCommand` that declares its timeout and retry: `.idempotent` only for reads, `.unsent` for anything that types into a pane, writes a file or changes state. Quote values with `shellQuoted`, or send a `.script`. Never build a shell command from unquoted input.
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
- Keep PR bodies short, and don't hard-wrap them. GitHub renders a single newline as a line break, so one paragraph or bullet is one physical line.

## Commit messages

Commits and PR titles follow Conventional Commits, in a lax form: `type(scope): subject`. The scope is optional, and `!` before the colon marks a breaking change.

- Types: `feat`, `fix`, `docs`, `build`, `ci`, `test`, `perf`, `refactor`, `chore`, `style`, `revert`.
- The scope is free-form. Use an area of the app: `files`, `composer`, `ssh`, `mac`, `ios`, `claude`.
- A commit is the header line only: no body, no footers.
- Keep the header under 100 characters (72 reads better).

```
fix(files): load a README's images a few at a time
feat(composer): attach images from the expanded editor
```

## Pull requests

A PR body tells a reviewer what changed and what to check. The diff shows how.

- Open with the change in one or two sentences. For a fix, say what was broken as a user saw it.
- Add only what the diff doesn't show: a breaking change, a trade-off, a follow-up, or the part that needs a careful look.
- Say what you ran, with the command. A test you added is not a test you ran. "Not run" is a fine answer.
- No headings, file lists, pasted output, abandoned attempts, the story of the bug, or empty sections.
- Use basic formatting like lists, tables or code blocks only when it helps the reviewer check something a sentence would make harder: separate changes or steps, values to compare across rows, a command or API to run or call. No bold lead-ins.
- Most PRs need under 100 words. A PR the title fully explains needs no body.
- Before you open the PR, read the body against the final diff. Remove any claim the diff doesn't support.
