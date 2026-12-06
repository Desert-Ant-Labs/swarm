# Swarm

One workspace on Mac, iPhone, and iPad for the coding agents on your machines. Control Claude Code, Codex, and Pi agents in one place, and switch between each agent's chat and its terminal, with images and files in both. Browse and preview the files on your machines, read and edit Markdown, and follow changes with git. Share a Mac's screen to take over the desktop or check what's on it, with the clipboard shared both ways.

Every agent runs in a tmux session on your machines, so an agent keeps working when you close the app or switch devices. Swarm connects over SSH through Tailscale, and your machines run only tmux, your agents, and a few shell commands for Swarm.

Swarm runs on iOS 26 and macOS 26 or later.

## Screenshots

### Mac

<a href="design/readme/full/mac.png"><img src="design/readme/mac.png" alt="Sessions, a Claude Code conversation, and a Markdown file side by side on the Mac"></a>

### iPad

<a href="design/readme/full/ipad.png"><img src="design/readme/ipad.png" alt="Sessions, a Claude Code conversation, and a Markdown file side by side on iPad"></a>

### iPhone

<p>
  <a href="design/readme/full/iphone-sessions.png"><img src="design/readme/iphone-sessions.png" width="24%" alt="Sessions on one Mac, with tags, icons, and a group"></a>
  <a href="design/readme/full/iphone.png"><img src="design/readme/iphone.png" width="24%" alt="A Claude Code conversation"></a>
  <a href="design/readme/full/iphone-files.png"><img src="design/readme/iphone-files.png" width="24%" alt="The session's folder"></a>
  <a href="design/readme/full/iphone-markdown.png"><img src="design/readme/iphone-markdown.png" width="24%" alt="A Markdown file"></a>
</p>

The screenshots come from the app's demo mode, with made-up sessions and files: run `scripts/screenshots.sh`.

## One Mac

The simplest setup is one Mac and your iPhone or iPad. The Mac runs the agents, and the same Mac is the machine Swarm connects to. Run the setup script, pick your Mac as the only machine, and your iPhone or iPad follows every session the Mac runs. Add more machines later by running the script again.

## Requirements

### Your Mac

