import Foundation
import Security

// Voicenotes: the parts with no screen or microphone in them, so the checks in
// `test.sh` can run them. Recording is `VoiceRecorder.swift`, transcribing and
// summarizing `VoiceTranscribe.swift`, the steps from audio to note `VoiceFlow.swift`.

// MARK: Settings

/// Where the voice choices are kept: this device's defaults, plus the Keychain
/// for the Transistor key (synced between devices by iCloud Keychain).
enum VoiceSettings {
    static var defaults = UserDefaults.standard

    /// Folder (under the notes folder) that new voice notes go into.
    static var folder: String {
        get { clean(defaults.string(forKey: "voiceFolder")) ?? "Voicenotes" }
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
    /// Whether the record screen starts with "Send to Transistor" on.
    static var sendToTransistor: Bool {
        get { defaults.object(forKey: "voiceSendToTransistor") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "voiceSendToTransistor") }
    }
    /// Off: episodes are left as drafts in Transistor.
    static var publishNow: Bool {
        get { defaults.bool(forKey: "voicePublishNow") }
        set { defaults.set(newValue, forKey: "voicePublishNow") }
    }
    static var showID: String {
        get { defaults.string(forKey: "voiceShowID") ?? "" }
        set { defaults.set(newValue, forKey: "voiceShowID") }
    }
    static var shows: [TransistorShow] {
        get { (defaults.data(forKey: "voiceShows")).flatMap { try? JSONDecoder().decode([TransistorShow].self, from: $0) } ?? [] }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "voiceShows") }
    }
    static var apiKey: String {
        get { VoiceKeychain.get("transistorAPIKey") ?? "" }
        set { VoiceKeychain.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), for: "transistorAPIKey") }
    }
    /// A key and a chosen show are both needed to send anything.
    static var canSend: Bool { !apiKey.isEmpty && shows.contains { $0.id == showID } }

    private static func clean(_ name: String?) -> String? {
        guard let name = name?.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")), !name.isEmpty else { return nil }
        return name
    }
}

/// Strings in the Keychain, synchronizable so iCloud Keychain carries them to
/// the user's other devices. For the API key, which does not belong in the notes folder.
enum VoiceKeychain {
    static func set(_ value: String, for key: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: "Emerson Voice",
                                    kSecAttrAccount as String: key,
                                    kSecAttrSynchronizable as String: true]
        SecItemDelete(query as CFDictionary)
        guard !value.isEmpty else { return }
        var add = query
        add[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ key: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: "Emerson Voice",
                                    kSecAttrAccount as String: key,
                                    kSecAttrSynchronizable as String: true,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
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
        "Voicenote, " + date.formatted(date: .abbreviated, time: .shortened)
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

    /// The line added once the audio is on Transistor.
    static func listenLine(_ url: String) -> String { "[Listen on Transistor](\(url))" }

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

    /// Transistor's summary field wants a short plain text: the summary if
    /// there is one, else the start of the transcript.
    static func episodeSummary(summary: String?, transcript: String) -> String {
        let source = (summary?.isEmpty == false ? summary! : transcript)
            .replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return source.count <= 400 ? source : String(source.prefix(397)) + "…"
    }
}

// MARK: Transistor

struct TransistorShow: Identifiable, Codable, Equatable, Hashable {
    let id: String
    let title: String
}

enum TransistorError: LocalizedError {
    case missingAPIKey
    case http(Int, String)
    case decoding

    var errorDescription: String? {
        switch self {
        case .missingAPIKey: return "Add your Transistor API key in Settings first."
        case .http(let code, let msg): return "Transistor error \(code): \(msg)"
        case .decoding: return "Couldn't read Transistor's answer."
        }
    }
}

/// Transistor.fm's API (https://developers.transistor.fm/): list the shows,
/// upload audio, make an episode, publish it.
struct TransistorAPI {
    static let base = URL(string: "https://api.transistor.fm/v1")!
    var apiKey: String

