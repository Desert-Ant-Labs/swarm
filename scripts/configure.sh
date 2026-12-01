#!/bin/bash
# Sets up Swarm from start to finish: signing team, the machines from your tailnet, SSH
# access, the Mac app with its own key, and the app on your iPhone or iPad. Writes .env
# and runs scripts/setup.sh. Safe to run again: it starts from what .env already says.
# Usage: scripts/configure.sh
set -eu
cd "$(dirname "$0")/.."

[ -t 0 ] && [ -t 1 ] || { echo "Run this in a terminal."; exit 1; }

bold=$'\e[1m' dim=$'\e[2m' reset=$'\e[0m'
accent=$'\e[38;5;150m' red=$'\e[38;5;203m' gray=$'\e[38;5;244m'

step=0
heading() {
  step=$((step + 1))
  printf '\n%s%s%d%s  %s%s%s\n' "$accent" "$bold" "$step" "$reset" "$bold" "$1" "$reset"
  [ -n "${2:-}" ] && printf '   %s%s%s\n' "$gray" "$2" "$reset"
  return 0
}
done_line() { printf '   %s✓%s %s\n' "$accent" "$reset" "$1"; }
note() { printf '   %s%s%s\n' "$gray" "$1" "$reset"; }
die() { printf '\n   %s✗ %s%s\n\n' "$red" "$1" "$reset"; exit 1; }

cursor_hide() { printf '\e[?25l'; }
cursor_show() { printf '\e[?25h'; }
trap 'cursor_show; stty echo 2>/dev/null || true' EXIT
trap 'echo; exit 130' INT

# One key: up, down, space, enter, a (all), n (none), q, or another character.
read_key() {
  local k rest
  IFS= read -rsn1 k </dev/tty
  case $k in
    $'\e') IFS= read -rsn2 rest </dev/tty; case $rest in '[A') echo up ;; '[B') echo down ;; *) echo other ;; esac ;;
    '') echo enter ;;
    ' ') echo space ;;
    k) echo up ;;
    j) echo down ;;
    *) echo "$k" ;;
  esac
}

# Picks several items. Labels in LABELS, details in DETAILS, preselected 1/0 in PICKED.
# Leaves the choice in PICKED. Scrolls when the list is taller than the window.
choose_many() {
  local n=${#LABELS[@]} at=0 top=0 i key mark line count
  local rows=$(($(tput lines 2>/dev/null || echo 24) - 8))
  [ $rows -lt 5 ] && rows=5
  [ $rows -gt $n ] && rows=$n
  cursor_hide
  note "↑↓ move · space select · a all · n none · enter done"
  while :; do
    [ $at -lt $top ] && top=$at
    [ $at -ge $((top + rows)) ] && top=$((at - rows + 1))
    for ((i = top; i < top + rows; i++)); do
      if [ "${PICKED[$i]}" = 1 ]; then mark="${accent}◉${reset}"; else mark="${gray}○${reset}"; fi
      if [ $i = $at ]; then line="${bold}${LABELS[$i]}${reset}"; else line="${LABELS[$i]}"; fi
      printf '\e[2K   %s %s %s  %s%s%s\n' "$([ $i = $at ] && printf '%s›%s' "$accent" "$reset" || printf ' ')" "$mark" "$line" "$gray" "${DETAILS[$i]}" "$reset"
    done
    count=0
    for ((i = 0; i < n; i++)); do [ "${PICKED[$i]}" = 1 ] && count=$((count + 1)); done
    printf '\e[2K   %s%d selected%s%s\n' "$gray" "$count" "$([ $rows -lt $n ] && printf ' · %d–%d of %d' $((top + 1)) $((top + rows)) $n)" "$reset"
    key=$(read_key)
    case $key in
      up) at=$(((at - 1 + n) % n)) ;;
      down) at=$(((at + 1) % n)) ;;
      space) if [ "${PICKED[$at]}" = 1 ]; then PICKED[$at]=0; else PICKED[$at]=1; fi ;;
      a) for ((i = 0; i < n; i++)); do PICKED[$i]=1; done ;;
      n) for ((i = 0; i < n; i++)); do PICKED[$i]=0; done ;;
      enter) break ;;
      q) cursor_show; echo; exit 130 ;;
    esac
    printf '\e[%dA' $((rows + 1))
  done
  cursor_show
}

