#!/bin/sh
# swarm: tmux sessions as the Swarm app shows them. Installed by Swarm; it replaces this file.
PATH=/opt/homebrew/bin:/usr/local/bin:$PATH
log="$HOME/.cache/swarm/state.log"
S='~|~'

usage() {
  cat <<'EOF'
swarm new <name> [-d dir] [-g group] [command...]
                         start a session next to this one, in its group unless -g
swarm close <name>       end a session started with swarm new
swarm group <name> [group]   put a session in a group, or out of it without one
swarm list               sessions with their command, folder and group
swarm read <name> [lines]    the session's screen, the last 60 lines by default
swarm send <name> <text>     type text into the session and press Enter
swarm open <path>        show a file or folder in this session's Files panel
swarm notify <text>      push text to the user's phone, from this session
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

cmd=$1; [ $# -gt 0 ] && shift
case $cmd in
  new)
    name=$1; [ -n "$name" ] || { usage; exit 2; }; shift
    dir=$PWD; group=""
    while [ $# -gt 0 ]; do
      case $1 in
        -d) dir=$2; shift 2 ;;
        -g) group=$2; shift 2 ;;
        --) shift; break ;;
        *) break ;;
      esac
    done
    exists "$name" && { echo "swarm: a session named $name already exists" >&2; exit 1; }
    from=""
    [ -n "$TMUX_PANE" ] && from=$(tmux display-message -p -t "$TMUX_PANE" '#{session_name}' 2>/dev/null)
    tmux new-session -d -s "$name" -c "$dir" "$@" || exit 1
    now=$(date +%s); k="$(socket)/$name"
    [ -n "$from" ] && note "from$S$k$S$(socket)/$from$S$now"
    [ -n "$group" ] && note "group$S$k$S$group$S$now"
    note "made$S$k${S}1${S}$now"
    echo "$name"
    ;;
  close)
    name=$1; [ -n "$name" ] || { usage; exit 2; }
    exists "$name" || { echo "swarm: no session named $name" >&2; exit 1; }
    k="$(socket)/$name"
    made=$(awk -F '~\\|~' -v k="$k" '$1 == "made" && $2 == k { m = $3 } END { print m }' "$log" 2>/dev/null)
    [ "$made" = 1 ] || { echo "swarm: $name wasn't started with swarm new; ask before closing it" >&2; exit 1; }
    tmux kill-session -t "=$name" && note "made$S$k${S}0${S}$(date +%s)"
    ;;
  group)
    name=$1; [ -n "$name" ] || { usage; exit 2; }
    exists "$name" || { echo "swarm: no session named $name" >&2; exit 1; }
    note "group$S$(socket)/$name$S$2$S$(date +%s)"
    ;;
  list)
    tmux list-sessions -F '#{session_name}	#{pane_current_command}	#{pane_current_path}' 2>/dev/null |
      while IFS='	' read -r name command path; do
        printf '%s\t%s\t%s\t%s\n' "$name" "$command" "$path" "$(group_of "$name")"
      done
    ;;
  read)
    name=$1; [ -n "$name" ] || { usage; exit 2; }
    tmux capture-pane -p -J -t "=$name:" 2>/dev/null | sed 's/[[:space:]]*$//' | cat -s | tail -n "${2:-60}"
    ;;
  send)
    name=$1; [ -n "$name" ] && [ $# -ge 2 ] || { usage; exit 2; }; shift
    exists "$name" || { echo "swarm: no session named $name" >&2; exit 1; }
    tmux send-keys -t "=$name:" -l "$*" && sleep 0.3 && tmux send-keys -t "=$name:" Enter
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
  *) usage; [ -z "$cmd" ] || [ "$cmd" = help ] || exit 2 ;;
esac
