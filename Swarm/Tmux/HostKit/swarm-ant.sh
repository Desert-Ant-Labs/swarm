#!/bin/sh
# Opens the Desert Ant CLI's chat for a Swarm session, installing or updating the CLI first.
#   swarm-ant <model> [session name]  opens a chat on the model in this folder, named after the
#                                     session, with web on; the CLI downloads the model first
#                                     when it must
#   swarm-ant --resume <chat id>      opens that chat again, on its model and folder
#   swarm-ant --status                prints what --prepare would do, or nothing when ready
#   swarm-ant --prepare               installs the CLI, or updates one whose chat doesn't write its
#                                     conversation and its state file as it goes, which Swarm reads
set -u
installer=https://raw.githubusercontent.com/Desert-Ant-Labs/desert-ant-cli/main/install.sh
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
dir="$HOME/.cache/swarm/ant"
mkdir -p "$dir"

has() { command -v "$1" >/dev/null 2>&1; }
# Whether this CLI's chat writes the conversation as it goes. One older than that has no
# --capabilities and exits with an error.
cli_ready() { da chat --capabilities --json 2>/dev/null | grep -q '"liveTranscript" *: *true'; }
# Whether the chat also keeps its state file (v1.1.6), so Swarm needn't read its screen. An
# older chat still opens as a chat; New Session only offers the update.
cli_current() { cli_ready && da chat --capabilities --json 2>/dev/null | grep -q '"statusFile" *: *true'; }
# An update tried in the last day that didn't bring the chat Swarm reads: the newest release is
# older than that, and asking again on every launch would only slow sessions down.
tried() { [ -n "$(find "$dir/updated" -mtime -1 2>/dev/null)" ]; }

needs() {
  if ! has da; then echo "Installing the Desert Ant CLI"
  elif ! cli_current && ! tried; then echo "Updating the Desert Ant CLI"
  fi
}

# Homebrew's copy updates through Homebrew; any other, or one Homebrew can't bring up to date,
# is replaced by the official installer in ~/.local/bin, which comes first on PATH here.
prepare() {
  if has da && { cli_current || tried; }; then return 0; fi
  if p=$(command -v da 2>/dev/null) && readlink "$p" 2>/dev/null | grep -q '/Cellar/desertant/'; then
    echo "Updating the Desert Ant CLI with Homebrew..."
    brew upgrade desert-ant-labs/tap/desertant
    hash -r 2>/dev/null
  fi
  if ! cli_current; then
    has curl || { echo "Installing the Desert Ant CLI needs curl." >&2; return 1; }
    echo "Installing the Desert Ant CLI..."
    curl -fsSL "$installer" | sh
    hash -r 2>/dev/null
  fi
  has da || { echo "The Desert Ant CLI didn't install." >&2; return 1; }
  cli_current || touch "$dir/updated"
}

# Web search and pages, on from the start in Swarm, which has a switch for them under the
# chat: each request still asks first. A CLI without the flag opens without it.
web() { da chat --help 2>/dev/null | grep -q -- '--web' && echo --web; }

# Pushes to your phone when the chat needs you or finishes: one watcher per machine, which
# ends with its last chat. The chat itself has no part in it.
watch() { "$HOME/.cache/swarm/bin/swarm-push" --watch </dev/null >/dev/null 2>&1; }

case ${1:-} in
  --status) needs; exit 0 ;;
  --prepare)
    prepare >"$dir/prepare.log" 2>&1 && exit 0
    tail -n 1 "$dir/prepare.log"
    exit 1 ;;
  --resume)
    [ -n "${2:-}" ] || { echo "Usage: swarm-ant --resume <chat id>" >&2; exit 2; }
    watch
    exec da chat --resume "$2" $(web) ;;
  ""|-*) echo "Usage: swarm-ant <model> [session name]" >&2; exit 2 ;;
esac

prepare || exit 1
watch
# A CLI whose chat can't name itself or write its conversation still opens, as a terminal.
if cli_ready && [ -n "${2:-}" ]; then
  exec da chat "$1" --dir "$PWD" --name "$2" $(web)
fi
exec da chat "$1" --dir "$PWD" $(web)