# Picks one of LABELS, starting at $1. Leaves the index in CHOSEN.
choose_one() {
  local n=${#LABELS[@]} at=${1:-0} i key
  cursor_hide
  note "↑↓ move · enter choose"
  while :; do
    for ((i = 0; i < n; i++)); do
      if [ $i = $at ]; then
        printf '\e[2K   %s›%s %s%s%s  %s%s%s\n' "$accent" "$reset" "$bold" "${LABELS[$i]}" "$reset" "$gray" "${DETAILS[$i]:-}" "$reset"
      else
        printf '\e[2K     %s  %s%s%s\n' "${LABELS[$i]}" "$gray" "${DETAILS[$i]:-}" "$reset"
      fi
    done
    key=$(read_key)
    case $key in
      up) at=$(((at - 1 + n) % n)) ;;
      down) at=$(((at + 1) % n)) ;;
      enter) break ;;
      q) cursor_show; echo; exit 130 ;;
    esac
    printf '\e[%dA' "$n"
  done
  cursor_show
  CHOSEN=$at
}

# Asks for text with a default. Leaves it in ANSWER.
ask() {
  local reply
  printf '   %s %s[%s]%s ' "$1" "$gray" "$2" "$reset"
  IFS= read -r reply </dev/tty
  ANSWER=${reply:-$2}
}

# Prints the value of KEY in .env, unquoted, or nothing.
env_value() {
  [ -f .env ] || return 0
  sed -n "s/^$1=//p" .env | tail -n 1 | sed 's/^"\(.*\)"$/\1/'
}

contains() { case ",$1," in *",$2,"*) return 0 ;; esac; return 1; }

printf '\n%s%s  Swarm setup%s\n' "$bold" "$accent" "$reset"
note "Writes .env and builds the project config. Ctrl-C quits without changes."

# 1. Signing team, from the Apple Development certificates in the keychain.
heading "Signing team" "The Apple developer team that signs the apps."
current_team=$(env_value SWARM_TEAM_ID)
LABELS=() DETAILS=() teams=()
while IFS='|' read -r ou org; do
  [ -n "$ou" ] || continue
  contains "$(IFS=,; echo "${teams[*]:-}")" "$ou" && continue
  teams+=("$ou") LABELS+=("$ou") DETAILS+=("$org")
done < <(security find-certificate -a -c "Apple Development" -p 2>/dev/null \
  | awk '/BEGIN CERT/{c=""} {c=c $0 "\n"} /END CERT/{printf "%s", c | "openssl x509 -noout -subject -nameopt multiline"; close("openssl x509 -noout -subject -nameopt multiline")}' \
  | awk -F' = ' '/organizationalUnitName/{ou=$2} /organizationName/{org=$2} /countryName/{print ou "|" org; ou=""; org=""}')
