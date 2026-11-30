import Foundation
import Testing
@testable import Polka

/// Polka's Copies folder, the copies in it, and the kept copies left on shelves saved
/// before "Keep a Copy" was removed, with real files in a temporary folder that stands
/// in for Polka's Application Support folder.
@MainActor
struct CopyFolderTests {
    private let fileManager = FileManager.default
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    /// A temporary folder holding `Originals` (the user's files) and `Copies`
    /// (Polka's), removed when `body` returns.
    private func withFolders(_ body: (_ originals: URL, _ copies: ShelfCopies) async throws -> Void) async throws {
        let root = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let originals = root.appendingPathComponent("Originals", isDirectory: true)
        try fileManager.createDirectory(at: originals, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }
        try await body(originals, ShelfCopies(folder: root.appendingPathComponent("Copies", isDirectory: true)))
    }

    private func makeFile(_ name: String, in folder: URL, contents: String = "original") throws -> URL {
        let url = folder.appendingPathComponent(name)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
        return url
    }

    private func path(of item: ShelfItem) -> String? {
        guard case .file(let path, _) = item.source else { return nil }
        return path
    }

    /// A tile kept as a copy by "Keep a Copy", as a shelf saved before it was removed
    /// holds it: pointing at `copy`, remembering `original`.
    private func keptCopy(of original: URL, at copy: URL) -> ShelfItem {
        ShelfItem(id: UUID(), kind: .file, title: original.lastPathComponent,
                  source: .file(path: copy.standardizedFileURL.path, bookmark: FileReference.bookmark(for: copy)),
                  storageMode: .copy, createdAt: start, sortOrder: 0,
                  original: ShelfItem.Original(path: original.standardizedFileURL.path,
                                               bookmark: FileReference.bookmark(for: original)))
    }

    /// A file in a copy folder of its own, as Polka keeps one.
    private func copyInPolka(_ name: String, in copies: ShelfCopies, contents: String = "copy") throws -> URL {
        let file = try copies.makeFolder().appendingPathComponent(name)
        try Data(contents.utf8).write(to: file)
        return file
    }

    // MARK: - The Copies folder

    @Test func aMovedInFileKeepsItsNameInAFolderOfItsOwn() async throws {
        try await withFolders { originals, copies in
            let file = try makeFile("Screenshot.png", in: originals)

            let moved = try copies.moveIn(file)

            #expect(moved.lastPathComponent == "Screenshot.png")
            #expect(copies.folderName(containing: moved.path) != nil)
            #expect(copies.folderNames().count == 1)
            #expect(!fileManager.fileExists(atPath: file.path))
        }
    }

    @Test func onlyPathsInsidePolkasCopyFoldersCount() async throws {
        try await withFolders { originals, copies in
            let name = UUID().uuidString
            let inside = copies.folder.appendingPathComponent(name).appendingPathComponent("a.txt").path

            #expect(copies.folderName(containing: inside) == name)
            #expect(copies.folderName(containing: copies.folder.appendingPathComponent(name).path) == nil)
            #expect(copies.folderName(containing: copies.folder.appendingPathComponent("Other/a.txt").path) == nil)
            #expect(copies.folderName(containing: originals.appendingPathComponent("a.txt").path) == nil)
            #expect(copies.folderName(containing: "\(copies.folder.path)/\(name)/../../Originals/a.txt") == nil)
        }
    }

    @Test func deletingRefusesAnythingButACopyFolder() async throws {
        try await withFolders { originals, copies in
            let notes = try makeFile("notes.txt", in: copies.folder)
            let other = try makeFile("Other/keep.txt", in: copies.folder)
            let original = try makeFile("report.txt", in: originals)

            copies.removeFolder(named: "Other")
            copies.removeFolder(named: "notes.txt")
            copies.removeFolder(named: "../Originals")
            copies.removeFolder(named: "")

            #expect(fileManager.fileExists(atPath: notes.path))
            #expect(fileManager.fileExists(atPath: other.path))
            #expect(fileManager.fileExists(atPath: original.path))
            #expect(fileManager.fileExists(atPath: copies.folder.path))
        }
    }

