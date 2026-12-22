#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
if [[ ! -s GoogleAuth.local.xcconfig ]]; then
  echo "Configure GoogleAuth.local.xcconfig before archiving Serenity." >&2
  exit 1
fi
# Without this answer Apple holds each build at "Missing Compliance" until someone fills in a form.
if ! plutil -extract ITSAppUsesNonExemptEncryption raw Serenity/Support/iOS/Info.plist >/dev/null 2>&1; then
  echo "Set ITSAppUsesNonExemptEncryption in Serenity/Support/iOS/Info.plist before uploading." >&2
  exit 1
fi

output="$(mktemp -d "${TMPDIR:-/tmp}/SerenityIOS.XXXXXXXX")"
archive="$output/Serenity.xcarchive"
echo "Archiving Serenity in $output"
xcodebuild archive -project Serenity.xcodeproj -scheme SerenityIOS \
  -configuration Release -destination 'generic/platform=iOS' \
  -archivePath "$archive" -allowProvisioningUpdates -quiet

app="$archive/Products/Applications/Serenity.app"
codesign --verify --deep --strict "$app"
[[ "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")" == com.digitaltracer.serenity ]]
xcodebuild -exportArchive -archivePath "$archive" \
  -exportOptionsPlist scripts/TestFlightExportOptions.plist \
  -exportPath "$output/export" -allowProvisioningUpdates
