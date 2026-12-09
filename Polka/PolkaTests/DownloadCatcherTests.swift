import Foundation
import Testing
@testable import Polka

/// "Add Downloads to Polka" (FR-33): which entries are new, finished downloads.
struct DownloadArrivalsTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func entry(_ name: String, secondsAgo: TimeInterval = 60) -> DownloadArrivals.Entry {
        let date = now.addingTimeInterval(-secondsAgo)
        return DownloadArrivals.Entry(name: name, added: date, modified: date)
    }

    @Test func browsersFilesInProgressAreUnfinished() {
        let names: Set<String> = ["report.pdf.download", "Unconfirmed 4821.crdownload", "movie.mp4",
                                  "movie.mp4.part", "song.partial", "old.opdownload", "notes.part.txt"]
        #expect(DownloadArrivals.isUnfinished("report.pdf.download", among: names))
        #expect(DownloadArrivals.isUnfinished("Unconfirmed 4821.crdownload", among: names))
        #expect(DownloadArrivals.isUnfinished("movie.mp4.part", among: names))
        // Firefox's empty placeholder under the final name.
        #expect(DownloadArrivals.isUnfinished("movie.mp4", among: names))
        #expect(DownloadArrivals.isUnfinished("song.partial", among: names))
        #expect(DownloadArrivals.isUnfinished("old.opdownload", among: names))
        #expect(DownloadArrivals.isUnfinished(".DS_Store", among: names))
        #expect(!DownloadArrivals.isUnfinished("notes.part.txt", among: names))
        #expect(!DownloadArrivals.isUnfinished("movie.mp4", among: ["movie.mp4"]))
    }

    @Test func turningItOnLearnsWhatsThereButNotDownloadsInProgress() {
        let known = DownloadArrivals.snapshot([entry("old.pdf"), entry("Folder"), entry("big.zip.crdownload")])
        #expect(known == ["old.pdf", "Folder"])
    }

    @Test func aNewNameArrivesOnceItHasSettled() {
        let sweep = DownloadArrivals.sweep([entry("old.pdf"), entry("new.zip"), entry("writing.mov", secondsAgo: 0.2)],
                                           known: ["old.pdf", "deleted.txt"], now: now, settleTime: 1)
        #expect(sweep.arrived == ["new.zip"])
        // A name that's gone is forgotten, so downloading it again counts as new.
        #expect(sweep.known == ["old.pdf", "new.zip"])
        #expect(sweep.isWaiting)
    }

    @Test func aKnownFileBeingEditedIsntNew() {
        let sweep = DownloadArrivals.sweep([entry("notes.txt", secondsAgo: 0.1)],
                                           known: ["notes.txt"], now: now, settleTime: 1)
        #expect(sweep.arrived.isEmpty)
        #expect(!sweep.isWaiting)
        #expect(sweep.known == ["notes.txt"])
    }

    /// Chrome writes under a temporary name and renames the file when it's done, so the
    /// finished file is dated when the download started.
    @Test func aRenamedChromeDownloadArrivesUnderItsRealName() {
        let during = DownloadArrivals.sweep([entry("Unconfirmed 4821.crdownload")], known: [], now: now, settleTime: 1)
        #expect(during.arrived.isEmpty)
        #expect(during.known.isEmpty)
        let after = DownloadArrivals.sweep([entry("installer.dmg", secondsAgo: 600)], known: during.known,
                                           now: now, settleTime: 1)
        #expect(after.arrived == ["installer.dmg"])
    }

    @Test func theNewestArrivesFirst() {
        let sweep = DownloadArrivals.sweep([entry("first.pdf", secondsAgo: 30), entry("last.pdf", secondsAgo: 5),
                                            entry("middle.pdf", secondsAgo: 10)],
                                           known: [], now: now, settleTime: 1)
        #expect(sweep.arrived == ["last.pdf", "middle.pdf", "first.pdf"])
    }

    @Test func theNamesSeenSurviveAQuit() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(DownloadArrivals.loadSeen(from: file) == nil)
        let seen = DownloadArrivals.Seen(names: ["a.pdf", "Ünïcode ✓.zip"],
                                         events: ["9A3F": Date(timeIntervalSince1970: 1_800_000_000)])
        try DownloadArrivals.saveSeen(seen, to: file)
        #expect(DownloadArrivals.loadSeen(from: file) == seen)
        // Before the folder has been read, only the stamps are kept.
        try DownloadArrivals.saveSeen(.init(names: nil, events: [:]), to: file)
        #expect(DownloadArrivals.loadSeen(from: file) == .init(names: nil, events: [:]))
        try Data("not json".utf8).write(to: file)
        #expect(DownloadArrivals.loadSeen(from: file) == nil)
    }
}

