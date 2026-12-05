---
name: swarm
description: Start, group and close tmux sessions the way the Swarm app shows them, show a file in the app, and push a notification to the user's phone. Use when you start a session of your own (a test run, a server, a second agent), when the user asks you to look at, type into, group or close another session, to open or show a file in Swarm's Files tab, or to notify, ping or tell them on their phone when something happens.
---

# Swarm sessions

The user watches this machine's tmux sessions in the Swarm app: each session is a row in a sidebar, in groups. Use the `swarm` command for sessions, so they show up in the right place:

```sh
~/.cache/swarm/bin/swarm new <name> [-d dir] [-g group] [command...]
~/.cache/swarm/bin/swarm close <name>
~/.cache/swarm/bin/swarm group <name> [group]
~/.cache/swarm/bin/swarm list
~/.cache/swarm/bin/swarm read <name> [lines]
~/.cache/swarm/bin/swarm send <name> <text>
~/.cache/swarm/bin/swarm open <path>
~/.cache/swarm/bin/swarm notify <text>
```

`new` puts the session right under yours, in your group. Give `-g` for another group, such as `-g Tests` for test runs. Give the session a short name that says what it is (`test-codex`, `api-server`).

`open` shows a file or folder in your own session's Files panel in the app, such as a file you changed or a report you wrote, when the user asks to see it or it's the thing to look at. Relative paths start from your working folder.

`notify` pushes a short message to the user's phone, titled with your session's name. Use it only when the user asks to be told, such as "let me know when the training run finishes" or "ping me if the tests fail". Write the text as the news itself, in one sentence: "Training finished: loss 0.21 after 40 epochs", not "Notification: done". Claude Code already pushes when you need the user or finish, so don't notify for that.

## Rules

- Your sessions are the ones you started with `swarm new`. Close them when you're done with them, or when the user asks.
- Leave every other session alone. Use `list`, `read`, `send` or `group` on one only when the user asks you to, and only on the sessions they name.
- Never run `tmux kill-server`, `tmux refresh-client` or `tmux kill-session` on a session you didn't start. They can freeze or end the user's work in every session.
- `send` types into a running program. When another agent runs there, the text goes to it as a message from the user. Say what you sent.