- Xcode 27 or later, opened once.
- [Homebrew](https://brew.sh), for XcodeGen.
- A paid Apple developer account, signed in under Xcode › Settings › Accounts on the Mac that builds Swarm. Free provisioning can't use iCloud, a shared keychain, Live Activities, or push notifications.
- An SSH key with access to your machines. The setup script makes a key if your Mac has none.

### Every device and machine

- [Tailscale](https://tailscale.com/download), signed in to the same tailnet.
- MagicDNS on, so a machine answers to `machine` instead of `machine.tail1234.ts.net`.

### Each machine

- Awake. A sleeping Mac drops off the tailnet: in System Settings › Energy, turn on "Prevent automatic sleeping when the display is off".
- Remote Login: on a Mac, System Settings › General › Sharing › Remote Login. On Linux, `sudo apt install openssh-server`.
- tmux: `brew install tmux` on a Mac, `sudo apt install tmux` on Linux.
- Your agents (`claude`, `codex`, `pi`) on the PATH of your login shell.

### Optional

- VS Code, Cursor, or Zed, to open a session's folder. Pick the editor in Settings.
- The Remote - SSH extension, for VS Code or Cursor to open a folder on another machine.
- Your own monospaced font: set `SWARM_FONT` in `.env` to the font's folder. Git ignores the copy in the app. Without a font, Swarm uses SF Mono.

## Installation

1. Clone the repo and run the setup script:
   ```sh
   git clone https://github.com/Desert-Ant-Labs/swarm.git && cd swarm
   scripts/configure.sh
   ```
   The script asks for your signing team, your machines, your SSH user, and a connected iPhone or iPad. Then the script:
   - sets up each machine, and offers to add your SSH key where a machine refuses it
   - installs the Mac app and adds the Mac's key to each machine
   - installs Swarm on the iPhone or iPad
2. Open Swarm on the iPhone or iPad.
3. Within a minute, Swarm on your Mac asks to allow the new device. Click Allow.
4. On the iPhone or iPad, tap Check Again.

To change a setting, run `scripts/configure.sh` again. To install a new build on the iPhone or iPad, run `scripts/install.sh device`.

## Sessions and agents

Each session is a tmux session on one of your machines. Start one in the app, or with `tmux new -s name` in any terminal, and Swarm lists it. Sessions keep running when you close the app.

### Sidebar

- Drag a session to reorder the list.
- Drag a session onto the open one to show both side by side, on Mac and iPad.
- Right-click or long-press a session to rename, tag, group, hide, end it, or change its notifications.
- A new session goes to the top of the list. A session started from another, with New Terminal Here or an agent's `swarm new`, goes right below that session, in its group.
- A new session with an ended session's name starts clean, without the old one's group, tag, or place in the list.
- On iPad and an unfolded iPhone, drag the sidebar's edge to change its width, or past its narrowest to hide it. Swipe in from the left edge to bring it back.

### Chat

- A session running Claude Code, Codex, or Pi shows as a chat.
- Send messages and images, and queue messages while the agent works.
- Claude Code's suggested reply shows in the empty field. Send it as it is, or press Tab or Space, or swipe right on iPhone and iPad, to edit it first.
- On iPhone and iPad, pull down at the top of a chat to load earlier messages.
- Agents can start sessions of their own and show you files, with the `swarm` command. See [Agent commands](#agent-commands).
- Swarm marks sensitive data in a draft, like street and email addresses, card and bank numbers, and ID numbers, and checks the draft again before it goes out. Tap the shield to swap what it found for placeholders. The check runs on your device, with the Redact model from [Desert Ant Labs](https://desertant.com).

### Files and git

- Read files, Markdown, and images in the session's folder.
- On iPad and an unfolded iPhone, drag the files panel's edge to change its width.
- Edit text and Markdown files. The checkmark saves your edits and shows the file again.
- Download a file from its menu: to Downloads on the Mac, and to the share sheet on iPhone and iPad.
- See uncommitted changes, a file's history, and the diff of every commit.

### Agent commands

Swarm puts a `swarm` command on each machine, and a skill that teaches agents to use it: in `~/.claude/skills/swarm` for Claude Code and in `~/.agents/skills/swarm` for Codex and Pi. Swarm installs both again each time it launches, so they stay current. Agents use the command when you ask, in your own words, such as "start a session for the tests", "open the report in Files", or "what is the agent on studio doing?".

| Command | What it does |
| --- | --- |
| `swarm new <name> [-d dir] [-g group] [command…]` | Starts a session below the agent's session, in its group unless `-g` names another |
| `swarm close <name>` | Ends a session the agent started with `swarm new` |
| `swarm group <name> [group]` | Puts a session in a group, or takes it out without one |
| `swarm list` | Lists the sessions with their command, folder, and group |
| `swarm read <name> [lines]` | Prints a session's screen, the last 60 lines by default |
| `swarm send <name> <text>` | Types text into a session and presses Return |
| `swarm open <path>` | Opens a file or folder in the agent's session's Files panel on your devices, within a second |
| `swarm notify <text>` | Pushes text to your phone, titled with the agent's session, such as when you ask "tell me when the training run finishes". Needs [push notifications](#push-notifications) |
| `swarm hosts` | Lists your machines, whether each answers, and how many sessions it runs |
| `swarm list --all` | Lists the sessions on every machine, each named `machine/name` |
| `swarm usage [--all] [--json]` | Prints Claude's and Codex's plan usage on the machine, or on every machine with `--all`, and when each window resets. In a terminal, a window turns orange from 80% and red from 95%, as in the app |

To act on another machine, name the session with its machine, `studio/api`, or add `--host studio` after the command. That works for `new`, `close`, `group`, `list`, `read`, `send`, and `usage`. The machines can't reach each other, so the command asks Swarm, which already signs in to every machine: the request goes in `~/.cache/swarm/commands`, a device with Swarm open runs it on the other machine, and the answer comes back in `~/.cache/swarm/replies` within a few seconds. Swarm runs only these commands, on machines you added, with each name and text quoted. When Swarm isn't open on any device, the command says so after 15 seconds. Sessions on the agent's own machine don't need Swarm open.

An agent closes only the sessions it started, and reads or types into another session only when you ask it to. Run `~/.cache/swarm/bin/swarm` on a machine to see the commands.

On a Mac, `swarm` and `swarm-push` are Swift programs from `host/SwarmTools`, which `scripts/build.sh` builds for Apple silicon and Intel and puts in the app. Swarm uploads them only when they changed. Other machines, such as Linux, get a shell script and a Perl script that do the same.

### Keyboard shortcuts

| Keys | Action |
| --- | --- |
| ⌘1 to ⌘9 | Open one of the first nine sessions |
| ⌘T | Switch between the chat and the terminal |
| ⌘O | Open the session's folder |
| ⌘K | Open the command panel |
| ⌘W | End the selected session, or close the window when more than one shows sessions |
| ⌘D | Move the session to a new window |
| ⌘-click | Open a session in a new window, from the list |
| ⌥⌘N | Open a new window |
| ⌘/ | Show every shortcut |

## Keys

Each device signs in with its own key:

- On iPhone, iPad, and Mac, the device makes the key in its Secure Enclave. The key can't be copied off the device.
- On each machine, the key is one line in `~/.ssh/authorized_keys`, named after the device.
- The key works only from your tailnet. The key can't forward your SSH agent, and can only open a tunnel to screen sharing.

```
from="100.64.0.0/10,…",no-agent-forwarding,… ecdsa-sha2-nistp256 AAAA… swarm 2026-12-01 Sam's iPhone
```

### Adding a device

A new device puts its public key in iCloud Drive. A device with access asks you to allow the new device, then adds the key to every machine. Only public keys go to iCloud.

If no other device has access yet, tap Add by hand and then Copy Key on the new device. Then run on your Mac:

```sh
scripts/keys.sh add "<key>"
```

To add this Mac's key to a new machine:

```sh
HOSTS=machine scripts/keys.sh add
```

### Listing and revoking

Revoke a device in Settings › Devices, or on your Mac:

```sh
scripts/keys.sh list
scripts/keys.sh revoke "Sam's iPhone"
```

### Host keys

The setup script copies each machine's host key from your `known_hosts` into the build. The apps then refuse a machine whose host key changed. To copy the host keys again, run `scripts/keys.sh pin` and rebuild.

For a machine without a copied host key, Swarm trusts the first host key the machine shows.

## Machines

The setup script sets up each machine you pick. To set up a machine later, or to check a machine:

```sh
scripts/install-host.sh you@machine   # adds the hooks that report Claude's usage and push to your phone
scripts/check-host.sh you@machine     # checks a machine and changes nothing
```

Swarm keeps what it can't rebuild in `~/.local/state/swarm` on each machine: the sessions you've read and tagged and the groups agents set in `state.log`, your phones' push tokens and settings in `push`, and the machine's name in `host`. Everything else is in `~/.cache/swarm`, safe to delete: Claude's usage reports, the images you send, the commands agents send the app and Swarm's answers in `replies`, what the push hooks keep between events in `push-state`, and the `swarm` and `swarm-push` commands in `bin` (see [Agent commands](#agent-commands) and [Push notifications](#push-notifications)). When the cache is cleaned, Swarm puts the commands back within seconds of its next scan. Swarm deletes images and usage reports after 30 days.

To preview 3MF files, install `unzip` on the machine. To preview `.scad` files, install OpenSCAD.

## Push notifications

Your machines push to your iPhone or iPad when Claude Code needs you, while Swarm is closed, and when an agent finishes if you want that too. Each machine sends its own pushes with your APNs key, so no server sits in between. Pushes work with Claude Code; Codex and Pi don't have the hooks yet.

Before you start:

- Swarm runs on your iPhone or iPad and shows your sessions. If it doesn't yet, follow [Installation](#installation) first.
- You have the paid Apple developer account from [Requirements](#your-mac). Apple sends pushes only to apps signed by a paid account.
- With [one Mac](#one-mac), that Mac is your only machine. Skip step 4.

You set this up once. Each step says where to run it.

1. **Make an APNs key** in your browser. The key lets your machines send pushes through Apple's push service, APNs.
   1. Open [Certificates, Identifiers & Profiles › Keys](https://developer.apple.com/account/resources/authkeys/add) and sign in with your developer account.
   2. Name the key, such as Swarm, and check Apple Push Notifications service (APNs).
   3. Under Configure, pick Sandbox & Production and Team Scoped. Save, then click Continue and Register.
   4. Click Download. Apple lets you download the key only once, so keep the file. It lands in Downloads as `AuthKey_` and the Key ID, such as `AuthKey_ABC123DEFG.p8`. `ABC123DEFG` is the Key ID.
2. **Find your Team ID**, the 10 characters under [Membership details](https://developer.apple.com/account#MembershipDetailsCard).
3. **Put the key on one machine.** With one Mac, that's your Mac. Open Terminal on that machine and paste these lines, with your own Key ID in place of `ABC123DEFG` (three times) and your Team ID in place of `XYZ987TEAM`:
   ```sh
   mkdir -p ~/.config/swarm/apns && chmod 700 ~/.config/swarm ~/.config/swarm/apns
   mv ~/Downloads/AuthKey_ABC123DEFG.p8 ~/.config/swarm/apns/
   printf 'KEY_ID=ABC123DEFG\nTEAM_ID=XYZ987TEAM\nKEY=AuthKey_ABC123DEFG.p8\n' > ~/.config/swarm/apns/config
   chmod 600 ~/.config/swarm/apns/*
   ```
   If you downloaded the key on another Mac, copy it to that machine's Downloads first: `scp ~/Downloads/AuthKey_ABC123DEFG.p8 machine:Downloads/`.

   The key can push to every app on your team, so keep it on that one machine and out of any repo. Git ignores `*.p8` files here, in case one lands in the folder.
4. **Only with more than one machine:** each other machine sends its pushes through the machine with the key. Open Terminal on each other machine and run this, with the name of the machine that has the key in place of `keymachine`:
   ```sh
   mkdir -p ~/.config/swarm/apns && echo RELAY=keymachine > ~/.config/swarm/apns/config
   ssh keymachine true
   ```
   The `ssh` line has to finish without asking for a password. If it asks, run `ssh-copy-id keymachine`. If `ssh-copy-id` finds no key, run `ssh-keygen` first and press Return at each question.
5. **Add the Claude Code hooks.** The hooks tell the machine when Claude Code needs you or finishes. The setup script added them to the machines you picked. For a machine you added later, or to check, run this in the `swarm` folder on your Mac, with your user and machine names:
   ```sh
   scripts/install-host.sh you@machine
   ```
   Running it again changes nothing that's already there. Claude Code reads its hooks only when a session starts, so restart sessions that were already running.
6. **Allow notifications on the phone.** Open Swarm and tap Allow when it asks to send notifications. If you tapped Don't Allow, turn them on in the iPhone's Settings › Apps › Swarm › Notifications. Keep Swarm open for a minute: it leaves the phone's push address on each machine it reaches. If you installed Swarm before it had push notifications, install a new build first: connect the phone to your Mac with a cable, unlock it, and run `scripts/install.sh device` in the `swarm` folder.
7. **Send a test push.** Open Terminal on a machine and run:
   ```sh
   ~/.cache/swarm/bin/swarm-push --test
   ```
   To test another machine from your Mac, run `ssh you@machine ~/.cache/swarm/bin/swarm-push --test`. Each phone gets a line that starts with `ok`, and the phone shows a push from Swarm. A line that starts with `FAIL` says why. See [No pushes](#no-pushes).

You don't change anything in Xcode. Automatic signing turns on push for the app. If a build fails with a signing error about push, turn on Push Notifications for the app's identifier under [Identifiers](https://developer.apple.com/account/resources/identifiers/list). A build from your Mac gets pushes from Apple's test servers, and a TestFlight or App Store build from the live ones. The phone tells each machine which to use.

Choose what you get in Settings › Notifications. Notify on This iPhone covers everything on the phone, and Notify on This Mac covers the Mac's own alerts, which start off. A session that needs you comes with a banner. A finished session sends nothing unless you pick Quietly, which puts it in Notification Center without a banner or sound, or With Banner. A finished push waits 30 seconds, and doesn't go if the session gets a new prompt or asks for something in the meantime. Only one push a minute makes a sound. Each push carries the session's name and replaces the session's last one, so each session keeps one notification. Turn on Not While You're Typing to skip pushes for a session someone typed in during the last 45 seconds. The phone gets no push for the session it shows: while Swarm is open on a session, the phone tells that session's machine every 10 seconds, and the machine skips needs you and finished pushes for it. When you leave Swarm or lock the phone, pushes come again within 20 seconds. To change this for one session, open the session's menu and pick Notifications. When Claude's Plan Reaches pushes when one of Claude's plan windows on a machine reaches 80, 90 or 95% (95% to start with), once until that window resets. The machine checks on each of Claude Code's events, so the push comes with the next prompt or reply after the window gets there. The settings belong to each device: the phone keeps its own, and each machine applies the phone's settings before sending.

On iPhone, the Live Activity shows the sessions that wait for you, replies you haven't read, and what working sessions wrote in the last 10 minutes, each with its latest reply. A session with nothing new stays off it. Pick what it shows in Settings › Notifications. If you closed it, Show Live Activity there brings it back.

On each machine, `~/.local/state/swarm/push` holds one file per phone, with that phone's settings and the session it shows. `~/.cache/swarm/push.log` lists the pushes that failed. When Apple reports an app gone from a phone, the machine deletes that phone's file.

## Troubleshooting

### Unreachable machine

Run `ssh you@machine` on your Mac. If the command fails, check that Tailscale runs on both and that Remote Login is on. If ssh asks for a password, run `ssh-copy-id you@machine`.

### "Allow this iPhone" after setup

A machine doesn't have the iPhone's key yet. Allow the iPhone in Settings › Devices on your Mac, or add the key by hand, as in [Keys](#keys). To add your Mac's key, run `HOSTS=machine scripts/keys.sh add`.

### No request on the Mac

The Mac checks for new devices once a minute, while Swarm is open. Both devices need iCloud Drive on, signed in to the same Apple Account.

### No pushes

Check the Push row in Settings › Notifications on the phone: it says when iOS keeps Swarm's notifications off, and offers to turn them on. Then run `~/.cache/swarm/bin/swarm-push --test` on the machine. It names each phone and why a push failed. With no phones listed, open Swarm on the phone while it can reach the machine. Check `~/.cache/swarm/push.log` for pushes from Claude Code, and run `scripts/install-host.sh you@machine` if Claude Code's settings lack the hooks. Claude Code reads hooks when a session starts, so restart running sessions.

### Unavailable device

Unlock the device, trust this Mac, turn on Developer Mode, and open Xcode › Window › Devices and Simulators once.

### Signing errors

Run `scripts/configure.sh` and pick your team. For a team other than Desert Ant Labs, set your own `SWARM_BUNDLE_PREFIX` in `.env`, so the bundle IDs and the iCloud container belong to your team.

## Setup without the setup script

Copy `.env.example` to `.env`, fill in the values, and run `scripts/setup.sh --install`. Each setting in `.env.example` has a one-line comment.

## Development

```sh
scripts/build.sh sim       # or ipad, device, mac
scripts/install.sh mac     # builds, then replaces ~/Applications/Swarm.app
```

XcodeGen generates `Swarm.xcodeproj` from `project.yml`, so change the project in `project.yml`, not in Xcode. To run several builds at once, give each build its own folder: `DERIVED=.build/dd-mine scripts/build.sh mac`.

Read [ARCHITECTURE.md](ARCHITECTURE.md) before you change the code. ARCHITECTURE.md describes the folders and how data moves between them. One tmux server on each machine runs every agent there, so a wrong tmux command can stop every session on that machine.

## License

Swarm is under the [MIT License](LICENSE). The packages in `Packages/` keep their own MIT licenses.

The personal data check uses the Redact model through the Desert Ant SDK ([desert-ant-core](https://github.com/Desert-Ant-Labs/desert-ant-core)), which is under the [Desert Ant Labs Source-Available License](https://license.desertant.com), not MIT.