if [ ${#teams[@]} -eq 0 ]; then
  note "No Apple Development certificate found. Sign in under Xcode › Settings › Accounts, or type the id."
  ask "Team id" "$current_team"
  team=$ANSWER
else
  LABELS+=("Another team") DETAILS+=("type its id")
  start=0
  for ((i = 0; i < ${#teams[@]}; i++)); do [ "${teams[$i]}" = "$current_team" ] && start=$i; done
  choose_one "$start"
  if [ "$CHOSEN" -lt ${#teams[@]} ]; then team=${teams[$CHOSEN]}; else ask "Team id" "$current_team"; team=$ANSWER; fi
fi
[ -n "$team" ] || die "A team id is needed to sign the apps."
done_line "Team $team"

# 2. Machines, from the tailnet.
heading "Machines" "The hosts Swarm connects to over SSH, by their short tailnet names."
current_hosts=$(env_value SWARM_HOSTS)
suffix=$(env_value SWARM_HOST_SUFFIX)
names=() LABELS=() DETAILS=() PICKED=() sockets=()
ts=$(command -v tailscale || true)
[ -z "$ts" ] && [ -x /Applications/Tailscale.app/Contents/MacOS/Tailscale ] && ts=/Applications/Tailscale.app/Contents/MacOS/Tailscale
status=""
[ -n "$ts" ] && status=$("$ts" status --json 2>/dev/null || true)
if [ -n "$status" ]; then
  suffix=$(printf '%s' "$status" | perl -MJSON::PP -0777 -ne '
    my $d = decode_json($_);
    print $d->{CurrentTailnet}{MagicDNSEnabled} ? "" : "." . ($d->{MagicDNSSuffix} // "")')
  [ "$suffix" = "." ] && suffix=""
  while IFS='|' read -r name os online; do
    names+=("$name")
    LABELS+=("$(printf '%-22s' "$name")")
    DETAILS+=("$os$([ "$online" = 1 ] || printf ' · offline')")
    entry=""
    for h in ${current_hosts//,/ }; do [ "${h%%:*}" = "$name" ] && entry=$h; done
    sockets+=("${entry#"$name"}")
    if [ -n "$entry" ]; then PICKED+=(1); else PICKED+=(0); fi
  done < <(printf '%s' "$status" | CURRENT=$current_hosts perl -CO -MJSON::PP -0777 -ne '
    my $d = decode_json($_);
    for my $p ($d->{Self}, values %{ $d->{Peer} || {} }) {
      next unless $p && $p->{DNSName};
      next if ($p->{OS} // "") =~ /^(iOS|android)$/i;
      (my $short = $p->{DNSName}) =~ s/\..*//;
      my $shared = @{ $p->{Tags} || [] } ? 1 : 0;
      my $mine = grep { $_ eq $short } map { (split /:/)[0] } split /,/, $ENV{CURRENT};
      printf "%d|%d|%d|%s|%s|%d\n", $mine ? 0 : 1, $p->{Online} ? 0 : 1, $shared, $short, $p->{OS} // "", $p->{Online} ? 1 : 0;
    }' | sort -t'|' -k1,1n -k2,2n -k3,3n -k4,4 | cut -d'|' -f4-)
fi
if [ ${#names[@]} -eq 0 ]; then
  note "Tailscale isn't running here, so type the names, comma-separated."
  ask "Hosts" "${current_hosts:-workstation,server}"
  chosen=$ANSWER
  ask "Suffix added when dialing (empty if names resolve)" "${suffix#.}"
  suffix=${ANSWER:+.${ANSWER#.}}
else
  choose_many
  picked=()
  for h in ${current_hosts//,/ }; do
    for ((i = 0; i < ${#names[@]}; i++)); do
      [ "${PICKED[$i]}" = 1 ] && [ "${names[$i]}" = "${h%%:*}" ] && picked+=("${names[$i]}${sockets[$i]}")
    done
  done
  for ((i = 0; i < ${#names[@]}; i++)); do
    [ "${PICKED[$i]}" = 1 ] && ! contains "$current_hosts" "${names[$i]}${sockets[$i]}" && picked+=("${names[$i]}${sockets[$i]}")
  done
  [ ${#picked[@]} -gt 0 ] || die "Pick at least one machine."
  if [ ${#picked[@]} -gt 1 ]; then
    printf '\n'
    note "Which one is the default?"
    LABELS=("${picked[@]}") DETAILS=()
    start=0
    for ((i = 0; i < ${#picked[@]}; i++)); do [ "${picked[$i]%%:*}" = "${current_hosts%%[,:]*}" ] && start=$i; done
    choose_one "$start"
    first=${picked[$CHOSEN]}
    rest=()
    for ((i = 0; i < ${#picked[@]}; i++)); do [ $i = "$CHOSEN" ] || rest+=("${picked[$i]}"); done
    picked=("$first" ${rest[@]+"${rest[@]}"})
  fi
  chosen=$(IFS=,; echo "${picked[*]}")
fi
[ -n "$chosen" ] || die "Pick at least one machine."
done_line "$chosen"
if [ -n "$suffix" ]; then done_line "Dialed as name$suffix (MagicDNS is off)"; else done_line "Dialed by short name over MagicDNS"; fi

# 3. SSH user.
heading "SSH" "The user on those machines. Each device gets its own key: this script adds the Mac's, using your own SSH access."
ask "User" "$(env_value SWARM_USER | grep . || id -un)"
user=$ANSWER
done_line "$user"
if ! ls "$HOME"/.ssh/*.pub >/dev/null 2>&1; then
  note "This Mac has no SSH key yet. The script uses your own key once, to add Swarm's."
  ask "Make one now? (y/n)" "y"
  case $ANSWER in [yY]*) ssh-keygen -t ed25519 -f "$HOME/.ssh/id_ed25519" -q && done_line "Key in ~/.ssh/id_ed25519" ;; esac
fi

# 4. Start folder.
heading "Start folder" "Where new sessions start, on the hosts."
ask "Folder" "$(env_value SWARM_START_FOLDER | grep . || echo '~/Developer')"
start_folder=$ANSWER
done_line "$start_folder"

# 5. iPhone or iPad for device installs.
heading "Device" "The iPhone or iPad scripts/install.sh device installs to."
current_device=$(env_value SWARM_DEVICE)
LABELS=() DETAILS=() devices=()
tmp=$(mktemp)
if xcrun devicectl list devices --json-output "$tmp" >/dev/null 2>&1; then
  while IFS='|' read -r name model; do
    devices+=("$name") LABELS+=("$name") DETAILS+=("$model")
  done < <(perl -CO -MJSON::PP -0777 -ne '
    for my $d (@{ decode_json($_)->{result}{devices} || [] }) {
      next if ($d->{hardwareProperties}{reality} // "") ne "physical";
      next if ($d->{hardwareProperties}{platform} // "") ne "iOS";
      printf "%s|%s\n", $d->{deviceProperties}{name} // "", $d->{hardwareProperties}{marketingName} // "";
    }' "$tmp")
fi
rm -f "$tmp"
LABELS+=("None") DETAILS+=("Mac only for now")
start=0
for ((i = 0; i < ${#devices[@]}; i++)); do [ "${devices[$i]}" = "$current_device" ] && start=$i; done
choose_one "$start"
if [ "$CHOSEN" -lt ${#devices[@]} ]; then device=${devices[$CHOSEN]}; else device=""; fi
done_line "${device:-None}"

# Writes .env, keeping the values this script doesn't ask about.
bundle=$(env_value SWARM_BUNDLE_PREFIX | grep . || echo com.desertant)
simulator=$(env_value SWARM_SIMULATOR | grep . || echo "iPhone 18 Pro")
ipad_simulator=$(env_value SWARM_IPAD_SIMULATOR | grep . || echo "iPad Pro 13-inch (M5)")
font=$(env_value SWARM_FONT)
cat > .env <<EOF
# Your own Swarm setup, made by scripts/configure.sh. Edit it or run that again.
# .env stays out of git. Run scripts/setup.sh after editing by hand.

# Your Apple developer team id, for signing.
SWARM_TEAM_ID=$team

# Starts the bundle ids, the iCloud container and the keychain group.
SWARM_BUNDLE_PREFIX=$bundle

# Machines listed on first run, comma-separated, the first is the default. Extra tmux sockets after a colon (server:work).
SWARM_HOSTS=$chosen

# Appended to each host name to dial it, such as your Tailscale MagicDNS suffix.
SWARM_HOST_SUFFIX=$suffix

# The SSH user on those machines.
SWARM_USER=$user

# Where new sessions start, on the host.
SWARM_START_FOLDER="$start_folder"

# Your iPhone or iPad, by name or UDID, for scripts/install.sh device.
SWARM_DEVICE="$device"

# Your own monospaced font, a folder or font files. Copied in at build time, never committed.
SWARM_FONT="$font"

# The simulators scripts/build.sh sim and scripts/build.sh ipad build for.
SWARM_SIMULATOR="$simulator"
SWARM_IPAD_SIMULATOR="$ipad_simulator"
EOF
heading "Project" "Checking tools and writing the build settings."
scripts/setup.sh --install 2>&1 | sed 's/^  ok    /   ✓ /; s/^  FAIL  /   ✗ /; s/^  note  /   · /; s/^  todo  /   · /'
[ "${PIPESTATUS[0]}" -eq 0 ] || { printf "\nSetup failed. Fix what's marked ✗, then run scripts/configure.sh again.\n"; exit 1; }

# Reachability, a few seconds per machine.
heading "Reachable" "SSH to each machine with your own access, as the app dials it."
reachable=()
try_ssh() { ssh -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new "$1" true </dev/null 2>&1 >/dev/null; }
for h in ${chosen//,/ }; do
  name=${h%%:*}
  err=$(try_ssh "$user@$name$suffix") && { done_line "$name"; reachable+=("$name$suffix"); continue; }
  if [[ $err == *"Permission denied"* ]]; then
    note "$name doesn't accept your SSH key yet. ssh-copy-id adds it, with your password on $name once."
    ask "Add your key to $name now? (y/n)" "y"
    if [[ $ANSWER == [yY]* ]] && ssh-copy-id -o ConnectTimeout=5 "$user@$name$suffix" </dev/tty >/dev/null 2>&1 \
       && err=$(try_ssh "$user@$name$suffix"); then
      done_line "$name"; reachable+=("$name$suffix"); continue
    fi
  fi
  case $err in
    *"Permission denied"*) why="your SSH key isn't accepted there: ssh-copy-id $user@$name$suffix" ;;
    *"Host key verification failed"*|*"REMOTE HOST IDENTIFICATION"*) why="host key changed: check ~/.ssh/known_hosts" ;;
    *"Could not resolve"*) why="name doesn't resolve: is Tailscale up?" ;;
    *"timed out"*|*"No route"*|*"refused"*) why="no SSH answer: offline, or Remote Login is off" ;;
    *) why=$(printf '%s' "$err" | tail -n 1) ;;
  esac
  printf '   %s✗%s %s  %s%s%s\n' "$red" "$reset" "$name" "$gray" "$why" "$reset"
done

if [ ${#reachable[@]} -gt 0 ]; then
  heading "Machines' setup" "Adds the status line hook that gives Swarm Claude Code's usage. Keeps your own status line."
  ask "Set up ${#reachable[@]} machine(s) now? (y/n)" "y"
  case $ANSWER in
    [yY]*)
      for target in "${reachable[@]}"; do
        if scripts/install-host.sh "$user@$target" >/dev/null 2>&1; then done_line "${target%%.*}"
        else printf '   %s✗%s %s  %srun scripts/install-host.sh %s@%s to see why%s\n' "$red" "$reset" "${target%%.*}" "$gray" "$user" "$target" "$reset"; fi
      done ;;
  esac
fi

if [ ${#reachable[@]} -gt 0 ]; then
  heading "Access" "Pins the machines' host keys, installs the Mac app and adds its own key, usable only from your tailnet."
  ask "Install the Mac app and give it access now? (y/n)" "y"
  case $ANSWER in
    [yY]*)
      HOSTS="$(for t in "${reachable[@]}"; do printf '%s ' "${t%%.*}"; done)" scripts/keys.sh pin
      scripts/install.sh mac >/dev/null && done_line "Mac app installed"
      pub="$HOME/Library/Containers/$bundle.swarm.mac/Data/Library/Application Support/Swarm/device.pub"
      for _ in $(seq 1 30); do [ -f "$pub" ] && break; sleep 1; done
      HOSTS="$(for t in "${reachable[@]}"; do printf '%s ' "${t%%.*}"; done)" scripts/keys.sh add \
        || note "Open Swarm once, then run scripts/keys.sh add" ;;
  esac
fi

if [ -n "$device" ]; then
  heading "$device" "Installs Swarm there. Unlock it and keep it connected."
  ask "Install on $device now? (y/n)" "y"
  case $ANSWER in
    [yY]*)
      if scripts/install.sh device >/dev/null 2>&1; then done_line "Installed on $device"
      else printf '   %s✗%s %s  %srun scripts/install.sh device to see why%s\n' "$red" "$reset" "$device" "$gray" "$reset"; fi ;;
  esac
fi

printf '\n%s%sReady.%s\n' "$bold" "$accent" "$reset"
if [ -n "$device" ]; then
  note "1. Open Swarm on $device."
  note "2. Within a minute, Swarm on this Mac asks to allow $device. Click Allow."
  note "3. On $device, tap Check Again."
else
  note "To add an iPhone or iPad later, run this script again and pick it."
fi
note "Devices with access: scripts/keys.sh list. Remove one: scripts/keys.sh revoke NAME."
printf '\n'
