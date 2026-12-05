#!/bin/bash
# Runs the app's host scripts on Debian (dash), Ubuntu and Alpine (busybox) in Docker and on this
# Mac with only its own BSD tools, then reads what they printed with the app's own parsers.
# Usage: scripts/linux-check/run.sh [--no-mac] [--no-dump] [--no-parse] [--clean] [debian ubuntu alpine]
#   --no-dump   reuse the scripts dumped last time instead of building the tests to dump them
#   --no-parse  skip the second test run that parses the output
#   --clean     remove this harness's Docker images afterwards
# The Mac part is read-only against the real tmux server: it scans and follows, never writes to
# tmux, and runs with a scratch HOME, so the only files written are its own.
set -u
cd "$(dirname "$0")/../.."
root=$PWD
here=scripts/linux-check
work=.build/linux-check
export DERIVED=${DERIVED:-.build/dd-linux}
mac=1 dump=1 parse=1 clean=0 distros=()
for a in "$@"; do
  case $a in
    --no-mac) mac=0 ;;
    --no-dump) dump=0 ;;
    --no-parse) parse=0 ;;
    --clean) clean=1 ;;
    debian|ubuntu|alpine) distros+=("$a") ;;
    *) echo "unknown argument: $a" >&2; exit 2 ;;
  esac
done
[ ${#distros[@]} -gt 0 ] || distros=(debian ubuntu alpine)
fail=0
# One test run, tried twice: a busy simulator now and then kills the runner before it starts.
tests() {
  local out
  out=$(scripts/test.sh -only-testing:"SwarmTests/$1")
  [[ $out == *"TEST SUCCEEDED"* ]] || out=$(scripts/test.sh -only-testing:"SwarmTests/$1")
  echo "$out"
  [[ $out == *"TEST SUCCEEDED"* ]]
}

if [ $dump = 1 ]; then
  rm -rf "$work/scripts"
  echo "== dumping the host scripts"
  export TEST_RUNNER_SWARM_SCRIPT_DUMP="$root/$work/scripts"
  tests LinuxScriptDump | tail -n 2
  unset TEST_RUNNER_SWARM_SCRIPT_DUMP
fi
[ -f "$work/scripts/scan.sh" ] || { echo "no scripts in $work/scripts" >&2; exit 1; }
# swarm as Linux hosts get it, installed from the app as it is.
cp Swarm/Tmux/HostKit/swarm-command.sh "$work/scripts/swarm-command.sh"

for d in "${distros[@]}"; do
  out="$work/out/$d"
  rm -rf "$out"; mkdir -p "$out"; chmod 777 "$out"
  docker build -q -t "swarm-linux-check:$d" -f "$here/Dockerfile.$d" "$here" > /dev/null 2>&1 || { echo "FAIL building $d"; fail=1; continue; }
  docker run --rm --name "swarm-linux-check-$d" \
    -v "$root/$work/scripts:/check/scripts:ro" -v "$root/$here:/check/bin:ro" -v "$root/$out:/check/out" \
    "swarm-linux-check:$d" sh /check/bin/check.sh /check/scripts /check/out || fail=1
done

if [ $mac = 1 ]; then
  rm -rf "$work/out/macos"; mkdir -p "$work/out/macos"
  "$here/check-mac.sh" "$root/$work/scripts" "$root/$work/out/macos" || fail=1
fi

if [ $parse = 1 ]; then
  echo "== parsing the output with the app's parsers"
  export TEST_RUNNER_SWARM_SCRIPT_RESULTS="$root/$work/out"
  tests LinuxScriptResults || fail=1
fi

if [ $clean = 1 ]; then
  for d in debian ubuntu alpine; do docker rmi "swarm-linux-check:$d" > /dev/null 2>&1; done
fi
[ $fail = 0 ] && echo "== all checks passed" || echo "== some checks FAILED"
exit $fail
