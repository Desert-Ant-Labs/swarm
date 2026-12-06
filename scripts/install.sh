#!/bin/zsh
# Build Swarm and install it. Usage: scripts/install.sh [mac|device]
#   mac:    replaces ~/Applications/Swarm.app (quits the running one first)
#   device: installs on SWARM_DEVICE from .env
set -e
cd "${0:A:h}/.."
[[ -f .env ]] && { set -a; . ./.env; set +a }
target=${1:-mac}
dd=${DERIVED:-.build/dd}

# Printed before the check: under set -e a failed build otherwise ended the script with nothing shown.
out=$(scripts/build.sh $target) || true
print -r -- "$out"
[[ $out == *"BUILD SUCCEEDED"* ]] || exit 1

case $target in
  mac)
    app=$dd/Build/Products/Debug/Swarm.app
    id=${SWARM_BUNDLE_PREFIX:-com.desertant}.swarm.mac
    osascript -e "if application id \"$id\" is running then tell application id \"$id\" to quit" 2>/dev/null || true
    for _ in {1..50}; do pgrep -qf "$HOME/Applications/Swarm.app/" || break; sleep 0.2; done
    mkdir -p ~/Applications
    rm -rf ~/Applications/Swarm.app
    ditto "$app" ~/Applications/Swarm.app
    open ~/Applications/Swarm.app
    print "Installed and opened ~/Applications/Swarm.app"
    ;;
  device)
    xcrun devicectl device install app --device "$SWARM_DEVICE" "$dd/Build/Products/Debug-iphoneos/Swarm.app"
    ;;
  *) print "Usage: scripts/install.sh [mac|device]"; exit 2 ;;
esac
