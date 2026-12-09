import Combine
import CoreServices
import Foundation

/// "Add Downloads to Polka" in Settings (FR-33). While it's on, new downloads go on the
/// shelf as soon as they've finished arriving, as references: the files stay where
/// they were saved, and removing a tile leaves its file alone.
///
/// Two routes, since Polka can't change where downloads go (each browser has its own
/// setting, and "Save As" goes anywhere):
///
/// - The Downloads folder is watched itself (`FolderWatcher`), and everything new there
///   counts: downloads from any browser, AirDrop, Mail attachments, and anything saved
///   or moved there. New means a name not seen before (`DownloadArrivals`); the names
///   are remembered in Polka's folder, starting with everything already there when the
///   setting is turned on.
/// - Everywhere else in the home folder, only real downloads count: files macOS's
///   file change log reports (`DownloadEvents`, FSEvents) that carry a fresh download
///   stamp that isn't one already caught (a copy of a download keeps its stamp, so a
///   tile dragged out to the Desktop doesn't come back as a new one). Not Spotlight:
///   its index can fall hours behind, and Chrome's "Save Image As" leaves no
///   "Where from" for it to find.
///
/// Downloads that arrived while Polka wasn't running are picked up when it starts:
/// the names seen, the stamps caught, when Polka last looked and the change log's
/// last event are kept, and macOS replays what changed since.
///
/// Safari's "Open safe files after downloading" unzips a download and then throws the
/// zip away; a tile put on the shelf from Downloads in the last two minutes whose file
/// has gone to the Trash, or for good, is taken off the shelf again.
///
/// Reading Downloads makes macOS ask once for access, so files are read off the main
/// thread. Turned down, Settings says so (`cannotRead`).
@MainActor
final class DownloadCatcher: ObservableObject {
    /// In Polka's own settings: whether it's on.
    static let enabledKey = "catchDownloads"
    /// In Polka's own settings: when Polka last looked for downloads, so those saved
    /// while it wasn't running are found when it starts.
    static let sinceKey = "catchDownloadsSince"
    /// How long a tile counts as just caught, for Safari's thrown-away zips.
    static let recentTime: TimeInterval = 120
    /// In Polka's own settings: the last file change seen, for macOS to replay what
    /// changed after it when Polka starts.
    static let eventIDKey = "catchDownloadsEventID"
    /// How long a caught download's stamp is remembered.
    static let eventMemory: TimeInterval = 7 * 24 * 3600

    @Published private(set) var isEnabled = false
    /// macOS wouldn't let Polka read the Downloads folder.
    @Published private(set) var cannotRead = false

    /// Told about downloads just put on the shelf.
    var onAdded: (@MainActor (Set<ShelfItem.ID>) -> Void)?

    let folder: URL
    private let home: URL
    private let store: ShelfStore
    /// Where what has been seen is kept between launches. Without it (no folder of
    /// Polka's own) it's only kept while Polka runs.
    private let seenFile: URL?
    private let defaults: UserDefaults
    /// How long a new file has to sit unchanged before it's taken, and how long the
    /// folder has to be quiet before it's looked at.
    private let settleTime: TimeInterval
    /// Off in tests, which hand files to `consider` themselves.
    private let searchesElsewhere: Bool
    private let now: () -> Date

    /// The names seen in Downloads. Nil until it has been read once since the
    /// setting was turned on (or since the file of names was lost): that first look
    /// only learns what's there.
    private var known: Set<String>?
    /// Download stamps put on the shelf, by their ID, and when.
    private var stamps: [String: Date] = [:]
    /// When this watch began: when the setting was turned on, or when Polka last
    /// looked before it started. A download stamped well before isn't new.
    private var since = Date()
    private let watcher = FolderWatcher()
    private var isWatching = false
    private var changes: DownloadEvents?
    /// The last file change reported, saved as progress.
    private var lastEventID: FSEventStreamEventId?
    private var lookTask: Task<Void, Never>?
    private var isReading = false
    private var needsAnotherLook = false
    /// Files found elsewhere that were taken, by path and when they were last
    /// written, so another change to one (macOS marking it opened) changes nothing.
    private var judged: Set<String> = []
    /// Bumped whenever the switch changes, so work started before is ignored.
    private var generation = 0
    /// Tiles put on the shelf from Downloads lately, with their file's name and when.
    private var recent: [ShelfItem.ID: (name: String, caught: Date)] = [:]

    init(store: ShelfStore,
         folder: URL,
         seenFile: URL?,
         home: URL = FileManager.default.homeDirectoryForCurrentUser,
         defaults: UserDefaults = .standard,
         settleTime: TimeInterval = 1,
         searchesElsewhere: Bool = true,
         now: @escaping () -> Date = Date.init) {
        self.store = store
        self.folder = folder
        self.seenFile = seenFile
        self.home = home
        self.defaults = defaults
        self.settleTime = settleTime
        self.searchesElsewhere = searchesElsewhere
        self.now = now
    }

    /// The user's Downloads folder.
    static func standardFolder() -> URL? {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
    }

