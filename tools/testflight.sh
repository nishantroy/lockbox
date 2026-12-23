#!/bin/bash
# Archives a Release build and uploads it to App Store Connect (TestFlight).
# Bump CURRENT_PROJECT_VERSION in project.yml and run `xcodegen generate` first.
# The team comes from Config/Local.xcconfig. The App Store Connect API key is read
# from the owner's home folder (~/.appstoreconnect), never from the repo.
set -eu
cd "$(dirname "$0")/.."
keys=(~/.appstoreconnect/private_keys/AuthKey_*.p8)
id=$(basename "${keys[0]}" .p8)
auth=(-allowProvisioningUpdates
  -authenticationKeyPath "${keys[0]}"
  -authenticationKeyID "${id#AuthKey_}"
  -authenticationKeyIssuerID "$(cat "$HOME/.appstoreconnect/issuer_id")")
out=$(mktemp -d)
xcodebuild -project PhoneLockbox.xcodeproj -scheme PhoneLockbox -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$out/Lockbox.xcarchive" \
  -derivedDataPath .build-device "${auth[@]}" archive
xcodebuild -exportArchive -archivePath "$out/Lockbox.xcarchive" \
  -exportOptionsPlist Config/ExportOptions.plist -exportPath "$out/export" "${auth[@]}"
echo "Uploaded. Archive kept at $out/Lockbox.xcarchive"
