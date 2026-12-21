// Emerson's MCP server. Claude starts this program and talks to it over
// standard input and output (one JSON message a line). It reads and changes the
// notes folder directly, with the same rules the app uses, and asks the running
// app before each thing it does, so the person can allow it or not.
import Foundation

// MARK: Where the notes are

func notesFolder() -> String {
    let args = CommandLine.arguments
    if let i = args.firstIndex(of: "--notes"), i + 1 < args.count { return (args[i + 1] as NSString).standardizingPath }
    if let env = ProcessInfo.processInfo.environment["EMERSON_NOTES"], !env.isEmpty { return env }
    // Read straight from the app's settings: the server runs from inside the app's folder,
    // where macOS refuses the app's own name as a UserDefaults suite.
    if let chosen = CFPreferencesCopyAppValue("notesFolder" as CFString, MCPLink.bundleID as CFString) as? String,
       !chosen.isEmpty { return chosen }
    // The Notes folder beside the app, as the app itself falls back to.
    let program = URL(fileURLWithPath: args[0]).resolvingSymlinksInPath()
    let app = program.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return app.deletingLastPathComponent().appendingPathComponent("Notes").path
}

let root = notesFolder()
var clientName = "An app using MCP"
let fm = FileManager.default

// MARK: Notes

struct Note {
    var path: String
    var title: String
    var id: String?
    var locked: Bool
    var starred: Bool
    var body: String
    var modified: Date

    var rel: String { String(path.dropFirst(root.count + 1)) }
}

struct Refused: Error { var words: String }

func parse(_ path: String) -> Note? {
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
    let lines = text.components(separatedBy: "\n")
    var title = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    var id: String?
    var starred = false
    var body = text
    if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") {
        for line in lines[1..<end] {
            if line.hasPrefix("id: ") { id = String(line.dropFirst(4)) }
            if line == "starred: true" { starred = true }
        }
        title = Library.title(of: text) ?? title
        body = lines[(end + 1)...].joined(separator: "\n").trimmingCharacters(in: .newlines)
    }
    let locked = Vault.isLocked(text)
    let about = (try? fm.attributesOfItem(atPath: path)) ?? [:]
    return Note(path: path, title: title, id: id, locked: locked, starred: starred, body: locked ? "" : body,
                modified: about[.modificationDate] as? Date ?? .distantPast)
}

func allNotes() -> [Note] { Library.noteFiles(root).compactMap(parse).sorted { $0.rel < $1.rel } }

/// A note's file from the path Claude gave, below the notes folder.
func resolve(_ rel: String, mustExist: Bool = true) throws -> String {
    var clean = rel.trimmingCharacters(in: .whitespaces)
    if clean.hasPrefix("/") { clean.removeFirst() }
    guard !clean.isEmpty, !clean.split(separator: "/").contains("..") else { throw Refused(words: "That path isn't inside the notes folder.") }
    if !clean.hasSuffix(".md") { clean += ".md" }
    let path = root + "/" + clean
    if clean.hasPrefix(Library.binName + "/") { throw Refused(words: "Recently Deleted can't be reached.") }
    if mustExist, !fm.fileExists(atPath: path) { throw Refused(words: "No note at “\(rel)”.") }
    return path
}

func folderPath(_ rel: String?) throws -> String {
    guard let rel, !rel.trimmingCharacters(in: .whitespaces).isEmpty else { return root }
    let clean = rel.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
    guard !clean.split(separator: "/").contains("..") else { throw Refused(words: "That folder isn't inside the notes folder.") }
    if clean == Library.binName || clean.hasPrefix(Library.binName + "/") { throw Refused(words: "Recently Deleted can't be reached.") }
    return clean.isEmpty ? root : root + "/" + clean
}

func openNote(_ rel: String) throws -> (path: String, note: Note) {
    let path = try resolve(rel)
    guard let note = parse(path) else { throw Refused(words: "That note can't be read.") }
    if note.locked { throw Refused(words: "“\(note.title)” is a private note. It stays locked to Claude.") }
    return (path, note)
}

func readLines(_ path: String) throws -> [String] {
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { throw Refused(words: "That note can't be read.") }
    return text.components(separatedBy: "\n")
}

func day(_ given: String?) throws -> String {
    guard let given, !given.isEmpty else { return Day.today }
    guard Day.date(given) != nil else { throw Refused(words: "Days are written like 2026-12-01.") }
    return given
}

func dailyPath(_ day: String) -> String { "\(root)/Daily/\(day).md" }

func ensureDaily(_ day: String) throws -> String {
    let path = dailyPath(day)
    if !fm.fileExists(atPath: path) {
        try fm.createDirectory(atPath: root + "/Daily", withIntermediateDirectories: true)
        try Library.write(Library.blank(titled: day), to: path)
    }
    return path
}