    @Test func aFolderAlreadyGoneIsSkipped() async throws {
        try await withFolders { _, copies in
            let name = UUID().uuidString

            copies.removeFolder(named: name)

            #expect(copies.folderNames().isEmpty)
        }
    }

    // MARK: - Kept copies, from before Keep a Copy was removed

    @Test func aKeptCopyGoesBackToItsOriginalAndItsCopyIsDeleted() async throws {
        try await withFolders { originals, copies in
            let original = try makeFile("report.txt", in: originals)
            let copy = try copyInPolka("report.txt", in: copies)
            let persistence = InMemoryShelfPersistence(items: [keptCopy(of: original, at: copy)])
            let store = ShelfStore(persistence: persistence)
            let keeper = CopyKeeper(store: store, copies: copies)
            keeper.start()

            await keeper.retireKeptCopies()

            let item = store.items[0]
            #expect(item.storageMode == .reference)
            #expect(path(of: item) == original.standardizedFileURL.path)
            #expect(item.original == nil)
            #expect(copies.folderNames().isEmpty)
            #expect(try String(contentsOf: original, encoding: .utf8) == "original")
            #expect(persistence.load().allSatisfy { $0.original == nil })
        }
    }

    @Test func aMovedOriginalIsFollowed() async throws {
        try await withFolders { originals, copies in
            let original = try makeFile("A/report.txt", in: originals)
            let copy = try copyInPolka("report.txt", in: copies)
            let store = ShelfStore(persistence: InMemoryShelfPersistence(items: [keptCopy(of: original, at: copy)]))
            let moved = originals.appendingPathComponent("B/final.txt")
            try fileManager.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fileManager.moveItem(at: original, to: moved)
            let keeper = CopyKeeper(store: store, copies: copies)
            keeper.start()

            await keeper.retireKeptCopies()

            #expect(store.items[0].storageMode == .reference)
            #expect(store.items[0].title == "final.txt")
        }
    }

