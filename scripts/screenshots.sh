#!/bin/zsh
# Takes the README's screenshots from the app's demo mode (SWARM_DEMO): made-up sessions and
# files on one Mac, no SSH, nothing of yours. iPhone and iPad come from Simulator devices this
# script makes and erases, so no permission prompt or old state shows.
# Usage: scripts/screenshots.sh [--interactive]
#   Without the flag: the iPhone shots only, with nothing on your screen.
#   --interactive: also the iPad in landscape (rotate it in DeviceHub when asked) and the
#   Mac app in focus (its window comes to the front for a few seconds; the display must be awake).
set -e
cd "${0:A:h}/.."
[[ -f .env ]] && { set -a; . ./.env; set +a }
out=design/readme
mkdir -p $out/full
app=${SWARM_BUNDLE_PREFIX:-com.desertant}.swarm
session="mac//web-app"
readme=/Users/you/Developer/web-app/README.md

# A clean Simulator device named "Swarm Shots <model>", made once from an existing one and erased each run.
device() {
  local model=$1 name="Swarm Shots $1" id
  id=$(xcrun simctl list devices -j | python3 -c "
import json,sys
for rt,ds in json.load(sys.stdin)['devices'].items():
    for d in ds:
        if d['name']=='$name' and d.get('isAvailable'): print(d['udid']); raise SystemExit")
  if [[ -z $id ]]; then
    read type runtime < <(xcrun simctl list devices -j | python3 -c "
import json,sys
for rt,ds in json.load(sys.stdin)['devices'].items():
    for d in ds:
        if d['name']=='$model' and d.get('isAvailable'): print(d['deviceTypeIdentifier'], rt); raise SystemExit")
    id=$(xcrun simctl create "$name" "$type" "$runtime")
  fi
  xcrun simctl shutdown $id 2>/dev/null || true
  xcrun simctl erase $id
  xcrun simctl boot $id
  xcrun simctl install $id .build/dd-shots/Build/Products/Debug-iphonesimulator/Swarm.app
  xcrun simctl status_bar $id override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4 2>/dev/null || true
  print $id
}

# The README shows a copy at twice its size on the page and links to the original in full/.
small() {  # file, width
  rm -f "$out/$1"
  sips --resampleWidth $2 "$out/full/$1" --out "$out/$1" >/dev/null
  print "  $out/$1"
}

shoot() {  # device id, file, then SWARM_ settings as NAME=value
  local id=$1 file=$2; shift 2
  local env=(SIMCTL_CHILD_SWARM_DEMO=1)
  for kv in $@; do env+=(SIMCTL_CHILD_$kv); done
  # Removed first, so a failed capture can't leave last run's file looking new.
  rm -f "$out/full/$file" "$out/$file"
  xcrun simctl terminate $id $app 2>/dev/null || true
  env $env xcrun simctl launch $id $app >/dev/null
  sleep ${wait:-8}
  xcrun simctl io $id screenshot "$out/full/$file" >/dev/null 2>&1
  [[ -s $out/full/$file ]] || { print "  $file failed"; exit 1 }
  [[ $file == ipad* ]] && small $file 1800 || small $file 450
}

print "Building for the Simulator…"
DERIVED=.build/dd-shots scripts/build.sh sim | grep -E "error|FAILED" && exit 1
iphone=$(device "${SWARM_SIMULATOR:-iPhone 18 Pro}" | tail -1)
wait=20 shoot $iphone iphone.png SWARM_OPEN=$session
shoot $iphone iphone-sessions.png SWARM_LIST_OPEN=1 SWARM_NO_RESTORE=1
shoot $iphone iphone-files.png SWARM_OPEN=$session SWARM_FILES=/Users/you/Developer/web-app
shoot $iphone iphone-markdown.png SWARM_OPEN=$session SWARM_OPEN_FILE=$readme
xcrun simctl shutdown $iphone 2>/dev/null || true
[[ $1 == --interactive ]] || exit 0

ipad=$(device "${SWARM_IPAD_SIMULATOR:-iPad Pro 13-inch (M5)}" | tail -1)
open -a DeviceHub 2>/dev/null || true
print "In DeviceHub, show \"Swarm Shots\" iPad and rotate it to landscape (⌘→). Then press Return."
read -r _
wait=20 shoot $ipad ipad.png SWARM_OPEN=$session SWARM_OPEN_FILE=$readme
xcrun simctl shutdown $ipad 2>/dev/null || true

print "Building for the Mac…"
DERIVED=.build/dd-shots-mac scripts/build.sh mac | grep -E "error|FAILED" && exit 1
SWARM_DEMO=1 SWARM_OFFSCREEN=1 SWARM_X=80 SWARM_W=1600 SWARM_H=1000 SWARM_OPEN=$session SWARM_OPEN_FILE=$readme \
  .build/dd-shots-mac/Build/Products/Debug/Swarm.app/Contents/MacOS/Swarm -ApplePersistenceIgnoreState YES >/dev/null 2>&1 &
rm -f $out/full/mac.png $out/mac.png
pid=$!
sleep 16
# An app can't take focus from the one in front by itself; System Events can give it.
osascript -e "tell application \"System Events\" to set frontmost of (first process whose unix id is $pid) to true"
sleep 2
rm -f $out/full/mac.png
for _ in {1..10}; do
  for win in $(swift - $pid <<'SWIFT'
import CoreGraphics
let pid = Int(CommandLine.arguments[1])!
let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as! [[String: Any]]
for w in list where (w["kCGWindowOwnerPID"] as? Int) == pid && (w["kCGWindowLayer"] as? Int) == 0 {
let b = w["kCGWindowBounds"] as! [String: Any]
if (b["Width"] as! Double) > 800, (w["kCGWindowIsOnscreen"] as? Bool) == true { print(w["kCGWindowNumber"]!) }
}
SWIFT
); do screencapture -x -o -l $win $out/full/mac.png 2>/dev/null && break; done
  [[ -f $out/full/mac.png ]] && break
  sleep 1
done
kill $pid
[[ -s $out/full/mac.png ]] && small mac.png 1800 || { print "  The Mac shot failed. Is the display awake?"; exit 1 }
