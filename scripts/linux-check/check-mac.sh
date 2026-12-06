#!/bin/sh
# The host scripts on this Mac with only its BSD tools on PATH (the scan adds Homebrew's folders
# for tmux itself). Read-only against the real tmux server: nothing here sends keys or creates,
# kills or renames sessions, and the daily cleanup is left out. HOME is a scratch folder that
# links to the real agent folders, so the scan's caches and the state log copy land there.
# Usage: check-mac.sh <scripts folder> <out folder>
S=$1 O=$2
fail=0
pass() { echo "  ok    $*"; }
bad() { echo "  FAIL  $*"; fail=1; }
H=$(mktemp -d "${TMPDIR:-/tmp}/swarm-check-home.XXXXXX") || exit 1
trap 'rm -rf "$H"' EXIT
for d in .claude .codex .pi; do [ -e "$HOME/$d" ] && ln -s "$HOME/$d" "$H/$d"; done
mkdir -p "$H/.cache/swarm" "$H/.local/state/swarm"
[ -f "$HOME/.local/state/swarm/state.log" ] && cp "$HOME/.local/state/swarm/state.log" "$H/.local/state/swarm/state.log"
LOGIN=$(dscl . -read "/Users/$(id -un)" UserShell 2>/dev/null | awk '{ print $2 }')
[ -x "$LOGIN" ] || LOGIN=/bin/zsh
# The login shell as sshd starts it: a bare environment, BSD tools only.
# TMUX_TMPDIR passes through, since the real ~/.zshenv that may set it isn't read from the scratch HOME.
in_env() { env -i HOME="$H" USER="$(id -un)" LOGNAME="$(id -un)" PATH=/usr/bin:/bin:/usr/sbin:/sbin ${TMUX_TMPDIR:+TMUX_TMPDIR="$TMUX_TMPDIR"} "$LOGIN" -c "$1"; }
run_script() { in_env "echo $(base64 < "$1" | tr -d '\n') | base64 -d | sh"; }
run_line() { in_env "$(cat "$1")"; }
fill() { sed -e "s|@PATH@|$2|g" -e "s|@INO@|$3|g" -e "s|987654321|$4|g" -e "s|123456789|$5|g" -e "s|11111|$6|g" "$S/$1" > "$O/$1.filled"; echo "$O/$1.filled"; }
quiet() {
  name=$1; shift
  "$@" > "$O/$name.out" 2> "$O/$name.err"; rc=$?
  if [ -s "$O/$name.err" ]; then bad "$name wrote to stderr: $(head -c 300 "$O/$name.err")"
  elif [ $rc -ne 0 ]; then bad "$name exited $rc"
  else pass "$name"; fi
}
wait_for() { n=0; while [ ! -e "$1" ] && [ $n -lt "$2" ]; do sleep 1; n=$((n + 1)); done; [ -e "$1" ]; }
field() { printf '%s\n' "$1" | awk -F'~[|]~' -v i="$2" '{ print $i }'; }

echo "== macOS $(sw_vers -productVersion), login shell $LOGIN, BSD tools"

quiet scan run_script "$S/scan.sh"
n=$(grep -cv '^@' "$O/scan.out")
[ "$n" -gt 0 ] && pass "scan found $n sessions" || bad "scan found no sessions"
quiet scan-skip run_script "$S/scan-skip.sh"

# The state log, on the scratch copy.
f="$H/.local/state/swarm/state.log"
echo 'seen~|~/check~|~1~|~x' >> "$f"
quiet log-whole run_script "$S/scan.sh"
L=$(grep '^@L' "$O/log-whole.out"); ino=$(field "$L" 2); end=$(field "$L" 3)
[ "$end" = "$(wc -c < "$f" | tr -d ' ')" ] && pass "log read whole: $L" || bad "log read whole: $L"
printf 'tag~|~/check~|~red~|~300' >> "$f"
quiet log-partial run_script "$(fill scan-cursor.sh x "$ino" "$end" 0 0)"
[ "$(grep '^@L' "$O/log-partial.out")" = "@L~|~$ino~|~$end~|~$end" ] && pass "log stops before a partial line" || bad "partial: $(grep '^@L' "$O/log-partial.out")"
printf '\n' >> "$f"
quiet log-next run_script "$(fill scan-cursor.sh x "$ino" "$end" 0 0)"
[ "$(grep -c '^@S' "$O/log-next.out")" = 1 ] && pass "log reads only the new line" || bad "new line: $(grep '^@[LS]' "$O/log-next.out" | tr '\n' ' ')"
quiet statelog-rewrite run_line "$S/statelog-rewrite.line"
quiet log-folded run_script "$(fill scan-cursor.sh x "$ino" "$end" 0 0)"
L2=$(grep '^@L' "$O/log-folded.out")
[ "$(field "$L2" 2)" != "$ino" ] && [ "$(field "$L2" 4)" = 0 ] && pass "log read whole after a fold" || bad "folded: $L2"