/// Downloads saved outside the Downloads folder, found through macOS's file change log.
struct DownloadElsewhereRuleTests {
    @Test func macOSsDownloadStampIsRead() throws {
        let stamp = try #require(DownloadArrivals.parseQuarantine("0083;6b1301e0;Chrome;8E5B5C0A-1D2E-4F3A-9B7C-112233445566"))
        #expect(stamp.date == Date(timeIntervalSince1970: 0x6b1301e0))
        #expect(stamp.agent == "Chrome")
        #expect(stamp.eventID == "8E5B5C0A-1D2E-4F3A-9B7C-112233445566")
        let noEvent = try #require(DownloadArrivals.parseQuarantine("0081;6b1301e0;sharingd;"))
        #expect(noEvent.eventID == nil)
        #expect(DownloadArrivals.parseQuarantine("garbage") == nil)
    }

    @Test func onlyAStampFromAroundTheLastLookIsFresh() {
        let since = Date(timeIntervalSince1970: 1_800_000_000)
        func stamp(_ offset: TimeInterval) -> DownloadArrivals.Quarantine {
            .init(date: since.addingTimeInterval(offset), agent: "Safari", eventID: nil)
        }
        #expect(DownloadArrivals.isFresh(stamp(10), since: since))
        // One finishing just as it's turned on.
        #expect(DownloadArrivals.isFresh(stamp(-120), since: since))
        // One finished half an hour before isn't new.
        #expect(!DownloadArrivals.isFresh(stamp(-1800), since: since))
        // A copy of last week's download isn't new.
        #expect(!DownloadArrivals.isFresh(stamp(-7 * 86400), since: since))
        #expect(!DownloadArrivals.isFresh(nil, since: since))
    }

    @Test func changesAreTakenFromTheHomeFolderOutsideDownloadsLibraryAndHiddenFolders() {
        let home = "/Users/me", downloads = "/Users/me/Downloads"
        #expect(DownloadArrivals.isSearchedPlace("/Users/me/Desktop/cat.jpg", home: home, downloads: downloads))
        #expect(DownloadArrivals.isSearchedPlace("/Users/me/Documents/Work/report.pdf", home: home, downloads: downloads))
        #expect(!DownloadArrivals.isSearchedPlace("/Users/me/Downloads/cat.jpg", home: home, downloads: downloads))
        #expect(!DownloadArrivals.isSearchedPlace("/Users/me/Downloads/Unzipped/inside.txt", home: home, downloads: downloads))
        #expect(DownloadArrivals.isSearchedPlace("/Users/me/Downloads copy/cat.jpg", home: home, downloads: downloads))
        #expect(!DownloadArrivals.isSearchedPlace("/Users/me/Library/Caches/app/file.bin", home: home, downloads: downloads))
        #expect(!DownloadArrivals.isSearchedPlace("/Users/me/.Trash/cat.jpg", home: home, downloads: downloads))
        #expect(!DownloadArrivals.isSearchedPlace("/Users/me/Desktop/.hidden/cat.jpg", home: home, downloads: downloads))
        #expect(!DownloadArrivals.isSearchedPlace("/Users/someone/Desktop/cat.jpg", home: home, downloads: downloads))
        #expect(!DownloadArrivals.isSearchedPlace("/Volumes/Disk/cat.jpg", home: home, downloads: downloads))
    }
}

/// The catcher against a throwaway folder standing in for Downloads.
@MainActor
struct DownloadCatcherTests {
    private let fileManager = FileManager.default

    private struct Setup {
        let root: URL
        let downloads: URL
        let seenFile: URL
        let store: ShelfStore
        let defaults: UserDefaults

        @MainActor func catcher() -> DownloadCatcher {
            DownloadCatcher(store: store, folder: downloads, seenFile: seenFile, home: root,
                            defaults: defaults, settleTime: 0, searchesElsewhere: false)
        }
    }

    private func withSetup(_ body: (Setup) async throws -> Void) async throws {
        let root = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let downloads = root.appendingPathComponent("Downloads", isDirectory: true)
        try fileManager.createDirectory(at: downloads, withIntermediateDirectories: true)
        let defaultsName = "PolkaTests.downloads.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: defaultsName))
        defer {
            try? fileManager.removeItem(at: root)
            defaults.removePersistentDomain(forName: defaultsName)
        }
        try await body(Setup(root: root,
                             downloads: downloads,
                             seenFile: root.appendingPathComponent("downloads-seen.json"),
                             store: ShelfStore(),
                             defaults: defaults))
    }

