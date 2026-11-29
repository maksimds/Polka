import Foundation
import Testing
@testable import Polka

/// A shelf folder's "Compress" (FR-26): its tiles in a zip, as Finder's Compress makes
/// one, on the shelf right after the folder.
@MainActor
struct FolderCompressTests {
    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("polka-compress-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func item(_ source: ShelfItem.Source, kind: ShelfItem.Kind, title: String,
                      customName: String? = nil) -> ShelfItem {
        ShelfItem(id: UUID(), kind: kind, title: title, source: source, storageMode: .reference,
                  createdAt: Date(), sortOrder: 0, customName: customName)
    }

    // MARK: - What goes in

    @Test func filesGoInUnderTheirRealNamesLinksAsWeblocsAndTextAsTxt() {
        let file = item(.file(path: "/tmp/report.pdf", bookmark: nil), kind: .file, title: "report.pdf",
                        customName: "Q3 numbers")
        let link = item(.link(URL(string: "https://github.com/apple/swift")!), kind: .link, title: "GitHub/apple/swift")
        let text = item(.text("hello"), kind: .text, title: "hello")

        let entries = FolderArchive.entries(for: [file, link, text], isMissing: { _ in false }, fileExists: { _ in true })

        #expect(entries.map(\.name) == ["report.pdf", "GitHub-apple-swift.webloc", "hello.txt"])
        #expect(entries[0].content == .file(URL(fileURLWithPath: "/tmp/report.pdf")))
        #expect(entries[1].content == .link(URL(string: "https://github.com/apple/swift")!))
        #expect(entries[2].content == .text("hello"))
    }

    @Test func filesThatCantBeFoundStayOut() {
        let missing = item(.file(path: "/tmp/gone.pdf", bookmark: nil), kind: .file, title: "gone.pdf")
        let unmarked = item(.file(path: "/tmp/also-gone.pdf", bookmark: nil), kind: .file, title: "also-gone.pdf")

        let entries = FolderArchive.entries(for: [missing, unmarked],
                                            isMissing: { $0 == missing.id },
                                            fileExists: { $0 != "/tmp/also-gone.pdf" })

        #expect(entries.isEmpty)
    }

    @Test func twoEntriesNeverShareANameAsInFinder() {
        let first = item(.text("one"), kind: .text, title: "notes")
        let second = item(.text("two"), kind: .text, title: "Notes")
        let third = item(.text("three"), kind: .text, title: "notes")

        let names = FolderArchive.entries(for: [first, second, third], isMissing: { _ in false }).map(\.name)

        #expect(names == ["notes.txt", "Notes 2.txt", "notes 3.txt"])
    }

