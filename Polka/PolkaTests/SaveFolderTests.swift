import AppKit
import PDFKit
import Testing
@testable import Polka

/// "Save new files to": files Polka makes or receives, which have no other place on
/// disk, are moved out of its copy folders into that folder (Documents unless another
/// was picked), where they're files of yours that stay when their tiles are removed.
@MainActor
struct SaveFolderTests {
    private let fileManager = FileManager.default

    private struct Setup {
        let store: ShelfStore
        let copies: ShelfCopies
        let settings: ShelfSettings
        let defaults: UserDefaults
        let saver: FileSaver
        /// The folder picked in Settings, called "Saved".
        let folder: URL
        let root: URL
    }

    /// A temporary "Saved" folder picked as the save folder, Polka's Copies folder, and
    /// settings of their own, all removed when `body` returns.
    private func withSaveFolder(_ body: (Setup) async throws -> Void) async throws {
        let root = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = root.appendingPathComponent("Saved", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let defaultsName = "PolkaTests.saveFolder.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: defaultsName))
        defer {
            try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try? fileManager.removeItem(at: root)
            defaults.removePersistentDomain(forName: defaultsName)
        }
        let settings = ShelfSettings(defaults: defaults)
        settings.saveFolder = folder
        let copies = ShelfCopies(folder: root.appendingPathComponent("Copies", isDirectory: true))
        let saver = FileSaver(copies: copies, settings: settings)
        try await body(Setup(store: ShelfStore(), copies: copies, settings: settings, defaults: defaults, saver: saver,
                             folder: folder, root: root))
    }

    /// A file in a new copy folder, as Polka makes or receives one.
    private func madeInPolka(_ name: String, in copies: ShelfCopies, contents: String = "made") throws -> URL {
        let file = try copies.makeFolder().appendingPathComponent(name)
        try Data(contents.utf8).write(to: file)
        return file
    }

    /// Gives background work up to three seconds to finish.
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<150 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func isInside(_ file: URL, _ folder: URL) -> Bool {
        file.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path
    }

    // MARK: - Names

    @Test func aTakenNameGetsTheNextNumberBeforeItsExtension() {
        #expect(SavedFileName.name("photo.jpg", isFolder: false, attempt: 1) == "photo.jpg")
        #expect(SavedFileName.name("photo.jpg", isFolder: false, attempt: 2) == "photo 2.jpg")
        #expect(SavedFileName.name("README", isFolder: false, attempt: 3) == "README 3")
    }

    @Test func onlyAnExtensionMacOSKnowsIsKeptApart() {
        #expect(SavedFileName.name("Notes v1.2", isFolder: false, attempt: 2) == "Notes v1.2 2")
        #expect(SavedFileName.name("Work.zip", isFolder: true, attempt: 2) == "Work.zip 2")
    }

    // MARK: - The setting

    @Test func nothingPickedMeansDocuments() throws {
        let name = "PolkaTests.saveFolder.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = ShelfSettings(defaults: defaults)

        #expect(settings.saveFolder == nil)
        #expect(settings.saveFolderOrDocuments == ShelfSettings.documentsFolder)
        #expect(ShelfSettings.documentsFolder.lastPathComponent == "Documents")
    }

    @Test func pickingDocumentsIsTheDefaultAgain() async throws {
        try await withSaveFolder { setup in
            setup.settings.saveFolder = ShelfSettings.documentsFolder

            #expect(setup.settings.saveFolder == nil)
        }
    }

    @Test func aRenamedFolderIsStillFound() async throws {
        try await withSaveFolder { setup in
            let renamed = setup.root.appendingPathComponent("Renamed", isDirectory: true)
            try fileManager.moveItem(at: setup.folder, to: renamed)

            let found = try #require(setup.settings.saveFolder)

            #expect(found.lastPathComponent == "Renamed")
            #expect(setup.saver.folderName == "Renamed")
        }
    }

    // MARK: - Saving

    @Test func aFileMovesOutOfItsCopyFolderIntoTheFolder() async throws {
        try await withSaveFolder { setup in
            let file = try madeInPolka("photo.jpg", in: setup.copies)

            let saved = try #require(await setup.saver.save(file))

            #expect(saved.lastPathComponent == "photo.jpg")
            #expect(isInside(saved, setup.folder))
            #expect(!fileManager.fileExists(atPath: file.path))
            // Its copy folder went with it.
            #expect(setup.copies.folderNames().isEmpty)
        }
    }

    @Test func aTakenNameIsNeverOverwritten() async throws {
        try await withSaveFolder { setup in
            let yours = setup.folder.appendingPathComponent("photo.jpg")
            try Data("yours".utf8).write(to: yours)

            let saved = try #require(await setup.saver.save(try madeInPolka("photo.jpg", in: setup.copies)))

            #expect(saved.lastPathComponent == "photo 2.jpg")
            #expect(try String(contentsOf: yours, encoding: .utf8) == "yours")
        }
    }

    @Test func aFolderThatIsGoneLeavesTheFileWithPolkaAndSaysSo() async throws {
        try await withSaveFolder { setup in
            try fileManager.removeItem(at: setup.folder)
            var notice: String?
            setup.saver.onNotice = { notice = $0 }
            let file = try madeInPolka("photo.jpg", in: setup.copies)

            let draft = await setup.saver.draft(for: file)

            #expect(draft.storageMode == .copy)
            #expect(fileManager.fileExists(atPath: file.path))
            #expect(notice == "Couldn't save photo.jpg to Saved, so Polka keeps it")
        }
    }

    @Test func theMessageCountsWhatPolkaKept() {
        #expect(FileSaver.keptMessage(for: [], folderName: "Documents") == nil)
        #expect(FileSaver.keptMessage(for: ["a.png", "b.png"], folderName: "Documents")
                == "Couldn't save 2 files to Documents, so Polka keeps them")
    }

