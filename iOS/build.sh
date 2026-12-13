#!/bin/sh
# Builds the iPhone and iPad mockup for the Simulator: iOS/build.noindex/Emerson.app,
# with invented notes inside. With a simulator's name or ID, also installs and
# opens it there:  sh iOS/build.sh "iPhone 16 Pro"
set -e
cd "$(dirname "$0")/.."
APP="iOS/build.noindex/Emerson.app"
ID=com.brandonhull.emerson.mobile
rm -rf "$APP" iOS/build.noindex/icon
mkdir -p "$APP" iOS/build.noindex/icon/Assets.xcassets/AppIcon.appiconset
python3 iOS/seed.py "$APP/SeedNotes" >/dev/null

cp Design/ios-1024.png iOS/build.noindex/icon/Assets.xcassets/AppIcon.appiconset/icon.png
cat > iOS/build.noindex/icon/Assets.xcassets/AppIcon.appiconset/Contents.json <<'JSON'
{"images":[{"filename":"icon.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"author":"xcode","version":1}}
JSON
xcrun actool iOS/build.noindex/icon/Assets.xcassets --compile "$APP" --platform iphonesimulator \
  --minimum-deployment-target 18.0 --app-icon AppIcon --target-device iphone --target-device ipad \
  --output-partial-info-plist iOS/build.noindex/icon/icon.plist >/dev/null

cat > "$APP/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Emerson</string>
<key>CFBundleIdentifier</key><string>$ID</string>
<key>CFBundleName</key><string>Emerson</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleSupportedPlatforms</key><array><string>iPhoneSimulator</string></array>
<key>MinimumOSVersion</key><string>18.0</string>
<key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array>
<key>UILaunchScreen</key><dict/>
<key>UIApplicationSceneManifest</key><dict><key>UIApplicationSupportsMultipleScenes</key><false/></dict>
<key>UISupportedInterfaceOrientations</key><array>
<string>UIInterfaceOrientationPortrait</string>
<string>UIInterfaceOrientationLandscapeLeft</string>
<string>UIInterfaceOrientationLandscapeRight</string>
</array>
<key>UISupportedInterfaceOrientations~ipad</key><array>
<string>UIInterfaceOrientationPortrait</string>
<string>UIInterfaceOrientationPortraitUpsideDown</string>
<string>UIInterfaceOrientationLandscapeLeft</string>
<string>UIInterfaceOrientationLandscapeRight</string>
</array>
</dict></plist>
PLIST
/usr/libexec/PlistBuddy -c "Merge iOS/build.noindex/icon/icon.plist" "$APP/Info.plist"

# The Mac app's rules for files, tasks, dates, search and typing, shared as they are.
SHARED=""
for f in Tasks Days Sorting Moving Library Media Attachments CraftMarkdown Search Markup Typing Slash Format \
         Changes Safety History Conflicts CloudVersions Weekly Locked Store; do
  SHARED="$SHARED Sources/$f.swift"
done
xcrun --sdk iphonesimulator swiftc -O -parse-as-library -target arm64-apple-ios18.0-simulator \
  $SHARED iOS/Sources/*.swift -o "$APP/Emerson"
codesign --force --sign - "$APP"
echo "Built $APP"

if [ -n "$1" ]; then
  xcrun simctl bootstatus "$1" -b >/dev/null
  # A fresh install, so the invented notes start over.
  xcrun simctl uninstall "$1" "$ID" 2>/dev/null || true
  xcrun simctl install "$1" "$APP"
  xcrun simctl launch "$1" "$ID" >/dev/null
  echo "Opened on $1"
fi
