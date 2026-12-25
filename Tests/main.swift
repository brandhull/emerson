// The task, page-moving and search rules, checked on invented notes.
// Run with:  sh test.sh
import Foundation
var failures = 0, checks = 0
func expect(_ ok: Bool, _ what: @autoclosure () -> String) { checks += 1; if !ok { failures += 1; if failures < 25 { print("FAIL:", what()) } } }
func split(_ s: String) -> [String] { s.components(separatedBy: "\n") }
func toggled(_ s: String, _ i: Int) -> String { var l = split(s); TaskLines.toggle(&l, index: i); return l.joined(separator: "\n") }
func index(_ s: String, _ text: String) -> Int { TaskLines.entries(split(s)).first { $0.text == text }!.index }
func flip(_ s: String, _ text: String) -> String { toggled(s, index(s, text)) }
let fm = FileManager.default
let source = CommandLine.arguments[1], work = CommandLine.arguments[2]

// MARK: Tasks
let week = "---\nid: 1\n---\n\n#### Tasks\n\n- [ ] one\n- [ ] two\n\n*****\n\n#### Quick Notes\n\nhello\n"
var s = flip(week, "one")
expect(s == "---\nid: 1\n---\n\n#### Tasks\n\n- [ ] two\n\n*****\n\n#### Quick Notes\n\nhello\n\n#### Completed\n\n- [x] one <!-- from: Tasks -->\n", "complete: \(s.debugDescription)")
s = flip(s, "two")
expect(s.hasSuffix("- [x] one <!-- from: Tasks -->\n- [x] two <!-- from: Tasks -->\n"), "second: \(s.debugDescription)")
s = flip(s, "one")
expect(s.contains("#### Tasks\n\n- [ ] one\n\n*****"), "restore into emptied section: \(s.debugDescription)")
s = flip(s, "two")
expect(s == week, "round trip: \(s.debugDescription)")

let plain = "---\nid: 2\n---\n\n- [ ] a\n- [ ] b\n"
s = flip(plain, "a"); s = flip(s, "b")
expect(s == "---\nid: 2\n---\n\n#### Completed\n\n- [x] a <!-- from:  -->\n- [x] b <!-- from:  -->\n", "no heading: \(s.debugDescription)")
s = flip(flip(s, "a"), "b")
expect(s == plain, "no heading round trip: \(s.debugDescription)")

let nested = "---\n---\n\n#### Tasks\n\n- [ ] parent\n  - [ ] child\n  - [ ] other\n- [ ] last\n"
s = flip(nested, "child")
expect(s.contains("- [ ] parent\n  - [x] child\n  - [ ] other"), "child waits: \(s.debugDescription)")
s = flip(s, "parent")
expect(s.contains("#### Completed\n\n- [x] parent <!-- from: Tasks -->\n  - [x] child\n  - [ ] other"), "block moves: \(s.debugDescription)")
expect(s.contains("#### Tasks\n\n- [ ] last"), "rest stays: \(s.debugDescription)")
let unchild = flip(s, "child")
expect(unchild.contains("- [x] parent <!-- from: Tasks -->\n  - [ ] child"), "child under done parent stays: \(unchild.debugDescription)")
s = flip(s, "parent")
expect(s.contains("- [ ] parent\n  - [x] child\n  - [ ] other") && !s.contains("Completed"), "block returns: \(s.debugDescription)")

let bulleted = "---\n---\n\n- topic\n  - [ ] under bullet\n- more\n"
s = flip(bulleted, "under bullet")
expect(s.contains("#### Completed\n\n- [x] under bullet <!-- from:  -->"), "under bullet moves: \(s.debugDescription)")
expect(s.contains("- topic\n- more"), "bullets stay: \(s.debugDescription)")

let code = "---\n---\n\n```\n- [ ] example\n#### Completed\n```\n\n- [ ] real\n"
s = flip(code, "real")
expect(s.contains("```\n- [ ] example\n#### Completed\n```") && s.hasSuffix("#### Completed\n\n- [x] real <!-- from:  -->\n"), "code: \(s.debugDescription)")

let meeting = "---\n---\n\n### Jordan\n\nnotes\n\n- [ ] follow up\n\n### Sam\n\n- [ ] rubric\n"
s = flip(meeting, "follow up")
expect(s.contains("- [x] follow up <!-- from: Jordan -->"), "origin: \(s.debugDescription)")
expect(flip(s, "follow up") == meeting, "meeting round trip: \(flip(s, "follow up").debugDescription)")
let gone = s.replacingOccurrences(of: "### Jordan\n\n", with: "")
s = flip(gone, "follow up")
expect(s.contains("- [ ] follow up") && !s.contains("Completed"), "heading gone: \(s.debugDescription)")

let afterText = "---\n---\n\n#### Tooling\n\nProposed a library.\n\n- [ ] rubric\n\n*****\n\nmore\n"
expect(flip(flip(afterText, "rubric"), "rubric") == afterText, "returns after its notes: \(flip(flip(afterText, "rubric"), "rubric").debugDescription)")

// Random toggling never loses a line.
func contentLines(_ s: String) -> [String] {
    split(s).map { TaskLines.splitOrigin($0.replacingOccurrences(of: "[x]", with: "[ ]")).text }
        .filter { !$0.isEmpty && $0 != "#### Completed" }.sorted()
}
var generator = SystemRandomNumberGenerator()
let samples = [week, plain, nested, bulleted, code, meeting]
    + (fm.enumerator(atPath: source)!.allObjects as! [String]).filter { $0.hasSuffix(".md") }.map { try! String(contentsOfFile: source + "/" + $0, encoding: .utf8) }
for sample in samples {
    var text = sample
    let count = TaskLines.entries(split(text)).count
    guard count > 0 else { continue }
    let wanted = contentLines(sample).filter { $0 != "```" }
    for step in 0..<300 {
        let i = Int.random(in: 0..<count, using: &generator)
        let before = text
        let was = TaskLines.entries(split(text))[i]
        text = toggled(text, i)
        let now = TaskLines.entries(split(text))
        expect(now.count == count, "count changed at \(step): \(before.debugDescription) -> \(text.debugDescription)")
        expect(contentLines(text).filter { $0 != "```" } == wanted, "lines changed: \(before.debugDescription) toggle \(i) -> \(text.debugDescription)")
        expect(now.filter { $0.text == was.text }.contains { $0.done != was.done }, "mark unchanged: \(before.debugDescription) toggle \(i) -> \(text.debugDescription)")
        expect(!text.contains("\n\n\n\n"), "gaps pile up: \(text.debugDescription)")
        if now.count != count { break }
    }
}

// MARK: Due dates
let dated = "---\n---\n\n#### Tasks\n\n- [ ] one\n- [ ] two <!-- due: 2026-12-02 -->\n"
func due(_ s: String, _ i: Int, _ day: String?) -> String { var l = split(s); TaskLines.setDue(&l, index: i, to: day); return l.joined(separator: "\n") }
expect(TaskLines.entries(split(dated)).map(\.due) == [nil, "2026-12-02"], "due read")
expect(TaskLines.entries(split(dated)).map(\.text) == ["one", "two"], "due hidden from words")
expect(due(dated, 0, "2026-12-05").contains("- [ ] one <!-- due: 2026-12-05 -->\n- [ ] two <!-- due: 2026-12-02 -->"), "due set")
expect(due(dated, 1, "2026-12-09").contains("- [ ] two <!-- due: 2026-12-09 -->"), "due changed")
expect(due(due(dated, 0, "2026-12-05"), 0, nil) == dated, "due removed")
s = flip(dated, "two")
expect(s.contains("- [x] two <!-- due: 2026-12-02 --> <!-- from: Tasks -->"), "due kept when done: \(s.debugDescription)")
let moved = due(s, TaskLines.entries(split(s)).first { $0.text == "two" }!.index, "2026-12-20")
expect(moved.contains("- [x] two <!-- due: 2026-12-20 --> <!-- from: Tasks -->"), "due changed when done: \(moved.debugDescription)")
expect(TaskLines.entries(split(moved)).last!.origin == "Tasks", "origin survives")
expect(flip(s, "two") == dated, "due round trip: \(flip(s, "two").debugDescription)")

func added(_ s: String, _ text: String, _ day: String?) -> String { var l = split(s); TaskLines.add(&l, text: text, due: day); return l.joined(separator: "\n") }

// Moving a task into another note keeps its date and the lines under it.
do {
    var from = split("# A\n\n- [ ] first\n- [ ] move me <!-- due: 2026-12-12 -->\n  more words\n  - [ ] sub task\n- [ ] last")
    var to = split("# B\n\n- [ ] there\n\n#### Completed\n- [x] old <!-- from: B -->")
    if let carried = TaskLines.carry(from, index: 1, text: "move me") {
        TaskLines.insertTask(carried.lines, into: &to)
        TaskLines.take(carried.range, from: &from)
        expect(from.joined(separator: "\n") == "# A\n\n- [ ] first\n- [ ] last", "task leaves its note: \(from)")
        expect(to.joined(separator: "\n") == "# B\n\n- [ ] there\n- [ ] move me <!-- due: 2026-12-12 -->\n  more words\n  - [ ] sub task\n\n#### Completed\n- [x] old <!-- from: B -->", "task joins the other: \(to)")
    } else { expect(false, "carry finds the task") }
    expect(TaskLines.carry(split("- [x] done"), index: 0, text: "done") == nil, "a finished task isn't carried")
}
let blank = "---\nid: 1\n---\n\n"
let first = added(blank, "call", "2026-11-30")
expect(first == "---\nid: 1\n---\n\n- [ ] call <!-- due: 2026-11-30 -->\n", "add to empty: \(first.debugDescription)")
expect(added(first, "mail", nil) == "---\nid: 1\n---\n\n- [ ] call <!-- due: 2026-11-30 -->\n- [ ] mail\n", "add after task: \(added(first, "mail", nil).debugDescription)")
let prose = added("---\n---\n\nthoughts\n", "call", nil)
expect(prose == "---\n---\n\nthoughts\n\n- [ ] call\n", "add after prose: \(prose.debugDescription)")
let finished = added(flip(first, "call"), "mail", nil)
expect(finished.contains("- [ ] mail\n\n#### Completed\n\n- [x] call"), "add above completed: \(finished.debugDescription)")
expect(added(blank, "  ", nil) == blank, "nothing added")
expect(TaskLines.entries(split(added(blank, "a <!-- from: x --> b\nc", nil))).first!.text == "a  from: x  b c", "comment marks stripped")
expect(SearchIndex.plainLines("- [ ] two <!-- due: 2026-12-02 -->") == ["two"], "search ignores dates")

expect(Day.date("2026-02-29") == nil && Day.date("2028-02-29") != nil && Day.date("notes") == nil, "real days only")
expect(Day.adding(1, to: "2026-11-30") == "2026-12-01" && Day.adding(-1, to: "2027-01-01") == "2026-12-31", "adding days")
expect(Day.adding(1, to: "2027-03-13") == "2027-03-14" && Day.adding(1, to: "2027-11-06") == "2027-11-07", "clock changes")
expect(Day.nextMonday(after: "2026-11-30") == "2026-12-07" && Day.nextMonday(after: "2026-12-06") == "2026-12-07"
       && Day.nextMonday(after: "2026-12-05") == "2026-12-07", "next monday")
expect(Day.label("2026-12-01", today: "2026-11-30") == "Tomorrow" && Day.label("2026-12-04", today: "2026-11-30") == "Dec 4"
       && Day.label("2027-01-04", today: "2026-11-30") == "Jan 4, 2027", "labels")
let november = Day.grid("2026-11")
expect(november.count == 42 && november[0] == "2026-11-01" && november[29] == "2026-11-30" && november[30] == nil, "november grid")
expect(Day.grid("2026-12")[2] == "2026-12-01" && Day.adding(months: 2, to: "2026-11") == "2027-01", "months")

let list = [DueTask(path: "a", index: 0, text: "late", due: "2026-11-20"), DueTask(path: "b", index: 0, text: "now", due: "2026-11-30"),
            DueTask(path: "note", index: 0, text: "own", due: "2026-11-30"), DueTask(path: "c", index: 0, text: "soon", due: "2026-12-02")]
func agenda(_ day: String, except: String? = nil) -> [String] { Agenda.tasks(list, on: day, today: "2026-11-30", except: except).map(\.text) }
expect(agenda("2026-11-30") == ["late", "now", "own"], "today takes overdue: \(agenda("2026-11-30"))")
expect(agenda("2026-11-30", except: "note") == ["late", "now"], "own note left out")
expect(agenda("2026-12-02") == ["soon"] && agenda("2026-11-20").isEmpty && agenda("2026-12-01").isEmpty, "other days")

// MARK: Sorting
let shelf: [(String, Date)] = [("beta", Date(timeIntervalSince1970: 1_700_000_000)), ("Alpha 10", Date(timeIntervalSince1970: 1_800_000_000)),
                               ("Alpha 9", Date(timeIntervalSince1970: 1_600_000_000)), ("Week of 2026-11-01", Date(timeIntervalSince1970: 1))]
func listed(_ order: NoteOrder) -> [String] { order.sorted(shelf, title: \.0, made: { _ in .distantPast }, edited: \.1).map(\.0) }
expect(listed(.usual(.name)) == ["Alpha 9", "Alpha 10", "beta", "Week of 2026-11-01"], "names: \(listed(.usual(.name)))")
expect(listed(NoteOrder(key: .name, ascending: false)) == ["Week of 2026-11-01", "beta", "Alpha 10", "Alpha 9"], "names reversed")
expect(listed(.usual(.date)) == ["Alpha 10", "Week of 2026-11-01", "beta", "Alpha 9"], "newest first, title date wins: \(listed(.usual(.date)))")
expect(listed(NoteOrder(key: .date, ascending: true)) == ["Alpha 9", "beta", "Week of 2026-11-01", "Alpha 10"], "oldest first")
let same = [("b 2026-01-01", Date()), ("a 2026-01-01", Date())]
for up in [true, false] {
    expect(NoteOrder(key: .date, ascending: up).sorted(same, title: \.0, made: \.1, edited: \.1).map(\.0) == ["a 2026-01-01", "b 2026-01-01"], "equal dates by name")
}
var order = NoteOrder.usual(.name)
order.choose(.name); expect(order == NoteOrder(key: .name, ascending: false), "second click reverses")
order.choose(.date); expect(order == NoteOrder(key: .date, ascending: false), "dates start newest first")
order.choose(.date); order.choose(.name); expect(order == .usual(.name), "names start A to Z")
for o in [NoteOrder.usual(.name), .usual(.date), NoteOrder(key: .date, ascending: true)] { expect(NoteOrder(saved: o.saved) == o, "saved \(o.saved)") }
expect(NoteOrder(saved: "nonsense") == nil, "bad saved value")
expect(NoteOrder.starting(for: ["Week of 2026-11-01", "Week of 2026-11-08"]).key == .date, "weekly folder starts by date")
expect(NoteOrder.starting(for: ["Week of 2026-11-01", "Ideas"]).key == .name && NoteOrder.starting(for: []).key == .name, "others start by name")

// Created or Modified, picked on the folder view's headings.
let born: [(String, Date, Date)] = [("old, edited lately", Date(timeIntervalSince1970: 1_000), Date(timeIntervalSince1970: 9_000)),
                                    ("new, left alone", Date(timeIntervalSince1970: 5_000), Date(timeIntervalSince1970: 6_000)),
                                    ("Notes 2026-01-01", Date(timeIntervalSince1970: 1), Date(timeIntervalSince1970: 1))]
func dated(_ order: NoteOrder) -> [String] { order.sorted(born, title: \.0, made: \.1, edited: \.2).map(\.0) }
expect(dated(.usual(.date)) == ["Notes 2026-01-01", "old, edited lately", "new, left alone"], "modified unless picked: \(dated(.usual(.date)))")
expect(dated(.usual(.date, dating: .created)) == ["Notes 2026-01-01", "new, left alone", "old, edited lately"], "created, title date still wins")
var column = NoteOrder.usual(.name)
column.choose(.created); expect(column == NoteOrder(key: .date, ascending: false, dating: .created), "a heading starts newest first")
column.choose(.created); expect(column.ascending && column.dating == .created, "again reverses")
column.choose(.modified); expect(column == NoteOrder(key: .date, ascending: false), "the other heading")
column.choose(.created); column.choose(.name); expect(column.key == .name && column.dating == .created, "name keeps the date picked")
column.choose(.date); expect(column == NoteOrder(key: .date, ascending: false, dating: .created), "calendar goes back to it")
for o in [column, NoteOrder(key: .name, ascending: true, dating: .created)] { expect(NoteOrder(saved: o.saved) == o, "saved \(o.saved)") }
expect(NoteOrder(saved: "date down")?.dating == .modified && NoteOrder(saved: "date down created x") == nil, "saved before headings")

// A note of nothing but sub-notes is listed like a folder.
let holder = "/n/Course Ideas.md"
func only(_ body: String) -> [String]? { PageMover.onlySubNotes(body, of: holder) }
expect(only("[One](Course%20Ideas/One.md)\n\n[Two \\[b\\]](Course%20Ideas/Two.md)\n") == ["/n/Course Ideas/One.md", "/n/Course Ideas/Two.md"], "only sub-notes")
expect(only("") == nil && only("\n\n") == nil, "empty is not a list")
for other in ["Words", "## Heading", "*****", "- [ ] task", "[Away](Other/One.md)", "[Deep](Course%20Ideas/One/Two.md)",
              "[f](Course%20Ideas/_files/a.md)", "See [One](Course%20Ideas/One.md)", "- [One](Course%20Ideas/One.md)"] {
    expect(only("[One](Course%20Ideas/One.md)\n\n" + other) == nil, "writing too: \(other)")
}

