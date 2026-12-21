#!/bin/sh
# Builds "Emerson.app" in this folder. Makes the invented notes if missing.
set -e
cd "$(dirname "$0")"
[ -d Notes ] || python3 fake_notes.py
APP="Emerson.app"
# One version for the Mac and iPhone/iPad apps; keep MARKETING_VERSION in iOS/project.yml the same.
VERSION="0.3.1"
BUILD=$(git rev-list --count HEAD 2>/dev/null || echo 1)
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Emerson</string>
<key>CFBundleIdentifier</key><string>com.brandonhull.emerson</string>
<key>CFBundleName</key><string>Emerson</string>
<key>CFBundleShortVersionString</key><string>0.0.0</string>
<key>CFBundleVersion</key><string>0</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSMicrophoneUsageDescription</key><string>Emerson records audio notes and turns them into notes.</string>
<key>NSSpeechRecognitionUsageDescription</key><string>Emerson turns your recorded audio notes into text on this Mac. Nothing is sent away to be transcribed.</string>
<key>NSCalendarsFullAccessUsageDescription</key><string>Emerson lists your calendars so you can add time for a note or task to one of them.</string>
<key>CFBundleURLTypes</key><array><dict>
<key>CFBundleURLName</key><string>Emerson note</string>
<key>CFBundleURLSchemes</key><array><string>emerson</string></array>
</dict></array>
<key>NSUbiquitousContainers</key><dict><key>iCloud.com.brandonhull.emerson</key><dict>
<key>NSUbiquitousContainerIsDocumentScopePublic</key><true/>
<key>NSUbiquitousContainerName</key><string>Emerson</string>
<key>NSUbiquitousContainerSupportedFolderLevels</key><string>Any</string>
</dict></dict>
</dict></plist>
PLIST
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $BUILD" "$APP/Contents/Info.plist"
xcrun swiftc -O -parse-as-library -target arm64-apple-macos14.0 Sources/*.swift -o "$APP/Contents/MacOS/Emerson"
# The MCP server Claude starts, built from the same rules as the app.
xcrun swiftc -O -target arm64-apple-macos14.0 MCP/main.swift Sources/MCPLink.swift Sources/NoteFile.swift Sources/Tasks.swift Sources/Days.swift \
  Sources/Sorting.swift Sources/Moving.swift Sources/Library.swift Sources/Media.swift Sources/Attachments.swift \
  Sources/CraftMarkdown.swift Sources/Search.swift Sources/Changes.swift Sources/Locked.swift \
  -o "$APP/Contents/MacOS/emerson-mcp"
# A steady signature keeps macOS permissions (calendar, files) across rebuilds. It uses the
# first "Apple Development" certificate in your keychain; set EMERSON_SIGN_IDENTITY to choose
# another. With no certificate the app is signed ad-hoc, which is fine on your own Mac.
IDENTITY="${EMERSON_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}"
IDENTITY="${IDENTITY:--}"
codesign --force --sign "$IDENTITY" "$APP/Contents/MacOS/emerson-mcp"
if [ -f Mac/emerson.provisionprofile ]; then
  # With the signing profile from `sh Mac/profile.sh`, the app may use its iCloud container.
  cp Mac/emerson.provisionprofile "$APP/Contents/embedded.provisionprofile"
  codesign --force --sign "$IDENTITY" --entitlements Mac/Emerson.entitlements "$APP"
else
  codesign --force --sign "$IDENTITY" "$APP"
fi
touch "$APP" # so Finder and the Dock notice a changed icon
echo "Built $APP"
