#!/bin/sh
# swarm: tmux sessions as the Swarm app shows them. Installed by Swarm; it replaces this file.
# macOS hosts get the Swift build of this command (host/SwarmTools); this script is for hosts that
# can't run it, such as Linux, and does the same. Keep the two in step.
PATH=/opt/homebrew/bin:/usr/local/bin:$PATH
log="$HOME/.cache/swarm/state.log"
S='~|~'
# Always -u: run from the app over SSH there's no UTF-8 locale, and tmux then prints a tab or
# any non-ASCII character as _, which breaks list's columns.
tmux() { command tmux -u "$@"; }

usage() {
  cat <<'EOF'
swarm new <name> [-d dir] [-g group] [command...]
                         start a session next to this one, in its group unless -g
swarm close <name>       end a session started with swarm new
swarm group <name> [group]   put a session in a group, or out of it without one
swarm list [--all]       sessions with their command, folder and group; --all on every host
swarm read <name> [lines]    the session's screen, the last 60 lines by default
swarm send <name> <text>     type text into the session and press Enter
swarm open <path>        show a file or folder in this session's Files panel
swarm notify <text>      push text to the user's phone, from this session
swarm hosts              the machines Swarm reaches, and whether each answers

A name can carry its host, host/name, or take --host <host>, to act on another machine
through the Swarm app: new, close, group, read, send and list.
EOF
}

# The tmux server this shell runs in, as Swarm names it: empty for the default one.
socket() {
  [ -n "$TMUX" ] || return 0
  s=$(basename "${TMUX%%,*}")
  [ "$s" = default ] || printf '%s' "$s"
}

note() {
  umask 077
  mkdir -p "$HOME/.cache/swarm" && chmod 700 "$HOME/.cache/swarm"
  printf '%s\n' "$1" >> "$log"
}

# Tells the app to do something for a session, the moment the app's watch on this file reads it.
# The file starts over past 500 lines; the app follows it by name, so it finds the new one.
tell_app() {
  umask 077
  c="$HOME/.cache/swarm/commands"
  mkdir -p "$HOME/.cache/swarm" && chmod 700 "$HOME/.cache/swarm"
  [ -f "$c" ] && [ "$(wc -l < "$c" | tr -d ' ')" -gt 500 ] && mv -f "$c" "$c.old"
  printf '%s\n' "$(date +%s)$S$1$S$2$S$3" >> "$c"
}

exists() { tmux has-session -t "=$1" 2>/dev/null; }

group_of() {
  [ -f "$log" ] || return 0
  awk -F '~\\|~' -v k="$(socket)/$1" '$1 == "group" && $2 == k { g = $3 } END { print g }' "$log"
}

my_session() {
  [ -n "$TMUX_PANE" ] && tmux display-message -p -t "$TMUX_PANE" '#{session_name}' 2>/dev/null
}