    @discardableResult
    private func download(_ name: String, in folder: URL) throws -> URL {
        let file = folder.appendingPathComponent(name)
        try Data("download".utf8).write(to: file)
        // Written a while ago, so it has settled.
        let past = Date().addingTimeInterval(-60)
        try fileManager.setAttributes([.modificationDate: past], ofItemAtPath: file.path)
        return file
    }

    /// Gives background work up to three seconds to finish.
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<150 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func names(_ store: ShelfStore) -> Set<String> {
        Set(store.items.map(\.url.lastPathComponent))
    }

    @Test func filesAlreadyThereStayOffTheShelfAndNewOnesGoOn() async throws {
        try await withSetup { setup in
            try download("old.pdf", in: setup.downloads)
            let catcher = setup.catcher()
            var revealed: Set<ShelfItem.ID> = []
            catcher.onAdded = { revealed.formUnion($0) }

            catcher.setEnabled(true)
            try await waitUntil { DownloadArrivals.loadSeen(from: setup.seenFile) != nil }
            #expect(DownloadArrivals.loadSeen(from: setup.seenFile)?.names == ["old.pdf"])
            #expect(setup.store.items.isEmpty)

            try download("new.zip", in: setup.downloads)
            try fileManager.createDirectory(at: setup.downloads.appendingPathComponent("Unzipped"),
                                            withIntermediateDirectories: true)
            try download("still going.crdownload", in: setup.downloads)
            catcher.look()
            try await waitUntil { setup.store.items.count == 2 }
            #expect(names(setup.store) == ["new.zip", "Unzipped"])
            #expect(setup.store.items.first { $0.title == "Unzipped" }?.kind == .folder)
            #expect(setup.store.items.allSatisfy { $0.storageMode == .reference && $0.folderID == nil })
            #expect(revealed == Set(setup.store.items.map(\.id)))

            // Removing a tile leaves the file, and it doesn't come back.
            let zip = try #require(setup.store.items.first { $0.title == "new.zip" })
            setup.store.remove(id: zip.id)
            #expect(fileManager.fileExists(atPath: setup.downloads.appendingPathComponent("new.zip").path))
            catcher.look()
            try await Task.sleep(for: .milliseconds(200))
            #expect(names(setup.store) == ["Unzipped"])
            catcher.setEnabled(false)
        }
    }

    @Test func downloadsThatArrivedWhilePolkaWasClosedArriveAtLaunch() async throws {
        try await withSetup { setup in
            try download("old.pdf", in: setup.downloads)
            let first = setup.catcher()
            first.setEnabled(true)
            try await waitUntil { DownloadArrivals.loadSeen(from: setup.seenFile) != nil }
            first.setEnabled(false)
            // Turned back on as if Polka had quit with it on.
            setup.defaults.set(true, forKey: DownloadCatcher.enabledKey)
            try DownloadArrivals.saveSeen(.init(names: ["old.pdf"]), to: setup.seenFile)

            try download("while closed.dmg", in: setup.downloads)
            let second = setup.catcher()
            second.start()
            try await waitUntil { !setup.store.items.isEmpty }
            #expect(names(setup.store) == ["while closed.dmg"])
            second.setEnabled(false)
        }
    }

    @Test func turningItOffForgetsWhatItSaw() async throws {
        try await withSetup { setup in
            let catcher = setup.catcher()
            catcher.setEnabled(true)
            try await waitUntil { DownloadArrivals.loadSeen(from: setup.seenFile) != nil }
            catcher.setEnabled(false)
            #expect(!setup.defaults.bool(forKey: DownloadCatcher.enabledKey))
            #expect(!fileManager.fileExists(atPath: setup.seenFile.path))

            // Off, nothing arrives.
            try download("ignored.pdf", in: setup.downloads)
            catcher.look()
            try await Task.sleep(for: .milliseconds(200))
            #expect(setup.store.items.isEmpty)
        }
    }

