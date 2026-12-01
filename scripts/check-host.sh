#!/bin/bash
# Checks that a machine has what Swarm needs, in one ssh call.
# Usage: scripts/check-host.sh <user@host>
#        scripts/check-host.sh --local   (this machine, no ssh)
# Exits non-zero when something required is missing.
set -eu

[ $# -eq 1 ] || { echo "Usage: scripts/check-host.sh <user@host> | --local"; exit 2; }

# The key from .env, when there is one, so a key ssh doesn't try by default still works.
env_file="$(dirname "$0")/../.env"
key=$([ -f "$env_file" ] && sed -n 's/^SWARM_SSH_KEY=//p' "$env_file" | tail -n 1 | tr -d '"' || true)
key=${key/#\~/$HOME}
ssh_key=()
[ -n "$key" ] && [ -r "$key" ] && ssh_key=(-i "$key")

# Runs on the host under sh. The same PATH the app uses, plus where Linux installs go.
read -r -d '' check <<'EOF' || true
PATH="/opt/homebrew/bin:/usr/local/bin:/home/linuxbrew/.linuxbrew/bin:$HOME/.local/bin:$PATH"
missing=0
yes()  { printf '  ✓ %s\n' "$1"; }
no()   { printf '  ✗ %s\n' "$1"; missing=1; }
maybe() { printf '  ✗ %s (optional)\n' "$1"; }

if command -v tmux >/dev/null 2>&1; then yes "$(tmux -V)"; else no "tmux"; fi
if command -v perl >/dev/null 2>&1; then
  if perl -MJSON::PP -e 1 2>/dev/null; then yes "perl with JSON::PP"; else no "perl has no JSON::PP"; fi
else no "perl"; fi
if command -v base64 >/dev/null 2>&1; then yes "base64"; else no "base64"; fi

agents=""
for a in claude codex pi; do
  p=$(command -v "$a" 2>/dev/null) && { yes "$a at $p"; agents="$agents $a"; }
done
[ -n "$agents" ] || maybe "no agent on PATH (claude, codex, pi)"

case " $agents " in
  *" claude "*)
    if [ -x "$HOME/.claude/swarm-status" ]; then yes "~/.claude/swarm-status"; else no "~/.claude/swarm-status (run scripts/install-host.sh)"; fi
    wired=$(perl -MJSON::PP -0777 -e 'my $d = eval { decode_json(<>) } || {}; my $c = ref $d->{statusLine} eq "HASH" ? $d->{statusLine}{command} // "" : ""; print $c =~ m{^(~|\$HOME|\Q$ENV{HOME}\E)/\.claude/swarm-status(\s|$)} ? 1 : 0' "$HOME/.claude/settings.json" 2>/dev/null)
    if [ "$wired" = 1 ]; then yes "status line runs swarm-status"; else no "status line doesn't run swarm-status (run scripts/install-host.sh)"; fi
    ;;
esac

if mkdir -p "$HOME/.cache/swarm" 2>/dev/null && [ -w "$HOME/.cache/swarm" ]; then yes "~/.cache/swarm writable"; else no "~/.cache/swarm not writable"; fi

if command -v unzip >/dev/null 2>&1; then yes "unzip (3MF previews)"; else maybe "unzip (3MF previews)"; fi
if command -v openscad >/dev/null 2>&1 || ls /Applications/OpenSCAD*.app/Contents/MacOS/OpenSCAD >/dev/null 2>&1; then
  yes "openscad (.scad previews)"
else maybe "openscad (.scad previews)"; fi

exit $missing
EOF

if [ "$1" = --local ]; then
  echo "This machine:"
  printf '%s\n' "$check" | sh -s
else
  echo "$1:"
  printf '%s\n' "$check" | ssh -T ${ssh_key[@]+"${ssh_key[@]}"} "$1" sh -s
fi