    @Test func withoutItsOriginalTheCopyGoesToTheSaveFolder() async throws {
        try await withFolders { originals, copies in
            let saveFolder = originals.deletingLastPathComponent().appendingPathComponent("Saved", isDirectory: true)
            try fileManager.createDirectory(at: saveFolder, withIntermediateDirectories: true)
            let defaultsName = "PolkaTests.copies.\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: defaultsName))
            defer { defaults.removePersistentDomain(forName: defaultsName) }
            let settings = ShelfSettings(defaults: defaults)
            settings.saveFolder = saveFolder
            let gone = originals.appendingPathComponent("report.txt")
            let copy = try copyInPolka("report.txt", in: copies, contents: "the only one left")
            let store = ShelfStore(persistence: InMemoryShelfPersistence(items: [keptCopy(of: gone, at: copy)]))
            store.rename(id: store.items[0].id, to: "Q3 Report")
            let keeper = CopyKeeper(store: store, copies: copies)
            keeper.saver = FileSaver(copies: copies, settings: settings)
            keeper.start()

            await keeper.retireKeptCopies()

            let item = store.items[0]
            #expect(item.storageMode == .reference)
            #expect(item.original == nil)
            #expect(URL(fileURLWithPath: try #require(path(of: item))).deletingLastPathComponent().standardizedFileURL.path
                    == saveFolder.standardizedFileURL.path)
            #expect(try String(contentsOfFile: try #require(path(of: item)), encoding: .utf8) == "the only one left")
            #expect(item.displayName == "Q3 Report")
            #expect(copies.folderNames().isEmpty)
            // A file of yours now: removing the tile leaves it.
            store.remove(id: item.id)
            #expect(fileManager.fileExists(atPath: try #require(path(of: item))))
        }
    }

    @Test func withNowhereToSaveItTheCopyStaysWithNoOriginal() async throws {
        try await withFolders { originals, copies in
            let gone = originals.appendingPathComponent("report.txt")
            let copy = try copyInPolka("report.txt", in: copies)
            let store = ShelfStore(persistence: InMemoryShelfPersistence(items: [keptCopy(of: gone, at: copy)]))
            let keeper = CopyKeeper(store: store, copies: copies)
            keeper.start()

            await keeper.retireKeptCopies()

            #expect(store.items[0].storageMode == .copy)
            #expect(store.items[0].original == nil)
            #expect(path(of: store.items[0]) == copy.standardizedFileURL.path)
            #expect(fileManager.fileExists(atPath: copy.path))
            #expect(store.keptCopyIDs.isEmpty)
        }
    }

    @Test func aShelfSavedBeforeCopiesExistedStillLoads() throws {
        let json = """
            {"version": 1, "items": [{"id": "\(UUID().uuidString)", "kind": "file", "title": "a.txt",
              "source": {"file": {"path": "/tmp/a.txt"}}, "storageMode": "reference",
              "createdAt": 0, "sortOrder": 0}]}
            """
        let folder = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: folder) }
        let file = folder.appendingPathComponent("shelf.json")
        try Data(json.utf8).write(to: file)

        let items = try JSONFileShelfPersistence(fileURL: file).load()

        #expect(items.count == 1)
        #expect(items[0].original == nil)
    }

    @Test func aShelfWithAKeptCopyStillLoads() throws {
        let json = """
            {"version": 1, "items": [{"id": "\(UUID().uuidString)", "kind": "file", "title": "a.txt",
              "source": {"file": {"path": "/tmp/Copies/1/a.txt"}}, "storageMode": "copy",
              "original": {"path": "/tmp/a.txt"}, "createdAt": 0, "sortOrder": 0}]}
            """
        let folder = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: folder) }
        let file = folder.appendingPathComponent("shelf.json")
        try Data(json.utf8).write(to: file)

        let items = try JSONFileShelfPersistence(fileURL: file).load()

        #expect(items.count == 1)
        #expect(items[0].original?.path == "/tmp/a.txt")
    }

    // MARK: - Cleaning up

    @Test func removingACopyDeletesItButNothingElse() async throws {
        try await withFolders { originals, copies in
            let yours = try makeFile("report.txt", in: originals)
            let copy = try copyInPolka("photo.heic", in: copies)
            let store = ShelfStore()
            store.add([ShelfItem.Draft(fileURL: copy, storageMode: .copy), ShelfItem.Draft(fileURL: yours)])
            let keeper = CopyKeeper(store: store, copies: copies)
            keeper.start()

            store.remove(ids: Set(store.items.map(\.id)))

            #expect(copies.folderNames().isEmpty)
            #expect(try String(contentsOf: yours, encoding: .utf8) == "original")
        }
    }

    @Test func leftoverFoldersAreClearedAtLaunchAndUsedOnesKept() async throws {
        try await withFolders { originals, copies in
            let used = try makeFile("\(UUID().uuidString)/report.txt", in: copies.folder)
            let leftover = try makeFile("\(UUID().uuidString)/half-copied.mov", in: copies.folder)
            let notOurs = try makeFile("notes.txt", in: copies.folder)
            let saved = ShelfItem(id: UUID(), kind: .file, title: "report.txt",
                                  source: .file(path: used.path, bookmark: nil),
                                  storageMode: .copy, createdAt: start, sortOrder: 0,
                                  original: ShelfItem.Original(path: originals.appendingPathComponent("report.txt").path))
            let store = ShelfStore(persistence: InMemoryShelfPersistence(items: [saved]))

            CopyKeeper(store: store, copies: copies).start()

            #expect(fileManager.fileExists(atPath: used.path))
            #expect(!fileManager.fileExists(atPath: leftover.deletingLastPathComponent().path))
            #expect(fileManager.fileExists(atPath: notOurs.path))
        }
    }

    @Test func leftoversAreKeptWhenTheShelfCouldNotBeRead() async throws {
        try await withFolders { _, copies in
            let leftover = try makeFile("\(UUID().uuidString)/photo.heic", in: copies.folder)
            let store = ShelfStore(persistence: UnreadablePersistence())
            #expect(store.loadFailed)

            CopyKeeper(store: store, copies: copies).start()

            #expect(fileManager.fileExists(atPath: leftover.path))
        }
    }
}

/// A shelf.json that can't be read.
private struct UnreadablePersistence: ShelfPersistence {
    struct Failure: Error {}

    func load() throws -> [ShelfItem] { throw Failure() }
    func save(_ items: [ShelfItem]) throws {}
}
