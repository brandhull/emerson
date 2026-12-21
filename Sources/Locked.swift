import CommonCrypto
import CryptoKit
import Foundation

enum VaultError: LocalizedError {
    case locked, wrongPassphrase, emptyPassphrase, notLocked

    var errorDescription: String? {
        switch self {
        case .locked: "This note is locked. Unlock it first."
        case .wrongPassphrase: "That isn't the passphrase for this note."
        case .emptyPassphrase: "Type a passphrase first."
        case .notLocked: "This note isn't locked."
        }
    }
}

/// Private notes. A locked note keeps its title and header in the clear, so it
/// can be listed, moved and renamed, and its words encrypted: AES-256-GCM, with
/// a key made from a passphrase of its own and a salt kept in the header
/// (`locked: v1.<salt>`). The passphrase is not stored anywhere, so a forgotten
/// one can't be recovered. An unlocked note's key is remembered, in memory only,
/// until it is locked again or Emerson quits.
enum Vault {
    static let rounds: UInt32 = 210_000
    /// What opens the encrypted words, so a sealed body can be told from words.
    static let seal = "<!-- sealed: AES-256-GCM -->"

    // MARK: Reading a note's text

    private static func header(_ text: String) -> (lines: [String], end: Int)? {
        let lines = text.components(separatedBy: "\n")
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else { return nil }
        return (lines, end)
    }

    private static func field(_ name: String, in text: String) -> String? {
        guard let (lines, end) = header(text) else { return nil }
        return lines[1..<end].first { $0.hasPrefix(name + ": ") }.map { String($0.dropFirst(name.count + 2)) }
    }

    /// Whether the header says the note is locked, whether its words are
    /// encrypted at the moment or are being written.
    static func isLocked(_ text: String) -> Bool { field("locked", in: text) != nil }

