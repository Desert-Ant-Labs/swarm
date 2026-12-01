#!/bin/bash
# Manages which devices can sign in to your hosts. Each device has its own Swarm key
# (made in its Secure Enclave), named "swarm <date> <device>" in ~/.ssh/authorized_keys,
# and only usable from your tailnet. Runs over your own SSH access to the hosts.
#
# Usage:
#   scripts/keys.sh add [file.pub | "ecdsa-sha2-nistp256 AAAA… swarm …"]
#        Adds a key to every host: this Mac app's own key when no key is given.
#   scripts/keys.sh list          Swarm keys on each host.
#   scripts/keys.sh revoke TEXT   Removes keys whose name or key contains TEXT, from every host.
#   scripts/keys.sh pin           Saves the hosts' keys from ~/.ssh/known_hosts into the app,
#                                 so it never trusts a different one. Rebuild afterwards.
# Hosts are SWARM_HOSTS from .env, or HOSTS="a b" to pick some.
set -eu
cd "$(dirname "$0")/.."
[ -f .env ] && { set -a; . ./.env; set +a; }

# Keep in step with AccessLine.options in Swarm/SSH/DeviceKey.swift.
options='restrict,pty,port-forwarding,from="100.64.0.0/10,fd7a:115c:a1e0::/48,127.0.0.1,::1",permitopen="127.0.0.1:5900",permitopen="localhost:5900",permitlisten="127.0.0.1:1"'
user=${SWARM_USER:-$(id -un)}
suffix=${SWARM_HOST_SUFFIX:-}
hosts=${HOSTS:-$(printf '%s' "${SWARM_HOSTS:-}" | tr ',' '\n' | sed 's/:.*//' | tr '\n' ' ')}
[ -n "${hosts// /}" ] || { echo "No hosts: set SWARM_HOSTS in .env, or HOSTS=\"a b\"."; exit 1; }
app_key="$HOME/Library/Containers/${SWARM_BUNDLE_PREFIX:-com.desertant}.swarm.mac/Data/Library/Application Support/Swarm/device.pub"

on() { ssh -o BatchMode=yes -o ConnectTimeout=6 -o StrictHostKeyChecking=accept-new "$user@$1$suffix" "$2" </dev/null; }

each() {
  local h ok=0
  for h in $hosts; do
    if out=$(on "$h" "$1" 2>&1); then
      ok=1
      [ -n "${2:-}" ] && printf '%s\n' "$out" | sed "s|^|$h  |" || printf '  ✓ %s\n' "$h"
    else
      printf '  ✗ %s  %s\n' "$h" "$(printf '%s' "$out" | tail -n 1)"
    fi
  done
  [ $ok = 1 ]
}

case ${1:-} in
  add)
    src=${2:-$app_key}
    if [ -f "$src" ]; then line=$(head -n 1 "$src"); else line=$src; fi
    case $line in
      "ecdsa-sha2-nistp256 "*" swarm "*|"ssh-ed25519 "*" swarm "*) ;;
      *) [ -z "${2:-}" ] && echo "No key from the Mac app yet: open Swarm once, then run this again." \
           || echo "Not a Swarm public key: expected \"ecdsa-sha2-nistp256 AAAA… swarm <date> <name>\"."
         exit 1 ;;
    esac
    blob=$(printf '%s' "$line" | awk '{print $2}')
    printf 'Adding %s\n' "$(printf '%s' "$line" | cut -d' ' -f4-)"
    q=$(printf '%s %s' "$options" "$line" | sed "s/'/'\\\\''/g")
    # Replaces the key's line when the key is there with other options.
    each "umask 077; mkdir -p ~/.ssh; f=~/.ssh/authorized_keys; touch \$f; grep -vF '$blob' \$f > \$f.swarm-new; printf '%s\n' '$q' >> \$f.swarm-new; cat \$f.swarm-new > \$f; rm -f \$f.swarm-new"
    ;;
  list)
    each "grep ' swarm ' ~/.ssh/authorized_keys 2>/dev/null | sed -E 's/.* (AAAA[A-Za-z0-9+\\/=]{8})[A-Za-z0-9+\\/=]* swarm /\\1…  /' || true" show
    ;;
  revoke)
    text=${2:?usage: scripts/keys.sh revoke TEXT}
    q=$(printf '%s' "$text" | sed "s/'/'\\\\''/g")
    printf 'Removing Swarm keys matching "%s" from: %s\n' "$text" "$hosts"
    read -r -p "Continue? (y/n) " yes </dev/tty
    case $yes in [yY]*) ;; *) exit 1 ;; esac
    each "f=~/.ssh/authorized_keys; [ -f \$f ] || exit 0; awk -v t='$q' '!(/ swarm / && index(\$0, t))' \$f > \$f.swarm-new && cat \$f.swarm-new > \$f; rm -f \$f.swarm-new"
    ;;
  pin)
    out=Swarm/Resources/HostKeys.txt
    : > "$out.new"
    for h in $hosts; do
      keys=$(ssh-keygen -F "$h$suffix" 2>/dev/null | grep -v '^#' | awk '{print $2, $3}')
      if [ -z "$keys" ]; then printf '  · %s  not in ~/.ssh/known_hosts: ssh to it once\n' "$h"; continue; fi
      printf '%s\n' "$keys" | sed "s/^/$h /" >> "$out.new"
      printf '  ✓ %s\n' "$h"
    done
    mv "$out.new" "$out"
    ;;
  *)
    sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'
    exit 2 ;;
esac
