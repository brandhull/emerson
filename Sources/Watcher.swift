import CoreServices
import Foundation

/// Tells when anything below a folder changes, whoever changed it: another app,
/// a sync or Emerson itself.
final class FolderWatcher {
    private var stream: FSEventStreamRef?
    private let changed: @MainActor () -> Void

    init(folder: String, changed: @escaping @MainActor () -> Void) {
        self.changed = changed
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let heard: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            // The stream is given the main queue below.
            MainActor.assumeIsolated { watcher.changed() }
        }
        stream = FSEventStreamCreate(nil, heard, &context, [folder] as CFArray,
                                     FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.4,
                                     FSEventStreamCreateFlags(kFSEventStreamCreateFlagWatchRoot))
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
    }

    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