    private func request(_ path: String, method: String = "GET", query: [String: String] = [:]) throws -> URLRequest {
        guard !apiKey.isEmpty else { throw TransistorError.missingAPIKey }
        var components = URLComponents(url: Self.base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var req = URLRequest(url: components.url!)
        req.httpMethod = method
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        return req
    }

    func listShows() async throws -> [TransistorShow] {
        let (data, response) = try await URLSession.shared.data(for: try request("shows"))
        try Self.check(response, data)
        let decoded = try JSONDecoder().decode(List.self, from: data)
        return decoded.data.map { TransistorShow(id: $0.id, title: $0.attributes.title ?? "Untitled Show") }
    }

    struct Upload { let uploadURL: URL; let contentType: String; let audioURL: String }

    func authorizeUpload(fileName: String) async throws -> Upload {
        let (data, response) = try await URLSession.shared.data(for: try request("episodes/authorize_upload", query: ["filename": fileName]))
        try Self.check(response, data)
        let decoded = try JSONDecoder().decode(Single<UploadAttributes>.self, from: data)
        guard let url = URL(string: decoded.data.attributes.upload_url) else { throw TransistorError.decoding }
        return Upload(uploadURL: url, contentType: decoded.data.attributes.content_type, audioURL: decoded.data.attributes.audio_url)
    }

    func uploadAudio(fileURL: URL, to upload: Upload) async throws {
        var req = URLRequest(url: upload.uploadURL)
        req.httpMethod = "PUT"
        req.setValue(upload.contentType, forHTTPHeaderField: "Content-Type")
        let (_, response) = try await URLSession.shared.upload(for: req, fromFile: fileURL)
        try Self.check(response, Data())
    }

    struct Episode { let id: String; let shareURL: String? }

    func createEpisode(showID: String, title: String, summary: String, description: String, audioURL: String) async throws -> Episode {
        var req = try request("episodes", method: "POST")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = Self.formEncode(["episode[show_id]": showID, "episode[title]": title, "episode[summary]": summary,
                                        "episode[description]": description, "episode[explicit]": "false",
                                        "episode[audio_url]": audioURL])
        let (data, response) = try await URLSession.shared.data(for: req)
        try Self.check(response, data)
        let decoded = try JSONDecoder().decode(Single<EpisodeAttributes>.self, from: data)
        return Episode(id: decoded.data.id, shareURL: decoded.data.attributes.share_url)
    }

    /// status: "draft", "scheduled" or "published".
    func setStatus(episodeID: String, _ status: String) async throws {
        var req = try request("episodes/\(episodeID)/publish", method: "PATCH")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = Self.formEncode(["episode[status]": status])
        let (data, response) = try await URLSession.shared.data(for: req)
        try Self.check(response, data)
    }

    static func formEncode(_ params: [String: String]) -> Data {
        let allowed = CharacterSet.urlQueryAllowed.subtracting(.init(charactersIn: "&=+"))
        return params.sorted { $0.key < $1.key }.map { key, value in
            "\(key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
        }.joined(separator: "&").data(using: .utf8)!
    }

    private static func check(_ response: URLResponse, _ data: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200...299).contains(http.statusCode) else {
            throw TransistorError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
    }

    private struct List: Decodable { let data: [Resource<ShowAttributes>] }
    private struct Single<A: Decodable>: Decodable { let data: Resource<A> }
    private struct Resource<A: Decodable>: Decodable { let id: String; let attributes: A }
    private struct ShowAttributes: Decodable { let title: String? }
    private struct UploadAttributes: Decodable { let upload_url: String; let content_type: String; let audio_url: String }
    private struct EpisodeAttributes: Decodable { let share_url: String? }
}

// MARK: Waiting uploads

/// A recording that has a note but whose audio isn't on Transistor yet. Kept
/// (with its audio file) until the upload works, then the file is deleted.
struct PendingUpload: Codable, Identifiable, Equatable {
    var id: String
    var audio: String            // file name inside the voice folder
    var title: String
    var summary: String
    var showID: String
    var publish: Bool
    var noteID: String?          // the note the "Listen" line goes into once there is a link
    var error: String?
    var episodeID: String? = nil   // set once the episode is made, so it is made only once
    var link: String? = nil
}

/// The queue on disk: `Application Support/<app>/Voice/queue.json`, with the
/// audio files beside it.
struct VoiceQueue {
    var directory: URL

    static var standard: VoiceQueue {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return VoiceQueue(directory: base.appendingPathComponent(Bundle.main.bundleIdentifier ?? "Emerson").appendingPathComponent("Voice"))
    }

    private var file: URL { directory.appendingPathComponent("queue.json") }

    func audioURL(_ name: String) -> URL { directory.appendingPathComponent(name) }

    func load() -> [PendingUpload] {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([PendingUpload].self, from: $0) } ?? []
    }

    func save(_ items: [PendingUpload]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(items)
        try data.write(to: file, options: .atomic)
    }

    /// A fresh recording's file: inside the queue folder, so it survives a quit.
    func newAudioURL() throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent(UUID().uuidString + ".m4a")
    }
}
