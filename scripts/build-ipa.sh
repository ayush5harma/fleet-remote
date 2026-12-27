#!/bin/bash
# Builds build/Fleet-Remote-<version>.ipa, unsigned. iOS does
# not install it as it is; whoever installs it signs it with their own
# certificate.
set -euo pipefail
cd "$(dirname "$0")/.."

scripts/generate-project.sh
version=$(sed -n 's/^ *MARKETING_VERSION: "\(.*\)"/\1/p' project.yml)
products=build/ipa-dd/Build/Products/Release-iphoneos

xcodebuild build -quiet -project FleetRemote.xcodeproj -scheme FleetRemote -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build/ipa-dd -skipPackagePluginValidation \
  -onlyUsePackageVersionsFromResolvedFile \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/Payload"
cp -R "$products/FleetRemote.app" "$stage/Payload/"
ipa=$PWD/build/Fleet-Remote-$version.ipa
rm -f "$ipa"
(cd "$stage" && zip -qry "$ipa" Payload)
echo "$ipa"
(cd build && shasum -a 256 "$(basename "$ipa")")
