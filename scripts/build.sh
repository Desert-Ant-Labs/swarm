#!/bin/zsh
# Build Swarm. Usage: scripts/build.sh [sim|ipad|device|mac]
# DERIVED=.build/dd-x keeps parallel builds (several agents at once) apart.
set -e
setopt pipefail
cd "${0:A:h}/.."
# Your device and simulator, from .env.
[[ -f .env ]] && { set -a; . ./.env; set +a }
simulator=${SWARM_SIMULATOR:-iPhone 18 Pro}
dd=${DERIVED:-.build/dd}
# xcodegen rewrites the project file: one at a time.
mkdir -p .build
until mkdir .build/xcodegen.lock 2>/dev/null; do sleep 0.3; done
# Released before any failure exits: under set -e, a failing command ends the script
# without running an `always` block, which left the lock behind for every later build.
scripts/fonts.sh && xcodegen generate -q && generated=0 || generated=$?
rmdir .build/xcodegen.lock
(( generated == 0 )) || exit $generated
case ${1:-sim} in
  sim)    dest="platform=iOS Simulator,name=$simulator" ;;
  ipad)   dest="platform=iOS Simulator,name=${SWARM_IPAD_SIMULATOR:-iPad Pro 13-inch (M5)}" ;;
  # A UDID, or the device's name.
  device) device=${SWARM_DEVICE:?set SWARM_DEVICE in .env to your iPhone or iPad}
          [[ $device =~ '^[0-9A-Fa-f-]{20,}$' ]] && dest="platform=iOS,id=$device" || dest="platform=iOS,name=$device" ;;
  mac)    dest='platform=macOS'; scheme=SwarmMac ;;
  *)      dest="platform=iOS Simulator,id=$1" ;;
esac
xcodebuild -project Swarm.xcodeproj -scheme "${scheme:-Swarm}" -destination "$dest" \
  -clonedSourcePackagesDirPath .build/spm -derivedDataPath "$dd" \
  -skipPackagePluginValidation -skipMacroValidation -allowProvisioningUpdates build 2>&1 \
  | grep -E "^/.*error:.*|^xcodebuild: error:|Unable to find a destination|BUILD (SUCCEEDED|FAILED)" | grep -v "SPMCustomBuildCommand" | sort -u