    @Test func namesMadeFromTilesAreSafeFileNames() {
        #expect(FolderArchive.fileName(for: "a/b:c", fallback: "Text") == "a-b-c")
        #expect(FolderArchive.fileName(for: "..hidden", fallback: "Text") == "hidden")
        #expect(FolderArchive.fileName(for: "two\nlines", fallback: "Text") == "two lines")
        #expect(FolderArchive.fileName(for: "   ", fallback: "Link") == "Link")
        #expect(FolderArchive.fileName(for: String(repeating: "x", count: 300), fallback: "Text").count
                == FolderArchive.maxBaseLength)
        #expect(FolderArchive.archiveName(for: "") == ShelfStore.newFolderName)
    }

    @Test func aWeblocHoldsTheAddressAsFinderWritesIt() throws {
        let url = URL(string: "https://example.com/a?b=c")!

        let data = try FolderArchive.weblocData(for: url)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String]

        #expect(plist == ["URL": "https://example.com/a?b=c"])
    }

    // MARK: - The zip

    @Test func aFoldersZipHoldsItsTilesAndLandsRightAfterIt() async throws {
        let workspace = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let copiesFolder = workspace.appendingPathComponent("Copies", isDirectory: true)
        let original = workspace.appendingPathComponent("report.txt")
        try Data("the report".utf8).write(to: original)

        let store = ShelfStore()
        store.add([ShelfItem.Draft(text: "on the shelf")])
        let folder = store.createFolder()
        store.rename(id: folder.id, to: "Work")
        store.add([ShelfItem.Draft(fileURL: original),
                   ShelfItem.Draft(linkURL: URL(string: "https://example.com/page")!),
                   ShelfItem.Draft(text: "Привет")], in: folder.id)
        let compressor = FolderCompressor(store: store, copies: ShelfCopies(folder: copiesFolder))

        let outcome = await compressor.compress(folder.id)

        guard case .added(let zipID) = outcome else {
            Issue.record("Expected a zip, got \(outcome)")
            return
        }
        let zip = try #require(store.items.first { $0.id == zipID })
        #expect(zip.title == "Work.zip")
        #expect(zip.storageMode == .copy)
        #expect(zip.folderID == nil)
        #expect(store.items(in: nil).map(\.title) == ["Work", "Work.zip", "on the shelf"])
        #expect(store.compressingItemIDs.isEmpty)
        // Only the zip's own copy folder is left; the layout it was made from is gone.
        let copyFolders = try FileManager.default.contentsOfDirectory(atPath: copiesFolder.path)
        #expect(copyFolders.count == 1)
        // The original is untouched.
        #expect(try String(contentsOf: original, encoding: .utf8) == "the report")

        // Unzipped, it's the folder with its tiles in it.
        let unzipped = workspace.appendingPathComponent("unzipped", isDirectory: true)
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", zip.url.path, unzipped.path]
        try ditto.run()
        ditto.waitUntilExit()
        let inside = unzipped.appendingPathComponent("Work", isDirectory: true)
        let names = try FileManager.default.contentsOfDirectory(atPath: inside.path).sorted()
        #expect(names == ["Example-page.webloc", "report.txt", "Привет.txt"])
        #expect(try String(contentsOf: inside.appendingPathComponent("report.txt"), encoding: .utf8) == "the report")
        #expect(try String(contentsOf: inside.appendingPathComponent("Привет.txt"), encoding: .utf8) == "Привет")
    }

    @Test func anEmptyFolderHasNothingToCompress() async throws {
        let workspace = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let store = ShelfStore()
        let folder = store.createFolder()
        let compressor = FolderCompressor(store: store,
                                          copies: ShelfCopies(folder: workspace.appendingPathComponent("Copies")))

        #expect(await compressor.compress(folder.id) == .nothingToCompress)
        #expect(store.items.count == 1)
    }

    @Test func theOpenShelfScrollsToTheNewZip() async throws {
        let workspace = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let store = ShelfStore()
        let folder = store.createFolder()
        store.add([ShelfItem.Draft(text: "note")], in: folder.id)
        let compressor = FolderCompressor(store: store,
                                          copies: ShelfCopies(folder: workspace.appendingPathComponent("Copies")))
        let model = NotchViewModel(store: store, compressor: compressor)
        model.state = .expanded

        model.compress(folder.id)
        for _ in 0..<200 where model.itemToShow == nil {
            try await Task.sleep(for: .milliseconds(20))
        }

        let zip = try #require(store.items.first { $0.title.hasSuffix(".zip") })
        #expect(model.itemToShow == zip.id)
        #expect(model.canCompress)
    }

    // MARK: - A folder on disk

    /// Unzips `zip` into a new folder in `workspace` and returns the names at its top.
    private func unzip(_ zip: URL, in workspace: URL) throws -> URL {
        let unzipped = workspace.appendingPathComponent("unzipped-\(UUID().uuidString)", isDirectory: true)
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", zip.path, unzipped.path]
        try ditto.run()
        ditto.waitUntilExit()
        return unzipped
    }

    /// "Work" with a file and a folder inside, in its own parent folder.
    private func makeFolderOnDisk(in workspace: URL) throws -> URL {
        let parent = workspace.appendingPathComponent("Documents", isDirectory: true)
        let folder = parent.appendingPathComponent("Work", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Drafts"),
                                                withIntermediateDirectories: true)
        try Data("the plan".utf8).write(to: folder.appendingPathComponent("plan.txt"))
        try Data("a draft".utf8).write(to: folder.appendingPathComponent("Drafts/one.txt"))
        return folder
    }

    @Test func aZipIsNamedAfterTheWholeFolderNameAndNumberedWhenTaken() {
        #expect(FolderArchive.zipName(for: "Work") == "Work.zip")
        #expect(FolderArchive.zipName(for: "Notes v1.2") == "Notes v1.2.zip")
        #expect(FolderArchive.zipName(for: "Work", attempt: 2) == "Work 2.zip")
    }

    @Test func aFolderOnDiskIsZippedNextToItselfAsFinderDoes() async throws {
        let workspace = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let folder = try makeFolderOnDisk(in: workspace)
        let copiesFolder = workspace.appendingPathComponent("Copies", isDirectory: true)
        let store = ShelfStore()
        store.add([ShelfItem.Draft(text: "on the shelf")])
        store.add([ShelfItem.Draft(fileURL: folder)])
        let tile = try #require(store.items.first { $0.kind == .folder })
        // A label doesn't name the zip: the folder's real name does.
        store.rename(id: tile.id, to: "Q3 Work")
        let compressor = FolderCompressor(store: store, copies: ShelfCopies(folder: copiesFolder))

        let outcome = await compressor.compress(tile.id)

        guard case .added(let zipID) = outcome else {
            Issue.record("Expected a zip, got \(outcome)")
            return
        }
        let zip = try #require(store.items.first { $0.id == zipID })
        #expect(zip.url.standardizedFileURL == folder.deletingLastPathComponent()
            .appendingPathComponent("Work.zip").standardizedFileURL)
        #expect(zip.storageMode == .reference)
        #expect(store.items(in: nil).map(\.displayName) == ["Q3 Work", "Work.zip", "on the shelf"])
        #expect(store.compressingItemIDs.isEmpty)
        // Nothing is left in Polka's folder, and the folder itself is untouched.
        #expect((try? FileManager.default.contentsOfDirectory(atPath: copiesFolder.path))?.isEmpty ?? true)
        #expect(try String(contentsOf: folder.appendingPathComponent("plan.txt"), encoding: .utf8) == "the plan")

        // Unzipped, it's the folder as it was, the folder itself at the top.
        let unzipped = try unzip(zip.url, in: workspace)
        let inside = unzipped.appendingPathComponent("Work", isDirectory: true)
        #expect(try FileManager.default.contentsOfDirectory(atPath: inside.path).sorted() == ["Drafts", "plan.txt"])
        #expect(try String(contentsOf: inside.appendingPathComponent("Drafts/one.txt"), encoding: .utf8) == "a draft")
    }

    @Test func aZipNeverReplacesOneThatsThereAlready() async throws {
        let workspace = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let folder = try makeFolderOnDisk(in: workspace)
        let existing = folder.deletingLastPathComponent().appendingPathComponent("Work.zip")
        try Data("an older zip".utf8).write(to: existing)
        let store = ShelfStore()
        store.add([ShelfItem.Draft(fileURL: folder)])
        let compressor = FolderCompressor(store: store,
                                          copies: ShelfCopies(folder: workspace.appendingPathComponent("Copies")))

        let outcome = await compressor.compress(store.items[0].id)

        guard case .added(let zipID) = outcome else {
            Issue.record("Expected a zip, got \(outcome)")
            return
        }
        #expect(store.items.first { $0.id == zipID }?.url.lastPathComponent == "Work 2.zip")
        #expect(try String(contentsOf: existing, encoding: .utf8) == "an older zip")
    }

    @Test func aFolderWhoseParentCantBeWrittenToHasItsZipKeptInPolka() async throws {
        let workspace = try temporaryFolder()
        let folder = try makeFolderOnDisk(in: workspace)
        let parent = folder.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: parent.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent.path)
            try? FileManager.default.removeItem(at: workspace)
        }
        let copiesFolder = workspace.appendingPathComponent("Copies", isDirectory: true)
        let store = ShelfStore()
        store.add([ShelfItem.Draft(fileURL: folder)])
        let model = NotchViewModel(store: store,
                                   compressor: FolderCompressor(store: store, copies: ShelfCopies(folder: copiesFolder)))
        model.state = .expanded

        model.compress(store.items[0].id)
        for _ in 0..<200 where model.itemToShow == nil {
            try await Task.sleep(for: .milliseconds(20))
        }

        let zip = try #require(store.items.first { $0.title == "Work.zip" })
        #expect(zip.storageMode == .copy)
        #expect(ShelfCopies(folder: copiesFolder).folderName(containing: zip.url.path) != nil)
        #expect(model.notice == "Couldn't save Work.zip next to its folder, so Polka keeps it")
        #expect(try FileManager.default.contentsOfDirectory(atPath: parent.path) == ["Work"])
    }

    @Test func aFolderThatCantBeFoundIsntCompressed() async throws {
        let workspace = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let folder = try makeFolderOnDisk(in: workspace)
        let store = ShelfStore()
        store.add([ShelfItem.Draft(fileURL: folder)])
        try FileManager.default.removeItem(at: folder)
        let model = NotchViewModel(store: store,
                                   compressor: FolderCompressor(store: store,
                                                                copies: ShelfCopies(folder: workspace.appendingPathComponent("Copies"))))
        model.state = .expanded

        model.compress(store.items[0].id)
        for _ in 0..<200 where model.notice == nil {
            try await Task.sleep(for: .milliseconds(20))
        }

        #expect(model.notice == "Couldn't compress Work")
        #expect(store.items.count == 1)
    }
}
