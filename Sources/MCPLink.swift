import Foundation
import Darwin

/// How Emerson's MCP server (a separate program Claude starts) asks the running
/// app whether Claude may do something. They talk over a socket in the app's
/// own folder, one question and one answer to a connection.
enum MCPLink {
    static let bundleID = "com.brandonhull.emerson"

    static var folder: String {
        let library = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return library.appendingPathComponent(bundleID).path
    }
    /// Tests point this somewhere else, so they never meet the real app.
    static var socketPath: String { ProcessInfo.processInfo.environment["EMERSON_MCP_SOCKET"] ?? folder + "/mcp.sock" }

    /// What kind of access is wanted. Approval is given for a kind, to a client.
    enum Kind: String, Codable, CaseIterable {
        case read, write, destructive

        var phrase: String {
            switch self {
            case .read: "read your notes"
            case .write: "add to and change your notes"
            case .destructive: "move or delete your notes"
            }
        }
    }

    struct Request: Codable, Equatable {
        var client: String      // such as "Claude Desktop", as it names itself
        var kind: Kind
        var summary: String     // what it is about to do, in words
    }

    struct Reply: Codable, Equatable {
        var allow: Bool
        var why: String?
    }

    // MARK: Sockets

    private static func address(_ path: String) -> sockaddr_un {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8.prefix(100))
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            for (i, byte) in bytes.enumerated() { raw[i] = byte }
        }
        return address
    }

    private static func send(_ data: Data, on fd: Int32) {
        var line = data
        line.append(10)
        line.withUnsafeBytes { raw in
            var sent = 0
            while sent < raw.count {
                let n = write(fd, raw.baseAddress! + sent, raw.count - sent)
                if n <= 0 { break }
                sent += n
            }
        }
    }

    private static func line(from fd: Int32) -> Data? {
        var data = Data()
        var byte: UInt8 = 0
        while data.count < 1_000_000, read(fd, &byte, 1) == 1 {
            if byte == 10 { return data }
            data.append(byte)
        }
        return data.isEmpty ? nil : data
    }

    // MARK: The server's side

    /// Asks the app. If it isn't running it is opened and waited for.
    static func ask(_ request: Request, waiting: TimeInterval = 150) -> Reply {
        guard let body = try? JSONEncoder().encode(request) else { return Reply(allow: false, why: "Couldn't ask.") }
        var launched = false
        for _ in 0..<20 {
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else { break }
            var to = address(socketPath)
            let ok = withUnsafePointer(to: &to) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            } == 0
            if ok {
                var limit = timeval(tv_sec: Int(waiting), tv_usec: 0)
                setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
                send(body, on: fd)
                defer { close(fd) }
                guard let answer = line(from: fd), let reply = try? JSONDecoder().decode(Reply.self, from: answer) else {
                    return Reply(allow: false, why: "Emerson didn't answer. Open Emerson and try again.")
                }
                return reply
            }
            close(fd)
            if !launched {
                launched = true
                let open = Process()
                open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                open.arguments = ["-g", "-b", bundleID]
                try? open.run()
            }
            Thread.sleep(forTimeInterval: 1)
        }
        return Reply(allow: false, why: "Emerson isn't running, so there is no one to approve this. Open Emerson and try again.")
    }

    // MARK: The app's side

    /// Listens for questions, handing each to `handle` with a way to answer.
    /// Runs on its own thread; `handle` is called from there.
    static func listen(_ handle: @escaping (Request, @escaping (Reply) -> Void) -> Void) {
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        unlink(socketPath)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        var to = address(socketPath)
        let bound = withUnsafePointer(to: &to) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        } == 0
        guard bound, Darwin.listen(fd, 8) == 0 else { close(fd); return }
        chmod(socketPath, 0o600)
        Thread.detachNewThread {
            while true {
                let client = accept(fd, nil, nil)
                if client < 0 { continue }
                // Claude may give up waiting before the person answers. Writing to
                // it then must fail quietly, not end the app. Set now, while it is
                // still connected.
                var quiet: Int32 = 1
                setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &quiet, socklen_t(MemoryLayout<Int32>.size))
                DispatchQueue.global().async {
                    guard let asked = line(from: client), let request = try? JSONDecoder().decode(Request.self, from: asked) else {
                        close(client)
                        return
                    }
                    handle(request) { reply in
                        if let data = try? JSONEncoder().encode(reply) { send(data, on: client) }
                        close(client)
                    }
                }
            }
        }
    }
}