    func start() {
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        guard isEnabled else { return }
        let seen = seenFile.flatMap(DownloadArrivals.loadSeen)
        known = seen?.names
        stamps = seen?.events ?? [:]
        let lastLook = (defaults.object(forKey: Self.sinceKey) as? Double).map(Date.init(timeIntervalSince1970:))
        since = lastLook ?? now()
        look()
        follow(from: (defaults.object(forKey: Self.eventIDKey) as? NSNumber)?.uint64Value)
    }

    /// Tries again when Settings opens, in case access to Downloads has been allowed since.
    func refresh() {
        guard isEnabled, cannotRead || !isWatching else { return }
        look()
    }

    /// The switch in Settings. Turning it on starts from now: nothing already saved
    /// is taken.
    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        defaults.set(enabled, forKey: Self.enabledKey)
        isEnabled = enabled
        generation += 1
        known = nil
        stamps = [:]
        judged = []
        lastEventID = nil
        recent = [:]
        if let seenFile {
            try? FileManager.default.removeItem(at: seenFile)
        }
        if enabled {
            since = now()
            saveProgress()
            look()
            follow(from: nil)
            Log.app.info("Downloads now go on the shelf")
        } else {
            defaults.removeObject(forKey: Self.sinceKey)
            defaults.removeObject(forKey: Self.eventIDKey)
            lookTask?.cancel()
            stopWatching()
            changes?.stop()
            changes = nil
            cannotRead = false
            Log.app.info("Downloads no longer go on the shelf")
        }
    }

    /// Notes that Polka has looked up to now. Called after each look and as Polka quits.
    func saveProgress() {
        guard isEnabled else { return }
        defaults.set(now().timeIntervalSince1970, forKey: Self.sinceKey)
        guard searchesElsewhere else { return }
        defaults.set(NSNumber(value: lastEventID ?? DownloadEvents.currentEventID), forKey: Self.eventIDKey)
    }

    // MARK: - The Downloads folder

    /// Reads the folder off the main thread, then takes what has arrived. A look
    /// asked for while one is running runs once that one is done.
    func look() {
        guard isEnabled else { return }
        guard !isReading else {
            needsAnotherLook = true
            return
        }
        isReading = true
        let folder = self.folder
        let generation = self.generation
        Task {
            let result = await Task.detached(priority: .utility) {
                Result(catching: { try DownloadArrivals.entries(in: folder) })
            }.value
            isReading = false
            if generation == self.generation, isEnabled {
                take(result)
            }
            if needsAnotherLook {
                needsAnotherLook = false
                look()
            }
        }
    }

    /// Waits for the folder to be quiet first: several changes in a row are one look.
    private func scheduleLook() {
        lookTask?.cancel()
        lookTask = Task { [weak self, settleTime] in
            try? await Task.sleep(for: .seconds(max(settleTime, 0.05)))
            guard !Task.isCancelled else { return }
            self?.look()
        }
    }

    private func take(_ result: Result<[DownloadArrivals.Entry], Error>) {
        let entries: [DownloadArrivals.Entry]
        switch result {
        case .success(let found):
            entries = found
        case .failure(let error):
            if !cannotRead {
                Log.app.error("""
                    Can't read the Downloads folder: \(error.logCode, privacy: .public), \
                    \(error.localizedDescription, privacy: .private)
                    """)
            }
            cannotRead = true
            return
        }
        cannotRead = false
        watch()

        guard let known else {
            known = DownloadArrivals.snapshot(entries)
            saveSeen()
            return
        }
        let sweep = DownloadArrivals.sweep(entries, known: known, now: now(), settleTime: settleTime)
        if sweep.known != known {
            self.known = sweep.known
            saveSeen()
        }
        if sweep.isWaiting {
            scheduleLook()
        }
        letGoOfThrownAway(present: Set(entries.map(\.name)))

        // Everything new in Downloads counts, whatever its stamp: an unzipped folder
        // carries its zip's. The stamps are noted, so copies elsewhere aren't caught.
        let files = sweep.arrived.map { folder.appendingPathComponent($0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        let stamps = files.compactMap { DownloadArrivals.quarantine(of: $0)?.eventID }
        let added = put(files.map { ShelfItem.Draft(fileURL: $0) }, stamps: stamps)
        let date = now()
        for item in added {
            recent[item.id] = (item.url.lastPathComponent, date)
        }
        saveProgress()
    }

    /// A tile caught lately whose file has gone from Downloads to the Trash, or for
    /// good, leaves the shelf: Safari throwing away a zip it has just unzipped. One
    /// moved somewhere else stays, following its file.
    private func letGoOfThrownAway(present: Set<String>) {
        let date = now()
        for (id, caught) in recent {
            if date.timeIntervalSince(caught.caught) > Self.recentTime {
                recent[id] = nil
                continue
            }
            guard !present.contains(caught.name) else { continue }
            recent[id] = nil
            guard let item = store.items.first(where: { $0.id == id }),
                  case .file(let path, let bookmark) = item.source,
                  FileReference.locate(path: path, bookmark: bookmark) == .missing else { continue }
            store.remove(id: id)
            Log.app.info("Took a download that went to the Trash off the shelf")
        }
    }

    private func watch() {
        guard !isWatching else { return }
        isWatching = true
        watcher.watch(folder) { [weak self] in
            self?.scheduleLook()
        }
    }

    private func stopWatching() {
        watcher.stop()
        isWatching = false
    }

    // MARK: - Everywhere else

    /// Follows file changes in the home folder, from `eventID` (saved before Polka
    /// quit) or from now.
    private func follow(from eventID: FSEventStreamEventId?) {
        guard searchesElsewhere else { return }
        changes?.stop()
        let home = self.home.standardizedFileURL.path
        let downloads = folder.standardizedFileURL.path
        let changes = DownloadEvents(paths: [home], since: eventID) { path in
            DownloadArrivals.isSearchedPlace(path, home: home, downloads: downloads)
                && !DownloadArrivals.isUnfinished((path as NSString).lastPathComponent, among: [])
        }
        changes.onFound = { [weak self] files, lastID in
            guard let self, self.changes === changes else { return }
            lastEventID = max(lastEventID ?? 0, lastID)
            consider(files)
        }
        if changes.start() {
            self.changes = changes
        }
    }

    /// One file found elsewhere, decided on off the main thread.
    private struct Found {
        let file: URL
        let key: String
        let verdict: DownloadArrivals.Verdict
        let draft: ShelfItem.Draft?
    }

    /// Files changed outside Downloads: each new, fresh download among them
    /// goes on the shelf. Read off the main thread, since a first look into the
    /// Desktop or Documents can wait on macOS asking.
    func consider(_ files: [URL]) {
        guard isEnabled, !files.isEmpty else { return }
        let home = self.home.standardizedFileURL.path
        let downloads = folder.standardizedFileURL.path
        let since = self.since
        let settleTime = self.settleTime
        let date = now()
        let judged = self.judged
        let generation = self.generation
        Task {
            let found = await Task.detached(priority: .utility) { () -> [Found] in
                files.compactMap { file in
                    let file = file.standardizedFileURL
                    guard let key = Self.key(for: file), !judged.contains(key) else { return nil }
                    let verdict = DownloadArrivals.verdict(for: file, home: home, downloads: downloads,
                                                           since: since, now: date, settleTime: settleTime)
                    var draft: ShelfItem.Draft?
                    if case .take = verdict {
                        draft = ShelfItem.Draft(fileURL: file)
                    }
                    return Found(file: file, key: key, verdict: verdict, draft: draft)
                }
            }.value
            guard generation == self.generation, isEnabled else { return }
            takeFound(found)
        }
    }

    private func takeFound(_ found: [Found]) {
        var drafts: [ShelfItem.Draft] = []
        var stamps: [String] = []
        var waiting: [URL] = []
        for one in found {
            switch one.verdict {
            case .wait:
                waiting.append(one.file)
            case .skip:
                // Not noted: a browser may add its stamp a moment after the file lands,
                // and that change brings the file back for another look.
                break
            case .take(let quarantine):
                judged.insert(one.key)
                // A copy or a move of a download already caught.
                if let id = quarantine.eventID, self.stamps[id] != nil { continue }
                guard let draft = one.draft else { continue }
                drafts.append(draft)
                if let id = quarantine.eventID {
                    stamps.append(id)
                }
            }
        }
        if !waiting.isEmpty {
            Task { [weak self, settleTime] in
                try? await Task.sleep(for: .seconds(max(settleTime, 0.5)))
                self?.consider(waiting)
            }
        }
        put(drafts, stamps: stamps)
        saveProgress()
    }

    /// The path and when the file was last written; nil once it's gone.
    nonisolated private static func key(for file: URL) -> String? {
        guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey]) else { return nil }
        let written = values.contentModificationDate?.timeIntervalSince1970 ?? 0
        return "\(file.path)|\(written)"
    }

    // MARK: - Onto the shelf

    /// Puts downloads on the shelf, noting their stamps. Anything already there, such
    /// as a file Polka itself saved, or a caught download that has moved since, is
    /// left where it is without a message.
    @discardableResult
    private func put(_ drafts: [ShelfItem.Draft], stamps: [String]) -> [ShelfItem] {
        guard !drafts.isEmpty else { return [] }
        // Follows moved files first, so one already on the shelf is found by its path.
        store.refreshReferences()
        let added = store.add(drafts).added
        let date = now()
        for id in stamps {
            self.stamps[id] = date
        }
        saveSeen()
        guard !added.isEmpty else { return [] }
        Log.app.info("Put \(added.count) download(s) on the shelf")
        onAdded?(Set(added.map(\.id)))
        return added
    }

    private func saveSeen() {
        let cutoff = now().addingTimeInterval(-Self.eventMemory)
        stamps = stamps.filter { $0.value >= cutoff }
        guard let seenFile else { return }
        do {
            try DownloadArrivals.saveSeen(.init(names: known, events: stamps), to: seenFile)
        } catch {
            Log.app.error("Couldn't save the downloads seen: \(error.logCode, privacy: .public)")
        }
    }
}