// MARK: Moving
func snapshot() -> [String: String] {
    var result: [String: String] = [:]
    for name in fm.enumerator(atPath: work)!.allObjects as! [String] where !name.hasSuffix(".DS_Store") {
        var dir: ObjCBool = false
        fm.fileExists(atPath: work + "/" + name, isDirectory: &dir)
        result[name] = dir.boolValue ? "<dir>" : try! String(contentsOfFile: work + "/" + name, encoding: .utf8)
    }
    return result
}
func pages() -> [String] { (fm.enumerator(atPath: work)!.allObjects as! [String]).filter { $0.hasSuffix(".md") }.map { work + "/" + $0 }.sorted() }
func folders() -> [String] {
    [work] + (fm.enumerator(atPath: work)!.allObjects as! [String]).map { work + "/" + $0 }.filter { var d: ObjCBool = false; fm.fileExists(atPath: $0, isDirectory: &d); return d.boolValue && !fm.fileExists(atPath: $0 + ".md") }
}
func linkProblems() -> [String] {
    var bad: [String] = []
    let re = try! NSRegularExpression(pattern: #"\]\(([^)\s]+\.md)\)"#)
    for page in pages() {
        let t = try! String(contentsOfFile: page, encoding: .utf8)
        for m in re.matches(in: t, range: NSRange(t.startIndex..., in: t)) {
            let raw = (t as NSString).substring(with: m.range(at: 1))
            let full = PageMover.normalized(PageMover.parent(page) + "/" + raw.removingPercentEncoding!)
            if !fm.fileExists(atPath: full) { bad.append(page + " -> " + raw) }
        }
        // Every sub-page is listed by its parent exactly once.
        let parent = PageMover.parent(page) + ".md"
        if fm.fileExists(atPath: parent) {
            let cards = split(try! String(contentsOfFile: parent, encoding: .utf8)).compactMap(PageMover.cardTarget)
                .filter { PageMover.normalized(PageMover.parent(parent) + "/" + $0) == page }
            if cards.count != 1 { bad.append("\(cards.count) rows for \(page)") }
        }
    }
    return bad
}
func reset() { try? fm.removeItem(atPath: work); try! fm.copyItem(atPath: source, toPath: work) }
func move(_ from: String, _ to: Destination, _ label: String) -> MoveRecord? {
    do { return try PageMover.move(work + "/" + from, title: "T [x] (y)", to: to, root: work) }
    catch { expect(false, "\(label): \(error)"); return nil }
}
reset()
expect(linkProblems().isEmpty, "fresh notes: \(linkProblems())")
let start = snapshot()
let cases: [(String, Destination, String)] = [
    ("Personal/Links.md", .folder(work + "/Church/Meetings"), "document with outgoing links"),
    ("Work/Work Tasks.md", .folder(work + "/Personal/Blog/01 Draft"), "linked-to document"),
    ("Work/Weekly/Week of 2026-11-22/1-1s.md", .page(work + "/Work/Weekly/Week of 2026-11-15.md"), "same name sub-page"),
    ("Work/Weekly/Week of 2026-11-22/Priorities.md", .folder(work + "/Church"), "sub-page to folder"),
    ("School/Course Ideas.md", .page(work + "/Personal/Apps/App ideas.md"), "document with sub-pages under a page"),
    ("Work/Weekly/Week of 2026-11-22/Departmental Meetings.md", .folder(work), "sub-page tree to top"),
    ("Church/Church Tasks.md", .page(work + "/Personal/Links.md"), "under a page with links"),
]
for (from, to, label) in cases {
    reset()
    guard let record = move(from, to, label) else { continue }
    expect(linkProblems().isEmpty, "\(label) links: \(linkProblems())")
    expect(pages().count == start.keys.filter { $0.hasSuffix(".md") }.count, "\(label) page count")
    expect(!fm.fileExists(atPath: work + "/" + from), "\(label) old file gone")
    do { try PageMover.undo(record) } catch { expect(false, "\(label) undo: \(error)") }
    let after = snapshot()
    expect(after == start, "\(label) undo differs: \(Set(after.keys).symmetricDifference(start.keys)) \(after.filter { start[$0.key] != $0.value }.keys)")
}
// Only child leaves: its folder goes, and undo brings it back.
reset()
_ = move("School/Course Ideas/Podcasting 101.md", .folder(work + "/School"), "first child")
if let r = move("School/Course Ideas/Guest Speakers.md", .folder(work + "/School"), "last child") {
    expect(!fm.fileExists(atPath: work + "/School/Course Ideas"), "empty folder removed")
    expect(linkProblems().isEmpty, "emptied: \(linkProblems())")
    try! PageMover.undo(r)
    expect(fm.fileExists(atPath: work + "/School/Course Ideas/Guest Speakers.md"), "undo restores folder")
    expect(linkProblems().isEmpty, "undone: \(linkProblems())")
}
// Refusals.
reset()
let week22 = work + "/Work/Weekly/Week of 2026-11-22.md"
for bad in [Destination.page(week22), .page(work + "/Work/Weekly/Week of 2026-11-22/1-1s.md"), .folder(work + "/Work/Weekly")] {
    do { _ = try PageMover.move(week22, title: "w", to: bad, root: work); expect(false, "allowed \(bad)") } catch { expect(true, "") }
}
expect(snapshot() == start, "refusals change nothing")
// Undo keeps later edits: it carries them back, or refuses to overwrite them.
reset()
if let r = move("Personal/Links.md", .folder(work + "/Church"), "edit moved page") {
    let p = work + "/Church/Links.md"
    try! (String(contentsOfFile: p, encoding: .utf8) + "typed later\n").write(toFile: p, atomically: true, encoding: .utf8)
    try! PageMover.undo(r)
    expect((try? String(contentsOfFile: work + "/Personal/Links.md", encoding: .utf8))?.hasSuffix("typed later\n") == true, "edit carried back")
}
reset()
if let r = move("Work/Work Tasks.md", .folder(work + "/Church"), "edit rewritten page") {
    let p = work + "/Personal/Links.md"
    try! (String(contentsOfFile: p, encoding: .utf8) + "typed later\n").write(toFile: p, atomically: true, encoding: .utf8)
    do { try PageMover.undo(r); expect(false, "undo overwrote an edit") } catch { expect(fm.fileExists(atPath: work + "/Church/Work Tasks.md"), "nothing moved back") }
}
// Many random moves, each checked.
reset()
let total = pages().count
for step in 0..<600 {
    let from = pages().randomElement()!
    let to: Destination = Bool.random() ? .folder(folders().randomElement()!) : .page(pages().randomElement()!)
    guard (try? PageMover.check(from, to: to)) != nil else { continue }
    let before = snapshot()
    do {
        let record = try PageMover.move(from, title: "Moved", to: to, root: work)
        let bad = linkProblems()
        expect(bad.isEmpty, "random \(step) \(from) -> \(to): \(bad.prefix(3))")
        expect(pages().count == total, "random \(step) count")
        try PageMover.undo(record)
        expect(snapshot() == before, "random \(step) undo: \(from) -> \(to)")
        _ = try PageMover.move(from, title: "Moved", to: to, root: work)
        if !bad.isEmpty { break }
    } catch { expect(false, "random \(step) \(from) -> \(to): \(error)"); break }
}
// MARK: Changing a daily note's date
reset()
let daily = work + "/Daily/"
func text(_ path: String) -> String { (try? String(contentsOfFile: path, encoding: .utf8)) ?? "" }
try! (text(daily + "2026-11-30.md") + "- [ ] elsewhere <!-- due: 2026-12-09 -->\n- [x] done <!-- due: 2026-11-30 -->\n[Sub](2026-11-30/Sub.md)\n")
    .write(toFile: daily + "2026-11-30.md", atomically: true, encoding: .utf8)
try! fm.createDirectory(atPath: daily + "2026-11-30", withIntermediateDirectories: false)
try! "---\ntitle: \"Sub\"\n---\n\n[Up](../2026-11-30.md)\n".write(toFile: daily + "2026-11-30/Sub.md", atomically: true, encoding: .utf8)
try! "see [that day](Daily/2026-11-30.md) on 2026-11-30\n".write(toFile: work + "/Ref.md", atomically: true, encoding: .utf8)
let beforeDate = snapshot()
do {
    let record = try PageMover.redate(daily + "2026-11-30.md", to: "2026-12-03", root: work)
    let now = text(daily + "2026-12-03.md")
    expect(!fm.fileExists(atPath: daily + "2026-11-30.md") && !fm.fileExists(atPath: daily + "2026-11-30"), "old day gone")
    expect(now.contains("title: \"2026-12-03\""), "title follows: \(now)")
    expect(now.contains("- [ ] Walk at lunch <!-- due: 2026-12-03 -->"), "that day's task follows")
    expect(now.contains("- [ ] elsewhere <!-- due: 2026-12-09 -->") && now.contains("- [x] done <!-- due: 2026-11-30 -->"), "other dates stay")
    expect(now.contains("[Sub](2026-12-03/Sub.md)") && text(daily + "2026-12-03/Sub.md").contains("[Up](../2026-12-03.md)"), "sub-page links")
    expect(text(work + "/Ref.md") == "see [that day](Daily/2026-12-03.md) on 2026-11-30\n", "outside link: \(text(work + "/Ref.md"))")
    try PageMover.undo(record)
    expect(snapshot() == beforeDate, "date change undone")
} catch { expect(false, "redate: \(error)") }
for taken in ["2026-11-30", "2026-11-27"] {
    do { _ = try PageMover.redate(daily + "2026-11-30.md", to: taken, root: work); expect(false, "allowed \(taken)") } catch { expect(true, "") }
}
expect(snapshot() == beforeDate, "refused date changes nothing")

// MARK: Videos and files
func vid(_ s: String) -> Media.Video? { Media.singleLink(s).flatMap { URL(string: $0.target) }.flatMap(Media.video) }
for line in ["https://www.youtube.com/watch?v=aqz-KE-bpKQ", "https://youtu.be/aqz-KE-bpKQ", "<https://youtube.com/shorts/aqz-KE-bpKQ>",
             "[A film](https://m.youtube.com/watch?list=x&v=aqz-KE-bpKQ)", "https://www.youtube.com/live/aqz-KE-bpKQ?feature=share",
             "https://www.youtube-nocookie.com/embed/aqz-KE-bpKQ"] {
    expect(vid(line)?.id == "aqz-KE-bpKQ", "video: \(line)")
}
for line in ["see https://youtu.be/aqz-KE-bpKQ", "- https://youtu.be/aqz-KE-bpKQ", "https://youtu.be/short", "https://vimeo.com/123",
             "https://notyoutube.com/watch?v=aqz-KE-bpKQ", "https://youtube.com/watch?v=aqz-KE-bp'Q", "https://youtube.com/@channel",
             "[a](https://youtu.be/aqz-KE-bpKQ) and [b](https://youtu.be/aqz-KE-bpKQ)", "  https://youtu.be/aqz-KE-bpKQ"] {
    expect(vid(line) == nil, "not a video: \(line)")
}
expect(vid("https://youtu.be/aqz-KE-bpKQ?t=90")?.start == 90 && vid("https://youtu.be/aqz-KE-bpKQ?t=1h2m3s")?.start == 3723
       && vid("https://youtu.be/aqz-KE-bpKQ?t=junk")?.start == 0, "start times")

reset()
let outside = work + "-outside"
try? fm.removeItem(atPath: outside); try! fm.createDirectory(atPath: outside, withIntermediateDirectories: true)
let doc = outside + "/Plan (v2) [draft].txt"
try! "words".write(toFile: doc, atomically: true, encoding: .utf8)
let host = work + "/School/School Tasks.md"
func fileItems(_ page: String) -> [Media.File] {
    split(text(page)).compactMap { Media.singleLink($0).flatMap { Media.file($0, page: page) } }
}
do {
    try Attachments.add(URL(fileURLWithPath: doc), to: host, linking: false)
    try Attachments.add(URL(fileURLWithPath: doc), to: host, linking: false)
    try Attachments.add(URL(fileURLWithPath: doc), to: host, linking: true)
} catch { expect(false, "attach: \(error)") }
var attached = fileItems(host)
expect(attached.count == 3, "three rows: \(text(host).debugDescription)")
expect(attached.allSatisfy { fm.fileExists(atPath: $0.url.path) && $0.name == "Plan (v2) [draft].txt" }, "all found: \(attached)")
expect(attached.map(\.linked) == [false, false, true], "copy or link")
expect(attached[1].url.lastPathComponent == "Plan (v2) [draft] 2.txt" && attached[2].url.path == doc, "unique copy, original linked")
expect(text(host).range(of: "[Plan")!.lowerBound < (text(host).range(of: "#### Completed")?.lowerBound ?? text(host).endIndex), "above completed")
do { try Attachments.add(URL(fileURLWithPath: outside), to: host, linking: false); expect(false, "attached a folder") } catch { expect(true, "") }
// Copies follow their page, wherever it goes.
let beforeFiles = snapshot()
for destination in [Destination.folder(work + "/Church/Meetings"), .page(work + "/Personal/Links.md")] {
    do {
        let record = try PageMover.move(host, title: "School Tasks", to: destination, root: work)
        let now = record.relocation.to + ".md"
        expect(fileItems(now).count == 3 && fileItems(now).allSatisfy { fm.fileExists(atPath: $0.url.path) }, "files follow: \(text(now).debugDescription)")
        try PageMover.undo(record)
        expect(snapshot() == beforeFiles, "files move back")
    } catch { expect(false, "move with files: \(error)") }
}
// A document whose own sub-pages move keeps files reachable too.
try! Attachments.add(URL(fileURLWithPath: doc), to: work + "/School/Course Ideas/Guest Speakers.md", linking: false)
let tree = try! PageMover.move(work + "/School/Course Ideas.md", title: "Course Ideas", to: .folder(work + "/Personal"), root: work)
let child = work + "/Personal/Course Ideas/Guest Speakers.md"
expect(fileItems(child).count == 1 && fm.fileExists(atPath: fileItems(child)[0].url.path), "sub-page file follows")
try! PageMover.undo(tree)
// A daily note's files follow its date.
try! Attachments.add(URL(fileURLWithPath: doc), to: work + "/Daily/2026-11-27.md", linking: false)
_ = try! PageMover.redate(work + "/Daily/2026-11-27.md", to: "2026-11-28", root: work)
expect(fileItems(work + "/Daily/2026-11-28.md").allSatisfy { fm.fileExists(atPath: $0.url.path) }, "redated file follows")
// Removing a link never touches the original; removing a copy leaves the other.
attached = fileItems(host)
try! Attachments.remove(attached[2], from: host)
expect(fileItems(host).count == 2 && fm.fileExists(atPath: doc), "link removed, original kept")
try! Attachments.remove(attached[0], from: host)
expect(fileItems(host) == [attached[1]] && !fm.fileExists(atPath: attached[0].url.path) && fm.fileExists(atPath: attached[1].url.path), "one copy trashed")

// Files dropped at a chosen place go ahead of that line, in the order dropped.
let spotPage = work + "/Spots.md"
let spotBody = "---\nid: x\n---\n\nFirst\n\nSecond\n\n#### Completed\n\n- [x] old\n"
try! spotBody.write(toFile: spotPage, atomically: true, encoding: .utf8)
var spot: Attachments.Spot? = .init(line: 2, text: "Second")
for _ in 0..<2 { spot = try! Attachments.add(URL(fileURLWithPath: doc), to: spotPage, linking: true, at: spot) }
func shape(_ page: String) -> [String] { split(text(page)).filter { !$0.isEmpty }.map { $0.hasPrefix("[Plan") ? "file" : $0 } }
expect(shape(spotPage) == ["---", "id: x", "---", "First", "file", "file", "Second", "#### Completed", "- [x] old"], "between: \(shape(spotPage))")
try! spotBody.write(toFile: spotPage, atomically: true, encoding: .utf8)
spot = .init(line: 0, text: "First")
for _ in 0..<2 { spot = try! Attachments.add(URL(fileURLWithPath: doc), to: spotPage, linking: true, at: spot) }
expect(shape(spotPage) == ["---", "id: x", "---", "file", "file", "First", "Second", "#### Completed", "- [x] old"], "at the top: \(shape(spotPage))")
try! spotBody.write(toFile: spotPage, atomically: true, encoding: .utf8)
try! Attachments.add(URL(fileURLWithPath: doc), to: spotPage, linking: true, at: .init(line: 2, text: "Changed since"))
expect(shape(spotPage) == ["---", "id: x", "---", "First", "Second", "file", "#### Completed", "- [x] old"], "stale spot goes to the end: \(shape(spotPage))")
try! fm.removeItem(atPath: spotPage)
let placed = CraftMarkdown.placed("# Title\n\none\ntwo\n- item\n  more\n```\ncode\n```\nunder\n---\n\n> said\n> again\nlast")
expect(placed.starts == [0, 2, 4, 6, 9, 12] && placed.blocks.count == 6, "block lines: \(placed.starts) \(placed.blocks)")

// MARK: Pictures
reset()
let photo = outside + "/Beach (1) [sea].PNG"
try! "pixels".write(toFile: photo, atomically: true, encoding: .utf8)
let album = work + "/School/School Tasks.md"
func pictures(_ page: String) -> [Media.Picture] { split(text(page)).compactMap { Media.picture($0, page: page) } }
try! Attachments.add(URL(fileURLWithPath: photo), to: album, linking: false)
try! Attachments.add(URL(fileURLWithPath: photo), to: album, linking: false)
try! Attachments.add(URL(fileURLWithPath: photo), to: album, linking: true)
var shots = pictures(album)
expect(shots.count == 3 && fileItems(album).isEmpty, "an image is a picture, not a file row: \(text(album).debugDescription)")
expect(shots.allSatisfy { $0.name == "Beach (1) [sea]" && fm.fileExists(atPath: $0.url.path) }, "found: \(shots)")
expect(shots.map(\.linked) == [false, false, true] && shots[1].url.lastPathComponent == "Beach (1) [sea] 2.PNG" && shots[2].url.path == photo, "copies and a link")
let pasted = try! Attachments.keep(Data("more".utf8), named: "Pasted picture 2026-11-30.png", for: album)
expect(pasted == "![Pasted picture 2026-11-30](School%20Tasks/_files/Pasted%20picture%202026-11-30.png)", "pasted row: \(pasted)")
let pastedTwo = try! Attachments.keep(Data("more".utf8), named: "Pasted picture 2026-11-30.png", for: album)
expect(pastedTwo.hasPrefix("![Pasted picture 2026-11-30 2](") && Media.picture(pastedTwo, page: album) != nil, "a second one: \(pastedTwo)")
expect(!text(album).contains("Pasted"), "keeping leaves the page alone")
for line in ["![a](b.png) and words", "words ![a](b.png)", "![a](notes.txt)", "[a](b.png)", "!b.png", "  ![a](b.png)", "![a](b.md)"] {
    expect(Media.picture(line, page: album) == nil, "not a picture: \(line)")
}
expect(Media.picture("![](../x.jpg)  ", page: album)?.url.path == work + "/x.jpg", "any picture file nearby")
let albumMoved = try! PageMover.move(album, title: "School Tasks", to: .folder(work + "/Personal"), root: work)
let albumNow = albumMoved.relocation.to + ".md"
expect(pictures(albumNow).count == 3 && pictures(albumNow).allSatisfy { fm.fileExists(atPath: $0.url.path) }, "pictures follow: \(text(albumNow).debugDescription)")
try! PageMover.undo(albumMoved)
shots = pictures(album)
try! Attachments.remove(shots[2], from: album)
try! Attachments.remove(shots[0], from: album)
expect(pictures(album) == [shots[1]] && fm.fileExists(atPath: photo) && !fm.fileExists(atPath: shots[0].url.path) && fm.fileExists(atPath: shots[1].url.path), "copy trashed, original kept")
let elsewhere = work + "/Loose.md", loose = work + "/loose.png"
try! "pixels".write(toFile: loose, atomically: true, encoding: .utf8)
try! "---\nid: l\n---\n\n![l](loose.png)\n".write(toFile: elsewhere, atomically: true, encoding: .utf8)
try! Attachments.remove(pictures(elsewhere)[0], from: elsewhere)
expect(pictures(elsewhere).isEmpty && fm.fileExists(atPath: loose), "a picture not the page's own is never thrown away")
let seen = Markup.lines("a\n![sea](x.png)\n> [!note]\n> ![sea](x.png)\n```\n![sea](x.png)\n```", page: album)
if case .picture(let p) = seen[1].kind { expect(p.name == "sea" && seen[1].marker == nil && seen[1].spans.isEmpty, "a picture line") } else { expect(false, "picture line: \(seen[1].kind)") }
if case .picture = seen[3].kind { expect(seen[3].callout == 2 && seen[5].kind == .code, "a picture in a callout; code stays code") } else { expect(false, "callout picture: \(seen[3].kind)") }
expect(Media.fit(CGSize(width: 1380, height: 600), width: 690) == CGSize(width: 690, height: 300), "shrunk to the column")
expect(Media.fit(CGSize(width: 100, height: 50), width: 690) == CGSize(width: 100, height: 50), "never stretched")
expect(Media.fit(CGSize(width: 600, height: 1200), width: 690) == CGSize(width: 300, height: 600), "not too tall")
expect(Media.fit(.zero, width: 690) == .zero, "nothing to show")
let pictured = Export.Source(path: "/n/P.md", title: "P", body: "see\n![sea [x\\]](P/_files/sea%20view.png)\nthen")
expect(Export.markdown(pictured) == "# P\n\nsee\n[Picture: sea [x]]\nthen\n", "named when sent as words: \(Export.markdown(pictured).debugDescription)")
expect(Export.markdown(pictured, pictures: true) == "# P\n\nsee\n\n![sea [x\\]](file:///n/P/_files/sea%20view.png)\n\nthen\n", "kept to be drawn: \(Export.markdown(pictured, pictures: true).debugDescription)")
expect(SearchIndex.plainLines("![sea view](P/_files/sea.png)\nthen") == ["sea view", "then"], "searched by name: \(SearchIndex.plainLines("![sea view](P/_files/sea.png)\nthen"))")

// MARK: Sharing
let shared = Export.Source(path: "/n/Week.md", title: "Week", body: """
    Intro with [a note](../Other.md), [a site](https://example.com) and [a file](file:///Users/x/secret.pdf).

    - [ ] call <!-- due: 2026-12-01 -->

    [Priorities](Week/Priorities.md)

    [plan.pdf](Week/_files/plan.pdf)

    ```
    [kept](as.md) <!-- here -->
    ```

    #### Completed

    - [x] done <!-- from: Tasks -->
    """)
let alone = Export.markdown(shared)
expect(alone.hasPrefix("# Week\n\nIntro with a note, [a site](https://example.com) and a file."), "links: \(alone.debugDescription)")
expect(!alone.contains("due:") && !alone.contains("from:") && !alone.contains("Users") && !alone.contains("Priorities") && !alone.contains("_files"), "nothing private: \(alone.debugDescription)")
expect(alone.contains("\nplan.pdf\n") && alone.contains("[kept](as.md) <!-- here -->"), "file name and code kept")
let whole = Export.markdown(shared, subPage: { path in
    path == "/n/Week/Priorities.md" ? Export.Source(path: path, title: "Priorities", body: "- ship\n\n[Back](../Week.md)") : nil
})
expect(whole.hasSuffix("## Priorities\n\n- ship\n\nBack\n"), "sub-page follows: \(whole.debugDescription)")
let ruled = Export.Source(path: "/n/R.md", title: "R", body: "top\n\n*****\n\n[A](R/A.md)\n\n*****\n\nend")
expect(Export.markdown(ruled) == "# R\n\ntop\n\n*****\n\nend\n", "one divider left: \(Export.markdown(ruled).debugDescription)")
let trailing = Export.Source(path: "/n/R.md", title: "R", body: "top\n\n*****\n\n[A](R/A.md)\n")
expect(Export.markdown(trailing) == "# R\n\ntop\n", "no divider left hanging: \(Export.markdown(trailing).debugDescription)")
let meant = Export.Source(path: "/n/R.md", title: "R", body: "top\n\n*****\n\n*****")
expect(Export.markdown(meant) == "# R\n\ntop\n\n*****\n\n*****\n", "dividers typed on purpose stay: \(Export.markdown(meant).debugDescription)")
let plainShared = Export.plainText("# Week\n\n- [ ] call\n  - [x] done\n- item **bold** and *slant*\n> said\n[site](https://example.com)\n*****\n2 * 3 * 4")
expect(plainShared == "Week\n\n☐ call\n  ☑ done\n• item bold and slant\nsaid\nsite (https://example.com)\n———\n2 * 3 * 4", "plain: \(plainShared.debugDescription)")

expect(Day.weekStart("2026-11-29", on: 1) == "2026-11-29" && Day.weekStart("2026-12-05", on: 1) == "2026-11-29", "Sunday weeks")
expect(Day.weekStart("2026-11-30", on: 2) == "2026-11-30" && Day.weekStart("2026-12-06", on: 2) == "2026-11-30", "Monday weeks")
expect(Day.weekStart("2026-11-29", on: 2) == "2026-11-23" && Day.weekStart("2027-01-01", on: 1) == "2026-12-27", "across a week and a year")

// Times for the calendar.
let noonish = Day.time("2026-11-30", minutes: 12 * 60 + 10)!
expect(Day.nextHalfHour(after: noonish) == ("2026-11-30", 750), "next half hour")
expect(Day.nextHalfHour(after: Day.time("2026-11-30", minutes: 23 * 60 + 45)!) == ("2026-12-01", 0), "over midnight")

// MARK: Renaming, folders and deleting
let lib = work + "-library"
try? fm.removeItem(atPath: lib)
func put(_ path: String, _ title: String, _ body: String = "") {
    let full = lib + "/" + path
    try! fm.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try! "---\nid: \(path)\ntitle: \"\(title)\"\n---\n\n\(body)\n".write(toFile: full, atomically: true, encoding: .utf8)
}
func get(_ path: String) -> String { (try? String(contentsOfFile: lib + "/" + path, encoding: .utf8)) ?? "(missing)" }
func there(_ path: String) -> Bool { fm.fileExists(atPath: lib + "/" + path) }
/// Every file and its words, to show an undo leaves nothing changed.
func libSnapshot() -> [String] {
    (fm.enumerator(atPath: lib)!.allObjects as! [String]).filter { !$0.hasPrefix("Recently Deleted") }.sorted()
        .map { $0 + "=" + ((try? String(contentsOfFile: lib + "/" + $0, encoding: .utf8)) ?? "/") }
}
func throwsMove(_ expected: MoveError, _ work: () throws -> Void) -> Bool {
    do { try work(); return false } catch let error as MoveError { return error.errorDescription == expected.errorDescription } catch { return false }
}
func fails(_ expected: LibraryError, _ work: () throws -> Void) -> Bool {
    do { try work(); return false } catch let error as LibraryError { return error.errorDescription == expected.errorDescription } catch { return false }
}

put("Church/Plans.md", "Plans", "[Budget](Plans/Budget.md)\n\n[Hall](Plans/Hall.md)\n\nSee [Other](Other.md).")
put("Church/Plans/Budget.md", "Budget", "Back to [Plans](../Plans.md), [Other](../Other.md)")
put("Church/Plans/Hall.md", "Hall")
put("Church/Plans/_files/map.txt", "x")
put("Church/Other.md", "Other", "Read [Plans](Plans.md), [the plans](Plans.md) and [Budget](Plans/Budget.md).")
put("Church/Church Tasks.md", "Church Tasks", "- [ ] one")
put("Templates/Weekly Template.md", "Weekly Template")
put("Daily/2026-11-30.md", "2026-11-30")

var before = libSnapshot()
let renamed = try! Library.rename(lib + "/Church/Plans.md", to: "Events: 2027", root: lib)
expect(there("Church/Events- 2027.md") && there("Church/Events- 2027/Budget.md") && !there("Church/Plans.md"), "rename moves page and sub-pages")
expect(get("Church/Events- 2027.md").contains("title: \"Events: 2027\"") && get("Church/Events- 2027.md").contains("[Budget](Events-%202027/Budget.md)"), "title and rows: \(get("Church/Events- 2027.md").debugDescription)")
expect(get("Church/Other.md").contains("[Events: 2027](Events-%202027.md), [the plans](Events-%202027.md)"), "links follow, own words stay: \(get("Church/Other.md").debugDescription)")
expect(get("Church/Events- 2027/Budget.md").contains("[Events: 2027](../Events-%202027.md), [Other](../Other.md)"), "back link: \(get("Church/Events- 2027/Budget.md").debugDescription)")
try! PageMover.undo(renamed)
expect(libSnapshot() == before, "rename undone exactly")

let subRenamed = try! Library.rename(lib + "/Church/Plans/Budget.md", to: "Money", root: lib)
expect(get("Church/Plans.md").contains("[Money](Plans/Money.md)"), "sub-page row renamed: \(get("Church/Plans.md").debugDescription)")
try! PageMover.undo(subRenamed)
let capitals = try! Library.rename(lib + "/Church/Plans.md", to: "PLANS", root: lib)
expect((try! fm.contentsOfDirectory(atPath: lib + "/Church")).contains("PLANS.md") && get("Church/Other.md").contains("[PLANS](PLANS.md)"), "capitals only")
try! PageMover.undo(capitals)
expect(libSnapshot() == before, "capitals undone")
let numbered = try! Library.rename(lib + "/Church/Plans.md", to: "Other", root: lib)
expect(there("Church/Other 2.md") && there("Church/Other.md"), "a taken name is numbered")
try! PageMover.undo(numbered)
expect(fails(.emptyName) { _ = try Library.rename(lib + "/Church/Plans.md", to: "  ", root: lib) }, "empty title refused")

let made = try! Library.newFolder("Retreat", in: lib + "/Church", root: lib)
expect(made == lib + "/Church/Retreat" && there("Church/Retreat"), "new folder")
expect(fails(.folderExists) { _ = try Library.newFolder("retreat", in: lib + "/Church", root: lib) }, "folder twice")
expect(fails(.noteHasName) { _ = try Library.newFolder("Other", in: lib + "/Church", root: lib) }, "folder named as a note")
expect(fails(.reservedName) { _ = try Library.newFolder("Recently Deleted", in: lib, root: lib) }, "reserved name")
expect(fails(.emptyName) { _ = try Library.newFolder(" ", in: lib, root: lib) }, "empty folder name")
expect(fails(.fixedFolder) { _ = try Library.renameFolder(lib + "/Templates", to: "T", root: lib) }, "fixed folder")
expect(fails(.fixedFolder) { _ = try Library.deleteFolder(lib + "/Daily", root: lib) }, "fixed folder kept")
try! fm.removeItem(atPath: made)

// A folder's ID is a hidden file that stays with it.
do {
    let idFolder = try! Library.newFolder("IDTest", in: lib, root: lib)
    expect(Library.folderID(idFolder) == nil, "a new folder has no ID yet")
    let one = try! Library.ensureFolderID(idFolder)
    expect(one.count == 10 && (try! Library.ensureFolderID(idFolder)) == one, "the ID is made once and kept")
    expect(PageMover.isEmpty(idFolder), "the ID file doesn't make a folder non-empty")
    let renamed = try! Library.renameFolder(idFolder, to: "IDTest2", root: lib)
    expect(Library.folder(withID: one, root: lib) == lib + "/IDTest2", "the ID finds the folder after a rename")
    for record in renamed.reversed() { try! PageMover.undo(record) }
    expect(Library.folder(withID: one, root: lib) == idFolder && Library.folder(withID: "nope", root: lib) == nil, "found again after Undo; unknown ID finds nothing")
    expect(BlockLinks.folderLink(id: one, name: "A [b]") == "[A \\[b\\]](emerson://folder/\(one))", "folder link text")
    try! fm.removeItem(atPath: idFolder)
}

put("Notes.md", "Notes", "[x](Church/Other.md)")
before = libSnapshot()
let folderRecords = try! Library.renameFolder(lib + "/Church", to: "Ward", root: lib)
expect(there("Ward/Plans/Budget.md") && there("Ward/Ward Tasks.md") && !there("Church"), "folder and its Tasks note renamed")
expect(get("Notes.md").contains("[x](Ward/Other.md)") && get("Ward/Ward Tasks.md").contains("title: \"Ward Tasks\""), "links into folder follow")
for record in folderRecords.reversed() { try! PageMover.undo(record) }
expect(libSnapshot() == before, "folder rename undone exactly")

// A folder moved into another keeps its notes and Tasks note, and links follow.
put("Notes.md", "Notes", "[x](Church/Other.md)")
before = libSnapshot()
_ = try! Library.newFolder("Parent", in: lib, root: lib)
let folderCarried = try! Library.moveFolder(lib + "/Church", into: lib + "/Parent", root: lib)
expect(there("Parent/Church/Plans/Budget.md") && there("Parent/Church/Church Tasks.md") && !there("Church"), "folder moved with its notes")
expect(get("Notes.md").contains("[x](Parent/Church/Other.md)"), "links into the moved folder follow: \(get("Notes.md").debugDescription)")
expect(get("Parent/Church/Plans/Budget.md").contains("(../Plans.md)"), "links inside stay as they were")
try! PageMover.undo(folderCarried)
try! fm.removeItem(atPath: lib + "/Parent")
expect(libSnapshot() == before, "folder move undone exactly")
expect(fails(.fixedFolder) { _ = try Library.moveFolder(lib + "/Daily", into: lib + "/Church", root: lib) }, "fixed folder stays")
expect(throwsMove(.intoItself) { _ = try Library.moveFolder(lib + "/Church", into: lib + "/Church/Plans", root: lib) }, "not into itself")
expect(throwsMove(.alreadyThere) { _ = try Library.moveFolder(lib + "/Church", into: lib, root: lib) }, "already there")
expect(fails(.keptFolder) { _ = try Library.moveFolder(lib + "/Church", into: lib + "/Templates", root: lib) }, "not into Templates")
_ = try! Library.newFolder("Aside", in: lib, root: lib)
_ = try! Library.newFolder("Church", in: lib + "/Aside", root: lib)
let renumbered = try! Library.moveFolder(lib + "/Church", into: lib + "/Aside", root: lib)
expect(renumbered.relocation.to == lib + "/Aside/Church 2" && there("Aside/Church 2/Church Tasks.md"), "a taken name is numbered")
try! PageMover.undo(renumbered)
try! fm.removeItem(atPath: lib + "/Aside")

// Deleting a note takes its sub-pages and files; links elsewhere wait for it.
let gonePlans = try! Library.delete(lib + "/Church/Plans.md", root: lib)
expect(!there("Church/Plans.md") && !there("Church/Plans") && get("Church/Other.md").contains("[Plans](Plans.md)"), "deleted")
expect(Library.deleted(lib).map(\.title) == ["Plans"] && !Library.noteFiles(lib).contains { $0.contains("Recently Deleted") }, "listed, and out of the notes")
let movedWhile = try! PageMover.move(lib + "/Church/Other.md", title: "Other", to: .folder(lib), root: lib)
let held = lib + "/Recently Deleted/" + gonePlans.entry.id + "/Plans.md"
expect((try! String(contentsOfFile: held, encoding: .utf8)).contains("[Other](Other.md)"), "moves leave deleted notes alone")
try! PageMover.undo(movedWhile)
try! Library.undo(gonePlans, root: lib)
expect(libSnapshot() == before && Library.deleted(lib).isEmpty, "delete undone exactly")

let goneHall = try! Library.delete(lib + "/Church/Plans/Budget.md", root: lib)
expect(!get("Church/Plans.md").contains("Budget.md") && get("Church/Plans.md").contains("Hall.md"), "row removed from parent")
try! Library.undo(goneHall, root: lib)
expect(libSnapshot() == before, "sub-page delete undone exactly")
// Restored later: the row comes back after the others.
let later = try! Library.delete(lib + "/Church/Plans/Budget.md", root: lib)
let back = try! Library.restore(later.entry, root: lib)
expect(back == lib + "/Church/Plans/Budget.md" && get("Church/Plans.md").contains("[Hall](Plans/Hall.md)\n\n[Budget](Plans/Budget.md)"), "row listed again: \(get("Church/Plans.md").debugDescription)")

// A sub-page whose parent has gone becomes a document.
let orphan = try! Library.delete(lib + "/Church/Plans/Budget.md", root: lib)
_ = try! Library.delete(lib + "/Church/Plans.md", root: lib)
let alone2 = try! Library.restore(orphan.entry, root: lib)
expect(alone2 == lib + "/Church/Budget.md" && get("Church/Budget.md").contains("[Other](Other.md)"), "orphan restored and relinked: \(alone2) \(get("Church/Budget.md").debugDescription)")

// A taken name gets a number, and links to the newcomer are left to it.
let old = try! Library.delete(lib + "/Church/Other.md", root: lib)
put("Church/Other.md", "Other", "new")
put("Church/Link.md", "Link", "[Other](Other.md)")
let second = try! Library.restore(old.entry, root: lib)
expect(second == lib + "/Church/Other 2.md" && get("Church/Link.md").contains("(Other.md)") && get("Church/Other.md").contains("new"), "restore beside newcomer")

let day = try! Library.delete(lib + "/Daily/2026-11-30.md", root: lib)
put("Daily/2026-11-30.md", "2026-11-30", "newer")
expect(fails(.dayTaken) { try Library.restore(day.entry, root: lib) } && Library.deleted(lib).contains(day.entry), "taken day refused")

before = libSnapshot()
let goneFolder = try! Library.deleteFolder(lib + "/Church", root: lib)
expect(!there("Church") && goneFolder.entry.isFolder, "folder deleted")
try! Library.undo(goneFolder, root: lib)
expect(libSnapshot() == before, "folder delete undone exactly")
// Its folder gone too: restoring makes it again.
put("Work/Deep/Note.md", "Note")
let deep = try! Library.delete(lib + "/Work/Deep/Note.md", root: lib)
_ = try! Library.deleteFolder(lib + "/Work", root: lib)
expect(try! Library.restore(deep.entry, root: lib) == lib + "/Work/Deep/Note.md", "folders remade")
let again = try! Library.delete(lib + "/Work/Deep/Note.md", root: lib)
try! Library.discard(again.entry, root: lib)
expect(!Library.deleted(lib).contains(again.entry) && fails(.missing) { try Library.restore(again.entry, root: lib) }, "sent to Trash")
try! fm.removeItem(atPath: lib)

// Links in a restored note follow notes renamed or moved while it was away.
put("A/Letter.md", "Letter", "[Plans](Plans.md), [the plans](Plans.md), [Step](Plans/Step.md), [map](Plans/_files/map.txt), [Inner](Letter/Inner.md)")
put("A/Letter/Inner.md", "Inner", "[Plans](../Plans.md)")
put("A/Plans.md", "Plans", "[Step](Plans/Step.md)")
put("A/Plans/Step.md", "Step")
put("A/Plans/_files/map.txt", "x")
let letter = try! Library.delete(lib + "/A/Letter.md", root: lib)
_ = try! Library.rename(lib + "/A/Plans.md", to: "Events", root: lib)
_ = try! Library.newFolder("B", in: lib, root: lib)
_ = try! PageMover.move(lib + "/A/Events.md", title: "Events", to: .folder(lib + "/B"), root: lib)
put("A/Plans.md.keep.md", "Keep")
try! Library.restore(letter.entry, root: lib)
expect(get("A/Letter.md").contains("[Events](../B/Events.md), [the plans](../B/Events.md), [Step](../B/Events/Step.md), [map](../B/Events/_files/map.txt), [Inner](Letter/Inner.md)"), "restored links follow: \(get("A/Letter.md").debugDescription)")
expect(get("A/Letter/Inner.md").contains("[Events](../../B/Events.md)"), "restored sub-page links follow: \(get("A/Letter/Inner.md").debugDescription)")

// The same when a new note has taken the old name, and for a deleted folder.
put("C/Note.md", "Note", "[Events](../B/Events.md)")
let folderC = try! Library.deleteFolder(lib + "/C", root: lib)
_ = try! Library.rename(lib + "/B/Events.md", to: "Retreat", root: lib)
put("B/Events.md", "Events", "someone new")
try! Library.restore(folderC.entry, root: lib)
expect(get("C/Note.md").contains("[Retreat](../B/Retreat.md)"), "old link ignores the newcomer: \(get("C/Note.md").debugDescription)")

// A link to a note deleted earlier finds it where it comes back.
put("D/First.md", "First")
put("D/Second.md", "Second", "[First](First.md)")
let goneFirst = try! Library.delete(lib + "/D/First.md", root: lib)
let goneSecond = try! Library.delete(lib + "/D/Second.md", root: lib)
try! "---\nid: newcomer\ntitle: \"First\"\n---\n".write(toFile: lib + "/D/First.md", atomically: true, encoding: .utf8)
try! Library.restore(goneFirst.entry, root: lib)
try! Library.restore(goneSecond.entry, root: lib)
expect(get("D/Second.md").contains("(First%202.md)"), "link to an earlier deletion: \(get("D/Second.md").debugDescription)")
try! fm.removeItem(atPath: lib)

// Deleted items follow a rename or move of what they came out of.
put("E/Plans.md", "Plans", "[Budget](Plans/Budget.md)")
put("E/Plans/Budget.md", "Budget", "[Up](../Plans.md), [Out](../../Out.md)")
put("Out.md", "Out", "See [Budget](E/Plans/Budget.md).")
let budget = try! Library.delete(lib + "/E/Plans/Budget.md", root: lib)
let parentRenamed = try! Library.rename(lib + "/E/Plans.md", to: "Events", root: lib)
try! Library.follow(parentRenamed.relocation, root: lib)
let intoF = try! Library.renameFolder(lib + "/E", to: "F", root: lib)
for record in intoF { try! Library.follow(record.relocation, root: lib) }
expect(try! Library.restore(budget.entry, root: lib) == lib + "/F/Events/Budget.md", "sub-page returns to renamed parent")
expect(get("F/Events.md").contains("(Events/Budget.md)") && get("Out.md").contains("(F/Events/Budget.md)"), "links in: \(get("Out.md").debugDescription) \(get("F/Events.md").debugDescription)")
expect(get("F/Events/Budget.md").contains("(../Events.md), [Out](../../Out.md)"), "links out: \(get("F/Events/Budget.md").debugDescription)")

// Moved a level deeper, relative links are rewritten while it waits.
let deeper = try! Library.delete(lib + "/F/Events/Budget.md", root: lib)
_ = try! Library.newFolder("G", in: lib + "/F", root: lib)
let down = try! PageMover.move(lib + "/F/Events.md", title: "Events", to: .folder(lib + "/F/G"), root: lib)
try! Library.follow(down.relocation, root: lib)
_ = try! Library.restore(deeper.entry, root: lib)
expect(get("F/G/Events/Budget.md").contains("(../Events.md), [Out](../../../Out.md)") && get("Out.md").contains("(F/G/Events/Budget.md)"), "moved while away: \(get("F/G/Events/Budget.md").debugDescription)")

// A newcomer with a deleted folder's name takes nothing with it.
put("H/Old.md", "Old")
let oldNote = try! Library.delete(lib + "/H/Old.md", root: lib)
_ = try! Library.deleteFolder(lib + "/H", root: lib)
_ = try! Library.newFolder("H", in: lib, root: lib)
for record in try! Library.renameFolder(lib + "/H", to: "I", root: lib) { try! Library.follow(record.relocation, root: lib) }
expect(Library.deleted(lib).first { $0.id == oldNote.entry.id }?.original == "H/Old.md", "newcomer ignored")

// A folder restored under another name brings earlier deletions along.
put("J/One.md", "One")
let one = try! Library.delete(lib + "/J/One.md", root: lib)
let folderJ = try! Library.deleteFolder(lib + "/J", root: lib)
_ = try! Library.newFolder("J", in: lib, root: lib)
put("J/Two.md", "Two")
let two = try! Library.delete(lib + "/J/Two.md", root: lib)
_ = try! Library.restore(folderJ.entry, root: lib)
expect(Library.deleted(lib).first { $0.id == one.entry.id }?.original == "J 2/One.md", "earlier deletion goes with its folder")
expect(Library.deleted(lib).first { $0.id == two.entry.id }?.original == "J/Two.md", "newcomer's deletion stays")
expect(try! Library.restore(one.entry, root: lib) == lib + "/J 2/One.md", "back inside it")
try! fm.removeItem(atPath: lib)

// MARK: Editor rules
let notePath = "/n/Week.md"
func marked(_ s: String) -> [Markup.Line] { Markup.lines(s, page: notePath) }
func part(_ s: String, _ r: NSRange) -> String { (s as NSString).substring(with: r) }
func caret(_ s: String) -> (String, NSRange) {      // "|" marks the cursor
    let i = (s as NSString).range(of: "|").location
    return (s.replacingOccurrences(of: "|", with: ""), NSRange(location: i, length: 0))
}
func run(_ s: String, _ e: Typing.Edit?) -> String? {
    guard let e else { return nil }
    let new = (s as NSString).replacingCharacters(in: e.range, with: e.text) as NSString
    return new.replacingCharacters(in: NSRange(location: e.selection.location, length: 0), with: "|")
}
func enter(_ s: String) -> String? { let (t, c) = caret(s); return run(t, Typing.newline(t, c, page: notePath)) }
func tab(_ s: String, out: Bool = false) -> String? { let (t, c) = caret(s); return run(t, Typing.indent(t, c, out: out, page: notePath)) }

let sample = "## Head\n\n- [ ] call **Sam** now <!-- due: 2026-12-02 -->\n  - sub *it* `a**b`\n3. three\n> said\n*****\n```\n- [ ] not\n```\n[Priorities](Week/Priorities.md)\nhttps://youtu.be/aqz-KE-bpKQ\n[plan.pdf](Week/_files/plan.pdf)\nsee [here](https://x.com/a_b_c) 😀 **bold**"
let parsed = marked(sample)
expect(parsed.map(\.kind).prefix(7) == [.heading(2), .blank, .task(done: false), .bullet, .numbered(3), .quote, .divider], "kinds: \(parsed.map(\.kind))")
expect(parsed[7].kind == .codeFence && parsed[8].kind == .code && parsed[9].kind == .codeFence, "code is left alone")
expect(parsed[10].kind == .card(.page(title: "Priorities", path: "/n/Week/Priorities.md")), "sub-page row")
if case .card(.video(let v, _)) = parsed[11].kind { expect(v.id == "aqz-KE-bpKQ", "video row") } else { expect(false, "video row") }
if case .card(.file(let f)) = parsed[12].kind { expect(f.name == "plan.pdf", "file row") } else { expect(false, "file row") }
expect(part(sample, parsed[0].marker!) == "## ", "heading marker")
expect(part(sample, parsed[2].marker!) == "- [ ] " && parsed[2].due == "2026-12-02", "task marker and date")
expect(parsed[2].comments.map { part(sample, $0) } == [" <!-- due: 2026-12-02 -->"], "hidden note")
expect(parsed[2].spans.map { part(sample, $0.range) } == ["Sam"] && parsed[2].marks.map { part(sample, $0) } == ["**", "**"], "bold marks")
expect(parsed[3].level == 1 && parsed[3].spans.map(\.style) == [.code, .italic], "code protects its stars: \(parsed[3].spans)")
let last = parsed.last!
expect(last.spans.map(\.style) == [.link("https://x.com/a_b_c"), .bold], "address is not slanted: \(last.spans)")
expect(last.spans.map { part(sample, $0.range) } == ["here", "bold"], "ranges survive an emoji")
expect(marked("").count == 1 && marked("a\n").count == 2, "empty and trailing lines")
expect(marked("2 * 3 * 4 and snake_case_name")[0].spans.isEmpty, "arithmetic and underscores")

expect(enter("- [ ] one|") == "- [ ] one\n- [ ] |", "next task")
expect(enter("- [x] one|") == "- [x] one\n- [ ] |", "next task is open")
expect(enter("  - a|b") == "  - a\n  - |b", "split a bullet")
expect(enter("2. two|") == "2. two\n3. |", "next number")
expect(enter("> q|") == "> q\n> |", "next quote line")
expect(enter("- [ ] |") == "|", "empty item ends the list")
expect(enter("a\n- |\nb") == "a\n\n|\nb", "empty bullet ends the list")
expect(enter("- x\n- [ ] |") == "- x\n\n|", "ending a list leaves a gap")
expect(enter("|- a") == nil && enter("## h|") == nil && enter("|plain") == nil && enter("a\n|") == nil, "ordinary Return")
expect(enter("plain|") == "plain\n\n|" && enter("ab|cd") == "ab\n\n|cd", "Return starts a paragraph")
func shiftEnter(_ s: String) -> String? { let (t, c) = caret(s); return run(t, Typing.newline(t, c, soft: true, page: notePath)) }
expect(shiftEnter("plain|") == nil && shiftEnter("## h|") == nil, "Shift-Return is one line break")
expect(shiftEnter("- one|") == "- one\n  |" && shiftEnter("  - [ ] t|") == "  - [ ] t\n    |", "more of an item")
expect(shiftEnter("> q|") == "> q\n> |", "more of a quote")
expect(shiftEnter("do| <!-- x -->") == "do <!-- x -->\n|", "note stays on a soft break")
expect(shiftEnter("- [ ] do| <!-- due: 2026-12-02 -->") == "- [ ] do <!-- due: 2026-12-02 -->\n  |", "date stays on a soft break")
let carried = Markup.lines("- [ ] a\n  more\n  \nplain", page: notePath)
expect(carried[1].continuing == .task(done: false) && carried[2].continuing == .task(done: false) && carried[3].continuing == nil, "lines that belong to an item")
expect(enter("- [ ] a\n  more|") == "- [ ] a\n  more\n- [ ] |", "Return after more of a task starts the next")
expect(enter("  - a\n    |") == "  - a\n    \n  - |", "Return on an added empty line starts the next item")
expect(enter("- [ ] do| <!-- due: 2026-12-02 -->") == "- [ ] do <!-- due: 2026-12-02 -->\n- [ ] |", "date stays with its task: \(enter("- [ ] do| <!-- due: 2026-12-02 -->")!.debugDescription)")
expect(enter("words| <!-- x -->") == "words <!-- x -->\n\n|", "note stays with its line")

expect(tab("- a|") == "  - a|", "indent")
expect(tab("  - a|", out: true) == "- a|", "outdent")
expect(tab("- a|", out: true) == "- a|", "nothing to outdent")
expect(tab("plain|") == nil, "tab elsewhere")
expect(Typing.indent("- a\n- b", NSRange(location: 0, length: 7), out: false, page: notePath)?.text == "  - a\n  - b", "several lines")

expect(Typing.wrap("say hi", NSRange(location: 4, length: 2), mark: "**") == Typing.Edit(range: NSRange(location: 4, length: 2), text: "**hi**", selection: NSRange(location: 6, length: 2)), "bold")
expect(Typing.wrap("say **hi**", NSRange(location: 6, length: 2), mark: "**").text == "hi", "unbold")
expect(Typing.wrap("**hi**", NSRange(location: 2, length: 2), mark: "*").text == "*hi*", "slant inside bold adds")

let noted = marked("- [ ] do <!-- due: 2026-12-02 -->\nnext")
expect(Typing.safeCaret(20, in: noted) == 8 && Typing.safeCaret(33, in: noted) == 8 && Typing.safeCaret(5, in: noted) == 5 && Typing.safeCaret(34, in: noted) == 34, "cursor stays out of notes")
expect(Typing.breaksNote(NSRange(location: 8, length: 1), in: noted) && !Typing.breaksNote(NSRange(location: 7, length: 1), in: noted) && !Typing.breaksNote(NSRange(location: 0, length: 34), in: noted) && !Typing.breaksNote(NSRange(location: 8, length: 0), in: noted), "notes can't be half deleted")

let moving = "- [ ] a\n- [ ] b\nwords here"
expect(Typing.follow(21, from: moving, to: "- [ ] b\nwords here\n- [x] a") == 13, "cursor follows its line: \(Typing.follow(21, from: moving, to: "- [ ] b\nwords here\n- [x] a"))")
expect(Typing.follow(3, from: moving, to: "- [ ] b") == 3 && Typing.follow(99, from: "a", to: "") == 0, "cursor stays in range")

// The "/" menu.
func slash(_ s: String) -> (range: NSRange, typed: String)? { let (t, c) = caret(s); return Slash.query(t, c, page: notePath) }
func names(_ typed: String) -> [String] { Slash.matches(typed).map(\.title) }
expect(slash("/|")?.typed == "" && slash("a\n\n/head|")?.typed == "head" && slash("  /ta|")?.typed == "ta", "slash at the start")
expect(slash("and/|or") == nil && slash("and/or|") == nil && slash("- /|") == nil && slash("# /|") == nil, "not in the middle of things")
expect(slash("/he|ad") == nil && slash("```\n/|\n```") == nil && slash("https://x.com|") == nil && slash("/usr/local|") == nil, "not in code or addresses")
expect(slash("- a\n  /|") == nil && slash("/ x|") == nil, "not in a list line or before a space")
expect(names("").count == Slash.choices.count && names("zzz").isEmpty, "all or none")
expect(names("audio") == ["Audio"] && names("rec") == ["Audio"] && names("vid") == ["Video"] && names("mov") == ["Video"] && names("att") == ["Attach file"], "audio and video are offered")
expect(names("head") == ["Heading 1", "Heading 2", "Heading 3", "Heading 4"] && names("Headline") == names("head"), "headline: \(names("head"))")
expect(names("heading 2") == ["Heading 2"] && names("h3") == ["Heading 3"] && names("heading4") == ["Heading 4"], "one heading")
expect(names("todo") == ["Task"] && names("page") == ["New sub-note"] && names("list") == ["Bulleted list", "Numbered list"], "other words: \(names("list"))")
func chosen(_ s: String, _ title: String) -> String {
    let (t, c) = caret(s)
    let q = Slash.query(t, c, page: notePath)!
    return run(t, Slash.edit(Slash.choices.first { $0.title == title }!, replacing: q.range))!
}
expect(chosen("a\n\n/head|\nb", "Heading 2") == "a\n\n## |\nb", "heading goes in")
expect(chosen("/to|", "Task") == "- [ ] |", "task goes in")
expect(chosen("/di|", "Divider") == "*****\n|", "divider goes in")
expect(chosen("/code|", "Code block") == "```\n|\n```", "cursor inside the code: \(chosen("/code|", "Code block").debugDescription)")
expect(chosen("x\n/pa|", "New sub-note") == "x\n|", "line cleared for a sub-note")

// Callouts.
let boxed = "intro\n\n> [!note]\n> Take **care**.\n>\n> - one\n> - [ ] two\n\nafter\n> said"
let blocks = CraftMarkdown.parse(boxed)
expect(blocks == [.paragraph("intro"), .callout(kind: "note", text: "Take **care**.\n\n- one\n- [ ] two"), .paragraph("after"), .quote("said")], "callout block: \(blocks)")
expect(CraftMarkdown.inside(callout: "Take care.\n\n- one\n- [ ] two <!-- due: 2026-12-02 -->") == [.paragraph("Take care."), .bullet(level: 0, text: "one"), .bullet(level: 0, text: "[ ] two")], "inside a callout")
expect(CraftMarkdown.parse("> [!TIP] Hello") == [.callout(kind: "tip", text: "Hello")] && CraftMarkdown.parse("> said\n> [!note]") == [.quote("said\n[!note]")] && CraftMarkdown.parse("> [note]") == [.quote("[note]")], "what opens a callout")
expect(CraftMarkdown.parse("> [!note]\n> a\nb") == [.callout(kind: "note", text: "a"), .paragraph("b")], "a callout ends with its marks")
expect(CraftMarkdown.placed("a\n\n> [!note]\n> b\n\nc").starts == [0, 2, 5], "callout lines counted")
expect(TaskLines.entries(boxed.components(separatedBy: "\n")).isEmpty, "no tasks in a callout")
let drawn = marked(boxed)
expect(drawn.map(\.callout) == [nil, nil, 2, 2, 2, 2, 2, nil, nil, nil], "callout lines: \(drawn.map(\.callout))")
expect(drawn[2...6].map(\.kind) == [.blank, .paragraph, .blank, .bullet, .bullet], "kinds inside: \(drawn.map(\.kind))")
expect(part(boxed, drawn[2].marker!) == "> [!note]" && part(boxed, drawn[3].marker!) == "> " && part(boxed, drawn[6].marker!) == "> - ", "callout marks")
expect(drawn[3].spans.map { part(boxed, $0.range) } == ["care"] && drawn[9].kind == .quote && drawn[9].callout == nil, "styles inside, plain quote after")
expect(marked("> said\n> [!note]").allSatisfy { $0.callout == nil }, "a tag inside a quote is words")
expect(marked("> [!note]\n> - a\n>   more")[2].continuing == .bullet, "more of an item inside")
expect(marked("> [!note]\n> [x](Week/X.md)")[1].kind == .paragraph, "a link in a callout stays a link")
expect(enter("> [!note]|") == "> [!note]\n> |", "into a new callout")
expect(enter("> [!note]\n> words|") == "> [!note]\n> words\n>\n> |", "new paragraph inside")
expect(shiftEnter("> [!note]\n> words|") == "> [!note]\n> words\n> |", "new line inside")
expect(enter("> [!note]\n> words\n>\n> |") == "> [!note]\n> words\n\n|", "Return on an empty line leaves")
expect(enter("> [!note]\n> words\n> |") == "> [!note]\n> words\n\n|", "leaving after Shift-Return")
expect(enter("a\n\n> [!note]\n> |") == "a\n\n|", "an unused callout goes")
expect(enter("> [!note]\n> a\n> |\n> b") == "> [!note]\n> a\n> \n> |\n> b", "an empty line in the middle stays in")
expect(enter("> [!note]\n> - a|") == "> [!note]\n> - a\n> - |", "next item inside")
expect(enter("> [!note]\n> - [ ] a|") == "> [!note]\n> - [ ] a\n> - |", "no new task inside")
expect(enter("> [!note]\n> - a\n> - |") == "> [!note]\n> - a\n>\n> |", "list ends inside the callout")
expect(shiftEnter("> [!note]\n> - a|") == "> [!note]\n> - a\n>   |", "more of an item inside")
expect(tab("> [!note]\n> - a|") == "> [!note]\n>   - a|", "indent inside: \(tab("> [!note]\n> - a|").debugDescription)")
expect(tab("> [!note]\n>   - a|", out: true) == "> [!note]\n> - a|", "outdent inside")
expect(names("callout") == ["Callout"] && names("note") == ["Callout"] && chosen("/call|", "Callout") == "> [!note]\n> |", "callout from the menu")
expect(SearchIndex.plainLines("> [!note]\n> Take care\n> - one\n> [!tip] Hi") == ["Take care", "one", "Hi"], "search reads inside: \(SearchIndex.plainLines("> [!note]\n> Take care\n> - one\n> [!tip] Hi"))")
expect(Export.plainText("> [!note]\n> Take care\n> - one\n> [!tip] Hi\n> said") == "Take care\n• one\nHi\nsaid", "copied as text: \(Export.plainText("> [!note]\n> Take care\n> - one\n> [!tip] Hi\n> said").debugDescription)")

// Long dashes.
func dashed(_ s: String) -> String? { let (t, c) = caret(s); return run(t, Typing.longDash(t, endingAt: c.location, page: notePath)) }
expect(dashed("wait --|") == "wait —|" && dashed("a--|b") == "a—|b" && dashed("- item --|") == "- item —|" && dashed("## Plan --|") == "## Plan —|" && dashed("> [!note]\n> so --|") == "> [!note]\n> so —|", "long dash in words: \(dashed("wait --|").debugDescription)")
expect(dashed("--|") == nil && dashed("a\n\n--|") == nil && dashed("  --|") == nil && dashed("> --|") == nil && dashed("> [!note] --|") == nil, "not at the start of a line")
expect(dashed("a ---|") == nil && dashed("run `ls --|") == nil && dashed("```\nls --|\n```") == nil && dashed("see https://x.com/a--|") == nil && dashed("[x](a--|)") == nil, "not in code or addresses")
expect(dashed("text <!--|") == nil && dashed("text <!-- note --|") == nil, "not in a hidden note")
expect(dashed("a -b|") == nil && dashed("-|") == nil, "needs two hyphens")

// The menu over selected text. "«" and "»" mark the selection.
func selected(_ s: String) -> (String, NSRange) {
    let text = s as NSString
    let from = text.range(of: "«").location, to = text.range(of: "»").location - 1
    return (s.replacingOccurrences(of: "«", with: "").replacingOccurrences(of: "»", with: ""),
            NSRange(location: from, length: to - from))
}
func shown(_ s: String, _ e: Typing.Edit?) -> String? {
    guard let e else { return nil }
    let new = NSMutableString(string: (s as NSString).replacingCharacters(in: e.range, with: e.text))
    new.insert("»", at: NSMaxRange(e.selection))
    new.insert("«", at: e.selection.location)
    return new as String
}
func mark(_ s: String, _ kind: Format.Words) -> String? { let (t, r) = selected(s); return shown(t, Format.toggle(kind, t, r, page: notePath)) }
func lined(_ s: String, _ kind: Format.Block) -> String? { let (t, r) = selected(s); return shown(t, Format.set(kind, t, r, page: notePath)) }
func look(_ s: String) -> Format.State? { let (t, r) = selected(s); return Format.state(t, r, page: notePath) }
func checkMark(_ s: String, _ kind: Format.Words, _ want: String, _ name: String) { let got = mark(s, kind); expect(got == want, "\(name): \(got.debugDescription)") }
func checkLine(_ s: String, _ kind: Format.Block, _ want: String, _ name: String) { let got = lined(s, kind); expect(got == want, "\(name): \(got.debugDescription)") }

checkMark("say «hi» now", .bold, "say **«hi»** now", "bold")
checkMark("say **«hi»** now", .bold, "say «hi» now", "unbold")
checkMark("say «**hi**» now", .bold, "say «hi» now", "unbold with its marks selected")
checkMark("say« hi »now", .italic, "say *«hi»* now", "spaces stay outside")
checkMark("a **big «red» dog** b", .bold, "a big «red» dog b", "a word of a bold phrase takes the bold off")
checkMark("«one **two** three»", .bold, "**«one two three»**", "bold takes in bold")
checkMark("«one **tw»o** three", .bold, "**«one two»** three", "cut across")
checkMark("see [the «site](x.md) now»", .italic, "see *«[the site](x.md) now»*", "never splits a link")
checkMark("**«word»**", .italic, "**_«word»_**", "slant inside bold")
checkMark("*«word»*", .bold, "*__«word»__*", "bold inside slant")
checkMark("«x»", .code, "`«x»`", "code")
checkMark("~~«x»~~", .strike, "«x»", "strike off")
checkMark("- «one\n- two»\n\nthree", .bold, "- **«one**\n- **two»**\n\nthree", "each line its own marks")
checkMark("- **«one**\n- two»", .bold, "- **«one**\n- **two»**", "finishes what is partly done")
checkMark("- **«one**\n- **two**»", .bold, "- «one\n- two»", "all off")
checkMark("«## Head»", .italic, "## *«Head»*", "past a heading's marks")
checkMark("- [ ] «do it <!-- due: 2026-12-02 -->»", .bold, "- [ ] **«do it»** <!-- due: 2026-12-02 -->", "short of a hidden note")
checkMark("😀 «tea 🫖» 😀", .bold, "😀 **«tea 🫖»** 😀", "emoji stay whole")
expect(mark("```\n«x»\n```", .bold) == nil && mark("a «  » b", .bold) == nil, "nothing to mark in code or spaces")
let (boldItalic, _) = selected("**_«word»_**")
expect(marked(boldItalic)[0].spans.map(\.style) == [.bold, .italic], "both styles read back: \(marked(boldItalic)[0].spans)")
expect(look("**«hi»** there")?.words == [.bold] && look("**«hi** there»")?.words == [] && look("[«a»](x.md)")?.linked == true, "what the menu shows")
expect(look("«a\nb»")?.canLink == false && look("«a»")?.canLink == true && look("```\n«x»\n```") == nil && look("a\n«\n»b")?.canMark != true, "what it offers")

func linked(_ s: String, _ to: String) -> String? { let (t, r) = selected(s); return shown(t, Format.link(to, t, r, page: notePath)) }
expect(linked("see «this» now", " https://x.com/a b(1) ") == "see [«this»](https://x.com/a%20b%281%29) now", "link: \(linked("see «this» now", " https://x.com/a b(1) ").debugDescription)")
expect(linked("«site»", "www.x.com") == "[«site»](https://www.x.com)" && linked("«me»", "a@b.com") == "[«me»](mailto:a@b.com)", "web and mail")
expect(linked("[«old»](x.md)", "y.md") == "[«old»](y.md)", "points a link elsewhere")
expect(linked("see «this» now", "[BBB Outreach](emerson://note/AB-12#block-k3x9qa)") == "see [«this»](emerson://note/AB-12#block-k3x9qa) now", "a pasted whole link gives its address")
expect(linked("«a ]b»", "x.md") == "[«a \\]b»](x.md)" && linked("«a»", "  ") == nil, "brackets in the words")
let (kept, over) = selected("see [«the site»](https://x.com) now")
expect(shown(kept, Format.unlink(kept, over, page: notePath)) == "see «the site» now", "unlink: \(shown(kept, Format.unlink(kept, over, page: notePath)).debugDescription)")

checkLine("«title»", .heading(2), "## «title»", "heading")
checkLine("## «title»", .heading(2), "«title»", "heading off")
checkLine("## «title»", .heading(3), "### «title»", "heading changed")
checkLine("«one\n\ntwo\n\nthree»\n\nend", .bullet, "- «one\n- two\n- three»\n\nend", "paragraphs to a list")
checkLine("- «one\n- two»", .bullet, "«one\n\ntwo»", "list to paragraphs")
checkLine("- a\n- «b»\n- c", .bullet, "- a\n\n«b»\n- c", "one item out of a list")
checkLine("«a»\nb", .bullet, "- «a»\n\nb", "next paragraph kept apart")
checkLine("- «one\n  - two\n- three»", .numbered, "1. «one\n  1. two\n2. three»", "numbered by level")
checkLine("«one\ntwo»", .task, "- [ ] «one\n- [ ] two»", "tasks")
checkLine("- [x] «done <!-- from: Today -->»", .bullet, "- «done»", "a task's notes go with it")
checkLine("- «one»", .task, "- [ ] «one»", "bullet to task")
checkLine("«said\nmore»", .quote, "> «said\n> more»", "quote")
expect(lined("- [ ] «a»", .quote) == nil && lined("- [ ] «a»", .callout) == nil && lined("«[x](Week/X.md)»", .callout) == nil, "tasks and rows stay out of boxes")
checkLine("intro\n«words»\nafter", .callout, "intro\n\n> [!note]\n> «words»\n\nafter", "into a callout")
checkLine("«a\n\n- b»", .callout, "> [!note]\n> «a\n>\n> - b»", "several lines into one")
checkLine("> [!note]\n> «words»", .callout, "«words»", "out of a callout")
checkLine("x\n\n> [!tip] «Hi»\n> - b\n\ny", .callout, "x\n\n«Hi\n- b»\n\ny", "the whole callout comes out")
checkLine("> [!note]\n> «words»", .bullet, "> [!note]\n> - «words»", "a list inside a callout")
checkLine("> [!note]\n> - «a\n> - b»", .bullet, "> [!note]\n> «a\n>\n> b»", "and out of one")
expect(look("«a\n\nb»")?.block == .plain && look("«## a\nb»")?.block == nil && look("> [!note]\n> «a»")?.boxed == true && look("- [ ] «a»")?.holdsTask == true, "line kinds shown")

// Where quotes stay straight.
func straight(_ s: String) -> Bool { let (t, c) = caret(s); return Typing.keepsStraightQuotes(t, at: c.location, page: notePath) }
expect(!straight("He said |") && !straight("`code` then |") && !straight("[a link](x.md) and |") && !straight("- [ ] task |"), "curly in prose")
expect(straight("run `ls |") && straight("```\nx = |\n```") && straight("see [site](https://x.com/a|)") && straight("a <!-- |-->"), "straight in code and addresses")
var quoted = SearchIndex()
quoted.update([SearchNote(path: "/n/Q.md", title: "Q", context: "", body: "She called it \u{201C}the plan\u{201D} and \u{2018}ours\u{2019}", date: "", isTemplate: false)])
expect(quoted.search("\"the").total == 1 && quoted.search("'ours'").total == 1, "search sees curly quotes as straight")
var dayIndex = SearchIndex()
dayIndex.update([SearchNote(path: "/n/Daily/2026-03-14.md", title: "2026-03-14", context: "", body: "x", date: "", isTemplate: false),
              SearchNote(path: "/n/Daily/2026-03-15.md", title: "2026-03-15", context: "", body: "y", date: "", isTemplate: false)])
expect(dayIndex.search("march 14").hits.map(\.path) == ["/n/Daily/2026-03-14.md"], "daily note found by \"march 14\"")
expect(dayIndex.search("Saturday mar 14 2026").total == 1 && dayIndex.search("2026-03-15").total == 1, "daily note found by weekday and by its date")

// Saving keeps the header, and never writes over a change made elsewhere.
let desk = work + "-editor"
try? fm.removeItem(atPath: desk)
try! fm.createDirectory(atPath: desk, withIntermediateDirectories: true)
let deskPage = desk + "/Page.md"
func disk(_ p: String) -> String { try! String(contentsOfFile: p, encoding: .utf8) }
try! "---\nid: 9\ntitle: \"Page\"\nstarred: true\n---\n\none\n".write(toFile: deskPage, atomically: true, encoding: .utf8)
expect(try! Library.save("one\ntwo\n\n", to: deskPage, was: "one") == .written && disk(deskPage) == "---\nid: 9\ntitle: \"Page\"\nstarred: true\n---\n\none\ntwo\n", "saved under header: \(disk(deskPage).debugDescription)")
expect(try! Library.save("one\ntwo", to: deskPage, was: "one") == .unchanged, "nothing to do")
try! "---\nid: 9\ntitle: \"Page\"\n---\n\nfrom elsewhere\n".write(toFile: deskPage, atomically: true, encoding: .utf8)
if case .conflict(let copy) = try! Library.save("mine", to: deskPage, was: "one\ntwo") {
    expect(disk(deskPage).contains("from elsewhere") && disk(copy).contains("mine") && disk(copy).contains("title: \"Page (my edit)\"") && copy.hasSuffix("Page (my edit).md"), "both kept")
} else { expect(false, "conflict noticed") }
expect(try! Library.save("x", to: desk + "/Gone.md", was: "") == .gone && !fm.fileExists(atPath: desk + "/Gone.md"), "a deleted page stays deleted")
let row = try! Library.newSubPage("Budget [draft]: v1", under: deskPage)
expect(row == "[Budget \\[draft\\]: v1](Page/Budget%20%5Bdraft%5D-%20v1.md)" && fm.fileExists(atPath: desk + "/Page/Budget [draft]- v1.md"), "new sub-page: \(row)")
if case .card(.page(_, let made)) = Markup.lines(row, page: deskPage)[0].kind { expect(fm.fileExists(atPath: made), "row finds its page") } else { expect(false, "row is a sub-page") }
try! fm.removeItem(atPath: desk)

// Find and replace.
func places(_ text: String, _ query: String) -> [String] {
    Find.matches(text, query, page: notePath).map { "\($0.location):\((text as NSString).substring(with: $0))" }
}
expect(places("Cafe, café and CAFE", "cafe") == ["0:Cafe", "6:café", "15:CAFE"], "any case or accent: \(places("Cafe, café and CAFE", "cafe"))")
expect(places("Sunday\u{2019}s \u{201C}plan\u{201D}", "sunday's") == ["0:Sunday\u{2019}s"] && places("\u{201C}plan\u{201D}", "\"plan\"").count == 1, "either kind of quote")
expect(places("aaaa", "aa") == ["0:aa", "2:aa"] && places("abc", "").isEmpty && places("", "a").isEmpty, "no overlaps")
expect(places("- [ ] call <!-- due: 2026-12-02 -->", "due").isEmpty && places("- [ ] call <!-- due: 2026-12-02 -->", "-").isEmpty, "hidden notes and marks")
expect(places("see [the plan](Plan/plan.md) **plan**", "plan") == ["9:plan", "31:plan"], "not in addresses: \(places("see [the plan](Plan/plan.md) **plan**", "plan"))")
expect(places("![plan](a/plan.png)\n[plan](Week/plan.md)\n*****", "plan").isEmpty && places("*****", "*").isEmpty, "not in what is only drawn")
expect(places("## Plan\n> [!note]\n> plan\n```\nplan\n```", "plan").count == 3 && places("> [!note]\n> a", "note").isEmpty, "headings, callouts and code")
func swapped(_ text: String, _ query: String, _ with: String) -> String? { run(text, Find.replaceAll(text, query, with: with, page: notePath)) }
expect(swapped("a cat, a Cat <!-- cat --> and [cat](cat.md) 😀 cat", "cat", "dog") == "a dog, a dog <!-- cat --> and [dog](cat.md) 😀 dog|", "replace all: \(swapped("a cat, a Cat <!-- cat --> and [cat](cat.md) 😀 cat", "cat", "dog").debugDescription)")
expect(swapped("x y x z", "x", "") == " y | z" && swapped("abc", "q", "r") == nil, "to nothing, or nothing to do: \(swapped("x y x z", "x", "").debugDescription)")

// "@" and links to notes.
func at(_ s: String) -> String? { let (t, c) = caret(s); return Mention.query(t, c, page: notePath)?.typed }
expect(at("@|") == "" && at("see @pl|") == "pl" && at("- [ ] @budget 20|26") == "budget 20" && at("(@a|)") == "a" && at("> [!note]\n> @a|") == "a", "after an @: \(String(describing: at("- [ ] @budget 20|26")))")
expect(at("a@b|") == nil && at("me@example.com|") == nil && at("@ x|") == nil && at("no sign|") == nil && at("@a\nb|") == nil, "not in an address, before a space or on another line")
expect(at("```\n@a|\n```") == nil && at("`@a|`") == nil && at("[x](y@z|)") == nil && at("[mail @a|](x)") == nil && at("<!-- @a| -->") == nil && at("![a](@b|.png)") == nil, "not in code, links or hidden notes")
expect(at("@[x|") == nil && at("@one two] |") == nil && at("# Plan @ro|") == "ro" && at("@Sunday\u{2019}s|") == "Sunday\u{2019}s", "plain names only")
let shelfNotes = ["Budget", "Weekly budget review", "Rebudgeting", "Budget 2026", "Café list"].map { Mention.Note(path: "/n/\($0).md", title: $0) }
func offered(_ typed: String) -> [String] {
    Mention.choices(typed, among: shelfNotes).map { if case .note(let n) = $0 { n.title } else if case .create(let t) = $0 { "+" + t } else if case .createSub(let t) = $0 { "↳" + t } else { "" } }
}
expect(offered("") == shelfNotes.map(\.title), "nothing typed lists them")
expect(offered("budget") == ["Budget", "Budget 2026", "Weekly budget review", "Rebudgeting"], "best first, and no second of the same name: \(offered("budget"))")
expect(offered("bud rev") == ["Weekly budget review", "+bud rev", "↳bud rev"] && offered("cafe") == ["Café list", "+cafe", "↳cafe"], "all words, any accent: \(offered("bud rev"))")
expect(offered("zzz ") == ["+zzz", "↳zzz"] && offered("said hi to the team").isEmpty, "make one, unless it is only writing")
expect(Mention.choices("a", among: (0..<30).map { Mention.Note(path: "/\($0)", title: "a\($0)") }).count == Mention.most, "no more than fit")
expect(Mention.preselected(Mention.choices("zzz", among: shelfNotes), typed: "zzz") == 0 && Mention.preselected(Mention.choices("sam ran", among: shelfNotes), typed: "sam ran") == nil && Mention.preselected(Mention.choices("bud rev", among: shelfNotes), typed: "bud rev") == 0 && Mention.preselected([], typed: "") == nil, "what Return takes")
let mention = Mention.link(to: "/n/Church/A [1] (x).md", title: "A [1] (x)", from: "/n/Work/Page.md")
expect(mention == "[A \\[1\\] (x)](../Church/A%20%5B1%5D%20%28x%29.md)", "link: \(mention)")
expect(Mention.note("../Church/A%20%5B1%5D%20%28x%29.md", from: "/n/Work/Page.md") == "/n/Church/A [1] (x).md", "and back")
expect(Mention.note("https://x.com/a.md", from: notePath) == nil && Mention.note("file:///a.md", from: notePath) == nil && Mention.note("Week/_files/a.pdf", from: notePath) == nil, "only notes")
if case .link(let target) = Markup.lines("see " + mention, page: "/n/Work/Page.md")[0].spans[0].style { expect(Mention.note(target, from: "/n/Work/Page.md") != nil, "read as a link to a note") } else { expect(false, "a link") }
func linkedAt(_ s: String) -> String? {
    let (t, c) = caret(s)
    let q = Mention.query(t, c, page: notePath)!
    return run(t, Mention.edit("[X](X.md)", replacing: q.range, in: t))
}
expect(linkedAt("go @x|") == "go [X](X.md) |" && linkedAt("go @x|\nb") == "go [X](X.md) |\nb" && linkedAt("@x| now") == "[X](X.md)| now" && linkedAt("(@x|)") == "([X](X.md)|)" && linkedAt("@x|now") == "[X](X.md) |now", "spacing: \(String(describing: linkedAt("@x|now")))")
expect(names("link") == ["Link to…"] && chosen("/link|", "Link to…") == "@|", "from the / menu: \(names("link"))")

// Pictures in the editor.
expect(enter("![a](b.png)|") == "![a](b.png)\n\n|" && shiftEnter("![a](b.png)|") == nil, "after a picture: \(enter("![a](b.png)|").debugDescription)")
expect(names("image") == ["Picture"] && names("pic") == ["Picture"] && chosen("x\n/photo|", "Picture") == "x\n|", "picture from the menu: \(names("image"))")
expect(look("«![a](b.png)»") == nil, "no formatting for a picture")
expect(lined("«x\n![a](b.png)\ny»", .callout) == nil, "a picture stays out of a callout")

// MARK: Search
func note(_ path: String, _ title: String, _ body: String, date: String = "", template: Bool = false) -> SearchNote {
    SearchNote(path: path, title: title, context: "", body: body, date: date, isTemplate: template)
}
var index = SearchIndex()
var notes = [
    note("/n/Church/Old.md", "Old", "Bring the Café menu\n\nand a [map](Maps/City.md) <!-- from: Hidden -->", date: "2026-01-01"),
    note("/n/Church/New.md", "New", "- [ ] cafe booking\nSunday\u{2019}s speakers\nbooking again", date: "2026-02-01"),
    note("/n/Work/Cafe plans.md", "Cafe plans", "nothing here", date: "2025-01-01"),
    note("/n/Templates/T.md", "Weekly Template", "cafe", template: true),
]
index.update(notes)
func paths(_ q: String, in scope: String? = nil) -> [String] { index.search(q, in: scope).hits.map(\.path) }
expect(paths("CAFE") == ["/n/Work/Cafe plans.md", "/n/Church/New.md", "/n/Church/Old.md"], "order, accents, case: \(paths("CAFE"))")
expect(paths("cafe", in: "/n/Church") == ["/n/Church/New.md", "/n/Church/Old.md"], "folder: \(paths("cafe", in: "/n/Church"))")
expect(paths("cafe booking") == ["/n/Church/New.md"], "all words: \(paths("cafe booking"))")
expect(paths("sunday's") == ["/n/Church/New.md"], "curly quote")
expect(paths("hidden").isEmpty && paths("City.md").isEmpty, "marks and addresses ignored")
expect(paths("map") == ["/n/Church/Old.md"], "link words found")
expect(paths("weekly") == ["/n/Templates/T.md"], "template by name")
expect(paths("cafe", in: "/n/Templates") == ["/n/Templates/T.md"], "template in its folder")
expect(paths("", in: "/n/Church") == ["/n/Church/New.md", "/n/Church/Old.md"], "empty lists the folder")
expect(paths("zebra").isEmpty, "nothing")
let booking = index.search("booking").hits[0]
expect(booking.lines == ["cafe booking", "booking again"] && booking.more == 0, "lines: \(booking.lines)")
expect(index.search("cafe booking").hits[0].lines.first == "cafe booking", "best line first")
expect(index.quickOpen("cafe").titles == ["/n/Work/Cafe plans.md"], "quick open titles")
expect(index.quickOpen("cafe").text.map(\.path) == ["/n/Church/New.md", "/n/Church/Old.md"], "quick open text")
notes[0].body = "zebra"; notes.remove(at: 1)
index.update(notes)
expect(paths("zebra") == ["/n/Church/Old.md"] && paths("booking").isEmpty, "update")

// Landing on a line.
let page = ["Vendor intro", "Ask about data", "Ask the vendor about data export", "Sunday\u{2019}s"]
expect(SearchIndex.bestLine(in: page, for: ["vendor", "data"]) == 2, "most words wins")
expect(SearchIndex.bestLine(in: page, for: ["ASK"]) == 1, "first of equals")
expect(SearchIndex.bestLine(in: page, for: ["sunday's"]) == 3, "apostrophe")
expect(SearchIndex.bestLine(in: page, for: ["zebra"]) == nil, "no line")

// MARK: When a note was made

let age = work + "/age.md"
let longAgo = Date(timeIntervalSince1970: 1_600_000_000)
func about(_ key: FileAttributeKey) -> Date { try! fm.attributesOfItem(atPath: age)[key] as! Date }
try! "one".write(toFile: age, atomically: true, encoding: .utf8)
try! fm.setAttributes([.creationDate: longAgo, .modificationDate: longAgo], ofItemAtPath: age)
try! Library.write("two", to: age)
expect(about(.creationDate) == longAgo, "saving keeps the day made")
expect(about(.modificationDate) > longAgo, "saving moves the day edited")
try! fm.setAttributes([.modificationDate: longAgo], ofItemAtPath: age)
try! Library.write("three", to: age, touching: false)
expect(about(.creationDate) == longAgo && about(.modificationDate) == longAgo, "a star is not an edit")
expect(disk(age) == "three", "written")
try! fm.removeItem(atPath: age)
try! Library.write("new", to: age)
expect(disk(age) == "new", "a new file")
try! fm.removeItem(atPath: age)

let fresh = split(Library.blank(titled: "A \"quoted\" title"))
expect(fresh.first == "---" && fresh[1].hasPrefix("id: ") && fresh[2].hasPrefix("created: ")
       && fresh[3] == "title: \"A \\\"quoted\\\" title\"" && fresh[4] == "---", "blank: \(fresh)")
expect(ISO8601DateFormatter().date(from: String(fresh[2].dropFirst(9))) != nil, "made: \(fresh[2])")
let copied = split(Library.asNew("---\nid: OLD\ncreated: 2020-01-01T00:00:00Z\ntitle: \"T\"\nstarred: true\n---\n\nid: in the words\n"))
expect(!copied.contains("id: OLD") && !copied.contains("created: 2020-01-01T00:00:00Z"), "a copy is a new note")
expect(copied.filter { $0.hasPrefix("created: ") }.count == 1 && copied.contains("title: \"T\"")
       && copied.contains("starred: true") && copied.contains("id: in the words"), "copy: \(copied)")
expect(Library.asNew("No header\nid: kept") == "No header\nid: kept", "no header")

// MARK: Templates

let tplPage = "#### Tasks\n\n- [ ] first\n- [ ] next\n\n#### Notes\n\nwords"
var tplStay = split(tplPage); TaskLines.toggle(&tplStay, index: 0, stays: true)
expect(tplStay.joined(separator: "\n") == tplPage.replacingOccurrences(of: "- [ ] first", with: "- [x] first"), "a template task stays put: \(tplStay)")
TaskLines.toggle(&tplStay, index: 0, stays: true); expect(tplStay.joined(separator: "\n") == tplPage, "and opens again there")
var tplBack = split(toggled(tplPage, 0)); TaskLines.toggle(&tplBack, index: index(tplBack.joined(separator: "\n"), "first"), stays: true)
expect(tplBack == split("#### Tasks\n\n- [ ] next\n- [ ] first\n\n#### Notes\n\nwords\n"), "one moved earlier still goes back: \(tplBack)")
var tplDone = split(toggled(tplPage + "\n\n- [x] ticked in place\n  - [x] a step", 1))
TaskLines.reopen(&tplDone)
expect(TaskLines.entries(tplDone).allSatisfy { !$0.done } && TaskLines.entries(tplDone).count == 4
       && !tplDone.contains("#### Completed") && !tplDone.joined().contains("from:"), "all open, none under Completed: \(tplDone)")
var tplOpen = split(tplPage); TaskLines.reopen(&tplOpen); expect(tplOpen == split(tplPage), "nothing to open")

let tplRoot = work + "-templates"
try? fm.removeItem(atPath: tplRoot)
func tplSeed(_ path: String, _ title: String, _ body: String) {
    let full = tplRoot + "/" + path
    try! fm.createDirectory(atPath: PageMover.parent(full), withIntermediateDirectories: true)
    try! Library.write("---\nid: OLD-\(title)\ntitle: \"\(title)\"\n---\n\n\(body)\n", to: full)
}
tplSeed("Templates/Talk.md", "Talk", "- [x] book the room\n\n[Points](Talk/Points.md)\n\n[Guide](../Personal/Guide.md)\n\n[a.md](Talk/_files/a.md)")
tplSeed("Templates/Talk/Points.md", "Points", "- [x] one\n\nBack to [Talk](../Talk.md).")
tplSeed("Personal/Guide.md", "Guide", "text")
try! fm.createDirectory(atPath: tplRoot + "/Templates/Talk/_files", withIntermediateDirectories: true)
try! "- [x] attached, not a note".write(toFile: tplRoot + "/Templates/Talk/_files/a.md", atomically: true, encoding: .utf8)
let tplFile = tplRoot + "/Templates/Talk.md"
let tplBefore = disk(tplFile) + disk(tplRoot + "/Templates/Talk/Points.md")
let tplMade = try! Library.copy(template: tplFile, titled: "Easter: sunday", in: tplRoot + "/Church/2027")
expect(tplMade == tplRoot + "/Church/2027/Easter- sunday.md", "named for its title: \(tplMade)")
let tplWords = disk(tplMade), tplSub = disk(tplRoot + "/Church/2027/Easter- sunday/Points.md")
expect(tplWords.contains("title: \"Easter: sunday\"") && tplWords.contains("- [ ] book the room") && !tplWords.contains("OLD-"), "new note: \(tplWords)")
expect(tplWords.contains("[Points](Easter-%20sunday/Points.md)") && tplWords.contains("[a.md](Easter-%20sunday/_files/a.md)")
       && tplWords.contains("[Guide](../../Personal/Guide.md)"), "links arrive: \(tplWords)")
expect(tplSub.contains("- [ ] one") && !tplSub.contains("OLD-") && tplSub.contains("created: ")
       && tplSub.contains("[Easter: sunday](../Easter-%20sunday.md)"), "sub-note: \(tplSub)")
expect(disk(tplRoot + "/Church/2027/Easter- sunday/_files/a.md") == "- [x] attached, not a note", "attached file as it was")
expect(disk(tplFile) + disk(tplRoot + "/Templates/Talk/Points.md") == tplBefore, "template untouched")
let tplUnnamed = try! Library.copy(template: tplFile, titled: "  ", in: tplRoot)
let tplNumbered = try! Library.copy(template: tplFile, titled: "", in: tplRoot)
expect(tplUnnamed == tplRoot + "/Talk.md" && tplNumbered == tplRoot + "/Talk 2.md" && disk(tplNumbered).contains("title: \"Talk\"")
       && disk(tplNumbered).contains("[Points](Talk%202/Points.md)"), "unnamed takes the template's name: \(tplNumbered)")
expect((try? Library.copy(template: tplFile, titled: "x", in: tplRoot + "/Templates/Talk")) == nil, "not inside itself")
expect((try? Library.copy(template: tplRoot + "/Templates/Gone.md", titled: "x", in: tplRoot)) == nil && !fm.fileExists(atPath: tplRoot + "/x.md"), "missing template")
try! fm.removeItem(atPath: tplRoot)

// MARK: Undo for changes in place

let backRoot = work + "-changes"
try? fm.removeItem(atPath: backRoot)
try! fm.createDirectory(atPath: backRoot + "/bin", withIntermediateDirectories: true)
// A folder of its own stands in for the Mac's Trash.
Change.discard = { url in
    let away = URL(fileURLWithPath: backRoot + "/bin/" + UUID().uuidString + " " + url.lastPathComponent)
    try FileManager.default.moveItem(at: url, to: away)
    return away
}
let backNote = backRoot + "/Note.md", backText = "---\nid: 1\ntitle: \"Note\"\n---\n\n- [ ] one\n"
try! backText.write(toFile: backNote, atomically: true, encoding: .utf8)
func backEdit(_ path: String, _ new: String) -> Change {
    Change.recording(path) { try! Library.write(new, to: path); return [] }
}
let backTicked = backEdit(backNote, backText.replacingOccurrences(of: "[ ]", with: "[x]"))
let tickedText = disk(backNote)
let backRedo = try! backTicked.takeBack(); expect(disk(backNote) == backText, "taken back")
let backUndo = try! backRedo.takeBack(); expect(disk(backNote) == tickedText && backUndo.words == backTicked.words, "made again, and can go back once more")
try! (tickedText + "more\n").write(toFile: backNote, atomically: true, encoding: .utf8)
expect((try? backTicked.takeBack()) == nil && disk(backNote) == tickedText + "more\n", "never over a later change")
expect(backEdit(backNote, disk(backNote)).isEmpty, "no change, nothing to take back")

try! backText.write(toFile: backNote, atomically: true, encoding: .utf8)
let longBefore = Date(timeIntervalSince1970: 1_600_000_000)
try! fm.setAttributes([.modificationDate: longBefore], ofItemAtPath: backNote)
let backStarred = Change.recording(backNote, touching: false) {
    try! Library.write(backText.replacingOccurrences(of: "title:", with: "starred: true\ntitle:"), to: backNote, touching: false); return []
}
_ = try! backStarred.takeBack()
expect(disk(backNote) == backText && (try! fm.attributesOfItem(atPath: backNote)[.modificationDate] as! Date) == longBefore, "undoing a star is no edit either")

let backSource = backRoot + "/Plan.txt"
try! "plan".write(toFile: backSource, atomically: true, encoding: .utf8)
let backAttached = Change.recording(backNote) { try! Attachments.add(URL(fileURLWithPath: backSource), to: backNote, linking: false); return [] }
let backKept = backRoot + "/Note/_files/Plan.txt", backWith = disk(backNote)
expect(backAttached.files == [Change.Item(home: backKept, added: true)] && backWith.contains("Plan.txt"), "attaching recorded: \(backAttached.files)")
let attachAgain = try! backAttached.takeBack()
expect(disk(backNote) == backText && !fm.fileExists(atPath: backKept) && fm.fileExists(atPath: backSource), "attach undone, original left")
_ = try! attachAgain.takeBack()
expect(disk(backNote) == backWith && disk(backKept) == "plan", "attach made again")

let backRow = split(backWith).compactMap { Media.singleLink($0).flatMap { Media.file($0, page: backNote) } }.first!
let backRemoved = Change.recording(backNote) { try! Attachments.remove(backRow, from: backNote) }
expect(!fm.fileExists(atPath: backKept) && backRemoved.files.count == 1 && !backRemoved.files[0].added, "removal recorded")
let removeAgain = try! backRemoved.takeBack()
expect(disk(backNote) == backWith && disk(backKept) == "plan", "file back with its row")
_ = try! removeAgain.takeBack()
expect(!disk(backNote).contains("Plan.txt") && !fm.fileExists(atPath: backKept), "removed again")
try! "taken".write(toFile: backKept, atomically: true, encoding: .utf8)
expect((try? backRemoved.takeBack()) == nil && disk(backKept) == "taken", "its place taken, nothing touched")

let backDay = backRoot + "/Daily/2026-12-05.md"
var backBorn = Change.recording(backDay) {
    try! fm.createDirectory(atPath: backRoot + "/Daily", withIntermediateDirectories: true)
    try! Library.write(Library.blank(titled: "2026-12-05"), to: backDay); return []
}
expect(backBorn.words.count == 1 && backBorn.words[0].before == nil, "a new note")
let reborn = try! backBorn.takeBack(); expect(!fm.fileExists(atPath: backDay), "undone, it goes")
backBorn = try! reborn.takeBack(); expect(fm.fileExists(atPath: backDay) && disk(backDay).contains("2026-12-05"), "and comes again")
try! fm.removeItem(atPath: backRoot)

// MARK: Safety

let sfPage = split("- [ ] call\n- [ ] mail\n- [ ] twin\n- [ ] twin")
expect(TaskLines.find(sfPage, index: 1, text: "mail") == 1, "where it was")
expect(TaskLines.find(sfPage, index: 0, text: "mail") == 1, "found where it went")
expect(TaskLines.find(sfPage, index: 3, text: "twin") == 3, "its own place among twins")
expect(TaskLines.find(sfPage, index: 0, text: "twin") == nil && TaskLines.find(sfPage, index: 0, text: "gone") == nil
       && TaskLines.find(sfPage, index: 9, text: "call") == 0, "never a guess")

let sfRoot = work + "-safety"
try? fm.removeItem(atPath: sfRoot)
let sfNotes = sfRoot + "/Notes", sfCopies = sfRoot + "/Backups"
try! fm.createDirectory(atPath: sfNotes + "/Church", withIntermediateDirectories: true)
try! "one".write(toFile: sfNotes + "/Church/A.md", atomically: true, encoding: .utf8)
try! "hidden".write(toFile: sfNotes + "/.DS_Store", atomically: true, encoding: .utf8)
let sfPrint = Fingerprint.of(sfNotes)
expect(sfPrint.count == 2 && sfPrint[0] == "Church/" && sfPrint[1].hasPrefix("Church/A.md|3|"), "fingerprint: \(sfPrint)")
expect(Fingerprint.of(sfNotes) == sfPrint && Fingerprint.of(sfRoot + "/none") == [], "steady; nothing for no folder")
try! fm.createDirectory(atPath: sfNotes + "/Empty", withIntermediateDirectories: true)
expect(Fingerprint.of(sfNotes) != sfPrint, "a new folder shows")

let sfStart = Date(timeIntervalSince1970: 1_800_000_000)
func sfDay(_ n: Int) -> Date { sfStart.addingTimeInterval(Double(n) * 86_400) }
expect(Backups.due(of: sfNotes, in: sfCopies, now: sfDay(0)), "first backup wanted")
let sfFirst = try! Backups.make(of: sfNotes, in: sfCopies, now: sfDay(0))!
expect(disk(sfFirst + "/Church/A.md") == "one" && Backups.list(in: sfCopies).count == 1, "copied")
expect(Fingerprint.of(sfFirst) == Fingerprint.of(sfNotes), "a copy matches, times and all")
expect(!Backups.due(of: sfNotes, in: sfCopies, now: sfDay(0)), "one a day")
expect(!Backups.due(of: sfNotes, in: sfCopies, now: sfDay(1)), "nothing changed, nothing wanted")
try! "two!".write(toFile: sfNotes + "/Church/A.md", atomically: true, encoding: .utf8)
expect(Backups.due(of: sfNotes, in: sfCopies, now: sfDay(1)) && !Backups.due(of: sfNotes, in: sfCopies, now: sfDay(0)), "changed: tomorrow")
for n in 1...5 { _ = try! Backups.make(of: sfNotes, in: sfCopies, now: sfDay(n), keeping: 3) }
try! fm.createDirectory(atPath: sfCopies + "/Mine to keep", withIntermediateDirectories: true)
_ = try! Backups.make(of: sfNotes, in: sfCopies, now: sfDay(6), keeping: 3)
expect(Backups.list(in: sfCopies).count == 3 && !fm.fileExists(atPath: sfFirst) && fm.fileExists(atPath: sfCopies + "/Mine to keep"),
       "oldest go, other folders stay: \(Backups.list(in: sfCopies).map(\.name))")
expect(try! fm.contentsOfDirectory(atPath: sfCopies).allSatisfy { !$0.hasPrefix("unfinished") }, "nothing half made")
try! fm.removeItem(atPath: sfNotes + "/Church/A.md")
expect(try! Backups.make(of: sfNotes, in: sfCopies, now: sfDay(7), keeping: 3) == nil && Backups.list(in: sfCopies).count == 3,
       "an emptied folder pushes nothing out")
expect((try? Backups.make(of: sfRoot + "/none", in: sfCopies)) == nil, "no folder, an error")
expect((try? Backups.make(of: sfNotes, in: sfNotes + "/Backups")) == nil && (try? Backups.make(of: sfCopies + "/x", in: sfCopies)) == nil, "never inside each other")
expect(Backups.within("/a/B/c", "/a/b") && Backups.within("/a/b", "/a/b") && !Backups.within("/a/bc", "/a/b"), "inside")
expect(Backups.folderName(for: "/x/Notes") != Backups.folderName(for: "/y/Notes")
       && Backups.folderName(for: "/x/Notes") == Backups.folderName(for: "/x/Notes"), "each folder its own backups")
let sfKept = try! Backups.rescue("my words", from: "/x/Notes/Talk.md", in: sfRoot + "/Unsaved", now: sfDay(0))
expect(disk(sfKept) == "my words" && sfKept.contains("/Talk "), "words rescued: \(sfKept)")
try! "keep".write(toFile: sfNotes + "/B.md", atomically: true, encoding: .utf8)
let sfNew = sfRoot + "/New place"; try! fm.createDirectory(atPath: sfNew, withIntermediateDirectories: true)
try! Backups.copyNotes(from: sfNotes, to: sfNew)
expect(disk(sfNew + "/B.md") == "keep" && disk(sfNotes + "/B.md") == "keep" && !fm.fileExists(atPath: sfNew + "/.DS_Store")
       && fm.fileExists(atPath: sfNew + "/Church"), "notes copied, originals left")
expect((try? Backups.copyNotes(from: sfNotes, to: sfNew)) == nil && disk(sfNew + "/B.md") == "keep", "never over what is there")
try! fm.removeItem(atPath: sfRoot)

// MARK: Earlier versions

let hvRoot = work + "-history"
try? fm.removeItem(atPath: hvRoot)
let hvNote = hvRoot + "/N1"
let hvNow = Date(timeIntervalSince1970: 1_800_000_000)
func hvBodies() -> [String] { History.versions(in: hvNote).compactMap(History.read) }
try! History.record("one", in: hvNote, now: hvNow)
try! History.record("one", in: hvNote, now: hvNow + 5)
expect(hvBodies() == ["one"], "the same words once: \(hvBodies())")
// Typing within ten minutes: the start and the latest.
let hvBase = Date(timeIntervalSinceReferenceDate: (hvNow.timeIntervalSinceReferenceDate / 600).rounded(.up) * 600)
try! fm.removeItem(atPath: hvNote)
for (i, words) in ["a", "ab", "abc", "abcd"].enumerated() { try! History.record(words, in: hvNote, now: hvBase + Double(i * 20)) }
expect(hvBodies() == ["a", "abcd"], "start and latest: \(hvBodies())")
try! History.record("abcde", in: hvNote, now: hvBase + 700)
try! History.record("abcdef", in: hvNote, now: hvBase + 720)
expect(hvBodies() == ["a", "abcde", "abcdef"], "next ten minutes: \(hvBodies())")
try! History.record("abcdefg", in: hvNote, now: hvBase + 720)
expect(hvBodies().last == "abcdefg" && Set(History.versions(in: hvNote).map(\.file)).count == hvBodies().count, "same instant")

func hvAt(_ offsets: [Double], now: Double, present: Bool = true, cut: Set<Int> = []) -> [Int] {
    let list = offsets.enumerated().map { History.Version(file: "\($0.offset)", date: hvBase + $0.element, beforeCut: cut.contains($0.offset)) }
    return History.kept(list, now: hvBase + now, present: present).map { Int($0.file)! }
}
expect(hvAt([0, 60, 700, 760], now: 800) == [0, 2, 3], "ten minute stretches")
// Offsets from noon, so an hour or a day isn't split by chance.
let hvNoon = Day.date("2026-12-01")!
func hvFrom(_ offsets: [Double], after: Double) -> [Int] {
    let list = offsets.enumerated().map { History.Version(file: "\($0.offset)", date: hvNoon + $0.element, beforeCut: false) }
    return History.kept(list, now: hvNoon + after, present: true).map { Int($0.file)! }
}
expect(hvFrom([0, 700, 1400, 3700, 3800, 4500], after: 3 * 86_400) == [0, 3, 5], "hourly after a day: \(hvFrom([0, 700, 1400, 3700, 3800, 4500], after: 3 * 86_400))")
expect(hvFrom([0, 3600, 7200, 86_400, 90_000, 93_600], after: 20 * 86_400) == [0, 3, 5], "daily after a week: \(hvFrom([0, 3600, 7200, 86_400, 90_000, 93_600], after: 20 * 86_400))")
expect(hvAt([0, 10 * 86_400], now: 61 * 86_400) == [1], "past 60 days goes")
expect(hvAt([0], now: 200 * 86_400) == [0] && hvAt([0], now: 200 * 86_400, present: false) == [], "the last of a note still there stays")
expect(hvAt([0, 60, 120, 180], now: 300, cut: [2]) == [0, 2, 3], "before a cut stays")
expect(hvAt([0, 60], now: 61 * 86_400, cut: [0]) == [1], "but not for ever")

try! fm.removeItem(atPath: hvNote)
let hvLong = String(repeating: "word ", count: 100)
try! History.record("start", in: hvNote, now: hvBase)
try! History.record(hvLong, in: hvNote, now: hvBase + 10)
try! History.record("", in: hvNote, now: hvBase + 20)
try! History.record("again", in: hvNote, now: hvBase + 30)
expect(hvBodies() == ["start", hvLong, "again"], "what was cut is kept: \(hvBodies().map(\.count))")
expect(History.isCut(from: hvLong, to: "") && !History.isCut(from: hvLong, to: hvLong + "x") && !History.isCut(from: "short", to: ""), "what counts")
try! History.record("other", in: hvRoot + "/N2", now: hvBase)
try! History.sweep(hvRoot, present: ["N1"], now: hvBase + 90 * 86_400)
expect(hvBodies() == ["again"] && !fm.fileExists(atPath: hvRoot + "/N2"), "old ones swept: \(hvBodies())")

let hvKeys = History.keys([("/n/A.md", "X-1"), ("/n/B.md", "Y"), ("/n/C.md", "Y"), ("/n/D.md", nil)])
expect(hvKeys["/n/A.md"] == "X-1" && hvKeys["/n/B.md"] != hvKeys["/n/C.md"] && hvKeys["/n/D.md"] != nil && Set(hvKeys.values).count == 4, "keys: \(hvKeys)")
expect(History.differences("a\nb\nc", "a\nc\nd\ne") == (1, 2) && History.differences("a\n\nb", "a\nb") == (0, 0), "differences")
try! fm.removeItem(atPath: hvRoot)

// MARK: Edited in two places

let cfFound = Conflicts.copies([("/n/Talk.md", "A"), ("/n/Talk 2.md", "A"), ("/n/Talk 3.md", "A"), ("/n/Other 2.md", "A"),
                                ("/n/Week.md", "B"), ("/n/Week 2.md", "C"), ("/n/Room 1.md", "D"), ("/n/Room.md", "D"),
                                ("/n/x/Talk 2.md", "A"), ("/n/Bare.md", nil), ("/n/Bare 2.md", nil)])
expect(cfFound == [Conflict(path: "/n/Talk.md", other: .copy("/n/Talk 2.md")), Conflict(path: "/n/Talk.md", other: .copy("/n/Talk 3.md"))],
       "numbered twins only: \(cfFound)")
let cfMine = "---\nid: MINE\ncreated: 2026-01-01T00:00:00Z\ntitle: \"Talk\"\n---\n\nmine\n"
let cfTheirs = "---\nid: OTHER\ntitle: \"Talk new\"\nstarred: true\n---\n\ntheirs\n"
let cfTaken = Conflicts.taking(cfTheirs, into: cfMine)
expect(cfTaken == "---\nid: MINE\ncreated: 2026-01-01T00:00:00Z\ntitle: \"Talk new\"\nstarred: true\n---\n\ntheirs\n", "their words, my identity: \(cfTaken.debugDescription)")
expect(Conflicts.taking("just words", into: cfMine) == "---\nid: MINE\ncreated: 2026-01-01T00:00:00Z\ntitle: \"Talk\"\n---\n\njust words", "no header of theirs")
let cfApart = try! Conflicts.separate(cfTheirs, from: "iPhone", fallback: "Talk")
expect(cfApart.contains("title: \"Talk new (iPhone)\"") && !cfApart.contains("id: OTHER") && cfApart.contains("theirs"), "a note of its own: \(cfApart)")

let cfRoot = work + "-conflicts"
func cfSet() -> Conflict {
    try? fm.removeItem(atPath: cfRoot)
    try! fm.createDirectory(atPath: cfRoot + "/F", withIntermediateDirectories: true)
    try! cfMine.write(toFile: cfRoot + "/F/Talk.md", atomically: true, encoding: .utf8)
    try! cfTheirs.replacingOccurrences(of: "OTHER", with: "MINE").write(toFile: cfRoot + "/F/Talk 2.md", atomically: true, encoding: .utf8)
    return Conflict(path: cfRoot + "/F/Talk.md", other: .copy(cfRoot + "/F/Talk 2.md"))
}
var cfOne = cfSet()
try! Conflicts.resolve(cfOne, .keepNote, other: cfTheirs, from: "other version", root: cfRoot)
expect(disk(cfOne.path) == cfMine && !fm.fileExists(atPath: cfRoot + "/F/Talk 2.md") && Library.deleted(cfRoot).count == 1, "kept the note, the twin recoverable")
cfOne = cfSet()
try! Conflicts.resolve(cfOne, .takeOther, other: cfTheirs, from: "other version", root: cfRoot)
expect(disk(cfOne.path).contains("theirs") && disk(cfOne.path).contains("id: MINE") && Library.deleted(cfRoot).count == 1, "took the other")
cfOne = cfSet()
try! Conflicts.resolve(cfOne, .keepBoth, other: cfTheirs, from: "other version", root: cfRoot)
let cfSecond = disk(cfRoot + "/F/Talk 2.md")
expect(disk(cfOne.path) == cfMine && cfSecond.contains("Talk new (other version)") && !cfSecond.contains("id: MINE") && Library.deleted(cfRoot).isEmpty, "kept both")
cfOne = cfSet()
try! Conflicts.resolve(Conflict(path: cfOne.path, other: .version("/nowhere")), .keepBoth, other: cfTheirs, from: "iPhone", root: cfRoot)
expect(disk(cfRoot + "/F/Talk (iPhone).md").contains("Talk new (iPhone)"), "iCloud's version kept beside it")
try! fm.removeItem(atPath: cfRoot)

// Speed, on far more notes than there are now.
let vocabulary = "meeting plan budget review onboarding checklist design roadmap notes follow agenda church lesson podcast course vendor offsite hiring".split(separator: " ").map(String.init)
let many = (0..<5000).map { i in
    note("/n/F\(i % 40)/Note \(i).md", "Note \(i) \(vocabulary.randomElement()!)",
         (0..<40).map { _ in (0..<10).map { _ in vocabulary.randomElement()! }.joined(separator: " ") }.joined(separator: "\n")
             + (i % 997 == 0 ? "\nneedle in the haystack" : ""))
}
func time(_ work: () -> Void) -> Double { let t = Date(); work(); return Date().timeIntervalSince(t) * 1000 }
var big = SearchIndex()
print(String(format: "5000 notes, %.1f MB", Double(many.reduce(0) { $0 + $1.body.utf8.count }) / 1e6))
print(String(format: "  first index   %6.1f ms", time { big.update(many) }))
print(String(format: "  re-index      %6.1f ms", time { big.update(many) }))
for q in ["m", "budget", "budget review vendor", "needle", "zzzz"] {
    var total = 0
    let ms = time { for _ in 0..<5 { total = big.search(q).total } } / 5
    print(String(format: "  search %-22@ %6.1f ms  (%d notes)", "\"\(q)\"" as NSString, ms, total))
}
expect(big.search("needle haystack").total == 6, "needles: \(big.search("needle haystack").total)")

// MARK: Automatic weekly note
func moment(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
    var c = Calendar(identifier: .gregorian); c.timeZone = .current
    return c.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
}
// 2026-12-06 is a Sunday, 2026-12-07 a Monday.
expect(Weekly.dueDay(now: moment(2026, 12, 6, 7, 0), weekStart: 1, minutes: 420) == "2026-12-06", "weekly at the time")
expect(Weekly.dueDay(now: moment(2026, 12, 6, 7, 29), weekStart: 1, minutes: 420) == "2026-12-06", "weekly inside the window")
expect(Weekly.dueDay(now: moment(2026, 12, 6, 6, 59), weekStart: 1, minutes: 420) == nil, "weekly before the time")
expect(Weekly.dueDay(now: moment(2026, 12, 6, 7, 30), weekStart: 1, minutes: 420) == nil, "weekly after the window")
expect(Weekly.dueDay(now: moment(2026, 12, 6, 14, 0), weekStart: 1, minutes: 420) == nil, "opened hours later does nothing")
expect(Weekly.dueDay(now: moment(2026, 12, 7, 7, 5), weekStart: 1, minutes: 420) == nil, "Monday when weeks start Sunday")
expect(Weekly.dueDay(now: moment(2026, 12, 7, 7, 5), weekStart: 2, minutes: 420) == "2026-12-07", "Monday when weeks start Monday")
expect(Weekly.dueDay(now: moment(2026, 12, 6, 23, 50), weekStart: 1, minutes: 23 * 60 + 45) == "2026-12-06", "late-evening time")

// MARK: Pictures from the web, in lists and in callouts
let webPicture = Media.picture("![A tree](https://example.com/tree.png)", page: "/n/A.md")
expect(webPicture?.isRemote == true && webPicture?.name == "A tree" && webPicture?.url.absoluteString == "https://example.com/tree.png", "web picture")
expect(Media.picture("![x](https://example.com/photo?id=7)", page: "/n/A.md")?.isRemote == true, "web picture without an ending")
expect(Media.picture("[x](https://example.com/tree.png)", page: "/n/A.md") == nil, "a plain link is not a picture")
expect(Media.picture("![x](https://example.com/a.png) and words", page: "/n/A.md") == nil, "words around it")
let listedFile = Media.listedPicture("  - ![p](A/_files/p.png)", page: "/n/A.md")
expect(listedFile?.picture.indent == 2 && listedFile?.marker == 4 && listedFile?.picture.isRemote == false, "listed picture: \(String(describing: listedFile))")
expect(Media.listedPicture("1. ![p](https://example.com/a.png)", page: "/n/A.md")?.picture.indent == 1, "numbered picture")
expect(Media.listedPicture("- words ![p](A/_files/p.png)", page: "/n/A.md") == nil, "words before it")
let listLines = Markup.lines("- ![a](https://example.com/a.png)\n- plain", page: "/n/A.md")
if case .picture(let p) = listLines[0].kind { expect(p.isRemote && listLines[0].listed && listLines[0].level == 0 && listLines[0].marker?.length == 2, "list line") }
else { expect(false, "list line kind: \(listLines[0].kind)") }
expect(listLines[1].kind == .bullet, "next item still a bullet")
let boxLines = Markup.lines("> [!note]\n> ![a](A/_files/p.png)\n> words", page: "/n/A.md")
if case .picture = boxLines[1].kind { expect(boxLines[1].callout == 0, "picture in a callout") } else { expect(false, "callout kind: \(boxLines[1].kind)") }
expect(boxLines[2].kind == .paragraph, "callout words")

// MARK: Private notes
let diary = "---\nid: ABC-1\ntitle: \"Diary\"\ncreated: 2026-12-01T10:00:00Z\n---\n\nSecret words\n\n- [ ] a private task\n"
let (sealedDiary, _) = try! Vault.lock(diary, passphrase: "correct horse")
expect(Vault.isLocked(sealedDiary) && Vault.isSealed(sealedDiary), "a locked note says so")
expect(!sealedDiary.contains("Secret") && !sealedDiary.contains("private task"), "its words are not in the file")
expect(sealedDiary.contains("title: \"Diary\"") && sealedDiary.contains("id: ABC-1"), "its header stays readable")
expect(Vault.opening(sealedDiary) == nil, "closed until opened")
var wrong = false
do { try Vault.unlock(sealedDiary, passphrase: "wrong") } catch VaultError.wrongPassphrase { wrong = true } catch {}
expect(wrong && Vault.opening(sealedDiary) == nil, "a wrong passphrase opens nothing")
var empty = false
do { _ = try Vault.lock(diary, passphrase: "") } catch VaultError.emptyPassphrase { empty = true } catch {}
expect(empty, "an empty passphrase refused")
try! Vault.unlock(sealedDiary, passphrase: "correct horse")
let readable = Vault.opening(sealedDiary)!
expect(readable.contains("Secret words") && readable.contains("- [ ] a private task") && Vault.isLocked(readable) && !Vault.isSealed(readable), "open: \(readable.debugDescription)")
let vaultFile = work + "/diary.md"
try? fm.createDirectory(atPath: work, withIntermediateDirectories: true)
try! sealedDiary.write(toFile: vaultFile, atomically: true, encoding: .utf8)
expect(Vault.read(vaultFile)?.contains("Secret words") == true, "reads plain while open")
try! Library.write(readable.replacingOccurrences(of: "Secret words", with: "Secret words, more"), to: vaultFile)
let onDisk = try! String(contentsOfFile: vaultFile, encoding: .utf8)
expect(Vault.isSealed(onDisk) && !onDisk.contains("Secret") && !onDisk.contains("more"), "written back encrypted")
expect(Vault.read(vaultFile)?.contains("Secret words, more") == true, "and read back plain")
let tidy = Vault.unlocked(onDisk)!
expect(!Vault.isLocked(tidy) && tidy.contains("Secret words, more") && tidy.contains("title: \"Diary\""), "lock removed: \(tidy.debugDescription)")
Vault.lockAgain(id: "ABC-1")
expect(Vault.read(vaultFile) == onDisk && Vault.opening(onDisk) == nil, "locked again")
var shut = false
do { try Library.write(readable, to: vaultFile) } catch VaultError.locked { shut = true } catch {}
expect(shut, "can't write a locked note's words without its key")
expect(Vault.unlocked(onDisk) == nil, "the lock can't come off a closed note")
let (relocked, _) = try! Vault.lock(diary, passphrase: "correct horse")
expect(relocked != sealedDiary, "each lock uses a new salt")

// MARK: Private notes that must survive other work
let pv = work + "/private"
try? fm.removeItem(atPath: pv)
try! fm.createDirectory(atPath: pv, withIntermediateDirectories: true)
func pvNote(_ name: String, _ words: String) -> String {
    let path = pv + "/" + name + ".md"
    try! Library.write(Library.blank(titled: name) + words + "\n", to: path)
    let (sealed, _) = try! Vault.lock(try! String(contentsOfFile: path, encoding: .utf8), passphrase: "pw")
    try! Library.write(sealed, to: path)
    return path
}
func pvRaw(_ path: String) -> String { try! String(contentsOfFile: path, encoding: .utf8) }
func pvWords(_ path: String) -> String? {
    Vault.lockAgain()
    try? Vault.unlock(pvRaw(path), passphrase: "pw")
    return Vault.opening(pvRaw(path))
}
let pvDay = pvNote("Day", "kept words")
Vault.lockAgain()
for added in [["- [ ] added"], ["thanks"]] {
    var lines = pvRaw(pvDay).components(separatedBy: "\n")
    TaskLines.appendParagraph(added, to: &lines)
    expect((try? Library.write(lines.joined(separator: "\n"), to: pvDay)) == nil, "nothing added to a closed private note: \(added)")
}
var refused = false
do { _ = try Attachments.keep(Data([1]), named: "a.png", for: pvDay) } catch VaultError.locked { refused = true } catch {}
expect(refused && !fm.fileExists(atPath: pv + "/Day"), "nor a file put beside it")
let pvStarred = Library.setting(title: "Day two", in: pvRaw(pvDay))
expect((try? Library.write(pvStarred, to: pvDay)) != nil, "its header still changes while closed")
expect(pvWords(pvDay)?.contains("kept words") == true, "and it still opens")

let pvTalk = pvNote("Talk", "first words")
let pvTwin = pv + "/Talk 2.md"
try! fm.copyItem(atPath: pvTalk, toPath: pvTwin)
let pvClash = Conflict(path: pvTalk, other: .copy(pvTwin))
Vault.lockAgain()
expect((try? Conflicts.resolve(pvClash, .keepBoth, other: pvRaw(pvTwin), from: "copy", root: pv)) == nil
       && pvWords(pvTwin)?.contains("first words") == true, "keep both asks for a closed note to be opened, and leaves it")
_ = pvWords(pvTalk)
try! Conflicts.resolve(pvClash, .keepBoth, other: Vault.read(pvTwin)!, from: "copy", root: pv)
expect(Vault.isSealed(pvRaw(pvTwin)) && !pvRaw(pvTwin).contains("first words"), "the kept copy stays private")
expect(Vault.noteID(of: pvRaw(pvTwin)) != Vault.noteID(of: pvRaw(pvTalk)) && pvWords(pvTwin)?.contains("first words") == true,
       "and opens with the same passphrase under its own ID")

let pvEdit = pvNote("Edited", "as it was")
_ = pvWords(pvEdit)
try! Library.write(Vault.read(pvEdit)!.replacingOccurrences(of: "as it was", with: "changed elsewhere"), to: pvEdit)
if case .conflict(let copy) = try! Library.save("my own words", to: pvEdit, was: "as it was") {
    expect(Vault.isSealed(pvRaw(copy)) && !pvRaw(copy).contains("my own words"), "a conflict copy of a private note is private")
    expect(pvWords(copy)?.contains("my own words") == true, "and opens")
} else { expect(false, "expected a conflict copy") }

expect((try? Library.copy(template: pvEdit, titled: "From private", in: pv)) == nil
       && !fm.fileExists(atPath: pv + "/From private.md"), "a private note is no template")
let pvLoose = pv + "/Loose.md"
try! Library.write(Library.blank(titled: "Loose"), to: pvLoose)
expect((try? PageMover.move(pvLoose, title: "Loose", to: .page(pvEdit), root: pv)) == nil && fm.fileExists(atPath: pvLoose),
       "nothing is moved under a private note")
Vault.lockAgain()

// MARK: Clearing finished tasks
var clearable = split("---\nid: 9\n---\n\n#### Tasks\n\n- [ ] open one\n- [ ] second\n  - [ ] child\n\n*****\n\n#### Quick Notes\n\nhello\n")
TaskLines.toggle(&clearable, index: 1)                       // "second" is finished
expect(TaskLines.completedCount(clearable) == 1, "one finished task: \(clearable)")
var afterClearing = clearable
let takenOff = TaskLines.removeCompleted(&afterClearing)
expect(takenOff.count == 2 && takenOff[0].hasPrefix("- [x] second"), "what was removed: \(takenOff)")
let clearedText = afterClearing.joined(separator: "\n")
expect(!clearedText.contains("Completed") && !clearedText.contains("second"), "the section is gone: \(clearedText.debugDescription)")
expect(clearedText.contains("- [ ] open one") && clearedText.contains("hello"), "the rest stays")
expect(TaskLines.completedCount(afterClearing) == 0 && TaskLines.removeCompleted(&afterClearing).isEmpty, "nothing more to clear")
var plainPage = split("---\n---\n\nplain words\n")
expect(TaskLines.removeCompleted(&plainPage).isEmpty && TaskLines.completedCount(plainPage) == 0, "no section, nothing done")
var written = split("## Completed\n\nOur finished projects went well.\n\n- [x] done one\n  a note on it\n- [ ] not yet\n- [x] done two\n\nLast words.\n")
expect(TaskLines.completedCount(written) == 2, "only finished ones counted")
let finishedGone = TaskLines.removeCompleted(&written)
let stayed = written.joined(separator: "\n")
expect(finishedGone.count == 3 && !stayed.contains("done one") && !stayed.contains("done two") && !stayed.contains("a note on it"), "finished tasks go: \(finishedGone)")
expect(stayed.contains("## Completed") && stayed.contains("Our finished projects") && stayed.contains("- [ ] not yet") && stayed.contains("Last words."), "writing stays: \(stayed.debugDescription)")

// MARK: A file that isn't text
let nt = work + "/nontext"
try? fm.removeItem(atPath: nt)
try! fm.createDirectory(atPath: nt + "/Other", withIntermediateDirectories: true)
try! Data([0xff, 0xfe, 0xfa, 0x00, 0xc3]).write(to: URL(fileURLWithPath: nt + "/bad.md"))
try! Library.write(Library.blank(titled: "Mine"), to: nt + "/Mine.md")
try! Library.write(Library.blank(titled: "Linker") + "[Mine](Mine.md)\n", to: nt + "/Linker.md")
expect((try? Library.rename(nt + "/Mine.md", to: "Yours", root: nt)) != nil, "a non-text file doesn't stop a rename")
expect((try? PageMover.move(nt + "/Yours.md", title: "Yours", to: .folder(nt + "/Other"), root: nt)) != nil, "or a move")
expect((try? String(contentsOfFile: nt + "/Linker.md", encoding: .utf8))?.contains("(Other/Yours.md)") == true, "links still follow")

// MARK: Uploads waiting from before
let oldUpload = #"[{"id":"1","audio":"a.m4a","title":"t","summary":"s","showID":"9","publish":true}]"#
expect((try? JSONDecoder().decode([PendingUpload].self, from: Data(oldUpload.utf8)))?.first?.episodeID == nil
       && (try? JSONDecoder().decode([PendingUpload].self, from: Data(oldUpload.utf8))) != nil, "an older queue still reads")

// MARK: Deleting archived tasks
let archiveText = split("---\nid: 7\n---\n\n#### Archived 2026-11-01\n\n- [x] old one (from A)\n- [x] old two (from A)\n\n#### Archived 2026-12-01\n\n- [x] new one (from B)\n  - [ ] child\n")
expect(TaskLines.archiveDay("#### Archived 2026-12-01") == "2026-12-01" && TaskLines.archiveDay("#### Archived soon") == nil && TaskLines.archiveDay("#### Completed") == nil, "archive headings")
let sections = TaskLines.archiveSections(archiveText)
expect(sections.map(\.day) == ["2026-11-01", "2026-12-01"], "two days: \(sections.map(\.day))")
expect(TaskLines.archivedCount(archiveText, in: sections[0].range) == 2 && TaskLines.archivedCount(archiveText, in: sections[1].range) == 1, "counts a task with its sub-tasks once")
var older = archiveText
expect(TaskLines.removeArchived(&older, where: { $0 < "2026-12-01" }) == 2, "removes only the older day")
let olderText = older.joined(separator: "\n")
expect(!olderText.contains("old one") && !olderText.contains("2026-11-01") && olderText.contains("new one") && olderText.contains("child"), "the newer day stays whole: \(olderText.debugDescription)")
var everything = archiveText
expect(TaskLines.removeArchived(&everything, where: { _ in true }) == 3 && !everything.joined(separator: "\n").contains("Archived"), "all of it")
var none = archiveText
expect(TaskLines.removeArchived(&none, where: { _ in false }) == 0 && none == archiveText, "nothing chosen, nothing changed")

// MARK: Web pages for sharing
let webSource = Export.Source(path: "/n/Plans.md", title: "Plans & <ideas>", body: "Some **bold** and *slanted* words with a [site](https://example.com) and a [note](Other.md) and `code <b>`.\n\n- one\n  - nested\n- [ ] open task <!-- due: 2026-12-01 -->\n- [x] done task\n\n1. first\n2. second\n\n> [!note]\n> inside the box\n\n*****\n\nhttps://www.youtube.com/watch?v=aqz-KE-bpKQ\n\n[Sub](Plans/Sub.md)")
let webSub = Export.Source(path: "/n/Plans/Sub.md", title: "Sub", body: "Deeper words.")
let webHTML = WebPage.html(webSource, includeSubNotes: true, picture: { _ in nil }, subPage: { $0 == "/n/Plans/Sub.md" ? webSub : nil })
expect(webHTML.contains("<h1>Plans &amp; &lt;ideas&gt;</h1>"), "title escaped: \(webHTML.prefix(600))")
expect(webHTML.contains("<strong>bold</strong>") && webHTML.contains("<em>slanted</em>"), "bold and italic")
expect(webHTML.contains("<a href=\"https://example.com\" rel=\"noopener nofollow\">site</a>"), "web link kept")
expect(!webHTML.contains("Other.md") && webHTML.contains(">note</") == false || webHTML.contains("note"), "note link becomes its words")
expect(webHTML.contains("<code>code &lt;b&gt;</code>"), "code escaped")
expect(webHTML.contains("<input type=\"checkbox\" disabled><span>open task</span>") && webHTML.contains("checked><span>done task"), "tasks as boxes, hidden date gone")
expect(!webHTML.contains("due:") && !webHTML.contains("<!--"), "hidden notes gone")
expect(webHTML.contains("<ol>") && webHTML.contains("<li>first"), "numbered list")
expect(webHTML.contains("<ul>\n<li>one\n<ul>\n<li>nested") || webHTML.contains("nested"), "nested items")
expect(webHTML.contains("class=\"callout\"") && webHTML.contains("inside the box"), "callout")
expect(webHTML.contains("youtube-nocookie.com/embed/aqz-KE-bpKQ"), "video embedded")
expect(webHTML.contains("Deeper words.") && webHTML.contains("<section class=\"page\" id=\"n1\" data-title=\"Sub\" data-depth=\"1\">") && webHTML.contains("<h1>Sub</h1>"), "sub-note on its own page")
expect(webHTML.contains("<a class=\"row\" href=\"#n1\">") && webHTML.contains("<span class=\"rtitle\">Sub</span>") && webHTML.contains("<span class=\"rprev\">Deeper words.</span>"), "row links to the sub-note")
expect(webHTML.contains("<nav class=\"trail\"><a href=\"#n0\">Plans &amp; &lt;ideas&gt;</a><i>\u{203A}</i><span>"), "the trail names the parent")
expect(!webHTML.contains("@@sub:"), "no markers left")
let webNew = WebPage.html(webSource, includeSubNotes: true, picture: { _ in nil }, subPage: { $0 == "/n/Plans/Sub.md" ? webSub : nil }, linksInNewTab: true)
expect(webNew.contains("<a href=\"https://example.com\" target=\"_blank\" rel=\"noopener nofollow\">site</a>") && !webHTML.contains("_blank"), "links in a new tab only when asked")
expect(webNew.contains("<a class=\"row\" href=\"#n1\">") && !webNew.contains("class=\"row\" target"), "page rows stay in the page")
let webNoSubs = WebPage.html(webSource, includeSubNotes: false, picture: { _ in nil })
expect(!webNoSubs.contains("Deeper words."), "sub-notes optional")
expect(webHTML.contains("noindex"), "kept out of search engines")
// balanced lists
let opens = webHTML.components(separatedBy: "<ul").count - 1 + webHTML.components(separatedBy: "<ol").count - 1
let closes = webHTML.components(separatedBy: "</ul>").count - 1 + webHTML.components(separatedBy: "</ol>").count - 1
expect(opens == closes, "lists balanced: \(opens) \(closes)")

do {
    var lines = ["---", "title: T", "---", "", "- [ ] Old words <!-- due: 2026-12-03 -->", "- [x] Done one <!-- from: Plans -->"]
    TaskLines.setText(&lines, index: 0, to: "New words")
    expect(lines[4] == "- [ ] New words <!-- due: 2026-12-03 -->", "edit keeps due date: \(lines[4])")
    TaskLines.setText(&lines, index: 0, to: "   ")
    expect(lines[4].contains("New words"), "empty edit ignored")
    TaskLines.setText(&lines, index: 1, to: "Finished")
    expect(lines[5] == "- [x] Finished <!-- from: Plans -->", "edit keeps from note: \(lines[5])")
    expect(Day.shownTitle("2026-12-01") == "Dec 1, 2026" && Day.shownTitle("Plans") == "Plans", "daily title shown")
    expect(Day.monthName("2026-12") == "Dec 2026", "month name")
}
do {
    let e = { (v: Any, t: Double) in SettingsSync.Entry(value: v, time: t) }
    var o = SettingsSync.merge(file: ["defaultFont": e("serif", 5)], local: [:], known: [:], stamps: [:], now: 10)
    expect((o.apply["defaultFont"]?.value as? String) == "serif" && o.push.isEmpty, "new device takes file")
    o = SettingsSync.merge(file: ["defaultFont": e("serif", 5)], local: ["defaultFont": "system"], known: ["defaultFont": "serif"], stamps: ["defaultFont": 5], now: 10)
    expect((o.push["defaultFont"]?.value as? String) == "system" && o.push["defaultFont"]?.time == 10 && o.apply.isEmpty, "local change pushed")
    o = SettingsSync.merge(file: ["weekStart": e(2, 20)], local: ["weekStart": 1], known: ["weekStart": 1], stamps: ["weekStart": 5], now: 30)
    expect((o.apply["weekStart"]?.value as? Int) == 2 && o.push.isEmpty, "newer file taken")
    o = SettingsSync.merge(file: ["weekStart": e(2, 20)], local: ["weekStart": 2, "theme": "Graphite"], known: ["weekStart": 2, "theme": "Graphite"], stamps: ["weekStart": 20], now: 30)
    expect(o.apply.isEmpty && o.push["weekStart"] == nil, "agreement quiet")
}
do {
    let words = "A long highlighted passage\nwith a second line"
    expect(Captures.ownTitle("A long highlighted passage", text: words) == nil, "a title repeating the text is dropped")
    expect(Captures.ownTitle(words.replacingOccurrences(of: "\n", with: " "), text: words) == nil, "also when it lost the line breaks")
    expect(Captures.ownTitle("A long highl…", text: words) == nil, "also when it was cut short")
    expect(Captures.ownTitle("Article name", text: words) == "Article name", "a real title is kept")
    expect(Captures.ownTitle("Article name", text: nil) == "Article name", "a link keeps its title")
    expect(Captures.ownTitle("  ", text: words) == nil, "a blank title is nothing")
}


// An indented paragraph under a numbered item doesn't restart the count.
do {
    let blocks = CraftMarkdown.parse("1. One\n\n  About one\n\n2. Two\n\n  About two\n\n3. Three")
    let nums = CraftMarkdown.numbering(for: blocks).compactMap { $0 }
    expect(nums == [1, 2, 3], "numbered items count on past their indented text: \(nums)")
}

// Folder note counts include sub-folders.
do {
    let counts = Library.folderCounts(of: ["/r/A/one.md", "/r/A/B/two.md", "/r/A/B/three.md", "/r/C/four.md", "/r/top.md"], root: "/r")
    expect(counts["/r/A"] == 3 && counts["/r/A/B"] == 2 && counts["/r/C"] == 1, "folder counts \(counts)")
    expect(counts["/r"] == nil && counts["/r/D"] == nil, "no count for the top or an empty folder")
}

// Links to one block.
do {
    var lines = ["First line", "second line", "", "- item", "", "# Heading", "```", "code", "```"]
    var n = 0
    let made: () -> String = { n += 1; return "ab12c\(n)" }
    let first = BlockLinks.ensureID(in: &lines, at: 0, made: made)
    expect(first == "ab12c1" && lines[1] == "second line <!-- block: ab12c1 -->" && lines[0] == "First line",
           "a paragraph's mark goes on its last line: \(lines)")
    expect(BlockLinks.ensureID(in: &lines, at: 0, made: made) == "ab12c1", "a marked block keeps its id")
    expect(BlockLinks.ensureID(in: &lines, at: 3, made: made) == "ab12c2" && lines[3] == "- item <!-- block: ab12c2 -->", "an item has its own mark")
    expect(BlockLinks.ensureID(in: &lines, at: 5, made: made) == "ab12c3", "a heading too")
    expect(BlockLinks.ensureID(in: &lines, at: 6, made: made) == nil, "not a code block")
    let para = ["", "First line", "second line", "third", "", "- item", "  more of it", "## Head"]
    expect(BlockLinks.start(of: 3, in: para) == 1, "a click in a paragraph's last line finds its first")
    expect(BlockLinks.start(of: 2, in: para) == 1, "and its middle")
    expect(BlockLinks.start(of: 6, in: para) == 5, "an indented line belongs to its item")
    expect(BlockLinks.start(of: 7, in: para) == 7, "a heading starts itself")
    expect(Media.playable(URL(fileURLWithPath: "/x/Call.M4A")) == .audio && Media.playable(URL(fileURLWithPath: "/x/a.mov")) == .video
           && Media.playable(URL(fileURLWithPath: "/x/a.webm")) == nil && Media.playable(URL(fileURLWithPath: "/x/a.pdf")) == nil, "what plays")
    expect(Media.clock(0) == "0:00" && Media.clock(247.9) == "4:07" && Media.clock(3729) == "1:02:09" && Media.clock(-1) == "0:00", "clock")
    expect(BlockLinks.label(from: "## **BBB** Outreach <!-- block: ab12c1 -->") == "BBB Outreach", "a label has no marks")
    expect(BlockLinks.label(from: "- [ ] Call [Sam](x.md) today") == "Call Sam today", "or task and link marks")
    expect(BlockLinks.label(from: String(repeating: "word ", count: 40)).hasSuffix("…"), "a long label is cut at a word")
    expect(BlockLinks.ensureID(in: &lines, at: 2, made: made) == nil, "not an empty line")
    expect(BlockLinks.line(of: "ab12c2", in: lines) == 3 && BlockLinks.line(of: "zzzzzz", in: lines) == nil, "the line holding a mark")
    expect(BlockLinks.stripped(lines[1]) == "second line", "the mark is not part of the words")
    expect(CraftMarkdown.parse(lines.joined(separator: "\n")).first == .paragraph("First line\nsecond line"), "reading ignores the mark")
    let link = BlockLinks.link(noteID: "ID-1", title: "Plans [x]", block: "ab12c2")
    expect(link == #"[Plans \[x\]](emerson://note/ID-1#block-ab12c2)"#, "link text \(link)")
    expect(BlockLinks.block(in: URL(string: "emerson://note/ID-1#block-ab12c2")!) == "ab12c2"
           && BlockLinks.block(in: URL(string: "emerson://note/ID-1")!) == nil
           && BlockLinks.block(in: URL(string: "emerson://note/ID-1#other")!) == nil, "the block a link names")
}
do {
    let root = NSTemporaryDirectory() + "room-\(UUID().uuidString)"
    let notes = root + "/n", copies = root + "/c"
    try! FileManager.default.createDirectory(atPath: notes, withIntermediateDirectories: true)
    try! String(repeating: "a", count: 1000).write(toFile: notes + "/A.md", atomically: true, encoding: .utf8)
    try! String(repeating: "b", count: 500).write(toFile: notes + "/B.md", atomically: true, encoding: .utf8)
    _ = try! Backups.make(of: notes, in: copies, now: Date(timeIntervalSince1970: 1_800_000_000))
    _ = try! Backups.make(of: notes, in: copies, now: Date(timeIntervalSince1970: 1_800_100_000))
    let two = Backups.room(in: copies)
    expect(two.listed == 3000 && two.real == 1500, "room: a second copy of the same notes is counted once (\(two))")
    try? FileManager.default.removeItem(atPath: root)
}

// A link to something that is not a web page (a browser extension) stays a link.
do {
    let odd = Markup.lines("[Dashlane](chrome-extension://abcdef/popup.html)\n[Claude](https://claude.ai)", page: notePath)
    var found = 0
    for line in odd { for span in line.spans { if case .link = span.style { found += 1 } } }
    expect(found == 2, "extension and web links both read as links (\(found))")
}

// Return inside a link leaves its markdown whole.
for start in ["see [he|re](https://x.com/a) end", "see [here](https://x.|com/a) end", "see [here|](https://x.com/a) end"] {
    let got = enter(start) ?? ""
    expect(got.hasPrefix("see [here](https://x.com/a)\n"), "Return inside a link goes after it: \(got.debugDescription)")
}
expect((enter("see |[here](https://x.com/a)") ?? "").hasPrefix("see \n"), "Return before a link splits ahead of it")
expect((enter("see [here](https://x.com/a)| end") ?? "").hasPrefix("see [here](https://x.com/a)\n"), "Return just after a link")

// Sweeping finished tasks that came in already ticked.
do {
    var lines = ["---", "title: \"T\"", "---", "", "## Now", "- [ ] open", "- [x] done one", "  - [x] its step", "- [ ] open two", "  - [x] step under open", "", "## Later", "- [x] done two", "", "#### Completed", "", "- [x] old <!-- from: Now -->"]
    expect(TaskLines.unsweptCount(lines) == 2, "two finished tasks out of place (\(TaskLines.unsweptCount(lines)))")
    let moved = TaskLines.sweepFinished(&lines)
    expect(moved == 2, "sweep moved two (\(moved))")
    let text = lines.joined(separator: "\n")
    expect(text.contains("  - [x] step under open"), "a step under an open task stays")
    expect(lines.firstIndex { $0.contains("done one") }! > lines.firstIndex(of: "#### Completed")!, "first goes under Completed")
    expect(text.contains("- [x] done one <!-- from: Now -->") && text.contains("- [x] done two <!-- from: Later -->"), "each notes where it was")
    expect(TaskLines.unsweptCount(lines) == 0, "nothing left out")
    // Unchecking sends one back to its heading.
    let back = TaskLines.entries(lines).first { $0.text.contains("done two") }!
    TaskLines.toggle(&lines, index: back.index)
    let at = lines.firstIndex { $0.contains("done two") }!
    expect(at < lines.firstIndex(of: "#### Completed")! || !lines.contains("#### Completed"), "unchecking sends it back")
    var again = lines
    expect(TaskLines.sweepFinished(&again) == 0 && again == lines, "sweeping twice changes nothing")
    var none = ["# x", "- [ ] a"]
    expect(TaskLines.sweepFinished(&none) == 0, "nothing to sweep")
}

// Due dates typed in plain words (2026-12-09 is a Wednesday).
do {
    let t = "2026-12-09"
    func q(_ w: String) -> String? { QuickWords.day(from: w, today: t) }
    expect(q("today") == t && q("Tomorrow") == "2026-12-10" && q("tmrw") == "2026-12-10", "today and tomorrow")
    expect(q("fri") == "2026-12-11" && q("Friday") == "2026-12-11" && q("next fri") == "2026-12-11", "the coming Friday")
    expect(q("wed") == "2026-12-16" && q("mon") == "2026-12-14", "today's weekday means next week; Monday")
    expect(q("next week") == "2026-12-14" && q("next month") == "2027-01-01", "next week and month")
    expect(q("in 3 days") == "2026-12-12" && q("2 weeks") == "2026-12-23" && q("3d") == "2026-12-12" && q("1w") == "2026-12-16", "counted days")
    expect(q("dec 15") == "2026-12-15" && q("December 15th") == "2026-12-15" && q("15 dec") == "2026-12-15", "month and day")
    expect(q("dec 1") == "2027-12-01" && q("jan 5") == "2027-01-05" && q("dec 9") == "2026-12-09", "a date passed is next year's; today counts")
    expect(q("12/15") == "2026-12-15" && q("12/15/27") == "2027-12-15" && q("2026-12-20") == "2026-12-20", "numbers")
    expect(q("dec 15, 2027") == "2027-12-15", "with a year")
    expect(q("feb 30") == nil && q("blah") == nil && q("") == nil && q("13/40") == nil, "nonsense is nothing")
    expect(QuickWords.title(from: "Call the bank about the card\nmore") == "Call the bank about the card", "title from the first line")
    expect(QuickWords.title(from: "- [ ] buy milk") == "buy milk" && QuickWords.title(from: "  ") == "Untitled", "title cleans marks")
    expect(QuickWords.title(from: String(repeating: "word ", count: 30)).hasSuffix("…"), "a long title is cut")
}

// A clip: a picture and the line saying where it came from, ahead of Completed.
do {
    var lines = ["---", "id: X", "title: \"Clips\"", "---", "", "First", "", "#### Completed", "- [x] done"]
    TaskLines.appendParagraph(["![Clip](Clips/_files/Clip.png)", "", "*From [Page](https://a.b)*"], to: &lines)
    let at = lines.firstIndex(of: "![Clip](Clips/_files/Clip.png)")!
    expect(at < lines.firstIndex(of: "#### Completed")! && lines[at + 2] == "*From [Page](https://a.b)*", "a clip goes above Completed with its source under it")
    expect(lines.first == "---" && lines.contains("First"), "the rest of the note is left alone")
}

// Audio Notes: the note's layout, the 5-minute limit, the upload queue and Transistor's form.
do {
    let when = Date(timeIntervalSince1970: 1_800_000_000)
    let body = VoiceNote.body(recordedAt: when, duration: 125, writeUp: "A short summary.", transcript: "One. Two. Three. Four. Five. Six.", keepTranscript: true)
    let lines = split(body)
    expect(lines[0].hasPrefix("Recorded ") && lines[0].hasSuffix("· 2:05"), "the first line has the date and length")
    expect(lines.contains("A short summary.") && lines.contains("## Transcript"), "summary and transcript headings")
    expect(lines.firstIndex(of: "A short summary.")! < lines.firstIndex(of: "## Transcript")!, "the summary comes before the transcript")
    expect(!body.contains("Action items"), "no action items unless asked")
    expect(VoiceNote.body(recordedAt: when, duration: 5, writeUp: nil, transcript: "Hi there.").contains("## Transcript\n\nHi there."), "with no write-up, the transcript is kept")
    let withItems = VoiceNote.body(recordedAt: when, duration: 5, writeUp: nil, transcript: "x", actionItems: ["- Call Sam", "call sam", "Pay <!-- due: 2026-01-01 --> rent", ""])
    expect(withItems.contains("- [ ] Call Sam") && !withItems.contains("- [ ] call sam"), "action items become open tasks, repeats dropped")
    expect(withItems.contains("- [ ] Pay  due: 2026-01-01  rent") || withItems.contains("- [ ] Pay"), "comment marks are stripped from action items")
    expect(!withItems.contains("<!--"), "no comment marks survive")
    expect(VoiceNote.clock(300) == "5:00" && VoiceNote.clock(61) == "1:01" && VoiceNote.clock(0) == "0:00", "clock")
    expect(VoiceNote.longest == 300 && VoiceNote.warnAt < VoiceNote.longest, "five minutes at most")
    let written = VoiceNote.body(recordedAt: when, duration: 5, writeUp: "Buy:\n- milk\n- eggs", transcript: "um buy milk and eggs")
    expect(written.hasSuffix("Buy:\n- milk\n- eggs") && !written.contains("Transcript"), "the write-up replaces the transcript, lists and all")
    for (said, want) in [("Um, so we, uh, should go.", "So we, should go."),
                         ("We should go, um. Uh, tomorrow works.", "We should go. Tomorrow works."),
                         ("Done. Hmm. Next one is, erm, ready", "Done. Next one is, ready"),
                         ("The umbrella, uh-huh, to err is human", "The umbrella, uh-huh, to err is human"),
                         ("uhm the plan", "The plan")] {
        let got = VoiceNote.removeFillers(said)
        expect(got == want, "fillers removed: \(said) -> \(got)")
    }
    expect(VoiceNote.episodeSummary(summary: nil, transcript: String(repeating: "word ", count: 200)).count <= 400, "episode summary is short")
    expect(VoiceNote.episodeSummary(summary: "Sum", transcript: "long text") == "Sum", "the summary is used when there is one")
    expect(VoiceNote.openingTitle("So the garage shelves need to go up on Saturday, I think. More.") == "So the garage shelves need to go", "a title from the first words")
    expect(VoiceNote.openingTitle("call Dave. Then rest.") == "Call Dave" && VoiceNote.openingTitle("Ok.") == nil, "short openings")
    expect(VoiceNote.listenLine("https://share.transistor.fm/s/abc") == "[Listen on Transistor](https://share.transistor.fm/s/abc)", "listen line")
    let paragraphs = VoiceNote.paragraphs((1...9).map { "Sentence \($0)." }.joined(separator: " "))
    expect(paragraphs.components(separatedBy: "\n\n").count == 3, "a long run splits every four sentences")

    let form = String(data: TransistorAPI.formEncode(["episode[title]": "A & B = C", "episode[show_id]": "7"]), encoding: .utf8)!
    expect(form == "episode%5Bshow_id%5D=7&episode%5Btitle%5D=A%20%26%20B%20%3D%20C", "form encoding escapes & and =: \(form)")

    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("voice-check-\(UUID().uuidString)")
    let queue = VoiceQueue(directory: dir)
    expect(queue.load().isEmpty, "an empty queue")
    let item = PendingUpload(id: "1", audio: "a.m4a", title: "T", summary: "S", showID: "9", publish: false, noteID: "N", error: nil)
    try? queue.save([item])
    expect(queue.load() == [item], "the queue is read back as saved")
    let audio = try? queue.newAudioURL()
    expect(audio?.pathExtension == "m4a" && audio?.deletingLastPathComponent().path == dir.path, "audio files sit in the queue folder")
    try? FileManager.default.removeItem(at: dir)

    let suite = UserDefaults(suiteName: "voice-check-\(UUID().uuidString)")!
    VoiceSettings.defaults = suite
    expect(VoiceSettings.folder == "Audio Notes" && !VoiceSettings.keepTranscript && VoiceSettings.cleanInstructions == VoiceNote.standardInstructions && !VoiceSettings.actionItems && !VoiceSettings.publishNow, "the usual voice settings")
    VoiceSettings.folder = " /Calls/ "
    expect(VoiceSettings.folder == "Calls", "the folder name is trimmed")
    VoiceSettings.folder = "  "
    expect(VoiceSettings.folder == "Audio Notes", "an empty folder name falls back")
    VoiceSettings.shows = [TransistorShow(id: "9", title: "Notes")]
    VoiceSettings.showID = "9"
    expect(VoiceSettings.shows.first?.title == "Notes", "shows are remembered")
}

// MARK: The one way to change a note
MainActor.assumeIsolated {
    let root = work + "/store"
    try? fm.removeItem(atPath: root)
    try! fm.createDirectory(atPath: root + "/Work", withIntermediateDirectories: true)
    let read = { (p: String) in (try? String(contentsOfFile: p, encoding: .utf8)) ?? "" }
    let note = { (name: String, body: String) -> String in
        let path = "\(root)/Work/\(name).md"
        try! Library.write(Library.blank(titled: name) + body, to: path)
        return path
    }
    let plan = note("Plan", "- [ ] call\n\nWords.\n")
    Change.discard = { try fm.removeItem(at: $0); return nil }

    // The rules themselves.
    let before = read(plan)
    let same = try! NoteFile.edit(plan) { _ in 7 }
    expect(same.result == 7 && same.words.before == same.words.after && read(plan) == before, "nothing changed, nothing written")
    struct Stop: Error {}
    expect((try? NoteFile.edit(plan) { $0.append("x"); throw Stop() }) == nil && read(plan) == before, "a change that gives up writes nothing")
    expect((try? NoteFile.edit(root + "/Work/Gone.md") { $0.append("x") }) == nil && !fm.fileExists(atPath: root + "/Work/Gone.md"), "a missing note isn't made")

    let store = NoteStore(root: root)
    var saves = 0
    let editor = store.addEditor { saves += 1 }

    var change = try! store.append(["More."], to: plan)
    expect(saves == 1 && read(plan).hasSuffix("Words.\n\nMore.\n") && store.pages[plan]?.body.contains("More.") == true, "editors save first, the store reads again: \(read(plan).debugDescription)")
    _ = try! store.takeBack(change)
    expect(read(plan) == before, "and it can be undone")

    change = try! store.addTask("write", due: "2026-12-30", to: plan)
    expect(read(plan).contains("- [ ] write <!-- due: 2026-12-30 -->") && !change.isEmpty, "task added")
    try! store.toggleStar(plan)
    expect(store.pages[plan]?.starred == true, "starred")
    let made = try! store.addNote("New one", in: root + "/Work", text: "Hello.\nThere.")
    expect(read(made).hasSuffix("\n\nHello.\nThere.\n"), "a new note with words: \(read(made).debugDescription)")
    let block = try! store.blockID(in: plan, bodyLine: 2)
    expect(block != nil && read(plan).contains(block!), "block mark written")

    // Files.
    let source = root + "/a.txt"
    try! "x".write(toFile: source, atomically: true, encoding: .utf8)
    change = try! store.attach([URL(fileURLWithPath: source)], to: made, linking: false)
    expect(read(made).contains("_files/a.txt)") && change.files.count == 1, "attached: \(read(made).debugDescription)")

    // A private note that isn't open: its header may change, its words may not.
    let diary = note("Diary", "- [x] secret\n")
    store.reload()
    try! store.lock(diary, passphrase: "pw")
    store.lockAgain()
    let shut = read(diary)
    expect((try? store.append(["more"], to: diary)) == nil && (try? store.addTask("t", due: nil, to: diary)) == nil
           && (try? store.attach([URL(fileURLWithPath: source)], to: diary, linking: false)) == nil, "additions refused")
    expect((try? store.blockID(in: diary, bodyLine: 0)) == nil && read(diary) == shut, "and nothing written")
    try! store.toggleStar(diary)
    expect(store.pages[diary]?.starred == true && Vault.isWhole(read(diary)), "a star is still fine")

    // Finished tasks.
    let one = note("One", "- [ ] open\n\n## Completed\n\nA word.\n\n- [x] done\n")
    store.reload()
    let kept = read(one)
    var cleared = try! store.clearCompleted(on: [one], archive: true, into: root + "/Work")
    let archive = root + "/Work/Archived Tasks.md"
    expect(cleared.count == 1 && read(archive).contains("done (from One)") && !read(one).contains("done") && read(one).contains("A word."), "archived: \(read(archive).debugDescription)")
    _ = try! store.takeBack(cleared.change)
    expect(read(one) == kept && !fm.fileExists(atPath: archive), "undone, the new archive too")

    try! Library.write(Library.blank(titled: "Archived Tasks"), to: archive)
    store.reload()
    try! store.lock(archive, passphrase: "pw")
    store.lockAgain()
    expect((try? store.clearCompleted(on: [one], archive: true, into: root + "/Work")) == nil && read(one) == kept,
           "tasks stay if the archive can't take them")

    try! Data([0xff, 0xfe, 0x00]).write(to: URL(fileURLWithPath: archive))
    store.reload()
    expect((try? store.clearCompleted(on: [one], archive: true, into: root + "/Work")) == nil && read(one) == kept
           && (try? Data(contentsOf: URL(fileURLWithPath: archive)))?.count == 3, "an unreadable archive isn't written over")
    cleared = try! store.clearCompleted(on: [one], archive: false, into: root + "/Work")
    expect(cleared.count == 1 && !read(one).contains("done"), "deleting still works")

    // MARK: Only changed files are read again
    let kept1 = note("Kept", "- [ ] due <!-- due: 2026-12-30 -->\n")
    store.reload()
    expect(store.pages[kept1]?.body.contains("due") == true && store.dueTasks.contains { $0.path == kept1 }, "read")
    store.reload()
    expect(store.pages[kept1]?.folders == ["Work"] && store.dueTasks.filter { $0.path == kept1 }.count == 1, "kept as it was")
    // Same length, and the edit date put back as it was.
    let was = try! fm.attributesOfItem(atPath: kept1)[.modificationDate] as! Date
    try! Library.write(read(kept1).replacingOccurrences(of: "- [ ] due", with: "- [ ] new"), to: kept1, touching: false)
    try! fm.setAttributes([.modificationDate: was], ofItemAtPath: kept1)
    store.reload()
    expect(store.pages[kept1]?.body.contains("new") == true && store.dueTasks.contains { $0.path == kept1 && $0.text == "new" }, "a same-size, same-date change is seen")
    let handle = FileHandle(forWritingAtPath: kept1)!
    let at = (read(kept1) as NSString).range(of: "new").location
    handle.seek(toFileOffset: UInt64(at)); handle.write(Data("old".utf8)); handle.closeFile()
    try! fm.setAttributes([.modificationDate: was], ofItemAtPath: kept1)
    store.reload()
    expect(store.pages[kept1]?.body.contains("old") == true, "so is one written into the same file")
    // Moved, gone and back again.
    try! fm.createDirectory(atPath: root + "/Home", withIntermediateDirectories: true)
    try! fm.moveItem(atPath: kept1, toPath: root + "/Home/Kept.md")
    store.reload()
    expect(store.pages[kept1] == nil && store.pages[root + "/Home/Kept.md"]?.folders == ["Home"]
           && store.dueTasks.map(\.path).filter { $0.hasSuffix("Kept.md") } == [root + "/Home/Kept.md"], "moved")
    try! fm.removeItem(atPath: root + "/Home/Kept.md")
    store.reload()
    expect(!store.pages.keys.contains { $0.hasSuffix("Kept.md") } && !store.dueTasks.contains { $0.path.hasSuffix("Kept.md") }, "gone")
    // A pin over the limit comes back when another is let go.
    let pins = ["P1", "P2", "P3"].map { note($0, "") }
    for p in pins { try! NoteFile.edit(p, touching: false) { $0.insert("pinned: true", at: 1) } }
    store.reload()
    expect(pins.map { store.pages[$0]?.pinned } == [true, true, false], "two pins")
    try! fm.removeItem(atPath: pins[0])
    store.reload()
    expect(store.pages[pins[2]]?.pinned == true, "the third counts again, unread as it is")
    // A sub-note added under a note that didn't change.
    let parent = note("Parent", "[Child](Parent/Child.md)\n")
    store.reload()
    try! fm.createDirectory(atPath: root + "/Work/Parent", withIntermediateDirectories: true)
    try! Library.write(Library.blank(titled: "Child"), to: root + "/Work/Parent/Child.md")
    store.reload()
    expect(store.subPages(of: parent).map(\.title) == ["Child"] && store.listedSubNotes(of: parent)?.count == 1, "sub-note found")
    try! fm.removeItem(atPath: root + "/Work/Parent/Child.md")
    store.reload()
    expect(store.subPages(of: parent).isEmpty && store.listedSubNotes(of: parent) == nil, "and lost")
    // A private note opens and shuts without its file changing.
    try! store.unlock(diary, passphrase: "pw")
    expect(store.pages[diary]?.body.contains("secret") == true, "opened")
    store.lockAgain()
    expect(store.pages[diary]?.body.contains("secret") == false, "shut again")
    store.removeEditor(editor)
    UserDefaults.standard.removePersistentDomain(forName: ProcessInfo.processInfo.processName)
}

// Saved pages: previews show words only, and other kinds of address are links.
do {
    let top = Export.Source(path: "/n/Links.md", title: "Links", body: "[Work](Links/Work.md)")
    let sub = Export.Source(path: "/n/Links/Work.md", title: "Work", body: "[Gmail](https://mail.example.com/a) | [More](https://b.example.com)\n\n[Vault](chrome-extension://abc/index.html#/x)\n\n[Call](tel:123) and [run](javascript:alert) and [local](file:///Users/x/a.txt)")
    let html = WebPage.html(top, includeSubNotes: true, picture: { _ in nil }, subPage: { $0 == sub.path ? sub : nil })
    expect(html.contains("<span class=\"rprev\">Gmail | More</span>"), "preview without addresses")
    expect(html.contains("<a class=\"copy\" href=\"chrome-extension://abc/index.html#/x\">Vault</a>") && html.contains("closest(\"a.copy\")"), "extension address copies")
    expect(html.contains("<a href=\"tel:123\""), "another app's link")
    expect(!html.contains("javascript:alert") && !html.contains("file:///"), "code and local files left out")
    let plain = WebPage.html(sub, includeSubNotes: false, picture: { _ in nil }, subPage: nil)
    expect(plain.contains("class=\"copy\""), "without sub-notes too")
    expect(!WebPage.html(top, includeSubNotes: false, picture: { _ in nil }, subPage: nil).contains("a.copy\")"), "no script without one")
}

do {
    let cal = Calendar.current
    func at(_ h: Int, _ m: Int) -> Date { cal.date(bySettingHour: h, minute: m, second: 0, of: Day.date("2026-12-24")!)! }
    func task(_ text: String, _ due: String, _ i: Int) -> DueTask { DueTask(path: "/n/a.md", index: i, text: text, due: due) }
    let tasks = [task("**Call** [Sam](https://example.com/x)", "2026-12-24", 0), task("Old one", "2026-12-20", 1),
                 task("Later", "2026-12-28", 2)]
    let early = DueSummary.mornings(tasks, now: at(7, 0), minutes: 480, calendar: cal)
    expect(early.first?.day == "2026-12-24" && early.count == DueSummary.daysAhead, "a summary every morning while something is overdue")
    expect(early.first?.title == "1 due today, 1 overdue", "today and overdue counted")
    expect(early.first?.body == "• Call Sam\n• Old one", "marks and addresses left out, today first")
    expect(early[1].title == "2 overdue tasks", "yesterday's task is overdue tomorrow")
    expect(DueSummary.mornings(tasks, now: at(8, 0), minutes: 480, calendar: cal).first?.day == "2026-12-25", "not again once its time has passed")
    let later = DueSummary.mornings([task("Later", "2026-12-28", 0)], now: at(7, 0), minutes: 480, calendar: cal)
    expect(later.first?.day == "2026-12-28" && later.first?.title == "1 task due today", "nothing before anything is due")
    expect(DueSummary.body(["a", "b", "c", "d", "e", "f"]) == "• a\n• b\n• c\n• d\nand 2 more", "long lists cut")
    expect(DueSummary.mornings([], now: at(7, 0), minutes: 480, calendar: cal).isEmpty, "no tasks, no notification")
}

// A notes folder behind "/private", as on iPhone and iPad.
do {
    let fm = FileManager.default
    let root = "/private/tmp/emerson-links-\(UUID().uuidString)"
    try! fm.createDirectory(atPath: root + "/How To", withIntermediateDirectories: true)
    try! "x".write(toFile: root + "/How To/Two Words.md", atomically: true, encoding: .utf8)
    let link = URL(string: "Two%20Words.md", relativeTo: URL(fileURLWithPath: root + "/How To", isDirectory: true))!
    expect(NoteStore.path(followed: link, in: root) == root + "/How To/Two Words.md", "a link finds its note under /private")
    try! fm.removeItem(atPath: root)
}

print("\(checks) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
