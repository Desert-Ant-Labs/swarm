#!/bin/zsh
# Run the unit tests on the iOS simulator. Usage: scripts/test.sh [xcodebuild -only-testing:… flags]
# DERIVED=.build/dd-x keeps parallel runs (several agents at once) apart.
set -e
setopt pipefail
cd "${0:A:h}/.."
[[ -f .env ]] && { set -a; . ./.env; set +a }
simulator=${SWARM_SIMULATOR:-iPhone 18 Pro}
dd=${DERIVED:-.build/dd}
mkdir -p .build
until mkdir .build/xcodegen.lock 2>/dev/null; do sleep 0.3; done
scripts/fonts.sh && xcodegen generate -q && generated=0 || generated=$?
rmdir .build/xcodegen.lock
(( generated == 0 )) || exit $generated
. scripts/packages.sh
xcodebuild -project Swarm.xcodeproj -scheme Swarm -destination "platform=iOS Simulator,name=$simulator" \
  -clonedSourcePackagesDirPath .build/spm -derivedDataPath "$dd" $locked \
  -skipPackagePluginValidation -skipMacroValidation "$@" test 2>&1 \
  | grep -E "^/.*error:.*|^xcodebuild: error:|✘|Test run with|TEST (SUCCEEDED|FAILED)|\*\* TEST" | grep -v "SPMCustomBuildCommand" | sort -u
