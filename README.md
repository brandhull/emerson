# Emerson

A native notes app for Mac, iPhone and iPad that keeps every note as a plain
markdown file in iCloud Drive. Inspired by Craft Documents and built for myself:
including pages that look like Craft's, with sub-notes, tasks and daily notes, but
with files I own and can open in any markdown viewer or editor.

> **A personal project, shared as-is.** I use it daily and it does 99% of what I
> had Craft do previously, but it is not a product I intend to sell. That means
> there is no support, no promised timeline, and no guarantee it works on your Mac.
> But bug reports are welcome, especially if you're a Craft user yourself: please
> [open an issue](../../issues) and I will read it, though I may not get to a fix
> immediately. I'm not expecting pull requests, but you are free to fork it and
> change it. MIT licensed.

<p align="center">
  <a href="Design/screenshots/mac-note.png"><img src="Design/screenshots/mac-note.png" width="800" alt="A note with a callout, on the Mac (dark)"></a>
</p>

**Mac**

| | |
|---|---|
| [![Daily Notes](Design/screenshots/mac-daily.png)](Design/screenshots/mac-daily.png) | [![A folder's gathered tasks](Design/screenshots/mac-tasks.png)](Design/screenshots/mac-tasks.png) |
| [![Quick Open](Design/screenshots/mac-quick-open.png)](Design/screenshots/mac-quick-open.png) | [![Search](Design/screenshots/mac-search.png)](Design/screenshots/mac-search.png) |

<p align="center">
  <a href="Design/screenshots/mac-editor.png"><img src="Design/screenshots/mac-editor.png" height="300" alt="The editor"></a>
  <a href="Design/screenshots/mac-settings.png"><img src="Design/screenshots/mac-settings.png" height="300" alt="Settings"></a>
</p>

**iPhone**

<p align="center">
  <a href="Design/screenshots/iphone-daily.png"><img src="Design/screenshots/iphone-daily.png" width="170" alt="Daily"></a>
  <a href="Design/screenshots/iphone-tasks.png"><img src="Design/screenshots/iphone-tasks.png" width="170" alt="Tasks"></a>
  <a href="Design/screenshots/iphone-notes.png"><img src="Design/screenshots/iphone-notes.png" width="170" alt="Notes"></a>
  <a href="Design/screenshots/iphone-search.png"><img src="Design/screenshots/iphone-search.png" width="170" alt="Search"></a>
  <a href="Design/screenshots/iphone-new-menu.png"><img src="Design/screenshots/iphone-new-menu.png" width="170" alt="The + menu: Folder, Note, Task, Reflection"></a>
</p>

**iPad**

<p align="center">
  <a href="Design/screenshots/ipad-daily.png"><img src="Design/screenshots/ipad-daily.png" width="500" alt="Daily and the side panel on iPad"></a>
</p>

*Screenshots use the invented sample notes in `fake_notes.py`.*

## What it does

You can capture unlimited notes, sub-notes, tasks, and daily reflections that are
date-based. Everything looks clean and elegant, very similar to Craft, but without
the excessive block designs.

**Tip for 4K monitors:** turn on Settings > "Wide layout for notes". The default
reading column leaves wide empty margins on a 4K screen, and wide is a much better
fit. Raise the text size too; the side panel and calendar grow with it.

Best of all, the same notes are on your iPhone and iPad, so you can view and edit
them on the go.

- **Plain files.** One folder in iCloud Drive. Each note is a `.md` file, each
  sub-note is a file in a folder beside its parent. Nothing is locked in a database.
- **Live formatting.** Type markdown and see it formatted as you go; the symbols
  show faintly only on the line you are editing. A `/` menu, an `@` menu for links
  between notes, callouts, pictures, files, YouTube players and a selection menu.
- **Tasks and due dates.** Checkboxes in any note. A finished task moves to a
  Completed section and goes back where it came from if unchecked. A folder's
  Tasks note gathers that folder's open tasks, and the iPhone and iPad have a Tasks
  screen with filters.
- **Daily notes** with a month calendar, the tasks due each day, and the ability
  to move a note to another date.
- **Everything you'd expect from a notes app:** side panel with starred notes and
  folders (⌘/ shows or hides it), tabs and windows, Quick Open (⌘O), a right-click menu
  anywhere in a note (Edit, Move, Delete, Add Sub-note), search inside notes, templates and
  an optional weekly note, drag and drop, rename and move with links repaired,
  Recently Deleted, version history, and undo for most changes.
- **Safe with files.** Edits made elsewhere appear on their own, a failed save
  says so, nothing unreadable is overwritten, and a daily backup of the whole
  folder is kept. Edits made on two devices are shown side by side.
- **Private notes** encrypted with a passphrase (AES-256-GCM).
- **Claude access.** A local [MCP](https://modelcontextprotocol.io) server lets
  Claude read and edit your notes, asking you to approve each new kind of access.
  It runs on the Mac only; it cannot be reached from Claude on a phone or the web.
- **Links into the app.** An `emerson://` URL scheme and Shortcuts actions let other apps
  and automations open notes, add a task or capture a note (see "Links and automation").
- **Share sheet** (iPhone and iPad). Share text, a web page or pictures from any app to
  Emerson and choose where they go: the Inbox, today's note, a folder, or one of your
  recent notes. They are filed the next time you open the app.
- **Sharing.** The system share sheet (text, markdown, PDF) and Add to Calendar.
- Four color themes with editable colors, light and dark, System or Serif text.

## What Emerson doesn't have that Craft does

A sample, not a complete list. If you rely on any of these, Emerson is not a
replacement for Craft.

- Whiteboards
- Collections (databases of items with fields)
- Reminders (Emerson has due dates and Add to Calendar, but sends no notifications)
- Blocks: a note is plain markdown, not a tree of movable blocks
- Endless block formatting: the "card" format, background colors, page headers and so on
- Text coloring and highlighting
- Public pages (built, but not finished; see "Public links" below)
- An API for other apps (Claude can reach Emerson through its local MCP server, but there is no web API)

## What Emerson has that Craft doesn't, as far as I know

- **Tasks gathered by folder.** A folder's Tasks note lists every open task from the
  notes inside it, drawn live, and a finished task goes back where it came from if
  you uncheck it.
- **Notes are files you own.** Plain `.md` in a folder you choose, readable in any
  other app, with a daily backup and version history kept on your Mac.
- **Links that survive.** Rename or move a note or folder and every link and
  sub-note row pointing to it is repaired, with undo.
- **A clear account of conflicts.** If two devices edit the same note, an "Edited
  Twice" screen shows both versions side by side.
- **Claude access you approve.** A local MCP server lets Claude read and edit your
  notes, and asks you before each new kind of access.
- **Undo for most changes.** Moving, renaming, deleting, redating a note and
  ticking a task can all be undone, and a deleted note waits in Recently Deleted.
- **Version history on your Mac.** Earlier versions of each note are kept for 60 days
  on the device, and you can compare or restore them.
- **Private notes** encrypted with a passphrase, **Shortcuts actions** and
  `emerson://` links on iPhone and iPad, and a **weekly note** created automatically
  from a template. Private notes are automatically excluded from the MCP server.

## Choices that trade flexibility for ease

- Two fonts, System or Serif, per note. You can select one as the default, but
  override it for any given note with the other. Nothing to fuss over.
- No cards, background colors or page headers to design, so a page is just writing.
- One narrow reading column everywhere.
- Four themes with editable colors, instead of per-page styling.
- One folder of files, with no workspaces, spaces or databases to manage.

## How notes are stored

```
Emerson/                       the folder you choose in iCloud Drive
  Church/
    Church Tasks.md            a note
    Meetings/…
  Daily/2026-12-01.md          one file per day
  Templates/…
  Recently Deleted/<id>/…      deleted notes, until you empty them
  Emerson Settings.json        choices shared between your devices
```

A note starts with a small header and then ordinary markdown:

```markdown
---
id: 5E1A9C0B-…                 a permanent ID; links survive renames
title: "Trip Plans"
created: 2026-07-04T16:26:43Z
---

- [ ] Book flights <!-- due: 2026-12-05 -->

> [!note]
> A shaded block, written as GitHub and Obsidian write them.

[Day 1: Arrive](Trip%20Plans/Day%201-%20Arrive.md)     ← a sub-note row
```

Due dates are hidden comments after a task. Finished tasks sit under a
`#### Completed` heading with a `<!-- from: … -->` note so they can go back.
Pictures and attachments live in a `_files` folder beside their note.

## Markdown Emerson understands

You never have to type markdown: the `/` menu, the formatting menu on selected text
and shortcuts such as ⌘B write it for you. If you do type it, paste it or edit notes
in another app, this is what Emerson reads. Anything else stays in the file and is
shown as ordinary text.

| Write | You get |
|---|---|
| `#` to `####` and a space | Headings, four levels |
| A blank line | A new paragraph (Shift-Return is a line break inside one) |
| `**bold**` or `__bold__`, `*italic*` or `_italic_`, `~~strike~~`, `` `code` `` | Inline styles |
| Three backticks on a line of their own, and again after the code | A code block |
| `- ` or `* `, `1. ` or `1) `, `+ ` | Bulleted, numbered and toggle-style list items (indent two spaces or a tab, up to five levels) |
| `> ` | A quote |
| `> [!note]`, then more lines starting `> ` | A callout |
| `***`, `---` or `___` alone on a line | A divider |
| `- [ ] Task` and `- [x] Task` | An open and a finished task |
| `<!-- due: 2026-12-05 -->` at the end of a task | Its due date (one per task) |
| `[text](https://…)` | A web link |
| `[Title](Folder/Note.md)` | A link to another note; alone on a line inside the note's own folder, a sub-note row |
| `![description](_files/photo.png)` or `![description](https://…)` alone on a line | A picture |
| `[name](Note/_files/report.pdf)` alone on a line | A file row |
| A YouTube address alone on a line | A video player (`t=` sets the start time) |

Pictures, files, videos and sub-note rows must be alone on their line. A task inside a
callout is only words, since its box can't be checked. Tables, footnotes and raw HTML
(other than the two hidden comments above) are not supported, and Craft's block colors
and collections have no equivalent.

## Building it

Requires macOS 14 or later and Xcode's command line tools. No other dependencies.

```sh
sh build.sh                 # builds Emerson.app (makes Notes/ with invented notes if missing)
open Emerson.app
sh test.sh                  # runs the file-rule checks
python3 fake_notes.py       # resets the invented sample notes in ./Notes
```

The Mac app is compiled with plain `swiftc`; there is no Xcode project. `build.sh`
signs with the first "Apple Development" certificate in your keychain (or the one
named in `EMERSON_SIGN_IDENTITY`), or ad-hoc if there is none.

The iPhone and iPad app is an Xcode project generated by
[xcodegen](https://github.com/yonaskolb/XcodeGen) from `iOS/project.yml`:

```sh
sh iOS/app.sh sim <simulator id>      # build and run in the Simulator
sh iOS/app.sh device <device id>      # build, install and open on a connected device
```

Installing on a device needs an Apple developer team of your own; set it in
`iOS/project.yml`. On first launch the app asks you to choose your notes folder,
or to try it with invented notes.

## Claude access

`emerson-mcp`, built into the app bundle, is a local MCP server. Add it to Claude
Desktop or Claude Code and Claude can search, read and edit your notes, move them
and tick tasks. Each new kind of access is approved in the app first. The server
only reaches the Mac it runs on.

## Links and automation

Emerson registers an `emerson://` URL scheme, as Craft does with its own, so other
apps, Shortcuts and scripts can open things or add to your notes.

| Link | What it does |
|---|---|
| `emerson://note/<id>` | Opens a note by its permanent ID |
| `emerson://daily` or `emerson://daily/2026-12-02` | Opens Daily Notes, or one day (iPhone and iPad) |
| `emerson://tasks`, `emerson://notes` | Opens the Tasks or Notes screen (iPhone and iPad) |
| `emerson://search?q=word` | Opens search with a word filled in (iPhone and iPad) |
| `emerson://task?text=Call+Sam&due=2026-12-05` | Asks to add a task, with an optional due date (iPhone and iPad) |
| `emerson://new?title=…&text=…&url=…&folder=…` | Starts a new note (iPhone and iPad) |

On iPhone and iPad there are also Shortcuts actions, Add Task and Add Note. The Mac
handles the same links (search opens without the word filled in). Of these, only the
task and new-note links have been tried; see [ROADMAP.md](ROADMAP.md).

## Importing from Craft

Two scripts in `scripts/` copy notes out of [Craft](https://www.craft.do) through
its API (they only read). They are written for my own space and may need changes
for yours.

```sh
export CRAFT_API_URL='https://connect.craft.do/links/…/api/v1'
python3 scripts/craft_import.py import --out ~/Desktop/Imported
python3 scripts/craft_collections.py ~/Desktop/Collections     # collections → CSV
```

The importer keeps folders and sub-notes, repairs links between notes, downloads
pictures, turns shaded blocks into callouts and scheduled or deadline dates into
due dates, and writes a report of anything it could not convert.

## Public links (not finished, and no timeline for addressing this)

`Share/template.json` is a CloudFormation stack (a private S3 bucket behind
CloudFront and one small Lambda) and `Share/deploy.sh` deploys it. The app can
then publish a note as a self-contained web page at an unguessable address,
optionally password-locked in the browser. This is built but **has not been
deployed or tried against a real server yet.**

## State of things

Honestly: the Mac, iPhone and iPad apps all run on my own devices, and editing the
same note on two of them has held up. Not yet tested: the Shortcuts actions and
the Claude approval prompt. The editors draw markdown by hiding
characters in the text layout, which is the part most likely to break with a
system update. See [ROADMAP.md](ROADMAP.md) for what is built and what is not.

## Layout

| Folder | What's in it |
|---|---|
| `Sources/` | The Mac app, and the file rules shared with iOS |
| `iOS/` | The iPhone and iPad app (`project.yml`, `Sources/`, `app.sh`) |
| `MCP/` | The local MCP server |
| `Tests/`, `test.sh` | Checks for the file rules (tasks, moving, search, safety, …) |
| `Share/` | AWS template for public links |
| `scripts/` | Craft importer, icon generator |
| `Design/` | App icon sources |
| `fake_notes.py` | Invented sample notes |

## License

MIT. See [LICENSE](LICENSE).
