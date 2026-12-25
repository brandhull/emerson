#!/bin/sh
# Builds and installs "Emerson Public": a second Emerson that runs beside the usual one
# and shares nothing with it, for seeing what a new person sees. The sources are copied
# and changed in build.noindex/second, so the project's own are left alone.
set -e
cd "$(dirname "$0")/.."

NAME="Emerson Public"
OLD_ID="com.brandonhull.emerson"
ID="$OLD_ID.public"
NOTES="$HOME/Documents/$NAME Notes"
WORK="build.noindex/second"

# Replaces text in a copied file, and stops if it isn't there any more.
swap() {
  grep -qF -- "$2" "$WORK/$1" || { echo "second_copy.sh: not found in $1: $2" >&2; exit 1; }
  FROM="$2" TO="$3" perl -pi -e 's/\Q$ENV{FROM}\E/$ENV{TO}/g' "$WORK/$1"
}

rm -rf "$WORK"
mkdir -p "$WORK/Notes" # present, so build.sh makes no invented notes
cp -R Sources MCP Resources build.sh "$WORK/"

# The public edition leaves these out altogether: the files, and in the other
# files every "#if !PUBLIC" block (keeping what follows its "#else").
rm "$WORK/Sources/Transistor.swift" "$WORK/Sources/TransistorViews.swift"
for f in "$WORK"/Sources/*.swift; do
  awk '
    /^[ \t]*#if / { n++; ours[n] = ($0 ~ /^[ \t]*#if !PUBLIC[ \t]*$/); if (ours[n]) { drop[n] = 1; next } }
    /^[ \t]*#else/ && ours[n] { drop[n] = 0; next }
    /^[ \t]*#endif/ { mine = ours[n]; ours[n] = 0; drop[n] = 0; n--; if (mine) next }
    { for (i = 1; i <= n; i++) if (drop[i]) next; print }
  ' "$f" > "$f.tmp"
  mv "$f.tmp" "$f"
done
if grep -rni transistor "$WORK/Sources"; then
  echo "second_copy.sh: Transistor is still in the copy (lines above)" >&2
  exit 1
fi

# Its own socket and iCloud name, so it never meets the real app.
swap Sources/MCPLink.swift "\"$OLD_ID\"" "\"$ID\""
swap Sources/Safekeeping.swift "iCloud.$OLD_ID" "iCloud.$ID"
# Its global shortcuts leave out Shift, so they don't take the real app's.
swap Sources/HotKey.swift 'controlKey | shiftKey)' 'controlKey)'
swap Sources/QuickCapture.swift '[.control, .option, .shift, .command]' '[.control, .option, .command]'
perl -pi -e 's/⌃⌥⇧⌘/⌃⌥⌘/g' "$WORK"/Sources/QuickCapture*.swift
# A filled leaf in the menu bar, to tell the two apart.
swap Sources/QuickCapture.swift 'systemSymbolName: "leaf"' 'systemSymbolName: "leaf.fill"'

VERSION_BUILD=$(git rev-list --count HEAD)
swap build.sh 'BUILD=$(git rev-list --count HEAD 2>/dev/null || echo 1)' "BUILD=$VERSION_BUILD"
sh "$WORK/build.sh"

APP="$WORK/$NAME.app"
mv "$WORK/Emerson.app" "$APP"
mv "$APP/Contents/MacOS/Emerson" "$APP/Contents/MacOS/$NAME"
PLIST="$APP/Contents/Info.plist"
# No emerson:// links and no iCloud container: both belong to the real app.
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $ID" -c "Set :CFBundleName $NAME" \
  -c "Set :CFBundleExecutable $NAME" -c "Delete :CFBundleURLTypes" -c "Delete :NSUbiquitousContainers" "$PLIST"
IDENTITY="${EMERSON_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}"
codesign --force --sign "${IDENTITY:--}" "$APP"

mkdir -p "$NOTES"
defaults read "$ID" notesFolder >/dev/null 2>&1 || defaults write "$ID" notesFolder "$NOTES"
rm -rf "/Applications/$NAME.app"
ditto "$APP" "/Applications/$NAME.app"
rm -rf "$APP" # one copy only, so the Mac lists the app once
echo "Installed /Applications/$NAME.app, with notes in $NOTES"
