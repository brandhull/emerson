import Foundation
import Security

// Audio Notes: the parts with no screen or microphone in them, so the checks in
// `test.sh` can run them. Recording is `VoiceRecorder.swift`, transcribing and
// summarizing `VoiceTranscribe.swift`, the steps from audio to note `VoiceFlow.swift`.

// MARK: Settings

/// Where the voice choices are kept: this device's defaults.
enum VoiceSettings {
    static var defaults = UserDefaults.standard

    /// Folder (under the notes folder) that new voice notes go into.
    static var folder: String {
        get { clean(defaults.string(forKey: "voiceFolder")) ?? "Audio Notes" }
        set { defaults.set(newValue, forKey: "voiceFolder") }
    }
    /// How to write up what was said; the standard wording until changed.
    static var cleanInstructions: String {
        get {
            let mine = defaults.string(forKey: "voiceCleanInstructions") ?? ""
            return mine.isEmpty ? VoiceNote.standardInstructions : mine
        }
        set { defaults.set(newValue == VoiceNote.standardInstructions ? "" : newValue, forKey: "voiceCleanInstructions") }
    }
    /// Off: the note holds the cleaned-up writing only.
    static var keepTranscript: Bool {
        get { defaults.bool(forKey: "voiceKeepTranscript") }
        set { defaults.set(newValue, forKey: "voiceKeepTranscript") }
    }
    /// Off by default: every action item becomes an open task in Emerson.
    static var actionItems: Bool {
        get { defaults.bool(forKey: "voiceActionItems") }
        set { defaults.set(newValue, forKey: "voiceActionItems") }
    }
    private static func clean(_ name: String?) -> String? {
        guard let name = name?.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")), !name.isEmpty else { return nil }
        return name
    }
}

// MARK: The note

/// What a voice note says: a line with the date and length, what was said
/// written up cleanly, action items if asked for, and the transcript if kept
/// (or if it couldn't be written up).
enum VoiceNote {
    /// Longest a recording can be, in seconds.
    static let longest: TimeInterval = 300
    /// The countdown turns red from here.
    static let warnAt: TimeInterval = 270

    /// A title from the first words said, for when the model gives none; nil
    /// if there's too little to go on.
    static func openingTitle(_ transcript: String, words: Int = 7) -> String? {
        let first = transcript.split(whereSeparator: { ".!?\n".contains($0) }).first.map(String.init) ?? ""
        let taken = first.split(whereSeparator: \.isWhitespace).prefix(words).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-\"'“”‘’"))
        guard taken.count > 3 else { return nil }
        return taken.prefix(1).uppercased() + taken.dropFirst()
    }

    static func defaultTitle(_ date: Date) -> String {
        "Audio Note, " + date.formatted(date: .abbreviated, time: .shortened)
    }

    static let standardInstructions = "Remove filler words, false starts and repetition. Tighten rambling into short, clear sentences and paragraphs. Use a bulleted list where I'm listing things. Keep every point I made."

    /// The "um"s and "uh"s taken out, with the commas that went with them.
    static func removeFillers(_ text: String) -> String {
        var out = text
        func replace(_ pattern: String, _ with: String) {
            out = out.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
        }
        // Not part of a longer word, so "um" goes and "umbrella" and "uh-huh" stay.
        let filler = "(?<![\\w'’-])(?:u+m+|u+h+m*|erm+|er|a+h+|h+m+)(?![\\w'’-])"
        // One that is a whole sentence goes with its full stop.
        replace("(?i)(?<=^|[.!?] )" + filler + "[.!?] *", "")
        replace("(?i)" + filler + ",?", "")
        replace(" {2,}", " ")
        replace(" +([,.!?])", "$1")
        replace(",([.!?,])", "$1")
        replace("(?m)^[ ,.]+", "")
        out = out.trimmingCharacters(in: .whitespaces)
        // A sentence that opened with one starts with a capital again.
        var letters = Array(out)
        var opens = true
        for i in letters.indices {
            if opens, letters[i].isLetter {
                letters[i] = Character(letters[i].uppercased())
                opens = false
            } else if ".!?".contains(letters[i]), i + 1 < letters.count, letters[i + 1].isWhitespace {
                opens = true
            }
        }
        return String(letters)
    }

    static func body(recordedAt: Date, duration: TimeInterval, writeUp: String?, transcript: String,
                     keepTranscript: Bool = false, actionItems: [String] = []) -> String {
        var parts = ["Recorded \(recordedAt.formatted(date: .abbreviated, time: .shortened)) · \(clock(duration))"]
        let clean = writeUp?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // Writing with lines of its own (a list, say) is left as it came.
        if !clean.isEmpty { parts.append(clean.contains("\n") ? clean : paragraphs(clean)) }
        if let section = actionItemsSection(actionItems) { parts.append(section) }
        if clean.isEmpty || keepTranscript { parts.append("## Transcript\n\n" + paragraphs(transcript)) }
        return parts.joined(separator: "\n\n")
    }

    static let actionItemsHeading = "## Action items"

    /// One action item as plain task text: a single line, no list marker, no
    /// comment markers (Emerson keeps due dates in `<!-- -->`), not endless.
    static func cleanItem(_ raw: String) -> String? {
        var text = raw.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "<!--", with: "").replacingOccurrences(of: "-->", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        for marker in ["- [ ] ", "- [x] ", "- ", "* ", "• "] where text.hasPrefix(marker) {
            text = String(text.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        return text.isEmpty ? nil : String(text.prefix(200))
    }

    static func actionItemsSection(_ items: [String]) -> String? {
        var seen = Set<String>(), rows: [String] = []
        for item in items {
            guard let clean = cleanItem(item), seen.insert(clean.lowercased()).inserted else { continue }
            rows.append("- [ ] " + clean)
        }
        return rows.isEmpty ? nil : actionItemsHeading + "\n\n" + rows.joined(separator: "\n")
    }

    static func clock(_ t: TimeInterval) -> String {
        String(format: "%d:%02d", Int(t) / 60, Int(t) % 60)
    }

    /// Short paragraphs with one blank line between: text that already has line
    /// breaks keeps them; one long run is split every few sentences.
    static func paragraphs(_ text: String, sentencesPerParagraph: Int = 4) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("\n") {
            return trimmed.components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n\n")
        }
        var sentences: [String] = []
        (trimmed as NSString).enumerateSubstrings(in: NSRange(location: 0, length: (trimmed as NSString).length),
                                                  options: .bySentences) { sentence, _, _, _ in
            if let sentence = sentence?.trimmingCharacters(in: .whitespacesAndNewlines), !sentence.isEmpty {
                sentences.append(sentence)
            }
        }
        guard sentences.count > sentencesPerParagraph else { return trimmed }
        return stride(from: 0, to: sentences.count, by: sentencesPerParagraph)
            .map { sentences[$0..<min($0 + sentencesPerParagraph, sentences.count)].joined(separator: " ") }
            .joined(separator: "\n\n")
    }
}

/// Where recordings wait while their note is made:
/// `Application Support/<app>/Voice`.
struct VoiceQueue {
    var directory: URL

    static var standard: VoiceQueue {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return VoiceQueue(directory: base.appendingPathComponent(Bundle.main.bundleIdentifier ?? "Emerson").appendingPathComponent("Voice"))
    }

    /// A fresh recording's file: inside the queue folder, so it survives a quit.
    func newAudioURL() throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent(UUID().uuidString + ".m4a")
    }
}
