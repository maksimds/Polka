import CoreServices
import Foundation

/// "Add Downloads to Polka" outside the Downloads folder (FR-33): macOS's file change
/// log (FSEvents, what Finder and Time Machine use) for the home folder, reporting
/// files created, renamed into place or given new extended attributes, such as the
/// download stamp a browser adds once a file is saved. `DownloadCatcher` decides which
/// are new downloads.
///
/// It needs no Spotlight index and no permission to watch. Started from an event ID
/// saved before Polka quit, macOS replays what changed meanwhile, so downloads saved
/// while Polka wasn't running are reported when it starts.
///
/// Events arrive on a queue of their own, where `wants` sorts out the paths worth a
/// look (the Library alone changes all the time); those are handed to the main thread.
final class DownloadEvents {
    /// Told on the main thread about files worth a look, and the last event ID seen.
    var onFound: (@MainActor ([URL], FSEventStreamEventId) -> Void)?

    private let paths: [String]
    private let since: FSEventStreamEventId
    private let wants: (String) -> Bool
    private let queue = DispatchQueue(label: "com.maksimds.Polka.downloadEvents", qos: .utility)
    private var stream: FSEventStreamRef?

    /// `since` is an event ID saved before, or nil for changes from now on.
    init(paths: [String], since: FSEventStreamEventId?, wants: @escaping (String) -> Bool) {
        self.paths = paths
        // An ID ahead of the log (a log that was reset) would report nothing.
        let current = FSEventsGetCurrentEventId()
        self.since = since.flatMap { $0 <= current ? $0 : nil } ?? FSEventStreamEventId(kFSEventStreamEventIdSinceNow)
        self.wants = wants
    }

    deinit {
        stop()
    }

    static var currentEventID: FSEventStreamEventId {
        FSEventsGetCurrentEventId()
    }

    @discardableResult
    func start() -> Bool {
        guard stream == nil else { return true }
        var context = FSEventStreamContext(version: 0,
                                           info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, eventFlags, eventIDs in
            guard let info else { return }
            let events = Unmanaged<DownloadEvents>.fromOpaque(info).takeUnretainedValue()
            let paths = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] ?? []
            events.received(paths: paths,
                            flags: Array(UnsafeBufferPointer(start: eventFlags, count: count)),
                            ids: Array(UnsafeBufferPointer(start: eventIDs, count: count)))
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes)
        guard let stream = FSEventStreamCreate(kCFAllocatorDefault, callback, &context,
                                               paths as CFArray, since, 0.5, flags) else {
            Log.app.error("Couldn't follow file changes for downloads")
            return false
        }
        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            Log.app.error("Couldn't start following file changes for downloads")
            return false
        }
        self.stream = stream
        return true
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    /// On the stream's queue.
    private func received(paths: [String], flags: [FSEventStreamEventFlags], ids: [FSEventStreamEventId]) {
        let interesting = FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated
            | kFSEventStreamEventFlagItemRenamed
            | kFSEventStreamEventFlagItemXattrMod
            | kFSEventStreamEventFlagItemModified)
        var found: [URL] = []
        var seen = Set<String>()
        for (path, flag) in zip(paths, flags) where flag & interesting != 0 {
            let path = Self.withoutDataVolume(path)
            guard seen.insert(path).inserted, wants(path) else { continue }
            found.append(URL(fileURLWithPath: path))
        }
        guard !found.isEmpty, let lastID = ids.max() else { return }
        let onFound = self.onFound
        DispatchQueue.main.async {
            MainActor.assumeIsolated { onFound?(found, lastID) }
        }
    }

    /// The same place, as the rest of Polka writes it.
    static func withoutDataVolume(_ path: String) -> String {
        let prefix = "/System/Volumes/Data/"
        return path.hasPrefix(prefix) ? "/" + path.dropFirst(prefix.count) : path
    }
}
