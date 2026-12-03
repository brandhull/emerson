#!/bin/sh
# Builds "Emerson.app" in this folder. Makes the invented notes if missing.
set -e
cd "$(dirname "$0")"
[ -d Notes ] || python3 fake_notes.py
APP="Emerson.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Emerson</string>
<key>CFBundleIdentifier</key><string>com.brandonhull.emerson</string>
<key>CFBundleName</key><string>Emerson</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSCalendarsFullAccessUsageDescription</key><string>Emerson lists your calendars so you can add time for a note or task to one of them.</string>
<key>CFBundleURLTypes</key><array><dict>
<key>CFBundleURLName</key><string>Emerson note</string>
<key>CFBundleURLSchemes</key><array><string>emerson</string></array>
</dict></array>
</dict></plist>
PLIST
xcrun swiftc -O -parse-as-library -target arm64-apple-macos14.0 Sources/*.swift -o "$APP/Contents/MacOS/Emerson"
# The MCP server Claude starts, built from the same rules as the app.
xcrun swiftc -O -target arm64-apple-macos14.0 MCP/main.swift Sources/MCPLink.swift Sources/Tasks.swift Sources/Days.swift \
  Sources/Sorting.swift Sources/Moving.swift Sources/Library.swift Sources/Media.swift Sources/Attachments.swift \
  Sources/CraftMarkdown.swift Sources/Search.swift Sources/Changes.swift Sources/Locked.swift \
  -o "$APP/Contents/MacOS/emerson-mcp"
# A steady signature keeps macOS permissions (calendar, files) across rebuilds. It uses the
# first "Apple Development" certificate in your keychain; set EMERSON_SIGN_IDENTITY to choose
# another. With no certificate the app is signed ad-hoc, which is fine on your own Mac.
IDENTITY="${EMERSON_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}"
IDENTITY="${IDENTITY:--}"
codesign --force --sign "$IDENTITY" "$APP/Contents/MacOS/emerson-mcp"
codesign --force --sign "$IDENTITY" "$APP"
touch "$APP" # so Finder and the Dock notice a changed icon
echo "Built $APP"
