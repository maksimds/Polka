import Foundation
import Testing
@testable import Polka

/// A throwaway folder standing in for a home folder.
private final class FakeFolder {
    var url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ExplorerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        // The temporary folder is under a link (/var is /private/var), which macOS
        // resolves in what it lists; a real home folder isn't.
        // (`resolvingSymlinksInPath` would strip /private off again.)
        if let real = realpath(url.path, nil) {
            url = URL(fileURLWithPath: String(cString: real), isDirectory: true)
            free(real)
        }
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    @discardableResult
    func file(_ path: String, bytes: Int) throws -> URL {
        let file = url.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 3, count: bytes).write(to: file)
        return file
    }

    func path(_ relative: String) -> String {
        url.appendingPathComponent(relative).path
    }
}

/// Measuring what takes up room (CL-8).
struct DiskUsageTests {
    @Test func oneMeasureSizesEveryFolderInside() throws {
        let home = try FakeFolder()
        try home.file("Movies/a.mov", bytes: 300_000)
        try home.file("Movies/Clips/b.mov", bytes: 200_000)
        try home.file("Movies/Clips/Old/c.mov", bytes: 100_000)
        let measured = DiskUsage.measure(home.url.appendingPathComponent("Movies"))
        let movies = try #require(measured.sizes[home.path("Movies")])
        let clips = try #require(measured.sizes[home.path("Movies/Clips")])
        let old = try #require(measured.sizes[home.path("Movies/Clips/Old")])
        #expect(movies >= 600_000)
        #expect(clips >= 300_000 && clips < movies)
        #expect(old >= 100_000 && old < clips)
        #expect(measured.partial.isEmpty)
    }

    @Test func aSkippedFolderMakesEveryHolderPartial() throws {
        let home = try FakeFolder()
        try home.file("Library/Containers/com.example.app/Data/big", bytes: 500_000)
        try home.file("Library/Caches/x", bytes: 1_000)
        let library = home.url.appendingPathComponent("Library")
        let measured = DiskUsage.measure(library) { $0.lastPathComponent == "com.example.app" }
        #expect(measured.partial.contains(home.path("Library")))
        #expect(measured.partial.contains(home.path("Library/Containers")))
        #expect(!measured.partial.contains(home.path("Library/Caches")))
        #expect((measured.sizes[home.path("Library")] ?? 0) < 500_000)
    }

    @Test func theListingTellsFoldersFromFilesAndPackages() throws {
        let home = try FakeFolder()
        try home.file("Work/notes.txt", bytes: 5_000)
        try home.file("Tool.app/Contents/Info.plist", bytes: 100)
        try home.file("song.mp3", bytes: 40_000)
        let entries = Dictionary(uniqueKeysWithValues: try DiskUsage.listing(of: home.url).map { ($0.name, $0) })
        #expect(entries["Work"]?.isFolder == true)
        // An app is measured, but not gone into.
        #expect(entries["Tool.app"]?.isFolder == false)
        #expect(entries["Tool.app"]?.needsMeasuring == true)
        #expect(entries["song.mp3"]?.needsMeasuring == false)
        #expect((entries["song.mp3"]?.fileBytes ?? 0) >= 40_000)
    }
}

/// Explorer's search: every name in the home folder, gathered in one walk.
struct DiskSearchIndexTests {
    @Test func findsNamesAnywhereCaseAndAccentsAside() throws {
        let home = try FakeFolder()
        try home.file("Documents/Résumé.pdf", bytes: 10_000)
        try home.file(".ollama/models/blobs/sha256-abc", bytes: 900_000)
        try home.file(".ollama/logs/server.log", bytes: 2_000)
        try home.file("Music/resume tips.txt", bytes: 500)
        let index = DiskSearchIndex(root: home.url)
        index.build()

        #expect(index.isComplete)
        let resumes = index.search("RESUME")
        #expect(resumes.matches.map(\.url.lastPathComponent) == ["Résumé.pdf", "resume tips.txt"])
        #expect(resumes.total == 2)
        // Hidden folders count, and a folder's room is everything in it.
        let ollama = try #require(index.search("ollama").matches.first)
        #expect(ollama.path == home.path(".ollama"))
        #expect(ollama.isFolder)
        #expect((ollama.bytes ?? 0) >= 900_000)
        #expect(index.search("   ").matches.isEmpty)
    }

