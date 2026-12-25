#!/bin/sh
# Checks the task, date, sorting, moving, file, video, sharing and search rules on throwaway invented notes,
# and times search on a large made-up collection.
set -e
cd "$(dirname "$0")"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
python3 fake_notes.py "$TMP/notes" >/dev/null
xcrun swiftc -O iOS/Shared/Captures.swift Sources/Tasks.swift Sources/Days.swift Sources/DueSummary.swift Sources/QuickWords.swift Sources/Sorting.swift Sources/Moving.swift Sources/Library.swift Sources/Media.swift Sources/Attachments.swift Sources/CraftMarkdown.swift Sources/Export.swift Sources/Search.swift Sources/Markup.swift Sources/Typing.swift Sources/Slash.swift Sources/Format.swift Sources/Find.swift Sources/Mention.swift Sources/BlockLinks.swift Sources/Changes.swift Sources/Safety.swift Sources/History.swift Sources/Conflicts.swift Sources/Weekly.swift Sources/SettingsSync.swift Sources/Locked.swift Sources/WebPage.swift Sources/VoiceCore.swift Sources/Transistor.swift Sources/NoteFile.swift Sources/Store.swift Sources/NoteFont.swift Sources/Watcher.swift Sources/CloudVersions.swift Tests/Stubs.swift Tests/main.swift -o "$TMP/check"
"$TMP/check" "$TMP/notes" "$TMP/work"
