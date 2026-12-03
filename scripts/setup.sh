#!/bin/bash
# Gets a clone ready to build: checks the tools, makes Local.xcconfig from .env and
# generates the Xcode project. Safe to run again whenever .env changes.
# Usage: scripts/setup.sh [--install]   (--install: brew install what's missing)
set -eu
cd "$(dirname "$0")/.."

install=no
[ "${1:-}" = "--install" ] && install=yes

ok()   { printf '  ok    %s\n' "$1"; }
fail() { printf '  FAIL  %s\n' "$1"; exit 1; }

# macOS and Xcode 27 or later.
[ "$(uname -s)" = Darwin ] || fail "macOS is required"
ok "macOS $(sw_vers -productVersion)"

command -v xcodebuild >/dev/null 2>&1 || fail "Xcode not found: install Xcode 27 from the App Store"
xcode=$(xcodebuild -version 2>/dev/null | awk '/^Xcode/ {print $2; exit}')
[ -n "$xcode" ] || fail "xcodebuild can't run: sudo xcode-select -s /Applications/Xcode.app"
[ "${xcode%%.*}" -ge 27 ] 2>/dev/null || fail "Xcode $xcode found, Swarm needs Xcode 27 or later"
ok "Xcode $xcode"

# XcodeGen makes Swarm.xcodeproj from project.yml.
if ! command -v xcodegen >/dev/null 2>&1; then
  if [ $install = yes ] && command -v brew >/dev/null 2>&1; then
    brew install xcodegen
  else
    fail "xcodegen missing: brew install xcodegen (or run scripts/setup.sh --install)"
  fi
fi
ok "xcodegen $(xcodegen --version 2>/dev/null | awk '{print $NF}')"

# Your values, in .env.
if [ ! -f .env ]; then
  cp .env.example .env
  echo "  todo  made .env from .env.example: fill it in, then run scripts/setup.sh again"
  exit 1
fi
set -a
. ./.env
set +a
[ -n "${SWARM_TEAM_ID:-}" ] || fail "SWARM_TEAM_ID is empty in .env"
[ -n "${SWARM_HOSTS:-}" ] || fail "SWARM_HOSTS is empty in .env"
ok ".env"

# The default folder as ~/…: the shell expands an unquoted ~ in .env to this Mac's home,
# but the folder is on the hosts.
tilde() { case $1 in "$HOME"/*) printf '~/%s' "${1#"$HOME"/}" ;; *) printf '%s' "$1" ;; esac; }
start=$(tilde "${SWARM_START_FOLDER:-}")
[ -n "$start" ] || start='~/Developer'

# Local.xcconfig: build settings from .env (Swarm.xcconfig includes it).
cat > Local.xcconfig <<EOF
// Made by scripts/setup.sh from .env. Edit .env and run it again, not this file.
DEVELOPMENT_TEAM = $SWARM_TEAM_ID
SWARM_BUNDLE_PREFIX = ${SWARM_BUNDLE_PREFIX:-com.desertant}
SWARM_HOSTS = $SWARM_HOSTS
SWARM_HOST_SUFFIX = ${SWARM_HOST_SUFFIX:-}
SWARM_USER = ${SWARM_USER:-}
SWARM_START_FOLDER = $start
EOF
ok "Local.xcconfig"

scripts/fonts.sh
xcodegen generate -q
ok "Swarm.xcodeproj: build with scripts/build.sh mac or scripts/build.sh device"
