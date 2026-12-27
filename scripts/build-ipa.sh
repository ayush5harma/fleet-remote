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
app=$stage/Payload/FleetRemote.app
# Xcode strips a build only when it signs or archives one. Without this the
# symbol table carries the path of every object file, and with it the name of
# whoever built the app.
xcrun strip -S -T -x "$app/FleetRemote"
if grep -rqaF "$HOME" "$app"; then
  echo "the app still names the home folder it was built in; no IPA was written" >&2
  exit 1
fi
ipa=$PWD/build/Fleet-Remote-$version.ipa
rm -f "$ipa"
(cd "$stage" && zip -qry "$ipa" Payload)
echo "$ipa"
(cd build && shasum -a 256 "$(basename "$ipa")")
