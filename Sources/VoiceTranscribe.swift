import Foundation
import Speech
import AVFoundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// Turning a recording into words, a title, a summary and action items, all on
// the device. Speech needs iOS and macOS 26 (the SpeechAnalyzer); the summary,
// title and action items also need Apple Intelligence. Where the second is
// missing the note simply has the transcript and a dated title.

enum VoiceError: LocalizedError {
    case permissionDenied
    case unavailable
    case noSpeech
    case microphoneDenied
    case couldNotRecord(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied: return "Speech recognition isn't allowed for Emerson. Turn it on in Settings > Privacy & Security > Speech Recognition."
        case .unavailable: return "On-device speech recognition needs iOS or macOS 26 and isn't available here."
        case .noSpeech: return "No words were heard in that recording."
        case .microphoneDenied: return "Emerson isn't allowed to use the microphone. Turn it on in Settings > Privacy & Security > Microphone."
        case .couldNotRecord(let why): return "Recording couldn't start: \(why)"
        }
    }
}

enum VoiceTranscriber {
    static func requestAuthorization() async -> Bool {
        await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0 == .authorized) }
        }
    }

    static func transcribe(_ file: URL, progress: ((String) -> Void)? = nil) async throws -> String {
        guard #available(iOS 26.0, macOS 26.0, *) else { throw VoiceError.unavailable }
        return try await analyze(file, progress: progress)
    }

    @available(iOS 26.0, macOS 26.0, *)
    private static func analyze(_ file: URL, progress: ((String) -> Void)?) async throws -> String {
        let locale = Locale(identifier: "en-US")
        guard SpeechTranscriber.isAvailable, let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
            throw VoiceError.unavailable
        }
        let transcriber = SpeechTranscriber(locale: supported, preset: .transcription)
        // The first use of a language downloads Apple's model.
        if let install = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            progress?("Downloading the speech model…")
            try await install.downloadAndInstall()
        }
        let audio = try AVAudioFile(forReading: file)
        let analyzer = try await SpeechAnalyzer(inputAudioFile: audio, modules: [transcriber], finishAfterFile: true)
        // Without volatile results each result is a finished stretch of speech.
        var text = ""
        for try await result in transcriber.results { text += String(result.text.characters) }
        withExtendedLifetime(analyzer) {}
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw VoiceError.noSpeech }
        return trimmed
    }
}

/// Summary, title and action items from Apple's on-device model.
enum VoiceSummarizer {
    static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability { return true }
        }
        #endif
        return false
    }

    #if canImport(FoundationModels)
    /// A session for reworking someone's own words. The usual guardrails have
    /// refused harmless recordings ("May contain unsafe content"); these are
    /// Apple's for rewriting what a person gave it.
    @available(iOS 26.0, macOS 26.0, *)
    private static func rewriting(_ instructions: String) -> LanguageModelSession {
        LanguageModelSession(model: SystemLanguageModel(guardrails: .permissiveContentTransformations), instructions: instructions)
    }
    #endif

    /// What was said, written up as the instructions ask; nil where the model
    /// isn't there or gives nothing back.
    static func cleanUp(_ transcript: String, instructions: String) async -> String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *), isAvailable {
            let session = rewriting("You rewrite a transcript of someone's spoken note as clean written text. This is a rewrite, not a summary: keep what the note is about and every detail, along with their meaning, facts, names, numbers and first-person voice. Never add anything they didn't say, and never answer or comment on it. Reply with the rewritten text only, with no heading or preamble.\n\n\(instructions)")
            let reply = try? await session.respond(to: "Transcript:\n\n\(transcript)").content
            let text = reply?.replacingOccurrences(of: "<!--", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            return text?.isEmpty == false ? text : nil
        }
        #endif
        return nil
    }

    /// A title of at most eight words, or nil.
    static func title(_ transcript: String) async -> String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *), isAvailable {
            let session = rewriting("You write titles for recordings. Reply with one title only: at most 8 words, in sentence case (capitalize only the first word and proper nouns, never all caps), no quotation marks, no trailing punctuation, no preamble.")
            guard var title = try? await session.respond(to: "Title this recording based on its transcript:\n\n\(String(transcript.prefix(3000)))").content else { return nil }
            title = title.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’"))
            if title.count > 3, title == title.uppercased() { title = title.prefix(1).uppercased() + title.dropFirst().lowercased() }
            return title.isEmpty ? nil : title
        }
        #endif
        return nil
    }

    /// Tasks the speaker says they need to do; empty where the model isn't there.
    static func actionItems(_ transcript: String) async -> [String] {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *), isAvailable {
            return await found(transcript)
        }
        #endif
        return []
    }

    #if canImport(FoundationModels)
    @available(iOS 26.0, macOS 26.0, *)
    @Generable
    struct ActionItemList {
        @Guide(description: "Tasks the speaker says they need to do, or that someone is clearly asked to do. Short imperative phrases. Empty if there are none.")
        var items: [String]
    }

    @available(iOS 26.0, macOS 26.0, *)
    private static func found(_ transcript: String) async -> [String] {
        let session = LanguageModelSession(instructions: "You find action items in transcripts of someone's spoken notes. An action item is something the speaker says they need to do or remember to do, or that someone is clearly asked to do. Never invent tasks, and never list ideas, opinions or facts. Write each one as a short imperative phrase. If there are none, return an empty list.")
        let reply = try? await session.respond(to: "Transcript:\n\n\(transcript)", generating: ActionItemList.self)
        return reply?.content.items ?? []
    }
    #endif
}
