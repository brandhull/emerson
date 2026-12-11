#!/bin/sh
# Makes the Mac signing profile that lets Emerson use its iCloud container (needs Xcode
# signed in to your Apple ID). Run again if the profile expires; build.sh embeds it.
set -e
cd "$(dirname "$0")/ProfileCarrier"
xcodegen generate >/dev/null
xcodebuild -project ProfileCarrier.xcodeproj -scheme ProfileCarrier -derivedDataPath build -allowProvisioningUpdates -quiet build
cp build/Build/Products/Debug/ProfileCarrier.app/Contents/embedded.provisionprofile ../emerson.provisionprofile