    /// Whether the words under the header are the encrypted ones.
    static func isSealed(_ text: String) -> Bool {
        guard let (lines, end) = header(text) else { return false }
        return lines[(end + 1)...].first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } == seal
    }

    static func noteID(of text: String) -> String? { field("id", in: text) }

    private static func salt(of text: String) -> Data? {
        guard let value = field("locked", in: text), value.hasPrefix("v1.") else { return nil }
        return Data(base64Encoded: String(value.dropFirst(3)))
    }

    /// Whether a sealed note holds its encrypted words and nothing else. Lines
    /// added to one would spoil them, and the note could never be opened again.
    static func isWhole(_ text: String) -> Bool {
        guard let (lines, end) = header(text) else { return false }
        var words = lines[(end + 1)...].drop { $0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard words.first == seal else { return false }
        words = words.dropFirst()
        while words.last?.isEmpty == true { words = words.dropLast() }
        return !words.isEmpty && words.dropLast().allSatisfy { $0.count == 76 }
            && words.allSatisfy { $0.range(of: #"^[A-Za-z0-9+/=]{1,76}$"#, options: .regularExpression) != nil }
    }

    /// Says no to adding to a private note that isn't open. Files are checked
    /// before anything is put beside them.
    static func refuseSealed(_ path: String) throws {
        if let text = read(path), isSealed(text) { throw VaultError.locked }
    }

    /// A new note made private the same way as `original`: the same passphrase
    /// opens it. Writing it fails unless the original is open.
    static func privately(_ copy: String, like original: String) throws -> String {
        guard let lock = field("locked", in: original), let old = noteID(of: original),
              let new = noteID(of: copy), let parts = header(copy) else { throw VaultError.locked }
        shareKey(from: old, to: new)
        var lines = parts.lines
        lines.insert("locked: " + lock, at: parts.end)
        return lines.joined(separator: "\n")
    }

    /// For a copy of a private note: it opens with the same key.
    static func shareKey(from old: String, to new: String) {
        if let key = key(for: old) { remember(key, for: new) }
    }

    // MARK: Keys

    nonisolated(unsafe) private static var keys: [String: SymmetricKey] = [:]
    private static let guardKeys = NSLock()

    private static func key(for id: String) -> SymmetricKey? {
        guardKeys.lock(); defer { guardKeys.unlock() }
        return keys[id]
    }

    private static func remember(_ key: SymmetricKey?, for id: String) {
        guardKeys.lock(); defer { guardKeys.unlock() }
        keys[id] = key
    }

    /// Whether a note's words can be read now.
    static func isOpen(_ text: String) -> Bool {
        guard let id = noteID(of: text) else { return false }
        return key(for: id) != nil
    }

    /// Forgets the key of one note, or of all.
    static func lockAgain(id: String? = nil) {
        guardKeys.lock(); defer { guardKeys.unlock() }
        if let id { keys[id] = nil } else { keys = [:] }
    }

    static func derive(_ passphrase: String, salt: Data) -> SymmetricKey {
        var out = [UInt8](repeating: 0, count: 32)
        let secret = Array(passphrase.precomposedStringWithCanonicalMapping.utf8)
        salt.withUnsafeBytes { saltBytes in
            _ = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), secret.map { Int8(bitPattern: $0) }, secret.count,
                                     saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                     CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, &out, out.count)
        }
        return SymmetricKey(data: out)
    }

    // MARK: Locking and opening

    /// Words scrambled with a password, for a page that opens in a browser:
    /// the salt, and the nonce, ciphertext and tag together (as the browser's
    /// AES-GCM wants them, nonce first).
    static func seal(_ data: Data, password: String) throws -> (salt: Data, box: Data) {
        guard !password.isEmpty else { throw VaultError.emptyPassphrase }
        var random = [UInt8](repeating: 0, count: 16)
        for i in random.indices { random[i] = UInt8.random(in: 0...255) }
        let salt = Data(random)
        let box = try AES.GCM.seal(data, using: derive(password, salt: salt))
        return (salt, box.combined!)
    }

    /// A note's whole text with its words encrypted, and the key that opens it.
    /// `text` is a note not yet locked.
    static func lock(_ text: String, passphrase: String) throws -> (sealed: String, key: SymmetricKey) {
        guard !passphrase.isEmpty else { throw VaultError.emptyPassphrase }
        guard let parts = header(text) else { throw VaultError.notLocked }
        var lines = parts.lines
        var random = [UInt8](repeating: 0, count: 16)
        for i in random.indices { random[i] = UInt8.random(in: 0...255) }
        let salt = Data(random)
        let key = derive(passphrase, salt: salt)
        lines.insert("locked: v1." + salt.base64EncodedString(), at: parts.end)
        let marked = lines.joined(separator: "\n")
        return (try sealed(marked, with: key), key)
    }

    /// Encrypts the words of a note whose header says it is locked.
    private static func sealed(_ text: String, with key: SymmetricKey) throws -> String {
        guard let (lines, end) = header(text), let id = noteID(of: text) else { throw VaultError.notLocked }
        let words = lines[(end + 1)...].joined(separator: "\n")
        let box = try AES.GCM.seal(Data(words.utf8), using: key, authenticating: Data(id.utf8))
        let encoded = box.combined!.base64EncodedString()
        var wrapped: [String] = []
        var rest = Substring(encoded)
        while !rest.isEmpty { wrapped.append(String(rest.prefix(76))); rest = rest.dropFirst(76) }
        return (Array(lines[...end]) + ["", seal] + wrapped + [""]).joined(separator: "\n")
    }

    /// A locked note's text, written out, with its words encrypted by the key
    /// remembered for it.
    static func sealing(_ text: String) throws -> String {
        guard let id = noteID(of: text), let key = key(for: id) else { throw VaultError.locked }
        return try sealed(text, with: key)
    }

    /// The note's text with its words readable: its header (still saying it is
    /// locked) and the words, found with the passphrase's key.
    private static func opened(_ text: String, with key: SymmetricKey) -> String? {
        guard let (lines, end) = header(text), let id = noteID(of: text) else { return nil }
        let body = lines[(end + 1)...].filter { !$0.isEmpty && $0 != seal }.joined()
        guard let data = Data(base64Encoded: body), let box = try? AES.GCM.SealedBox(combined: data),
              let words = try? AES.GCM.open(box, using: key, authenticating: Data(id.utf8)) else { return nil }
        return (Array(lines[...end]) + [String(decoding: words, as: UTF8.self)]).joined(separator: "\n")
    }

    /// Opens a note with a passphrase, remembering the key if it is right.
    static func unlock(_ text: String, passphrase: String) throws {
        guard isLocked(text), let salt = salt(of: text), let id = noteID(of: text) else { throw VaultError.notLocked }
        let key = derive(passphrase, salt: salt)
        guard opened(text, with: key) != nil else { throw VaultError.wrongPassphrase }
        remember(key, for: id)
    }

    /// The text of a locked note's file with the passphrase it was opened with,
    /// without its lock: for taking the lock off.
    static func unlocked(_ text: String) -> String? {
        guard let plain = opening(text), let (lines, _) = header(plain) else { return nil }
        return lines.filter { !$0.hasPrefix("locked: ") }.joined(separator: "\n")
    }

    /// The file's text, with the words readable if the note is locked and open.
    static func opening(_ text: String) -> String? {
        guard isLocked(text), isSealed(text), let id = noteID(of: text), let key = key(for: id) else { return nil }
        return opened(text, with: key)
    }

    /// The same, for changes that need to say why a file couldn't be read.
    static func text(_ path: String) throws -> String {
        let text = try String(contentsOfFile: path, encoding: .utf8)
        return opening(text) ?? text
    }

    /// Reads a note's file: its words are plain if it is open, whatever else.
    static func read(_ path: String) -> String? {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        return opening(text) ?? text
    }
}
