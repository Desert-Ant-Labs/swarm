#!/bin/zsh
# Resolves the packages again, within the versions project.yml and each package allow, and writes
# the commit of each to Package.resolved. Review the change and commit it: builds use only those.
# Usage: scripts/update-packages.sh
set -e
setopt pipefail
cd "${0:A:h}/.."
mkdir -p .build
until mkdir .build/xcodegen.lock 2>/dev/null; do sleep 0.3; done
scripts/fonts.sh && xcodegen generate -q && generated=0 || generated=$?
rmdir .build/xcodegen.lock
(( generated == 0 )) || exit $generated
# Resolved afresh: within project.yml's versions, ignoring the old Package.resolved.
rm -f Package.resolved Swarm.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved .build/spm/workspace-state.json
xcodebuild -resolvePackageDependencies -project Swarm.xcodeproj -scheme Swarm \
  -clonedSourcePackagesDirPath .build/spm -skipPackagePluginValidation -skipMacroValidation 2>&1 \
  | grep -E "error:" || true
python3 scripts/lib/write-resolved.py
git checkout -q Packages/RoyalVNC/Package.resolved 2>/dev/null || true
if git ls-files --error-unmatch Package.resolved >/dev/null 2>&1 && git diff --quiet Package.resolved; then
  print "Package.resolved: no changes."
else
  git --no-pager diff --stat Package.resolved
  print "Review the changes with git diff Package.resolved, then commit them."
fi
