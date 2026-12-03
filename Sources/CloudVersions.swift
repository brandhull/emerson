import Foundation

/// The versions iCloud sets aside when a note is changed on two devices before
/// they have caught up with each other.
enum CloudVersions {
    /// Notes with a version waiting. Only ones already downloaded can be read.
    static func conflicts(among paths: [String]) -> [Conflict] {
        paths.sorted().flatMap { path in
            waiting(path).filter(\.hasLocalContents)
                .map { Conflict(path: path, other: .version($0.url.path)) }
        }
    }

    private static func waiting(_ path: String) -> [NSFileVersion] {
        NSFileVersion.unresolvedConflictVersionsOfItem(at: URL(fileURLWithPath: path)) ?? []
    }

    static func version(of path: String, at file: String) -> NSFileVersion? {
        waiting(path).first { $0.url.path == file }
    }

    /// The device that saved the note as it reads now.
    static func device(of path: String) -> String? {
        NSFileVersion.currentVersionOfItem(at: URL(fileURLWithPath: path))?.localizedNameOfSavingComputer
    }

    /// Tells iCloud a version has been dealt with.
    static func settle(_ version: NSFileVersion) throws {
        version.isResolved = true
        try version.remove()
    }
}