    @Test func listsTheBiggestFirstUpToTheLimit() throws {
        let home = try FakeFolder()
        for size in [1_000, 300_000, 50_000, 120_000] {
            try home.file("Downloads/clip \(size).mov", bytes: size)
        }
        let index = DiskSearchIndex(root: home.url)
        index.build()

        let found = index.search("clip", limit: 2)
        #expect(found.matches.map(\.url.lastPathComponent) == ["clip 300000.mov", "clip 120000.mov"])
        #expect(found.total == 4)
    }

    @Test func aPackageIsOneThingWithItsRoom() throws {
        let home = try FakeFolder()
        try home.file("Applications/Tool.app/Contents/MacOS/Tool", bytes: 400_000)
        try home.file("Applications/Tool.app/Contents/Info.plist", bytes: 1_000)
        let index = DiskSearchIndex(root: home.url)
        index.build()

        let tool = try #require(index.search("tool").matches.first)
        #expect(tool.url.lastPathComponent == "Tool.app")
        #expect(!tool.isFolder)
        #expect((tool.bytes ?? 0) >= 400_000)
        // What's inside a package isn't listed on its own.
        #expect(index.search("Info.plist").matches.isEmpty)
        #expect((index.search("Applications").matches.first?.bytes ?? 0) >= 400_000)
    }

    @Test func whatsSkippedIsPartialAndWhatsTrashedIsGone() throws {
        let home = try FakeFolder()
        try home.file("Library/Containers/com.example.app/Data/big", bytes: 300_000)
        try home.file("Library/Caches/thing.cache", bytes: 70_000)
        let index = DiskSearchIndex(root: home.url)
        index.build(skipping: { $0.lastPathComponent == "com.example.app" })

        #expect(index.search("big").matches.isEmpty)
        #expect(index.search("Library").matches.first?.isPartial == true)
        #expect(index.search("com.example.app").matches.first?.isPartial == true)

        let library = index.search("Library").matches.first?.bytes ?? 0
        index.remove(path: home.path("Library/Caches"))
        #expect(index.search("thing").matches.isEmpty)
        #expect(index.search("Caches").matches.isEmpty)
        #expect((index.search("Library").matches.first?.bytes ?? 0) <= library - 70_000)
    }
}

