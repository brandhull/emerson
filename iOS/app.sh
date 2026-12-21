#!/bin/sh
# Builds the iPhone and iPad app (iOS/Emerson.xcodeproj, made from project.yml).
#   sh iOS/app.sh                      build for the Simulator
#   sh iOS/app.sh sim <simulator id>  build, install and open in that Simulator (xcrun simctl list devices)
#   sh iOS/app.sh device <device id>   build for a connected device, install and open it
# Device ids: xcrun devicectl list devices
set -e
cd "$(dirname "$0")"
xcodegen generate >/dev/null
ID=com.brandonhull.emerson
# Given to the build itself: stamping it afterwards sometimes came out as "1".
NUMBER="CURRENT_PROJECT_VERSION=$(git rev-list --count HEAD 2>/dev/null || echo 1)"
case "$1" in
  device)
    xcodebuild -project Emerson.xcodeproj -scheme Emerson -destination "platform=iOS,id=$2" \
      -configuration Release -derivedDataPath build.noindex/derived -allowProvisioningUpdates -quiet build "$NUMBER"
    APP=build.noindex/derived/Build/Products/Release-iphoneos/Emerson.app
    xcrun devicectl device install app --device "$2" "$APP"
    xcrun devicectl device process launch --device "$2" "$ID" || true
    ;;
  sim)
    xcodebuild -project Emerson.xcodeproj -scheme Emerson -destination "platform=iOS Simulator,id=$2" \
      -derivedDataPath build.noindex/derived -quiet build "$NUMBER"
    xcrun simctl bootstatus "$2" -b >/dev/null
    xcrun simctl install "$2" build.noindex/derived/Build/Products/Debug-iphonesimulator/Emerson.app
    xcrun simctl launch "$2" "$ID"
    ;;
  *)
    xcodebuild -project Emerson.xcodeproj -scheme Emerson -destination 'generic/platform=iOS Simulator' \
      -derivedDataPath build.noindex/derived -quiet build "$NUMBER"
    ;;
esac
