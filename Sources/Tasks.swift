import Foundation

/// The rules for tasks in a page's lines: finding them, and moving finished
/// ones to the Completed section and back.
enum TaskLines {
    static let completedTitle = "Completed"

    struct Entry: Equatable {
        var line: Int
        var index: Int          // which checkbox on the page, from 0
        var indent: Int
        var done: Bool
        var text: String
        var due: String?         // 2026-11-30
        var origin: String?      // the heading it was finished under
        var inCompleted: Bool
    }

    // MARK: Reading

    /// Every checkbox the page draws, in order.
    static func entries(_ lines: [String]) -> [Entry] {
        let code = codeLines(lines)
        let completed = completedSection(lines, code: code)
        var result: [Entry] = []
        for (i, line) in lines.enumerated() where !code.contains(i) {
            guard let box = checkbox(line) else { continue }
            let (rest, origin) = splitOrigin(String(line[box.upperBound...]))
            let (text, due) = splitDue(rest)
            result.append(Entry(line: i, index: result.count, indent: indent(line),
                                done: line[line.index(box.upperBound, offsetBy: -2)] != " ",
                                text: text, due: due, origin: origin,
                                inCompleted: completed.map { $0.contains(i) } ?? false))
        }
        return result
    }

    /// A task's words, apart from the hidden note of where it came from.
    static func splitOrigin(_ text: String) -> (text: String, origin: String?) {
        guard let note = text.range(of: #"\s*<!--\s*from:.*?-->"#, options: .regularExpression) else {
            return (text.trimmingCharacters(in: .whitespaces), nil)
        }
        let origin = text[note].replacingOccurrences(of: #"^\s*<!--\s*from:\s*|\s*-->$"#, with: "", options: .regularExpression)
        var rest = text
        rest.removeSubrange(note)
        return (rest.trimmingCharacters(in: .whitespaces), origin)
    }

    /// A task's words, apart from the hidden note of when it is due.
    static func splitDue(_ text: String) -> (text: String, due: String?) {
        guard let note = text.range(of: #"\s*<!--\s*due:\s*\d{4}-\d{2}-\d{2}\s*-->"#, options: .regularExpression),
              let day = text[note].range(of: #"\d{4}-\d{2}-\d{2}"#, options: .regularExpression) else {
            return (text.trimmingCharacters(in: .whitespaces), nil)
        }
        let due = String(text[day])
        var rest = text
        rest.removeSubrange(note)
        return (rest.trimmingCharacters(in: .whitespaces), due)
    }

    /// The task that read `text` when it was the `index`th: itself if it still
    /// does, or else the only one that now does. Nil rather than a guess.
    static func find(_ lines: [String], index: Int, text: String) -> Int? {
        let all = entries(lines)
        if all.indices.contains(index), all[index].text == text { return index }
        let same = all.filter { $0.text == text }
        return same.count == 1 ? same[0].index : nil
    }

    // MARK: Changing

    /// Gives the `index`th task a due date, or takes it away.
    static func setDue(_ lines: inout [String], index: Int, to day: String?) {
        let all = entries(lines)
        guard all.indices.contains(index) else { return }
        let i = all[index].line
        var line = lines[i].replacingOccurrences(of: #"\s*<!--\s*due:.*?-->"#, with: "", options: .regularExpression)
        if let day {
            let end = line.range(of: #"\s*<!--\s*from:"#, options: .regularExpression)?.lowerBound ?? line.endIndex
            line.insert(contentsOf: " <!-- due: \(day) -->", at: end)
        }
        lines[i] = line
    }

    /// Rewrites the words of the `index`th task, keeping its box, due date and
    /// the note of where it came from.
    static func setText(_ lines: inout [String], index: Int, to typed: String) {
        let all = entries(lines)
        guard all.indices.contains(index) else { return }
        let words = typed.replacingOccurrences(of: "<!--", with: "").replacingOccurrences(of: "-->", with: "")
            .components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return }
        let i = all[index].line
        let line = lines[i]
        guard let box = line.range(of: #"^\s*[-*+]\s+\[[ xX]\]\s+"#, options: .regularExpression) else { return }
        let rest = line[box.upperBound...]
        let tail = rest.range(of: #"\s*<!--"#, options: .regularExpression).map { String(rest[$0.lowerBound...]) } ?? ""
        lines[i] = String(line[..<box.upperBound]) + words + tail
    }

    /// Adds a task after the last one, ahead of the Completed section.
    static func add(_ lines: inout [String], text: String, due: String?) {
        let words = text.replacingOccurrences(of: "<!--", with: "").replacingOccurrences(of: "-->", with: "")
            .components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return }
        insertTask(["- [ ] \(words)" + (due.map { " <!-- due: \($0) -->" } ?? "")], into: &lines)
    }

    /// Puts a task's lines after the last task, ahead of the Completed section.
    static func insertTask(_ task: [String], into lines: inout [String]) {
        let code = codeLines(lines)
        let end = completedSection(lines, code: code)?.lowerBound ?? lines.count
        if let last = (bodyStart(lines)..<end).last(where: { !isBlank(lines[$0]) }),
           !code.contains(last), checkbox(lines[last]) != nil {
            lines.insert(contentsOf: task, at: last + 1)
        } else {
            insertAsParagraph(task, at: end, in: &lines)
        }
    }

    /// An open task as it stands, with the lines under it, ready to go in
    /// another note. Nil if there is no such open task.
    static func carry(_ lines: [String], index: Int, text: String) -> (lines: [String], range: Range<Int>)? {
        guard let now = find(lines, index: index, text: text) else { return nil }
        let entry = entries(lines)[now]
        guard !entry.done, !entry.inCompleted else { return nil }
        let range = block(lines, at: entry.line)
        return (lines[range].map { outdent($0, by: entry.indent) }, range)
    }

    /// Takes a task's lines out, leaving no double gap.
    static func take(_ range: Range<Int>, from lines: inout [String]) { remove(range, from: &lines) }

    /// Opens every finished task, as in a note just made from a template. Any
    /// under Completed go back where they came from.
    static func reopen(_ lines: inout [String]) {
        // Each pass opens one, so there are no more passes than tasks.
        for _ in entries(lines) {
            guard let done = entries(lines).first(where: \.done) else { return }
            toggle(&lines, index: done.index)
        }
    }

    /// Checks or unchecks the `index`th task. A finished task moves to the
    /// Completed section at the bottom, taking its sub-tasks; unchecking it
    /// there sends it back under the heading it came from. In a template it
    /// `stays` where it is.
    static func toggle(_ lines: inout [String], index: Int, stays: Bool = false) {
        let all = entries(lines)
        guard all.indices.contains(index) else { return }
        let entry = all[index]
        guard let box = checkbox(lines[entry.line]) else { return }
        let mark = lines[entry.line].index(box.upperBound, offsetBy: -2)
        lines[entry.line].replaceSubrange(mark...mark, with: entry.done ? " " : "x")
        // One moved before templates kept them in place may still go back.
        if stays, !entry.done { return }

        // A finished step waits where it is until the task above it is done,
        // and one already under a finished task stays with it.
        if entry.done {
            if entry.inCompleted, parentTask(lines, of: entry.line, done: true) == nil { restore(&lines, entry) }
        } else if !entry.inCompleted, parentTask(lines, of: entry.line, done: false) == nil {
            complete(&lines, entry)
        }
    }

    /// Finished tasks outside the Completed section that would move there: not
    /// a step waiting under an open task, which stays until that task is done.
    private static func sweepable(_ lines: [String]) -> [Entry] {
        entries(lines).filter { $0.done && !$0.inCompleted && parentTask(lines, of: $0.line, done: false) == nil }
    }

    /// How many finished tasks (a task with its steps as one) sit outside Completed.
    static func unsweptCount(_ lines: [String]) -> Int {
        sweepable(lines).filter { parentTask(lines, of: $0.line, done: true) == nil }.count
    }

    /// Moves every finished task that is still out on the page, as when a note
    /// comes in with its tasks already ticked, into Completed. Each keeps its
    /// steps and gets the note of the heading it was under, so unchecking sends
    /// it back. Answers how many moved.
    @discardableResult
    static func sweepFinished(_ lines: inout [String]) -> Int {
        var moved = 0
        // Each pass moves one, so there are no more passes than tasks.
        for _ in entries(lines) {
            guard let next = sweepable(lines).first(where: { parentTask(lines, of: $0.line, done: true) == nil })
            else { break }
            complete(&lines, next)
            moved += 1
        }
        return moved
    }

    private static func complete(_ lines: inout [String], _ entry: Entry) {
        let origin = heading(above: entry.line, in: lines) ?? ""
        let range = block(lines, at: entry.line)
        var moved = lines[range].map { outdent($0, by: entry.indent) }
        moved[0] = withoutOrigin(moved[0]) + " <!-- from: \(origin) -->"
        remove(range, from: &lines)

        if let section = completedSection(lines, code: codeLines(lines)) {
            if let last = section.dropFirst().last(where: { !isBlank(lines[$0]) }) {
                lines.insert(contentsOf: moved, at: last + 1)
            } else {
                insertAsParagraph(moved, at: section.lowerBound + 1, in: &lines)
            }
        } else {
            insertAsParagraph(["#### " + completedTitle, ""] + moved, at: lines.count, in: &lines)
        }
    }

    private static func restore(_ lines: inout [String], _ entry: Entry) {
        let range = block(lines, at: entry.line)
        var moved = lines[range].map { outdent($0, by: entry.indent) }
        moved[0] = withoutOrigin(moved[0])
        remove(range, from: &lines)
        // The section goes once it is empty.
        if let section = completedSection(lines, code: codeLines(lines)),
           section.dropFirst().allSatisfy({ isBlank(lines[$0]) }) {
            remove(section, from: &lines)
        }

        let code = codeLines(lines)
        let completed = completedSection(lines, code: code)
        let origin = entry.origin ?? ""
        var start: Int?
        if origin.isEmpty {
            start = bodyStart(lines)
        } else if let i = lines.indices.first(where: {
            !code.contains($0) && headingTitle(lines[$0]) == origin && completed?.contains($0) != true
        }) {
            start = i + 1
        }
        guard let start else {
            // Its heading is gone: put it just above the Completed section.
            insertAsParagraph(moved, at: completed?.lowerBound ?? lines.count, in: &lines)
            return
        }
        var end = start
        while end < lines.count, code.contains(end) || !endsSection(lines[end]) { end += 1 }
        if let last = (start..<end).last(where: { !code.contains($0) && checkbox(lines[$0]) != nil }) {
            lines.insert(contentsOf: moved, at: block(lines, at: last).upperBound)
        } else {
            insertAsParagraph(moved, at: end, in: &lines)
        }
    }

    /// The finished tasks waiting under Completed: how many, counting a task
    /// with its sub-tasks as one.
    static func completedCount(_ lines: [String]) -> Int {
        guard let section = completedSection(lines, code: codeLines(lines)) else { return 0 }
        let tasks = section.dropFirst().filter { isTicked(lines[$0]) }
        guard let shallowest = tasks.map({ indent(lines[$0]) }).min() else { return 0 }
        return tasks.filter { indent(lines[$0]) == shallowest }.count
    }

    private static func isTicked(_ line: String) -> Bool {
        checkbox(line).map { line[line.index($0.upperBound, offsetBy: -2)] != " " } ?? false
    }

    /// Takes the finished tasks, with what is under each, out of the Completed
    /// section, and returns them (without blank lines), each ending with the
    /// heading it came from. Other writing there stays; the heading goes only
    /// if nothing is left under it.
    static func removeCompleted(_ lines: inout [String]) -> [String] {
        let code = codeLines(lines)
        guard let section = completedSection(lines, code: code) else { return [] }
        var removed: [String] = [], taken: [Range<Int>] = []
        var i = section.lowerBound + 1
        while i < section.upperBound {
            guard !code.contains(i), isTicked(lines[i]) else { i += 1; continue }
            let end = min(block(lines, at: i).upperBound, section.upperBound)
            removed += lines[i..<end].filter { !isBlank($0) }
            taken.append(i..<end)
            i = end
        }
        guard !taken.isEmpty else { return [] }
        for range in taken.reversed() { remove(range, from: &lines) }
        if let left = completedSection(lines, code: codeLines(lines)),
           left.dropFirst().allSatisfy({ isBlank(lines[$0]) }) {
            remove(left, from: &lines)
        }
        return removed
    }

    // MARK: Archived tasks

    /// The day under an "Archived 2026-12-01" heading, if the line is one.
    static func archiveDay(_ line: String) -> String? {
        guard let title = headingTitle(line), title.hasPrefix("Archived ") else { return nil }
        let day = String(title.dropFirst("Archived ".count)).trimmingCharacters(in: .whitespaces)
        return day.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) == nil ? nil : day
    }

    /// Each archived day's section: from its heading to the next heading.
    static func archiveSections(_ lines: [String]) -> [(day: String, range: Range<Int>)] {
        let code = codeLines(lines)
        var found: [(day: String, range: Range<Int>)] = []
        for (i, line) in lines.enumerated() where !code.contains(i) {
            guard let day = archiveDay(line) else { continue }
            var end = i + 1
            while end < lines.count, code.contains(end) || headingTitle(lines[end]) == nil { end += 1 }
            found.append((day, i..<end))
        }
        return found
    }

    /// How many archived tasks a section holds, a task with its sub-tasks as one.
    static func archivedCount(_ lines: [String], in range: Range<Int>) -> Int {
        let tasks = range.dropFirst().filter { checkbox(lines[$0]) != nil }
        guard let shallowest = tasks.map({ indent(lines[$0]) }).min() else { return 0 }
        return tasks.filter { indent(lines[$0]) == shallowest }.count
    }

    /// Takes off the archived days that `remove` says yes to, sections and all,
    /// and answers how many tasks went.
    static func removeArchived(_ lines: inout [String], where remove: (String) -> Bool) -> Int {
        var count = 0
        // From the foot up, so the sections above keep their places.
        for section in archiveSections(lines).reversed() where remove(section.day) {
            count += archivedCount(lines, in: section.range)
            Self.remove(section.range, from: &lines)
        }
        return count
    }

    /// Adds lines as their own paragraph at the end of the page, ahead of the
    /// Completed section.
    static func appendParagraph(_ new: [String], to lines: inout [String]) {
        let end = completedSection(lines, code: codeLines(lines))?.lowerBound ?? lines.count
        insertAsParagraph(new, at: end, in: &lines)
    }

    /// The same, but ahead of the line at `index`.
    static func insertParagraph(_ new: [String], before index: Int, in lines: inout [String]) {
        insertAsParagraph(new, at: index, in: &lines)
    }

    // MARK: Lines

    static func checkbox(_ line: String) -> Range<String.Index>? {
        line.range(of: #"^\s*[-*]\s+\[[ xX]\](?=\s)"#, options: .regularExpression)
    }

    /// The lines inside (and fencing) code blocks.
    static func codeLines(_ lines: [String]) -> Set<Int> {
        var result = Set<Int>()
        var inside = false
        for (i, line) in lines.enumerated() {
            let fence = line.trimmingCharacters(in: .whitespaces).hasPrefix("```")
            if fence || inside { result.insert(i) }
            if fence { inside.toggle() }
        }
        return result
    }

    static func headingTitle(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let marks = trimmed.range(of: #"^#{1,4}\s+"#, options: .regularExpression) else { return nil }
        return String(trimmed[marks.upperBound...])
    }

    /// From the last "Completed" heading to the next heading, divider or the end.
    static func completedSection(_ lines: [String], code: Set<Int>) -> Range<Int>? {
        guard let start = lines.indices.last(where: {
            !code.contains($0) && headingTitle(lines[$0])?.caseInsensitiveCompare(completedTitle) == .orderedSame
        }) else { return nil }
        var end = start + 1
        while end < lines.count, code.contains(end) || !endsSection(lines[end]) { end += 1 }
        return start..<end
    }

    private static func matches(_ line: String, _ pattern: String) -> Bool {
        line.range(of: pattern, options: .regularExpression) != nil
    }

    private static func isBlank(_ line: String) -> Bool { line.trimmingCharacters(in: .whitespaces).isEmpty }
    private static func isListItem(_ line: String) -> Bool { matches(line, #"^\s*([-*+]\s|\d+[.)]\s)"#) }
    private static func isDivider(_ line: String) -> Bool { matches(line, #"^\s*(\*{3,}|-{3,}|_{3,})\s*$"#) }
    private static func isPageLink(_ line: String) -> Bool { matches(line, #"^\[.*\]\([^)\s]+\.md\)$"#) }
    private static func endsSection(_ line: String) -> Bool {
        headingTitle(line) != nil || isDivider(line) || isPageLink(line)
    }

    /// Spaces (a tab counts as two) before the first character.
    private static func indent(_ line: String) -> Int {
        line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) }
    }

    private static func outdent(_ line: String, by amount: Int) -> String {
        var rest = Substring(line), left = amount
        while left > 0, let first = rest.first, first == " " || first == "\t" {
            left -= first == "\t" ? 2 : 1
            rest = rest.dropFirst()
        }
        return String(rest)
    }

    private static func withoutOrigin(_ line: String) -> String {
        line.replacingOccurrences(of: #"\s*<!--\s*from:.*?-->"#, with: "", options: .regularExpression)
    }

    /// A list item's own line, plus everything indented under it and any plain
    /// lines that continue it.
    static func block(_ lines: [String], at start: Int) -> Range<Int> {
        let own = indent(lines[start])
        var end = start + 1
        while end < lines.count {
            let line = lines[end]
            if isBlank(line) {
                // A gap belongs to the item only if deeper lines follow it.
                guard let next = lines[end...].firstIndex(where: { !isBlank($0) }), indent(lines[next]) > own else { break }
                end = next
            } else if indent(line) > own {
                end += 1
            } else if isListItem(line) || endsSection(line) || matches(line, #"^\s*(>|```)"#) || isBlank(lines[end - 1]) {
                break
            } else {
                end += 1
            }
        }
        return start..<end
    }

    /// The nearest task this one is nested under that is done (or not done).
    private static func parentTask(_ lines: [String], of start: Int, done: Bool) -> Int? {
        var depth = indent(lines[start])
        var i = start - 1
        while depth > 0, i >= 0 {
            let line = lines[i]
            if headingTitle(line) != nil || isDivider(line) { break }
            if isListItem(line), indent(line) < depth {
                depth = indent(line)
                if let box = checkbox(line), (line[line.index(box.upperBound, offsetBy: -2)] != " ") == done { return i }
            }
            i -= 1
        }
        return nil
    }

    private static func heading(above line: Int, in lines: [String]) -> String? {
        let code = codeLines(lines)
        for i in stride(from: line - 1, through: 0, by: -1) where !code.contains(i) {
            if let title = headingTitle(lines[i]) { return title }
        }
        return nil
    }

    /// The first line after the front matter.
    static func bodyStart(_ lines: [String]) -> Int {
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else { return 0 }
        return end + 1
    }

    /// Removes lines without leaving a double gap behind.
    private static func remove(_ range: Range<Int>, from lines: inout [String]) {
        lines.removeSubrange(range)
        let i = range.lowerBound
        while i > 0, i < lines.count, isBlank(lines[i]), isBlank(lines[i - 1]) { lines.remove(at: i) }
    }

    /// Inserts with one blank line on each side.
    private static func insertAsParagraph(_ new: [String], at index: Int, in lines: inout [String]) {
        var start = index
        // Settle on the first line after any gap already there.
        while start > bodyStart(lines), isBlank(lines[start - 1]) { start -= 1 }
        var end = start
        while end < lines.count, isBlank(lines[end]) { end += 1 }
        let before = start > 0 ? [""] : []
        lines.replaceSubrange(start..<end, with: before + new + [""])
    }
}