    /// Safari's "Open safe files" unzips a download and throws the zip away.
    @Test func aCaughtFileThatsThrownAwayLeavesTheShelfButOneMovedElsewhereStays() async throws {
        try await withSetup { setup in
            let catcher = setup.catcher()
            catcher.setEnabled(true)
            try await waitUntil { DownloadArrivals.loadSeen(from: setup.seenFile) != nil }
            let zip = try download("archive.zip", in: setup.downloads)
            let kept = try download("kept.pdf", in: setup.downloads)
            catcher.look()
            try await waitUntil { setup.store.items.count == 2 }

            try fileManager.removeItem(at: zip)
            let elsewhere = setup.root.appendingPathComponent("kept.pdf")
            try fileManager.moveItem(at: kept, to: elsewhere)
            catcher.look()
            try await waitUntil { setup.store.items.count == 1 }
            #expect(names(setup.store) == ["kept.pdf"])
            catcher.setEnabled(false)
        }
    }

    @Test func aFolderItCantReadIsReportedForSettings() async throws {
        try await withSetup { setup in
            let missing = setup.root.appendingPathComponent("Nowhere", isDirectory: true)
            let catcher = DownloadCatcher(store: setup.store, folder: missing, seenFile: setup.seenFile,
                                          home: setup.root, defaults: setup.defaults, settleTime: 0,
                                          searchesElsewhere: false)
            catcher.setEnabled(true)
            try await waitUntil { catcher.cannotRead }
            #expect(catcher.cannotRead)
            catcher.setEnabled(false)
            #expect(!catcher.cannotRead)
        }
    }

    /// A file saved outside Downloads with macOS's download stamp, as a browser leaves it.
    @discardableResult
    private func downloadElsewhere(_ name: String, in folder: URL, stamped: Date = Date(),
                                   event: String = UUID().uuidString) throws -> URL {
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = try download(name, in: folder)
        try stamp(file, stamped: stamped, event: event)
        return file
    }

    private func stamp(_ file: URL, stamped: Date, event: String) throws {
        let value = String(format: "0081;%08x;Google Chrome;%@", Int(stamped.timeIntervalSince1970), event)
        let result = value.withCString { setxattr(file.path, "com.apple.quarantine", $0, strlen($0), 0, 0) }
        #expect(result == 0)
    }

    @Test func aFreshDownloadSavedOnTheDesktopGoesOnTheShelf() async throws {
        try await withSetup { setup in
            let catcher = setup.catcher()
            catcher.setEnabled(true)
            let desktop = setup.root.appendingPathComponent("Desktop", isDirectory: true)
            let photo = try downloadElsewhere("photo.jpg", in: desktop)
            // Not downloads: a file of your own, and a copy of last week's download.
            let mine = try download("mine.txt", in: desktop)
            let old = try downloadElsewhere("old.zip", in: desktop, stamped: Date().addingTimeInterval(-7 * 86400))
            // Not taken from here: apps' caches, and the Downloads folder's insides.
            let cache = try downloadElsewhere("cache.bin", in: setup.root.appendingPathComponent("Library/Caches"))
            let inside = try downloadElsewhere("inside.txt", in: setup.downloads.appendingPathComponent("Unzipped"))
            // Nor from inside a package, though stamped: the Photos library's iCloud caches, an app's files.
            let photos = try downloadElsewhere("DownloadCounts.plist",
                                               in: setup.root.appendingPathComponent("Pictures/Photos Library.photoslibrary/resources/cpl"))
            let app = try downloadElsewhere("Info.plist", in: desktop.appendingPathComponent("Tool.app/Contents"))

            catcher.consider([photo, mine, old, cache, inside, photos, app])
            try await waitUntil { !setup.store.items.isEmpty }
            try await Task.sleep(for: .milliseconds(100))
            #expect(names(setup.store) == ["photo.jpg"])
            // Another change to it (macOS marking it opened) changes nothing, even once its tile is gone.
            setup.store.remove(ids: Set(setup.store.items.map(\.id)))
            catcher.consider([photo])
            try await Task.sleep(for: .milliseconds(200))
            #expect(setup.store.items.isEmpty)
            catcher.setEnabled(false)
        }
    }