# The stream: frames come, and it ends once its reader is gone. Its reader is a cat, so killing
# the cat closes the pipe the way a dropped connection does.
rm -f "$O/stream.rc"
{ run_script "$S/stream.sh" 2> "$O/stream.err"; echo $? > "$O/stream.rc"; } | cat > "$O/stream.out" &
reader=$!
sleep 20
kill "$reader"; wait "$reader" 2>/dev/null
grep -q '^@F' "$O/stream.out" && pass "stream sent $(grep -c '^@F' "$O/stream.out") frames, $(grep -c '^@H' "$O/stream.out") heartbeats" || bad "stream sent no frame"
[ -s "$O/stream.err" ] && bad "stream wrote to stderr: $(head -c 300 "$O/stream.err")"
wait_for "$O/stream.rc" 25 && pass "stream ends on a closed reader" || bad "stream still running 25s after its reader closed"

# The commands listener, on the scratch HOME.
echo "1~|~/check~|~open~|~/tmp/x" >> "$H/.cache/swarm/commands"
rm -f "$O/commands.rc"
{ run_script "$S/commands.sh" 2> "$O/commands.err"; echo $? > "$O/commands.rc"; } | head -n 1 > "$O/commands.out" &
wait_for "$O/commands.rc" 40 && pass "commands listener ends on a closed reader" || bad "commands listener still running 40s after its reader closed"
[ -s "$O/commands.err" ] && bad "commands listener wrote to stderr: $(head -c 300 "$O/commands.err")"

# The follow and the transcript reads, on a made-up transcript.
T="$H/t.jsonl"
img=$(head -c 3000 /dev/zero | tr '\0' 'A')
printf '{"type":"user","message":{"role":"user","content":"hi"},"timestamp":"2026-12-05T10:00:00.000Z"}\n' > "$T"
printf '{"type":"user","message":{"content":[{"type":"image","source":{"data":"%s"}}]}}\n' "$img" >> "$T"
{ run_script "$(fill follow.sh "$T" x x 0 0)" 2> "$O/follow.err"; echo $? > "$O/follow.rc"; } | cat > "$O/follow.out" &
reader=$!
sleep 2; echo '{"later":1}' >> "$T"; sleep 6
head -c 10 "$T" > "$T.short"; cat "$T.short" > "$T"
wait_for "$O/follow.rc" 5 && pass "follow ends when the file shrinks" || { bad "follow still running after the file shrank"; kill "$reader"; }
grep -q '^T 0 ' "$O/follow.out" && grep -q '^H$' "$O/follow.out" && tail -n 1 "$O/follow.out" | grep -q '^S ' \
  && pass "follow sent T, H and S" || bad "follow frames: $(grep -E '^[TPSGH]( |$)' "$O/follow.out" | tr '\n' ' ')"
[ -s "$O/follow.err" ] && bad "follow wrote to stderr: $(head -c 300 "$O/follow.err")"
printf '{"a":1}\n{"type":"user","message":{"content":[{"type":"image","source":{"data":"%s"}}]}}\n' "$img" > "$T"
quiet file-recent run_line "$(fill file-recent.line "$T" x x 0 0)"
ref=$(grep -o 'swarm-ref:[0-9]*:[0-9]*' "$O/file-recent.out" | head -n 1)
quiet file-bytes run_line "$(fill file-bytes.line "$T" x x "$(echo "$ref" | cut -d: -f2)" "$(echo "$ref" | cut -d: -f3)")"
[ "$(cat "$O/file-bytes.out")" = "$img" ] && pass "image stand-in points at its bytes" || bad "image stand-in: $ref"

exit $fail
