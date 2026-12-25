import Foundation
import Security

// Sending a voice note's audio to Transistor. The public edition is built without
// this file, and without the `#if !PUBLIC` blocks that use it.

extension VoiceSettings {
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

extension VoiceNote {
    /// The line added once the audio is on Transistor.
    static func listenLine(_ url: String) -> String { "[Listen on Transistor](\(url))" }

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

extension VoiceQueue {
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
}

/// Uploads waiting for Transistor. Runs after each recording, when the app
/// opens, and from Settings.
@MainActor
enum VoiceUploads {
    private static var running = false

    /// Tries every waiting upload; returns how many are still waiting.
    @discardableResult
    static func run(store: NoteStore) async -> Int {
        guard !running else { return VoiceQueue.standard.load().count }
        running = true
        defer { running = false }
        let queue = VoiceQueue.standard
        let key = VoiceSettings.apiKey
        guard !key.isEmpty else { return queue.load().count }
        let api = TransistorAPI(apiKey: key)

        for var item in queue.load() {
            do {
                let file = queue.audioURL(item.audio)
                guard FileManager.default.fileExists(atPath: file.path) else { remove(item.id, queue); continue }
                if item.episodeID == nil {
                    let upload = try await api.authorizeUpload(fileName: item.audio)
                    try await api.uploadAudio(fileURL: file, to: upload)
                    let episode = try await api.createEpisode(showID: item.showID, title: item.title, summary: item.summary,
                                                              description: item.summary, audioURL: upload.audioURL)
                    item.episodeID = episode.id
                    item.link = episode.shareURL
                    // Noted at once: if publishing fails, the retry must not make another.
                    try queue.save(queue.load().map { $0.id == item.id ? item : $0 })
                }
                if item.publish, let id = item.episodeID { try await api.setStatus(episodeID: id, "published") }
                if let link = item.link, let id = item.noteID, let path = store.page(withID: id)?.path {
                    _ = try? store.appendText(VoiceNote.listenLine(link), to: path, separator: false)
                }
                try? FileManager.default.removeItem(at: file)
                remove(item.id, queue)
            } catch {
                var all = queue.load()
                if let at = all.firstIndex(where: { $0.id == item.id }) {
                    all[at].error = error.localizedDescription
                    try? queue.save(all)
                }
            }
        }
        return queue.load().count
    }

    private static func remove(_ id: String, _ queue: VoiceQueue) {
        try? queue.save(queue.load().filter { $0.id != id })
    }
}
