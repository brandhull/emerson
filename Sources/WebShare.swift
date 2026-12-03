import Foundation
import ImageIO
import Security
import UniformTypeIdentifiers

/// Public links: a note published as a web page on the person's own AWS
/// account (see Share/), found at an address nobody can guess. The page is one
/// file, optionally locked with a password inside it.
enum WebShare {
    enum Failure: LocalizedError {
        case notSetUp, refused(Int), unreachable(String), tooBig

        var errorDescription: String? {
            switch self {
            case .notSetUp: "Public links aren't set up yet. Add the setup code in Settings."
            case .refused(401): "The server didn't accept the secret in Settings."
            case .refused(413), .tooBig: "That note is too large to share. Try leaving out the sub-notes or pictures."
            case .refused(let code): "The server answered \(code)."
            case .unreachable(let why): "Couldn't reach the server: \(why)"
            }
        }
    }

    /// Where to publish, where pages are read, and the secret that allows it.
    struct Setup: Codable, Equatable {
        var publish: String
        var base: String
        var token: String
    }

    static let prefix = "emerson-share:"

    /// The text Share/deploy.sh prints, which one paste sets up a device with.
    static func code(for setup: Setup) -> String {
        prefix + ((try? JSONEncoder().encode(setup))?.base64EncodedString() ?? "")
    }

    static func setup(fromCode text: String) -> Setup? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(prefix), let data = Data(base64Encoded: String(trimmed.dropFirst(prefix.count))),
              var setup = try? JSONDecoder().decode(Setup.self, from: data) else { return nil }
        setup.publish = setup.publish.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        setup.base = setup.base.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard setup.publish.hasPrefix("https://"), setup.base.hasPrefix("https://"), setup.token.count >= 32 else { return nil }
        return setup
    }

    // MARK: Keeping the setup (in this device's keychain)

    private static let service = "com.brandonhull.emerson.share"

    static var saved: Setup? {
        get {
            let ask: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                      kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
            var found: CFTypeRef?
            guard SecItemCopyMatching(ask as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
            return try? JSONDecoder().decode(Setup.self, from: data)
        }
        set {
            let match: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
            SecItemDelete(match as CFDictionary)
            guard let newValue, let data = try? JSONEncoder().encode(newValue) else { return }
            var add = match
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    // MARK: Addresses

    /// A fresh page id: 22 characters nobody can guess.
    static func newID() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func link(_ id: String, _ setup: Setup) -> URL? { URL(string: setup.base + "/p/" + id) }

    // MARK: Publishing

    private static func request(_ method: String, _ id: String, _ setup: Setup, body: Data? = nil) throws -> URLRequest {
        guard id.range(of: #"^[A-Za-z0-9_-]{22,64}$"#, options: .regularExpression) != nil,
              let url = URL(string: setup.publish + "/" + id) else { throw Failure.notSetUp }
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = method
        request.setValue("Bearer " + setup.token, forHTTPHeaderField: "Authorization")
        if let body { request.setValue("text/html; charset=utf-8", forHTTPHeaderField: "Content-Type"); request.httpBody = body }
        return request
    }

    private static func send(_ request: URLRequest) async throws {
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else { throw Failure.refused(code) }
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure.unreachable(error.localizedDescription)
        }
    }

    /// Puts a page at its id, replacing what was there.
    static func upload(_ html: Data, id: String) async throws {
        guard let setup = saved else { throw Failure.notSetUp }
        guard html.count < 5_500_000 else { throw Failure.tooBig }
        try await send(try request("PUT", id, setup, body: html))
    }

    /// Takes a page down, so its link stops working.
    static func remove(id: String) async throws {
        guard let setup = saved else { throw Failure.notSetUp }
        try await send(try request("DELETE", id, setup))
    }

    // MARK: Pictures

    /// A picture shrunk to fit a web page: no more than 1600 points across,
    /// as a JPEG (or kept as it is if it is small, or a PNG or GIF).
    static func picture(_ found: Media.Picture) -> WebPage.Picture? {
        guard found.url.isFileURL, let source = CGImageSourceCreateWithURL(found.url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 1600]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.78] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { return nil }
        return WebPage.Picture(mime: "image/jpeg", data: out as Data)
    }
}
