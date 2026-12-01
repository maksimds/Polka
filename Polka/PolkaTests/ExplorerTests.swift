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