    // MARK: - Each way in

    @Test func aPromisedFileIsSavedToTheFolderAndStaysWhenRemoved() async throws {
        try await withSaveFolder { setup in
            let keeper = CopyKeeper(store: setup.store, copies: setup.copies)
            keeper.saver = setup.saver
            keeper.start()
            let file = try madeInPolka("IMG_0001.heic", in: setup.copies)

            keeper.promisedFileArrived(at: file, failure: nil) { _ in }
            try await waitUntil { !setup.store.items.isEmpty }

            let item = try #require(setup.store.items.first)
            #expect(item.title == "IMG_0001.heic")
            #expect(item.storageMode == .reference)
            #expect(isInside(item.url, setup.folder))

            setup.store.remove(id: item.id)
            #expect(fileManager.fileExists(atPath: item.url.path))
        }
    }

    @Test func aPastedPictureIsSavedToTheFolder() async throws {
        try await withSaveFolder { setup in
            let keeper = CopyKeeper(store: setup.store, copies: setup.copies)
            keeper.saver = setup.saver
            keeper.start()

            let item = try #require(await keeper.addPastedImage(PastedImage(data: TestPictures.png(), type: .png)))

            #expect(item.title.hasPrefix("Pasted Image "))
            #expect(item.storageMode == .reference)
            #expect(isInside(item.url, setup.folder))
            #expect(TestPictures.isPNG(try Data(contentsOf: item.url)))
            setup.store.remove(id: item.id)
            #expect(fileManager.fileExists(atPath: item.url.path))
        }
    }

    @Test func aFileFromANearbyMacIsSavedToTheFolderStillQuarantined() async throws {
        try await withSaveFolder { setup in
            let keeper = CopyKeeper(store: setup.store, copies: setup.copies)
            keeper.saver = setup.saver
            let file = try madeInPolka("report.pdf", in: setup.copies)
            try NearbyFileSink.quarantine(file)
            let link = URL(string: "https://example.com/page")!

            let saved = await keeper.save([.file(file), .link(link)])

            guard case let .savedFile(url) = saved.first else {
                Issue.record("Expected a saved file, got \(saved)")
                return
            }
            #expect(saved.last == .link(link))
            #expect(isInside(url, setup.folder))
            #expect(saved[0].draft(from: "Alex").storageMode == .reference)
            #expect(try url.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties != nil)
        }
    }