    @Test func filesInsideAPackageAreTheOwningAppsNotDownloads() throws {
        try withSetupSync { root in
            let home = root.path
            let library = root.appendingPathComponent("Pictures/Photos Library.photoslibrary/scopes/cloudsharing/caches")
            let app = root.appendingPathComponent("Desktop/Tool.app/Contents/Resources")
            let plain = root.appendingPathComponent("Desktop/Work.folder/Drafts")
            for folder in [library, app, plain] {
                try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            #expect(DownloadArrivals.isInsidePackage(library.appendingPathComponent("count.plist"), home: home))
            #expect(DownloadArrivals.isInsidePackage(app.appendingPathComponent("icon.icns"), home: home))
            #expect(!DownloadArrivals.isInsidePackage(plain.appendingPathComponent("cat.jpg"), home: home))
            // A package saved on its own is still looked at.
            #expect(!DownloadArrivals.isInsidePackage(root.appendingPathComponent("Desktop/Tool.app"), home: home))
        }
    }

    private func withSetupSync(_ body: (URL) throws -> Void) throws {
        let root = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }
        try body(root)
    }

    /// A tile dragged out to the Desktop is a copy with the same stamp.
    @Test func aCopyOfACaughtDownloadIsntCaughtAgain() async throws {
        try await withSetup { setup in
            let catcher = setup.catcher()
            catcher.setEnabled(true)
            try await waitUntil { DownloadArrivals.loadSeen(from: setup.seenFile)?.names != nil }
            let event = UUID().uuidString
            let original = try download("report.pdf", in: setup.downloads)
            try stamp(original, stamped: Date(), event: event)
            catcher.look()
            try await waitUntil { setup.store.items.count == 1 }
            #expect(DownloadArrivals.loadSeen(from: setup.seenFile)?.events[event] != nil)

            let copy = try downloadElsewhere("report.pdf", in: setup.root.appendingPathComponent("Desktop"), event: event)
            catcher.consider([copy])
            try await Task.sleep(for: .milliseconds(200))
            #expect(setup.store.items.count == 1)
            catcher.setEnabled(false)
        }
    }

    /// Moving a caught download to the Desktop keeps its one tile, which follows it.
    @Test func aCaughtDownloadMovedElsewhereKeepsItsOneTile() async throws {
        try await withSetup { setup in
            let catcher = setup.catcher()
            catcher.setEnabled(true)
            let desktop = setup.root.appendingPathComponent("Desktop", isDirectory: true)
            let photo = try downloadElsewhere("photo.jpg", in: desktop, event: "")
            catcher.consider([photo])
            try await waitUntil { setup.store.items.count == 1 }

            let documents = setup.root.appendingPathComponent("Documents", isDirectory: true)
            try fileManager.createDirectory(at: documents, withIntermediateDirectories: true)
            let moved = documents.appendingPathComponent("photo.jpg")
            try fileManager.moveItem(at: photo, to: moved)
            catcher.consider([moved])
            try await Task.sleep(for: .milliseconds(200))
            #expect(setup.store.items.count == 1)
            catcher.setEnabled(false)
        }
    }

    @Test func turningItOnRemembersWhenSoDownloadsWhileClosedAreFound() async throws {
        try await withSetup { setup in
            let catcher = setup.catcher()
            catcher.setEnabled(true)
            let since = try #require(setup.defaults.object(forKey: DownloadCatcher.sinceKey) as? Double)
            #expect(abs(since - Date().timeIntervalSince1970) < 5)
            catcher.setEnabled(false)
            #expect(setup.defaults.object(forKey: DownloadCatcher.sinceKey) == nil)
        }
    }

    /// The data volume's own spelling of a path, which the change log may use.
    @Test func theChangeLogsPathsAreWrittenAsTheRestOfPolkaWritesThem() {
        #expect(DownloadEvents.withoutDataVolume("/System/Volumes/Data/Users/me/Desktop/a.jpg") == "/Users/me/Desktop/a.jpg")
        #expect(DownloadEvents.withoutDataVolume("/Users/me/Desktop/a.jpg") == "/Users/me/Desktop/a.jpg")
    }

    /// The real change log, on a throwaway folder: a file saved with a download stamp
    /// is reported.
    @Test func theChangeLogReportsAStampedFile() async throws {
        try await withSetup { setup in
            let desktop = setup.root.appendingPathComponent("Desktop", isDirectory: true)
            try fileManager.createDirectory(at: desktop, withIntermediateDirectories: true)
            let changes = DownloadEvents(paths: [setup.root.resolvingSymlinksInPath().path], since: nil) { _ in true }
            var reported: [String] = []
            changes.onFound = { files, _ in reported += files.map(\.lastPathComponent) }
            #expect(changes.start())
            defer { changes.stop() }
            try await Task.sleep(for: .milliseconds(300))
            try downloadElsewhere("saved.jpeg", in: desktop)
            try await waitUntil { reported.contains("saved.jpeg") }
            #expect(reported.contains("saved.jpeg"))
        }
    }
}
