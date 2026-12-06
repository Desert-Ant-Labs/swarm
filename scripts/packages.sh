#!/bin/zsh
# Puts the committed Package.resolved, every package at the exact commit it names, into the
# generated project. Sourced by build.sh and test.sh after xcodegen, which drops the project's copy.
resolved=Swarm.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
mkdir -p $resolved
cp Package.resolved $resolved/Package.resolved
# Passed to xcodebuild: build only what Package.resolved names, and fail rather than resolve again
# when a package or version changed in project.yml without updating it.
locked=(-onlyUsePackageVersionsFromResolvedFile)