# Asks the Swarm app to run a command on another host, or on every host, and prints its answer:
# the app holds the keys to every host, and this one can't reach them itself. The request is a
# line in the commands file with an id; the app writes the reply to replies/<id>. JSON goes
# through perl, which swarm-push needs on every host too. Usage: through_app <host or ""> <verb> [args...]
through_app() {
  target=$1; shift
  id=$(cat /proc/sys/kernel/random/uuid 2>/dev/null || uuidgen 2>/dev/null || od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
  id=$(printf '%s' "$id" | tr 'A-Z' 'a-z')
  me=$(my_session); [ -n "$me" ] && me="$(socket)/$me"
  req=$(SWARM_ID=$id SWARM_HOST=$target perl -MJSON::PP -MMIME::Base64 -e '
    my %r = (id => $ENV{SWARM_ID}, verb => shift, args => [map { utf8::decode($_); $_ } @ARGV]);
    $r{host} = $ENV{SWARM_HOST} if length $ENV{SWARM_HOST};
    print encode_base64(JSON::PP->new->utf8->canonical->encode(\%r), "")' "$@") || exit 1
  r="$HOME/.cache/swarm/replies"
  umask 077; mkdir -p "$r"; chmod 700 "$r"
  tell_app "$me" request "$req"
  i=0
  while [ $i -lt 150 ]; do
    if [ -s "$r/$id" ]; then
      perl -MJSON::PP -e '
        open my $f, "<", shift or exit 1; local $/; my $x = eval { decode_json(<$f>) } or exit 1;
        binmode STDOUT, ":encoding(UTF-8)"; binmode STDERR, ":encoding(UTF-8)";
        print $x->{out}, ($x->{out} =~ /\n\z/ ? "" : "\n") if length $x->{out};
        print STDERR $x->{err}, "\n" if length $x->{err};
        exit $x->{code}' "$r/$id"
      code=$?
      rm -f "$r/$id"; rmdir "$r/$id.claim" 2>/dev/null
      exit $code
    fi
    sleep 0.1; i=$((i + 1))
  done
  if [ -d "$r/$id.claim" ]; then
    echo "swarm: Swarm took the request, but ${target:-a host} didn't answer in time" >&2
  else
    echo "swarm: Swarm isn't open on any device" >&2
  fi
  rmdir "$r/$id.claim" 2>/dev/null
  exit 1
}

cmd=$1; [ $# -gt 0 ] && shift

# Another host: --host <host> right after the command, or host/name.
host=""
if [ "$1" = --host ]; then
  [ -n "$2" ] || { usage; exit 2; }
  host=$2; shift 2
fi
case $cmd in
  new|close|group|read|send)
    if [ -z "$host" ]; then
      case $1 in
        ?*/*) host=${1%%/*}; n=${1#*/}; n=${n#/}; shift; set -- "$n" "$@" ;;
      esac
    fi
    ;;
esac
[ -n "$host" ] && [ "$host" = "$(cat "$HOME/.cache/swarm/host" 2>/dev/null)" ] && host=""

case $cmd in
  new)
    name=$1; [ -n "$name" ] || { usage; exit 2; }; shift
    dir=""; group=""
    while [ $# -gt 0 ]; do
      case $1 in
        -d) dir=$2; shift 2 ;;
        -g) group=$2; shift 2 ;;
        --) shift; break ;;
        *) break ;;
      esac
    done
    if [ -n "$host" ]; then
      # In this session's group, as a session started here would be.
      [ -z "$group" ] && me=$(my_session) && [ -n "$me" ] && group=$(group_of "$me")
      set -- "$name" ${dir:+-d "$dir"} ${group:+-g "$group"} ${1+--} "$@"
      through_app "$host" new "$@"
    fi
    [ -n "$dir" ] || dir=$PWD
    exists "$name" && { echo "swarm: a session named $name already exists" >&2; exit 1; }
    from=$(my_session)
    tmux new-session -d -s "$name" -c "$dir" "$@" || exit 1
    now=$(date +%s); k="$(socket)/$name"
    [ -n "$from" ] && note "from$S$k$S$(socket)/$from$S$now"
    [ -n "$group" ] && note "group$S$k$S$group$S$now"
    note "made$S$k${S}1${S}$now"
    echo "$name"
    ;;
  close)
    name=$1; [ -n "$name" ] || { usage; exit 2; }
    [ -n "$host" ] && through_app "$host" close "$name"
    exists "$name" || { echo "swarm: no session named $name" >&2; exit 1; }
    k="$(socket)/$name"
    made=$(awk -F '~\\|~' -v k="$k" '$1 == "made" && $2 == k { m = $3 } END { print m }' "$log" 2>/dev/null)
    [ "$made" = 1 ] || { echo "swarm: $name wasn't started with swarm new; ask before closing it" >&2; exit 1; }
    tmux kill-session -t "=$name" && note "made$S$k${S}0${S}$(date +%s)"
    ;;
  group)
    name=$1; [ -n "$name" ] || { usage; exit 2; }
    [ -n "$host" ] && through_app "$host" group "$name" ${2:+"$2"}
    exists "$name" || { echo "swarm: no session named $name" >&2; exit 1; }
    note "group$S$(socket)/$name$S$2$S$(date +%s)"
    ;;
  list)
    case $1 in --all|-a) through_app "" list ;; esac
    [ -n "$host" ] && through_app "$host" list
    tmux list-sessions -F '#{session_name}	#{pane_current_command}	#{pane_current_path}' 2>/dev/null |
      while IFS='	' read -r name command path; do
        printf '%s\t%s\t%s\t%s\n' "$name" "$command" "$path" "$(group_of "$name")"
      done
    ;;
  read)
    name=$1; [ -n "$name" ] || { usage; exit 2; }
    [ -n "$host" ] && through_app "$host" read "$name" "${2:-60}"
    tmux capture-pane -p -J -t "=$name:" 2>/dev/null | sed 's/[[:space:]]*$//' | awk '$0 != "" || !b { print } { b = $0 == "" }' | tail -n "${2:-60}"
    ;;
  send)
    name=$1; [ -n "$name" ] && [ $# -ge 2 ] || { usage; exit 2; }; shift
    [ -n "$host" ] && through_app "$host" send "$name" "$*"
    exists "$name" || { echo "swarm: no session named $name" >&2; exit 1; }
    tmux send-keys -t "=$name:" -l "$*" && sleep 0.3 && tmux send-keys -t "=$name:" Enter
    ;;
  hosts)
    through_app "" hosts
    ;;
  open)
    path=$1; [ -n "$path" ] || { usage; exit 2; }
    [ -n "$TMUX_PANE" ] || { echo "swarm: open shows a file in this tmux session's Files panel; run it inside one" >&2; exit 1; }
    case $path in /*) ;; *) path="$PWD/$path" ;; esac
    [ -e "$path" ] || { echo "swarm: no file or folder at $path" >&2; exit 1; }
    name=$(tmux display-message -p -t "$TMUX_PANE" '#{session_name}') || exit 1
    tell_app "$(socket)/$name" open "$path"
    ;;
  notify)
    [ $# -gt 0 ] || { usage; exit 2; }
    [ -x "$HOME/.cache/swarm/bin/swarm-push" ] || { echo "swarm: push isn't set up on this machine" >&2; exit 1; }
    exec "$HOME/.cache/swarm/bin/swarm-push" --message "$*"
    ;;
  --version) echo "swarm 2.0 (sh)" ;;
  *) usage; [ -z "$cmd" ] || [ "$cmd" = help ] || exit 2 ;;
esac
