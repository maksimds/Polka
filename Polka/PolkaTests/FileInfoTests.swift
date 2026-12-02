import AppKit
import Foundation
import Testing
@testable import Polka

/// Get Info: what Polka's own Info window reads about a file, and how it words it.
struct FileInfoTests {
    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("FileInfoTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func aFileIsReadWithItsKindSizeAndDates() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("notes.txt")
        try Data(repeating: 65, count: 1_234).write(to: file)

        let info = try #require(FileInfo.read(file))
        #expect(info.name == "notes.txt")
        #expect(!info.isFolder && !info.isPackage)
        #expect(info.bytes == 1_234)
        #expect((info.bytesOnDisk ?? 0) >= 1_234)
        #expect(!info.kind.isEmpty)
        #expect(info.created != nil && info.modified != nil)
    }

    @Test func aMissingFileReadsAsNil() {
        let gone = FileManager.default.temporaryDirectory.appendingPathComponent("no-such-\(UUID().uuidString).txt")
        #expect(FileInfo.read(gone) == nil)
    }

    @Test func aFolderIsAddedUpWithEverythingInside() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let inner = folder.appendingPathComponent("Inner", isDirectory: true)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        try Data(count: 100).write(to: folder.appendingPathComponent("a"))
        try Data(count: 250).write(to: inner.appendingPathComponent("b"))

        let info = try #require(FileInfo.read(folder))
        #expect(info.isFolder)
        #expect(info.bytes == nil)
        let total = FolderTotal.measure(folder)
        #expect(total.bytes == 350)
        // Inner, a and b, as Finder counts them.
        #expect(total.items == 3)
    }

    @Test func whereIsTheParentFolderWithTheHomeFolderAsATilde() {
        let home = URL(fileURLWithPath: "/Users/someone")
        #expect(FileInfo.whereText(for: URL(fileURLWithPath: "/Users/someone/Desktop/Work/a.pdf"), home: home)
            == "~/Desktop/Work")
        #expect(FileInfo.whereText(for: URL(fileURLWithPath: "/Users/someone/a.pdf"), home: home) == "~")
        #expect(FileInfo.whereText(for: URL(fileURLWithPath: "/Applications/Figma.app"), home: home)
            == "/Applications")
        // A name that only starts like the home folder isn't in it.
        #expect(FileInfo.whereText(for: URL(fileURLWithPath: "/Users/someoneelse/a.pdf"), home: home)
            == "/Users/someoneelse")
    }

    @Test func sizesAreWordedAsFinderWordsThem() {
        #expect(FileInfo.sizeText(bytes: 0, onDisk: 0) == "Zero bytes")
        let file = FileInfo.sizeText(bytes: 12_345, onDisk: 16_384)
        #expect(file.hasPrefix("12,345 bytes ("))
        #expect(file.hasSuffix(" on disk)"))
        #expect(FileInfo.sizeText(bytes: 1, onDisk: 4_096).hasPrefix("1 byte ("))
        #expect(FileInfo.sizeText(bytes: 10, onDisk: 4_096, items: 23).hasSuffix(" for 23 items"))
        #expect(FileInfo.sizeText(bytes: 10, onDisk: 4_096, items: 1).hasSuffix(" for 1 item"))
    }
}

/// Polka's own windows open over the app you're in, full-screen apps included.
@MainActor
struct ActiveSpaceTests {
    @Test func aWindowJoinsTheActiveSpaceBesideFullScreenApps() {
        let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenPrimary]
        window.opensOnActiveSpace()
        #expect(window.collectionBehavior.contains(.moveToActiveSpace))
        #expect(window.collectionBehavior.contains(.fullScreenAuxiliary))
        #expect(!window.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(!window.collectionBehavior.contains(.fullScreenPrimary))
    }

    /// Activating Polka with an ordinary window takes you to the desktop from a
    /// full-screen app, so Settings and Get Info stay non-activating panels, even when
    /// their style is set after they're made.
    @Test func polkasWindowsStayNonActivating() {
        let window = PolkaWindow(contentViewController: NSViewController())
        window.isReleasedWhenClosed = false
        window.styleMask = [.titled, .closable]
        #expect(window.styleMask.contains(.nonactivatingPanel))
        #expect(window.styleMask.contains(.titled))
        #expect(!window.hidesOnDeactivate)
        #expect(window.canBecomeKey)
    }
}