    @Test func aShelfFoldersZipIsSavedToTheFolder() async throws {
        try await withSaveFolder { setup in
            let folder = setup.store.createFolder()
            setup.store.rename(id: folder.id, to: "Work")
            setup.store.add([ShelfItem.Draft(text: "Notes for Thursday")], in: folder.id)
            let compressor = FolderCompressor(store: setup.store, copies: setup.copies, saver: setup.saver)

            let outcome = await compressor.compress(folder.id)

            guard case .added(let zipID) = outcome else {
                Issue.record("Expected a zip, got \(outcome)")
                return
            }
            let zip = try #require(setup.store.items.first { $0.id == zipID })
            #expect(zip.title == "Work.zip")
            #expect(zip.storageMode == .reference)
            #expect(isInside(zip.url, setup.folder))
            #expect(setup.copies.folderNames().isEmpty)
        }
    }

    @Test func aPDFOfADocumentThatLivesInPolkaIsSavedToTheFolder() async throws {
        try await withSaveFolder { setup in
            let document = try madeInPolka("notes.txt", in: setup.copies, contents: "Meeting notes")
            setup.store.add([ShelfItem.Draft(fileURL: document, storageMode: .copy)])
            let converter = PDFConverter(store: setup.store, copies: setup.copies, saver: setup.saver,
                                         defaultPage: { PDFRenderer.Page(size: CGSize(width: 612, height: 792),
                                                                         top: 72, left: 72, bottom: 72, right: 72) })

            let outcome = await converter.convert([setup.store.items[0].id])

            #expect(outcome.failed.isEmpty)
            #expect(outcome.keptInPolka.isEmpty)
            #expect(NotchViewModel.conversionMessage(for: outcome) == nil)
            let pdf = try #require(setup.store.items.first { $0.title == "notes.pdf" })
            #expect(pdf.storageMode == .reference)
            #expect(isInside(pdf.url, setup.folder))
            #expect(PDFDocument(url: pdf.url)?.string?.contains("Meeting notes") == true)
        }
    }

    @Test func aPDFThatCantGoNextToItsDocumentSaysWhereItWent() {
        var outcome = PDFConverter.Outcome(saveFolderName: "Documents")
        outcome.inSaveFolder = ["letter.pdf"]
        #expect(NotchViewModel.conversionMessage(for: outcome)
                == "Couldn't save letter.pdf next to its document, so it's in Documents")
        outcome.keptInPolka = ["other.pdf"]
        #expect(NotchViewModel.conversionMessage(for: outcome)
                == "Couldn't save other.pdf to Documents, so Polka keeps it")
    }

    @Test func aScreenshotIsSavedToTheFolderAndStaysWhenRemoved() async throws {
        try await withSaveFolder { setup in
            let systemName = "PolkaTests.screencapture.\(UUID().uuidString)"
            let system = try #require(UserDefaults(suiteName: systemName))
            defer { system.removePersistentDomain(forName: systemName) }
            let inbox = setup.root.appendingPathComponent("Polka Screenshots", isDirectory: true)
            let catcher = ScreenshotCatcher(store: setup.store, copies: setup.copies, inbox: inbox,
                                            system: system, defaults: setup.defaults, settleTime: 0)
            catcher.saver = setup.saver
            let keeper = CopyKeeper(store: setup.store, copies: setup.copies)
            keeper.start()
            try fileManager.createDirectory(at: inbox, withIntermediateDirectories: true)
            try TestPictures.png().write(to: inbox.appendingPathComponent("Screenshot 2026-11-29 at 10.00.00.png"))

            catcher.sweep()
            try await waitUntil { !setup.store.items.isEmpty }

            let item = try #require(setup.store.items.first)
            #expect(item.title == "Screenshot 2026-11-29 at 10.00.00.png")
            #expect(item.origin == .screenshot)
            #expect(item.storageMode == .reference)
            #expect(isInside(item.url, setup.folder))
            #expect(try fileManager.contentsOfDirectory(atPath: inbox.path).isEmpty)

            setup.store.remove(id: item.id)
            #expect(fileManager.fileExists(atPath: item.url.path))
        }
    }
}