/// Going through folders, and moving things to the Trash (CL-8, CL-9).
@MainActor
struct ExplorerTests {
    private func waitFor(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<200 where !condition() {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private func explorer(_ home: FakeFolder, trashed: Box = Box()) -> Explorer {
        Explorer(home: home.url,
                 hasFullDiskAccess: { true },
                 moveToTrash: { url in
                     try FileManager.default.removeItem(at: url)
                     trashed.add(url.lastPathComponent)
                 })
    }

    @Test func itListsTheBiggestFirstOnceMeasured() async throws {
        let home = try FakeFolder()
        try home.file("Small/a", bytes: 10_000)
        try home.file("Big/a", bytes: 900_000)
        try home.file("medium.bin", bytes: 200_000)
        let explorer = explorer(home)
        explorer.appear()
        await waitFor { !explorer.isMeasuring }
        #expect(explorer.rows.map(\.entry.name) == ["Big", "medium.bin", "Small"])
        #expect((explorer.folderBytes ?? 0) >= 1_110_000)
    }

    @Test func goingInAndBackFollowsTheTrail() async throws {
        let home = try FakeFolder()
        try home.file("Movies/Clips/b.mov", bytes: 20_000)
        let explorer = explorer(home)
        explorer.appear()
        await waitFor { !explorer.isMeasuring }
        explorer.open(home.url.appendingPathComponent("Movies"))
        #expect(explorer.titles == ["Home", "Movies"])
        // Measured with Movies already: no waiting.
        #expect(!explorer.isMeasuring)
        explorer.open(home.url.appendingPathComponent("Movies/Clips"))
        explorer.goTo(0)
        #expect(explorer.titles == ["Home"])
    }

    @Test func homesOwnFoldersCantBeMovedToTheTrash() throws {
        let home = try FakeFolder()
        let explorer = explorer(home)
        #expect(!explorer.canMoveToTrash(home.url.appendingPathComponent("Documents")))
        #expect(!explorer.canMoveToTrash(home.url.appendingPathComponent("Library")))
        #expect(!explorer.canMoveToTrash(home.url))
        #expect(explorer.canMoveToTrash(home.url.appendingPathComponent("Documents/Old")))
        #expect(explorer.canMoveToTrash(home.url.appendingPathComponent("old.dmg")))
        #expect(!explorer.canMoveToTrash(URL(fileURLWithPath: "/Applications/Safari.app")))
        // Clean's protected locations, deeper in.
        #expect(!explorer.canMoveToTrash(home.url.appendingPathComponent("Library/Keychains")))
        #expect(!explorer.canMoveToTrash(home.url.appendingPathComponent("Library/Caches")))
        #expect(explorer.canMoveToTrash(home.url.appendingPathComponent("Library/Caches/com.example.App")))
        explorer.askToMoveToTrash(home.url.appendingPathComponent("Library/Keychains"))
        #expect(explorer.question == nil)
    }

    @Test func movingToTheTrashAsksFirstAndTakesItsRoomOff() async throws {
        let home = try FakeFolder()
        try home.file("Downloads/big.dmg", bytes: 800_000)
        try home.file("Downloads/small.zip", bytes: 50_000)
        let trashed = Box()
        let explorer = explorer(home, trashed: trashed)
        explorer.appear()
        await waitFor { !explorer.isMeasuring }
        explorer.open(home.url.appendingPathComponent("Downloads"))
        let before = try #require(explorer.sizes[home.path("Downloads")])

        let dmg = home.url.appendingPathComponent("Downloads/big.dmg")
        explorer.askToMoveToTrash(dmg)
        #expect(explorer.holdsPanelOpen)
        #expect(trashed.names.isEmpty)
        explorer.confirm()
        await waitFor { !explorer.isWorking }
        #expect(trashed.names == ["big.dmg"])
        #expect(explorer.rows.map(\.entry.name) == ["small.zip"])
        #expect((explorer.sizes[home.path("Downloads")] ?? 0) <= before - 800_000)
        #expect(explorer.outcome == "Moved big.dmg to the Trash")
    }

    @Test func searchFindsThingsAnywhereAndOpensWhereAFolderIs() async throws {
        let home = try FakeFolder()
        try home.file(".ollama/models/blob", bytes: 600_000)
        try home.file("Documents/ollama notes.txt", bytes: 1_000)
        let explorer = explorer(home)
        explorer.appear()

        explorer.openSearch()
        explorer.searchQuery = "OLLAMA"
        await waitFor { !explorer.isIndexing && explorer.searchResults.count == 2 }
        #expect(explorer.searchResults.map(\.entry.name) == [".ollama", "ollama notes.txt"])
        #expect(explorer.searchResults.last?.location == "~/Documents")
        #expect(explorer.searchTotal == 2)

        // A folder found opens where it is, with every folder on the way in the path.
        explorer.open(try #require(explorer.searchResults.first).entry.url)
        #expect(!explorer.isSearchOpen)
        #expect(explorer.titles == ["Home", ".ollama"])
        #expect(explorer.rows.map(\.entry.name) == ["models"])
    }

    @Test func somethingFoundGoesToTheTrashAndOutOfEveryFolderHoldingIt() async throws {
        let home = try FakeFolder()
        try home.file("Work/Old/huge.zip", bytes: 800_000)
        try home.file("Work/keep.txt", bytes: 1_000)
        let trashed = Box()
        let explorer = explorer(home, trashed: trashed)
        explorer.appear()
        await waitFor { !explorer.isMeasuring }
        let before = try #require(explorer.sizes[home.path("Work")])

        explorer.openSearch()
        explorer.searchQuery = "huge"
        await waitFor { !explorer.isIndexing && !explorer.searchResults.isEmpty }
        explorer.askToMoveToTrash(try #require(explorer.searchResults.first).entry.url)
        explorer.confirm()
        await waitFor { !explorer.isWorking }

        #expect(trashed.names == ["huge.zip"])
        #expect(explorer.searchResults.isEmpty)
        #expect(!explorer.isListed(home.path("Work/Old/huge.zip")))
        #expect((explorer.sizes[home.path("Work")] ?? 0) <= before - 800_000)

        explorer.closeSearch()
        #expect(explorer.searchQuery.isEmpty && explorer.searchResults.isEmpty)
    }

    /// Without Full Disk Access, other apps' data is left out rather than making
    /// macOS ask about every app, and what holds it says so.
    @Test func otherAppsDataWaitsForFullDiskAccess() async throws {
        let home = try FakeFolder()
        try home.file("Library/Containers/com.example.app/Data/big", bytes: 300_000)
        let explorer = Explorer(home: home.url, hasFullDiskAccess: { false })
        explorer.appear()
        await waitFor { !explorer.isMeasuring }
        let library = try #require(explorer.rows.first { $0.entry.name == "Library" })
        #expect(library.isPartial)
        #expect(explorer.needsFullDiskAccess)
        #expect((library.bytes ?? 0) < 300_000)
    }
}

/// Collects names from any thread.
final class Box: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    var names: [String] { lock.withLock { values } }
    func add(_ name: String) { lock.withLock { values.append(name) } }
}
