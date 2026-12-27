#!/bin/bash
# Writes FleetRemote.xcodeproj from project.yml. XcodeGen comes from PATH, or
# from nixpkgs for people who use nix.
set -euo pipefail
cd "$(dirname "$0")/.."

if command -v xcodegen >/dev/null; then
  xcodegen generate --quiet
else
  nix run nixpkgs#xcodegen -- generate --quiet
fi

# A generated project has no memory of which dependency versions were used, so
# the committed ones are put back; otherwise every build could resolve anew.
resolved=FleetRemote.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
mkdir -p "$resolved"
[ ! -f App/Package.resolved ] || cp App/Package.resolved "$resolved/Package.resolved"
