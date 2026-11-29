import Foundation
import Testing
@testable import Polka

/// Folders from disk opened in the panel: their files as tiles, the way up and back,
/// and what's dropped or pasted there going into the folder itself.
@MainActor
struct DiskFolderTests {
    private let fileManager = FileManager.default

    private func temporaryFolder() throws -> URL {
        let url = fileManager.temporaryDirectory
            .appendingPathComponent("polka-disk-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// "Work", holding "file10.txt", "file2.txt", "Drafts/one.txt", "Tool.app" (a
    /// package) and a hidden ".secret".
    private func makeWork(in workspace: URL) throws -> URL {
        let work = workspace.appendingPathComponent("Work", isDirectory: true)
        try fileManager.createDirectory(at: work.appendingPathComponent("Drafts"), withIntermediateDirectories: true)
        try fileManager.createDirectory(at: work.appendingPathComponent("Tool.app/Contents"),
                                        withIntermediateDirectories: true)
        for name in ["file10.txt", "file2.txt", ".secret", "Drafts/one.txt"] {
            try Data(name.utf8).write(to: work.appendingPathComponent(name))
        }
        return work
    }

    /// Waits up to four seconds for `condition`, for the folder being read off the
    /// main thread and the files being written.
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// The shelf with Work's tile on it, open, and Work opened in the panel.
    private func openWork(in workspace: URL,
                          diskSort: ShelfSort = .name) async throws -> (ShelfStore, NotchViewModel, URL) {
        let work = try makeWork(in: workspace)
        let store = ShelfStore()
        store.add([ShelfItem.Draft(text: "a note")])
        store.add([ShelfItem.Draft(fileURL: work)])
        let model = NotchViewModel(store: store, diskSort: diskSort, saveDiskSort: { _ in })
        model.state = .expanded
        let tile = try #require(store.items.first { $0.kind == .folder })
        model.openDiskFolder(tile.id)
        try await waitUntil { model.diskListing != nil }
        return (store, model, work)
    }

    // MARK: - The listing

    @Test func aFoldersTilesAreItsFilesAToZWithoutHiddenOnes() throws {
        let workspace = try temporaryFolder()
        defer { try? fileManager.removeItem(at: workspace) }
        let work = try makeWork(in: workspace)

        let listing = try DiskFolderListing.read(work)

        #expect(listing.items.map(\.title) == ["Drafts", "file2.txt", "file10.txt", "Tool.app"])
        #expect(listing.items.map(\.kind) == [.folder, .file, .file, .file])
        #expect(listing.totalCount == 4)
        #expect(listing.cutNote == nil)
        // The same file has the same id every time it's read, and it's never stored.
        let again = try DiskFolderListing.read(work)
        #expect(again.items.map(\.id) == listing.items.map(\.id))
        #expect(listing.items[1].id == DiskFolderListing.id(for: work.appendingPathComponent("file2.txt")))
        #expect(listing.items.allSatisfy { $0.storageMode == .reference })
    }

    @Test func aLargeFolderShowsItsFirstTilesAndSaysHowManyThereAre() throws {
        let workspace = try temporaryFolder()
        defer { try? fileManager.removeItem(at: workspace) }
        for index in 1...7 {
            try Data().write(to: workspace.appendingPathComponent("f\(index).txt"))
        }

        let listing = try DiskFolderListing.read(workspace, limit: 5)

        #expect(listing.items.map(\.title) == ["f1.txt", "f2.txt", "f3.txt", "f4.txt", "f5.txt"])
        #expect(listing.cutNote == "Showing 5 of 7 items")
    }

    // MARK: - Writing into a folder

    @Test func whatGoesIntoAFolderNeverReplacesWhatsThere() async throws {
        let workspace = try temporaryFolder()
        defer { try? fileManager.removeItem(at: workspace) }
        let work = try makeWork(in: workspace)
        let elsewhere = workspace.appendingPathComponent("file2.txt")
        try Data("new".utf8).write(to: elsewhere)

        let outcome = await DiskFolderWriter.write([
            .copy(elsewhere),
            .link(URL(string: "https://github.com/apple/swift")!, title: "GitHub/apple/swift"),
            .text("Привет\nmore"),
        ], into: work)

        #expect(outcome.failed.isEmpty)
        #expect(outcome.written.map(\.lastPathComponent) == ["file2 2.txt", "GitHub-apple-swift.webloc", "Привет.txt"])
        // The one that was there keeps what it had; the copy's original stays put.
        #expect(try String(contentsOf: work.appendingPathComponent("file2.txt"), encoding: .utf8) == "file2.txt")
        #expect(try String(contentsOf: work.appendingPathComponent("file2 2.txt"), encoding: .utf8) == "new")
        #expect(fileManager.fileExists(atPath: elsewhere.path))
        #expect(try String(contentsOf: work.appendingPathComponent("Привет.txt"), encoding: .utf8) == "Привет\nmore")
    }

    @Test func aFolderIsNeverCopiedIntoItself() async throws {
        let workspace = try temporaryFolder()
        defer { try? fileManager.removeItem(at: workspace) }
        let work = try makeWork(in: workspace)

        let outcome = await DiskFolderWriter.write([.copy(work)], into: work.appendingPathComponent("Drafts"))

        #expect(outcome.written.isEmpty)
        #expect(outcome.failed == ["Work"])
    }

    // MARK: - In the panel

    @Test func doubleClickingAFolderShowsItsFilesAndGoesDeeper() async throws {
        let workspace = try temporaryFolder()
        defer { try? fileManager.removeItem(at: workspace) }
        let (_, model, _) = try await openWork(in: workspace)

        #expect(model.shownItems.map(\.title) == ["Drafts", "file2.txt", "file10.txt", "Tool.app"])
        #expect(model.placeTitles == ["Polka", "Work"])
        #expect(!model.canArrangeByHand)
        #expect(!model.canCreateFolder)

        let drafts = try #require(model.shownItems.first { $0.title == "Drafts" })
        model.openDiskFolder(drafts.id)
        try await waitUntil { model.diskListing?.folder.lastPathComponent == "Drafts" }

        #expect(model.shownItems.map(\.title) == ["one.txt"])
        #expect(model.placeTitles == ["Polka", "Work", "Drafts"])

        // "…" goes up a level, with the folder you were in selected.
        model.goUpOneLevel()
        try await waitUntil { model.diskListing?.folder.lastPathComponent == "Work" && !model.selection.isEmpty }
        #expect(model.selection == [drafts.id])
    }

    @Test func polkaGoesBackToTheShelfWithTheFoldersTileSelected() async throws {
        let workspace = try temporaryFolder()
        defer { try? fileManager.removeItem(at: workspace) }
        let (store, model, _) = try await openWork(in: workspace)
        let tile = try #require(store.items.first { $0.kind == .folder })

        model.closeFolder()

        #expect(model.diskPlace == nil)
        #expect(model.shownItems.map(\.id) == store.items.map(\.id))
        #expect(model.selection == [tile.id])
    }

    @Test func closingThePanelGoesBackToTheShelf() async throws {
        let workspace = try temporaryFolder()
        defer { try? fileManager.removeItem(at: workspace) }
        let (_, model, _) = try await openWork(in: workspace)

        model.state = .collapsed

        #expect(model.diskPlace == nil)
        #expect(model.placeTitles == ["Polka"])
    }

    @Test func aFolderOpenedInAShelfFolderShowsBothInItsPath() async throws {
        let workspace = try temporaryFolder()
        defer { try? fileManager.removeItem(at: workspace) }
        let work = try makeWork(in: workspace)
        let store = ShelfStore()
        let projects = store.createFolder()
        store.rename(id: projects.id, to: "Projects")
        store.add([ShelfItem.Draft(fileURL: work)], in: projects.id)
        let model = NotchViewModel(store: store, saveDiskSort: { _ in })
        model.state = .expanded
        model.openFolder(projects.id)
        let tile = try #require(store.items.first { $0.kind == .folder })

        model.openDiskFolder(tile.id)
        try await waitUntil { model.diskListing != nil }
        #expect(model.placeTitles == ["Polka", "Projects", "Work"])

        // Up from there is the shelf folder, with the folder's tile selected.
        model.goUpOneLevel()
        #expect(model.diskPlace == nil)
        #expect(model.shownFolder?.id == projects.id)
        #expect(model.selection == [tile.id])
    }

    @Test func sortByIsOneChoiceForEveryFolderOnDisk() async throws {
        let workspace = try temporaryFolder()
        defer { try? fileManager.removeItem(at: workspace) }
        var saved: [ShelfSort] = []
        let work = try makeWork(in: workspace)
        let store = ShelfStore()
        store.add([ShelfItem.Draft(fileURL: work)])
        let model = NotchViewModel(store: store, diskSort: .name, saveDiskSort: { saved.append($0) })
        model.state = .expanded
        model.openDiskFolder(store.items[0].id)
        try await waitUntil { model.diskListing != nil }

        model.chooseSort(.fileType)

        #expect(saved == [.fileType])
        #expect(store.sort == .none)
        #expect(model.displayedGroups.map(\.title) == ["Folders", "APP", "TXT"])
    }

    @Test func aDropGoesIntoTheFolderAndTheShelfDoesntChange() async throws {
        let workspace = try temporaryFolder()
        defer { try? fileManager.removeItem(at: workspace) }
        let (store, model, work) = try await openWork(in: workspace)
        let report = workspace.appendingPathComponent("report.pdf")
        try Data("pdf".utf8).write(to: report)
        let shelfBefore = store.items

        model.handleDrop([.file(report), .text("hello")])
        try await waitUntil { model.shownItems.contains { $0.title == "report.pdf" } }

        #expect(fileManager.fileExists(atPath: work.appendingPathComponent("report.pdf").path))
        #expect(fileManager.fileExists(atPath: work.appendingPathComponent("hello.txt").path))
        #expect(fileManager.fileExists(atPath: report.path))
        #expect(store.items == shelfBefore)
        #expect(model.state == .expanded)
        try await waitUntil { model.itemToShow != nil }
        #expect(model.itemToShow == DiskFolderListing.id(for: work.appendingPathComponent("report.pdf")))
    }

    @Test func pastedLinksAndTextGoIntoTheFolderAsFiles() async throws {
        let workspace = try temporaryFolder()
        defer { try? fileManager.removeItem(at: workspace) }
        let (store, model, work) = try await openWork(in: workspace)
        let shelfCount = store.items.count

        model.paste(.links([URL(string: "https://example.com/page")!]))
        try await waitUntil { fileManager.fileExists(atPath: work.appendingPathComponent("Example-page.webloc").path) }

        #expect(fileManager.fileExists(atPath: work.appendingPathComponent("Example-page.webloc").path))
        #expect(store.items.count == shelfCount)
    }

    @Test func addToShelfPutsTheFilesOnTheShelfAndLeavesThemInTheFolder() async throws {
        let workspace = try temporaryFolder()
        defer { try? fileManager.removeItem(at: workspace) }
        let (store, model, work) = try await openWork(in: workspace)
        let file = try #require(model.shownItems.first { $0.title == "file2.txt" })

        model.addToShelf(from: file.id)

        let added = try #require(store.items(in: nil).first { $0.title == "file2.txt" })
        #expect(added.url.standardizedFileURL == work.appendingPathComponent("file2.txt").standardizedFileURL)
        #expect(added.id != file.id)
        #expect(model.copyPulses[file.id] == 1)
        #expect(fileManager.fileExists(atPath: work.appendingPathComponent("file2.txt").path))

        // Again: it's on the shelf already.
        model.addToShelf(from: file.id)
        #expect(model.notice == "file2.txt is already on the shelf")
    }

    @Test func aFolderTileHasNowhereToMoveAndIsCopiedAsItsFile() async throws {
        let workspace = try temporaryFolder()
        defer { try? fileManager.removeItem(at: workspace) }
        let (_, model, work) = try await openWork(in: workspace)
        let file = try #require(model.shownItems.first { $0.title == "file10.txt" })

        #expect(model.moveDestinations(for: file.id).isEmpty)
        #expect(model.itemsToShare(from: file.id).map(\.id) == [file.id])
        #expect(model.urlToOpen(file.id)?.standardizedFileURL
                == work.appendingPathComponent("file10.txt").standardizedFileURL)
        #expect(model.dragContents(from: file.id).items.map(\.id) == [file.id])
    }

    @Test func renamingAFileInTheFolderRenamesItOnDiskAndKeepsItSelected() async throws {
        let workspace = try temporaryFolder()
        defer { try? fileManager.removeItem(at: workspace) }
        let (_, model, work) = try await openWork(in: workspace)
        let file = try #require(model.shownItems.first { $0.title == "file2.txt" })

        model.beginRenaming(file.id, .file)
        model.finishRenaming(file.id, as: "notes.txt")
        let renamed = DiskFolderListing.id(for: work.appendingPathComponent("notes.txt"))
        try await waitUntil { model.selection == [renamed] }

        #expect(fileManager.fileExists(atPath: work.appendingPathComponent("notes.txt").path))
        #expect(model.shownItems.contains { $0.title == "notes.txt" })
        #expect(model.selection == [renamed])
    }

    @Test func aFolderThatGoesAwayWhileOpenSaysSoAndGoesUp() async throws {
        let workspace = try temporaryFolder()
        defer { try? fileManager.removeItem(at: workspace) }
        let (_, model, work) = try await openWork(in: workspace)

        try fileManager.removeItem(at: work)
        try await waitUntil { model.diskPlace == nil }

        #expect(model.notice == "Couldn't open Work")
    }

    @Test func theHeaderCutsAFoldersNameAfterSixCharacters() {
        #expect(NotchView.shortName("Projects") == "Projec\u{2026}")
        #expect(NotchView.shortName("Drafts") == "Drafts")
        #expect(NotchView.shortName("Work") == "Work")
    }

    @Test func aFolderFromDiskOnTheShelfIsInTheDropZonesRowAndTakesCopies() async throws {
        let workspace = try temporaryFolder()
        defer { try? fileManager.removeItem(at: workspace) }
        let work = try makeWork(in: workspace)
        let report = workspace.appendingPathComponent("report.pdf")
        try Data("pdf".utf8).write(to: report)
        let store = ShelfStore()
        store.add([ShelfItem.Draft(fileURL: work)])
        let shelfFolder = store.createFolder()
        let tile = try #require(store.items.first { $0.kind == .folder })
        let model = NotchViewModel(store: store, saveDiskSort: { _ in })
        model.state = .dropReady

        #expect(Set(model.dropZoneFolders.map(\.id)) == [tile.id, shelfFolder.id])

        model.handleDrop([.file(report), .link(URL(string: "https://example.com/a")!)], intoFolder: tile.id)
        try await waitUntil { fileManager.fileExists(atPath: work.appendingPathComponent("Example-a.webloc").path) }

        #expect(fileManager.fileExists(atPath: work.appendingPathComponent("report.pdf").path))
        #expect(fileManager.fileExists(atPath: report.path))
        // Nothing new on the shelf, which opens showing the folder.
        #expect(store.items.count == 2)
        #expect(model.state == .expanded)
        #expect(model.itemToReveal == tile.id)
    }

    @Test func tilesDraggedOntoAFolderFromDiskAreCopiedInAndStayOnTheShelf() async throws {
        let workspace = try temporaryFolder()
        defer { try? fileManager.removeItem(at: workspace) }
        let work = try makeWork(in: workspace)
        let report = workspace.appendingPathComponent("report.pdf")
        try Data("pdf".utf8).write(to: report)
        let store = ShelfStore()
        store.add([ShelfItem.Draft(fileURL: report), ShelfItem.Draft(text: "hello"), ShelfItem.Draft(fileURL: work)])
        let folder = try #require(store.items.first { $0.kind == .folder })
        let moving = store.items.filter { $0.kind != .folder }
        let model = NotchViewModel(store: store, saveDiskSort: { _ in })
        model.state = .expanded
        let before = store.items

        model.beginTileMove(ShelfDragContents(items: moving, staysOnShelf: false))
        model.finishTileMove(TileDrop(target: nil, landingFrames: [], into: .folder(folder.id)), gliding: false)
        try await waitUntil { fileManager.fileExists(atPath: work.appendingPathComponent("hello.txt").path) }

        #expect(fileManager.fileExists(atPath: work.appendingPathComponent("report.pdf").path))
        #expect(fileManager.fileExists(atPath: work.appendingPathComponent("hello.txt").path))
        #expect(store.items == before)
        #expect(model.copyPulses[folder.id] == 1)
        #expect(model.tileMove == nil)
    }

    @Test func aSubfoldersZipGoesNextToItInTheOpenFolder() async throws {
        let workspace = try temporaryFolder()
        defer { try? fileManager.removeItem(at: workspace) }
        let work = try makeWork(in: workspace)
        let store = ShelfStore()
        store.add([ShelfItem.Draft(fileURL: work)])
        let compressor = FolderCompressor(store: store,
                                          copies: ShelfCopies(folder: workspace.appendingPathComponent("Copies")))
        let model = NotchViewModel(store: store, compressor: compressor, saveDiskSort: { _ in })
        model.state = .expanded
        model.openDiskFolder(store.items[0].id)
        try await waitUntil { model.diskListing != nil }
        let drafts = try #require(model.shownItems.first { $0.title == "Drafts" })

        model.compress(drafts.id)
        try await waitUntil { model.shownItems.contains { $0.title == "Drafts.zip" } }

        #expect(fileManager.fileExists(atPath: work.appendingPathComponent("Drafts.zip").path))
        #expect(store.items.count == 1)
    }
}
