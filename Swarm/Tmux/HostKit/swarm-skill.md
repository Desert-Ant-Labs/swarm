---
name: swarm
description: Start, group and close tmux sessions the way the Swarm app shows them, on this machine or another of the user's machines, show a file in the app, push a notification to the user's phone, and check Claude's and Codex's plan usage. Use when you start a session of your own (a test run, a server, a second agent), when the user asks you to look at, type into, group or close another session, on any machine, to list their machines or every session, to open or show a file in Swarm's Files tab, to notify, ping or tell them on their phone when something happens, or when the user asks how much of their Claude or Codex plan is left.
---

# Swarm sessions

The user watches the tmux sessions on all their machines in the Swarm app: each session is a row in a sidebar, in groups. Use the `swarm` command for sessions, so they show up in the right place:

```sh
~/.cache/swarm/bin/swarm new <name> [-d dir] [-g group] [command...]
~/.cache/swarm/bin/swarm close <name>
~/.cache/swarm/bin/swarm group <name> [group]
~/.cache/swarm/bin/swarm list
~/.cache/swarm/bin/swarm read <name> [lines]
~/.cache/swarm/bin/swarm send <name> <text>
~/.cache/swarm/bin/swarm open <path>
~/.cache/swarm/bin/swarm notify <text>
~/.cache/swarm/bin/swarm hosts
~/.cache/swarm/bin/swarm list --all
~/.cache/swarm/bin/swarm usage [--all]
```

## Other machines

`hosts` lists the user's machines and whether each answers. `list --all` lists the sessions on every machine, each named `machine/name`.

To act on a session on another machine, give its name with the machine, `studio/api`, or put `--host studio` right after the command: `swarm read studio/api`, `swarm send --host studio api "run the tests"`, `swarm new studio/train -d ~/ml python train.py`. This works for `new`, `close`, `group`, `list`, `read`, `send` and `usage`. It goes through the Swarm app, so it needs Swarm open on one of the user's devices; when it isn't, the command says "Swarm isn't open on any device". Tell the user that, and don't try to reach the machine another way. Sessions on this machine work without the app.

`new` puts the session right under yours, in your group. Give `-g` for another group, such as `-g Tests` for test runs. Give the session a short name that says what it is (`test-codex`, `api-server`).

`open` shows a file or folder in your own session's Files panel in the app, such as a file you changed or a report you wrote, when the user asks to see it or it's the thing to look at. Relative paths start from your working folder.

`usage` prints Claude's and Codex's plan windows on this machine, each with how full it is and when it resets: `Claude  Weekly  90%  resets Mon 06:00`. `--all` shows every machine's, since each can be signed in to another account; `--json` gives the same for a script. Use it when the user asks how much of their plan is left, or before starting long work when a window is past 80%, and say what you found in a sentence.

`notify` pushes a short message to the user's phone, titled with your session's name. Use it only when the user asks to be told, such as "let me know when the training run finishes" or "ping me if the tests fail". Write the text as the news itself, in one sentence: "Training finished: loss 0.21 after 40 epochs", not "Notification: done". Claude Code already pushes when you need the user or finish, so don't notify for that.

## Rules

- Your sessions are the ones you started with `swarm new`. Close them when you're done with them, or when the user asks.
- Leave every other session alone, on this machine and on every other one. Use `list`, `read`, `send` or `group` on one only when the user asks you to, and only on the sessions they name.
- Never run `tmux kill-server`, `tmux refresh-client` or `tmux kill-session` on a session you didn't start. They can freeze or end the user's work in every session.
- `send` types into a running program. When another agent runs there, the text goes to it as a message from the user. Say what you sent.
