import Foundation

/// The menu that "/" brings up at the start of a line: pick what the line
/// should be instead of remembering its markdown.
enum Slash {
    enum Action: Equatable {
        case write(String, back: Int)   // text to put in, and how far back from its end the cursor goes
        case subPage
        case picture
        case audio
        case video
        case attach
    }

    struct Choice: Identifiable, Equatable {
        var title: String
        var symbol: String
        var shows: String           // the markdown it stands for
        var words: [String]         // other things it can be typed as
        var action: Action
        var id: String { title }
    }

    static let choices: [Choice] = {
        var all = (1...4).map { level in
            Choice(title: "Heading \(level)", symbol: "textformat.size", shows: String(repeating: "#", count: level),
                   words: ["headline", "title", "h\(level)"],
                   action: .write(String(repeating: "#", count: level) + " ", back: 0))
        }
        all += [
            Choice(title: "Task", symbol: "checkmark.square", shows: "- [ ]", words: ["todo", "to-do", "checkbox"],
                   action: .write("- [ ] ", back: 0)),
            Choice(title: "Bulleted list", symbol: "list.bullet", shows: "-", words: ["list"],
                   action: .write("- ", back: 0)),
            Choice(title: "Numbered list", symbol: "list.number", shows: "1.", words: ["ordered"],
                   action: .write("1. ", back: 0)),
            Choice(title: "Quote", symbol: "text.quote", shows: ">", words: [],
                   action: .write("> ", back: 0)),
            Choice(title: "Callout", symbol: "text.bubble", shows: "> [!note]", words: ["note", "shaded", "box", "tip"],
                   action: .write("> [!note]\n> ", back: 0)),
            Choice(title: "Divider", symbol: "minus", shows: "*****", words: ["line", "rule", "separator"],
                   action: .write("*****\n", back: 0)),
            Choice(title: "Code block", symbol: "chevron.left.forwardslash.chevron.right", shows: "```", words: [],
                   action: .write("```\n\n```", back: 4)),
            // Typing the "@" brings up the notes to choose from.
            Choice(title: "Link to…", symbol: "doc.text", shows: "@", words: ["mention"],
                   action: .write("@", back: 0)),
            Choice(title: "New sub-note", symbol: "doc.badge.plus", shows: "", words: ["page", "sub-note", "subnote", "sub-page", "subpage"],
                   action: .subPage),
            Choice(title: "Picture", symbol: "photo", shows: "", words: ["image", "photo", "screenshot"],
                   action: .picture),
            Choice(title: "Audio", symbol: "waveform", shows: "", words: ["recording", "sound", "music", "voice", "memo", "mp3", "podcast"],
                   action: .audio),
            Choice(title: "Video", symbol: "play.rectangle", shows: "", words: ["movie", "clip", "film", "mov", "mp4"],
                   action: .video),
            Choice(title: "Attach file", symbol: "paperclip", shows: "", words: ["file", "attachment"],
                   action: .attach),
        ]
        return all
    }()

    /// The choices whose name, a word in it or another name starts with what
    /// was typed. Nothing typed offers them all.
    static func matches(_ typed: String) -> [Choice] {
        let want = typed.lowercased()
        guard !want.isEmpty else { return choices }
        return choices.filter { choice in
            let title = choice.title.lowercased()
            let starts = [title] + title.split(separator: " ").map(String.init) + choice.words
            // "heading2" and "heading 2" both find the second.
            return starts.contains { $0.hasPrefix(want) }
                || title.replacingOccurrences(of: " ", with: "").hasPrefix(want)
        }
    }

    /// What is being typed after a "/" that begins the cursor's line, and the
    /// characters to replace when something is chosen. Nil anywhere else.
    static func query(_ text: String, _ selection: NSRange, page path: String) -> (range: NSRange, typed: String)? {
        guard selection.length == 0 else { return nil }
        let source = text as NSString
        let lines = Markup.lines(text, page: path)
        guard let line = lines.first(where: { selection.location <= NSMaxRange($0.range) }),
              line.kind == .paragraph, line.continuing == nil else { return nil }
        let words = source.substring(with: line.range) as NSString
        let space = (words as String).prefix { $0 == " " || $0 == "\t" }.utf16.count
        // The cursor is at the end of the line, after the "/".
        guard space < words.length, words.substring(with: NSRange(location: space, length: 1)) == "/",
              selection.location == NSMaxRange(line.range) else { return nil }
        let typed = words.substring(from: space + 1)
        guard typed.count <= 24, !typed.contains("/"), !typed.hasPrefix(" ") else { return nil }
        return (line.range, typed)
    }

    /// Puts a choice in place of the "/" and what followed it. Choices that
    /// open something else just clear the line.
    static func edit(_ choice: Choice, replacing range: NSRange) -> Typing.Edit {
        guard case .write(let text, let back) = choice.action else {
            return Typing.Edit(range: range, text: "", selection: NSRange(location: range.location, length: 0))
        }
        let at = range.location + (text as NSString).length - back
        return Typing.Edit(range: range, text: text, selection: NSRange(location: at, length: 0))
    }
}