// MARK: Tools

struct Tool {
    var name: String
    var summary: String
    var kind: MCPLink.Kind
    var properties: [String: [String: Any]]
    var required: [String]
    /// What is about to be done, in words, for the person to approve.
    var about: ([String: Any]) -> String
    var run: ([String: Any]) throws -> String
}

func string(_ args: [String: Any], _ key: String) -> String? { args[key] as? String }
func need(_ args: [String: Any], _ key: String) throws -> String {
    guard let value = string(args, key), !value.isEmpty else { throw Refused(words: "“\(key)” is needed.") }
    return value
}

func property(_ type: String, _ text: String) -> [String: Any] { ["type": type, "description": text] }

let tools: [Tool] = [
    Tool(name: "list_notes", summary: "List notes with their paths, titles and last-changed days, optionally only those in one folder. Paths are below the notes folder.",
         kind: .read, properties: ["folder": property("string", "A folder such as \"Church/Meetings\". Leave out for every note.")], required: [],
         about: { "list the notes" + (string($0, "folder").map { " in “\($0)”" } ?? "") },
         run: { args in
             let folder = try folderPath(string(args, "folder"))
             let prefix = folder == root ? "" : String(folder.dropFirst(root.count + 1)) + "/"
             let found = allNotes().filter { $0.rel.hasPrefix(prefix) }
             let lines = found.prefix(500).map { "\($0.rel) | \($0.title)\($0.locked ? " | locked" : "") | \(Day.string($0.modified))" }
             return lines.joined(separator: "\n") + (found.count > 500 ? "\n… \(found.count - 500) more. Ask for a folder." : "")
                 + (found.isEmpty ? "No notes." : "")
         }),
    Tool(name: "read_note", summary: "Read one note: its title, and its words as markdown. A task line is \"- [ ]\" (open) or \"- [x]\" (done); a due date is a hidden comment `<!-- due: 2026-12-01 -->`. Sub-notes are listed as links at the end.",
         kind: .read, properties: ["path": property("string", "The note's path, from list_notes or search_notes.")], required: ["path"],
         about: { "read the note “\(string($0, "path") ?? "")”" },
         run: { args in
             let (_, note) = try openNote(try need(args, "path"))
             return "Title: \(note.title)\nPath: \(note.rel)\nChanged: \(Day.string(note.modified))\(note.starred ? "\nStarred" : "")\n\n\(note.body)"
         }),
    Tool(name: "search_notes", summary: "Find notes holding every word, titles first. Returns each match's path and the lines it matched.",
         kind: .read, properties: ["query": property("string", "Words to find, in any order."), "limit": property("integer", "How many notes at most (default 15).")], required: ["query"],
         about: { "search the notes for “\(string($0, "query") ?? "")”" },
         run: { args in
             let query = try need(args, "query")
             var index = SearchIndex()
             index.update(allNotes().map { note in
                 SearchNote(path: note.path, title: note.title, context: "", body: note.body,
                            date: Day.string(note.modified), isTemplate: note.rel.hasPrefix("Templates/"))
             })
             let found = index.search(query, limit: (args["limit"] as? Int) ?? 15)
             guard !found.hits.isEmpty else { return "No notes match." }
             return found.hits.map { hit in
                 "\(String(hit.path.dropFirst(root.count + 1))) | \(hit.title)\n" + hit.lines.map { "  \($0)" }.joined(separator: "\n")
             }.joined(separator: "\n") + (found.total > found.hits.count ? "\n… \(found.total) notes match in all." : "")
         }),
    Tool(name: "get_daily_note", summary: "Read the daily note for a day, if there is one.",
         kind: .read, properties: ["day": property("string", "2026-12-01. Today if left out.")], required: [],
         about: { "read the daily note for \(string($0, "day") ?? "today")" },
         run: { args in
             let d = try day(string(args, "day"))
             guard fm.fileExists(atPath: dailyPath(d)), let note = parse(dailyPath(d)) else { return "There is no daily note for \(d)." }
             return "Daily note \(d)\n\n\(note.body)"
         }),
    Tool(name: "list_tasks", summary: "Open tasks across all notes (not templates), soonest due first, each with where it is and its number, which complete_task needs.",
         kind: .read, properties: ["due": property("string", "\"overdue\", \"today\", \"tomorrow\", or a day like 2026-12-01 for tasks due by then. Leave out for all open tasks.")], required: [],
         about: { "list open tasks" + (string($0, "due").map { " due \($0)" } ?? "") },
         run: { args in
             let want = string(args, "due")
             let today = Day.today
             let limit: String? = switch want {
             case nil: nil
             case "overdue": Day.adding(-1, to: today)
             case "today": today
             case "tomorrow": Day.adding(1, to: today)
             default: want
             }
             var rows: [(String, String)] = []
             for note in allNotes() where !note.locked && !note.rel.hasPrefix("Templates/") {
                 for task in TaskLines.entries(note.body.components(separatedBy: "\n")) where !task.done && !task.inCompleted && !task.text.isEmpty {
                     if let limit, task.due == nil || task.due! > limit { continue }
                     rows.append((task.due ?? "9999", "\(note.rel)#\(task.index) | \(task.text)\(task.due.map { " | due \($0)" } ?? "") | in “\(note.title)”"))
                 }
             }
             return rows.isEmpty ? "No open tasks." : rows.sorted { $0.0 < $1.0 }.prefix(200).map(\.1).joined(separator: "\n")
         }),
    Tool(name: "create_note", summary: "Make a new note. With no folder it goes in Inbox, where the person files it later.",
         kind: .write, properties: ["title": property("string", "The note's title."), "body": property("string", "Its words, as markdown."), "folder": property("string", "A folder such as \"Church\". Inbox if left out.")], required: ["title"],
         about: { "make a note called “\(string($0, "title") ?? "")” in \(string($0, "folder") ?? "Inbox")" },
         run: { args in
             let title = try need(args, "title")
             let folder = try folderPath(string(args, "folder") ?? "Inbox")
             if folder == root + "/Templates" || folder.hasPrefix(root + "/Daily") { throw Refused(words: "Notes aren't made in Daily or Templates this way.") }
             try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
             let path = "\(folder)/\(Library.free(Library.fileName(title), in: folder)).md"
             let body = (string(args, "body") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
             try Library.write(Library.blank(titled: title) + body + (body.isEmpty ? "" : "\n"), to: path)
             return "Made “\(title)” at \(String(path.dropFirst(root.count + 1)))."
         }),
    Tool(name: "append_to_note", summary: "Add words to the end of a note, as a new paragraph above its Completed section.",
         kind: .write, properties: ["path": property("string", "The note's path."), "text": property("string", "Markdown to add.")], required: ["path", "text"],
         about: { "add words to “\(string($0, "path") ?? "")”" },
         run: { args in
             let (path, note) = try openNote(try need(args, "path"))
             var lines = try readLines(path)
             TaskLines.appendParagraph(try need(args, "text").components(separatedBy: "\n"), to: &lines)
             try Library.write(lines.joined(separator: "\n"), to: path)
             return "Added to “\(note.title)”."
         }),
    Tool(name: "replace_note_body", summary: "Replace all of a note's words. Read it first, and keep what should stay: nothing is kept for you.",
         kind: .write, properties: ["path": property("string", "The note's path."), "body": property("string", "The whole new body, as markdown.")], required: ["path", "body"],
         about: { "rewrite all of “\(string($0, "path") ?? "")”" },
         run: { args in
             let (path, note) = try openNote(try need(args, "path"))
             let lines = try readLines(path)
             let start = TaskLines.bodyStart(lines)
             let head = start > 0 ? lines[..<start].joined(separator: "\n") + "\n\n" : ""
             try Library.write(head + (string(args, "body") ?? "").trimmingCharacters(in: .newlines) + "\n", to: path)
             return "Rewrote “\(note.title)”."
         }),
    Tool(name: "add_task", summary: "Add a task. With a note it goes in that note; otherwise in the daily note of its due day (today if no day).",
         kind: .write, properties: ["text": property("string", "The task."), "due": property("string", "A due day, 2026-12-01."), "path": property("string", "A note to put it in.")], required: ["text"],
         about: { "add the task “\(string($0, "text") ?? "")”" + (string($0, "path").map { " to “\($0)”" } ?? "") },
         run: { args in
             let text = try need(args, "text")
             let due = try string(args, "due").map { try day($0) }
             let path = try string(args, "path").map { try openNote($0).path } ?? ensureDaily(due ?? Day.today)
             if parse(path)?.locked == true { throw Refused(words: "That day's note is private. It stays locked to Claude.") }
             var lines = try readLines(path)
             TaskLines.add(&lines, text: text, due: due)
             try Library.write(lines.joined(separator: "\n"), to: path)
             return "Added the task to \(String(path.dropFirst(root.count + 1)))."
         }),
    Tool(name: "complete_task", summary: "Check off an open task (or open a done one again). It moves under Completed. Use the note path and task number from list_tasks.",
         kind: .write, properties: ["path": property("string", "The note's path."), "index": property("integer", "The task's number in that note, from list_tasks."), "text": property("string", "The task's words, to be sure it is the right one.")], required: ["path", "index"],
         about: { "check off task \($0["index"] ?? "") in “\(string($0, "path") ?? "")”" },
         run: { args in
             let (path, note) = try openNote(try need(args, "path"))
             var lines = try readLines(path)
             let all = TaskLines.entries(lines)
             guard let index = args["index"] as? Int else { throw Refused(words: "“index” is needed.") }
             var chosen = index
             if let text = string(args, "text") {
                 guard let found = TaskLines.find(lines, index: index, text: text) else { throw Refused(words: "That task has changed. List the tasks again.") }
                 chosen = found
             }
             guard all.indices.contains(chosen) else { throw Refused(words: "No task \(chosen) in that note.") }
             TaskLines.toggle(&lines, index: chosen, stays: note.rel.hasPrefix("Templates/"))
             try Library.write(lines.joined(separator: "\n"), to: path)
             return "Done: \(all[chosen].text)"
         }),
    Tool(name: "move_note", summary: "Move a note, with its sub-notes, to another folder. Links to it are kept working.",
         kind: .destructive, properties: ["path": property("string", "The note's path."), "folder": property("string", "The folder to move it to.")], required: ["path", "folder"],
         about: { "move “\(string($0, "path") ?? "")” to “\(string($0, "folder") ?? "")”" },
         run: { args in
             let (path, note) = try openNote(try need(args, "path"))
             let folder = try folderPath(try need(args, "folder"))
             try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
             let record = try PageMover.move(path, title: note.title, to: .folder(folder), root: root)
             return "Moved to \(String(record.relocation.to.dropFirst(root.count + 1))).md."
         }),
    Tool(name: "delete_note", summary: "Delete a note and its sub-notes. They go to Recently Deleted in Emerson, where the person can restore them.",
         kind: .destructive, properties: ["path": property("string", "The note's path.")], required: ["path"],
         about: { "delete “\(string($0, "path") ?? "")”" },
         run: { args in
             let (path, note) = try openNote(try need(args, "path"))
             _ = try Library.delete(path, root: root)
             return "Deleted “\(note.title)”. It is in Recently Deleted."
         }),
]

// MARK: The protocol

func reply(_ id: Any?, result: Any? = nil, error: (Int, String)? = nil) {
    var message: [String: Any] = ["jsonrpc": "2.0"]
    if let id { message["id"] = id }
    if let error { message["error"] = ["code": error.0, "message": error.1] } else { message["result"] = result ?? [:] }
    guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
    FileHandle.standardOutput.write(data + Data([10]))
}

func call(_ params: [String: Any]) -> [String: Any] {
    func text(_ words: String, failed: Bool = false) -> [String: Any] {
        ["content": [["type": "text", "text": words]], "isError": failed]
    }
    guard let name = params["name"] as? String, let tool = tools.first(where: { $0.name == name }) else {
        return text("No such tool.", failed: true)
    }
    let args = params["arguments"] as? [String: Any] ?? [:]
    let answer = MCPLink.ask(.init(client: clientName, kind: tool.kind, summary: tool.about(args)))
    guard answer.allow else { return text(answer.why ?? "The person didn't allow that.", failed: true) }
    guard fm.fileExists(atPath: root) else { return text("The notes folder isn't there: \(root)", failed: true) }
    do { return text(try tool.run(args)) }
    catch let refused as Refused { return text(refused.words, failed: true) }
    catch { return text(error.localizedDescription, failed: true) }
}

while let line = readLine(strippingNewline: true) {
    guard !line.isEmpty, let data = line.data(using: .utf8),
          let message = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
    let id = message["id"]
    let params = message["params"] as? [String: Any] ?? [:]
    switch message["method"] as? String {
    case "initialize":
        if let info = params["clientInfo"] as? [String: Any], let name = info["name"] as? String { clientName = name }
        reply(id, result: [
            "protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
            "capabilities": ["tools": [String: Any]()],
            "serverInfo": ["name": "emerson", "version": "0.1"],
            "instructions": "Emerson holds the person's notes as markdown files in folders. Paths are below the notes folder. Each thing you do is approved by the person in the Emerson app first. Private (locked) notes can't be read.",
        ])
    case "ping":
        reply(id)
    case "tools/list":
        reply(id, result: ["tools": tools.map { tool -> [String: Any] in
            ["name": tool.name, "description": tool.summary,
             "inputSchema": ["type": "object", "properties": tool.properties, "required": tool.required]]
        }])
    case "tools/call":
        reply(id, result: call(params))
    default:
        // Notifications, such as "initialized", need no answer.
        if id != nil { reply(id, error: (-32601, "Not supported.")) }
    }
}
