# Roadmap

What is built, what has only been tried in part, and what is still to do. This is
a personal project, so treat "next" as my intentions, not promises.

## Built

**Files and safety**
- iCloud Drive folder of `.md` files, a permanent ID in each note, sub-notes as files
  beside their parent, moves and renames that repair links and can be undone.
- Changes made elsewhere appear on their own; failed or unreadable saves are
  reported and never overwritten; a daily backup (last 30 kept); version history
  (60 days, on the device); Recently Deleted; a settings file shared by devices.
- "Edited Twice" screen for conflicting edits (iCloud versions and numbered twin files).

**Writing**
- Live-formatted editor on Mac, iPhone and iPad: headings, lists, tasks, quotes,
  code, callouts, dividers, pictures, attached files, YouTube players, links
  between notes, `/` and `@` menus, selection menu, find and replace, spelling,
  smart quotes, undo.
- Private (passphrase-encrypted) notes.
- System or Serif text per note, with a default.

**Tasks and days**
- Checkboxes with due dates; finished tasks move to a Completed section; folder
  Tasks notes gather their folder's open tasks; archive or delete finished tasks.
- Daily Notes with a month calendar; weekly note from a template, by hand or
  automatically on the Mac; templates for any note.
- iPhone and iPad Tasks screen with filters; quick capture; Shortcuts actions, an
  `emerson://` link scheme (also on the Mac) and a share sheet into the Inbox.

**Around the notes**
- Side panel, tabs, windows, folder view, Quick Open, whole-note search with
  highlighting, sorting by date or name, light and dark, four themes.
- Share sheet (text, markdown, PDF), Add to Calendar, Show in Finder.
- Local Claude access over MCP, with approval for each kind of access.
- Craft importer and collections-to-CSV exporter.

## Built but only partly tried
- Settings syncing between devices.
- Shortcuts actions, the other `emerson://` links, photo input on iPhone, the share sheet from other apps.
- The Mac Claude-access approval prompt and connecting it to Claude Desktop or Code.
- Public links: the page maker, password lock and AWS template exist; nothing has
  been deployed or uploaded to a real server.
- Mac editor details on a real keyboard: some shortcuts and arrow-key behavior.

## Next
1. **A week of real use** on Mac, iPhone and iPad, with Craft kept as a fallback.
2. **Fix what that turns up.**
3. **Import the real notes** from Craft (the large archive of old notes last).
4. **Signed and notarized Mac build**, and an iOS release build.

## Later, maybe
- Save a note as a web page (one HTML file that keeps Emerson's look), to open in a browser.
- Public links: the page maker, password lock and AWS template are built; nothing has been deployed or tried, and there is no timeline.
- Wide pages, chosen per note (the layout is built so this stays possible).
- Links to individual blocks (the importer records the original targets).
- Add to Calendar, keyboard shortcuts and rich sharing on iPhone and iPad; choosing a folder or note in the share sheet.
- Replacing the hidden-glyph editor tricks if a system update breaks them.

## Not planned
- Real-time collaboration, a web or Windows or Android app, a hosted service.
- Claude access from a phone or the web (a local server can't be reached from there).
- Anything that locks notes in a database: they stay plain files.

## Known risks
1. **The editors** draw markdown by hiding characters in the text layout. It works
   today and is the part most sensitive to operating system updates.
2. **iCloud** can be slow to deliver many small files and can create conflicting copies.
3. **Upkeep.** New system releases and bugs are mine to fix.
