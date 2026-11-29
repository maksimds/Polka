import Foundation

/// "Compress" (FR-26): a shelf folder's tiles in a zip, as Finder's Compress makes one
/// of a folder, and the zip on the shelf right after the folder, for dragging wherever
/// it's needed.
///
/// A shelf folder lives only in shelf.json, so there's no folder on disk to zip. Its
/// contents are laid out first in a copy folder of Polka's own (`FolderArchive` says
/// what goes in): files and folders are copied in, which on the same APFS disk is a
/// clone, instant and taking no extra space; links become .webloc files and text .txt
/// files. Then `ditto`, the tool behind Finder's Compress, zips that folder into
/// another copy folder, and the first is deleted. The zip is one of Polka's copies,
/// with no original, like a pasted picture: removing its tile deletes it. Nothing is
/// written anywhere else, and the files themselves are never changed.
///
/// A folder on disk has its own "Compress", as in Finder: `ditto` zips the folder
/// itself, and the zip goes next to it ("Work.zip", then "Work 2.zip"), as Finder
/// leaves it, by way of a copy folder so a half-made zip never shows up there. The
/// zip's tile points at it and leaves it on disk when removed. A folder that only
/// lives in Polka's folder (a kept copy whose original is gone) has its zip kept there
/// too, and so does one whose own folder can't be written to.
@MainActor
final class FolderCompressor {
    enum Outcome: Equatable {
        /// The zip's new tile.
        case added(ShelfItem.ID)
        /// The zip's new tile, for a folder on disk whose own folder couldn't be
        /// written to, so Polka keeps the zip in its folder instead.
        case keptInPolka(ShelfItem.ID)
        /// For a folder inside a folder opened in the panel: the zip, next to it,
        /// where the open folder shows it. No tile is added.
        case placed(URL)
        /// Nothing in the folder could go in: it's empty, or its files can't be found.
        case nothingToCompress
        case failed
    }

    struct Failure: Error {
        let status: Int32
    }

    private let store: ShelfStore
    private let copies: ShelfCopies

    init(store: ShelfStore, copies: ShelfCopies) {
        self.store = store
        self.copies = copies
    }

    /// Zips a shelf folder's tiles, or a folder on disk, in the background. Its tile
    /// says "Compressing…" until the zip is on the shelf. A folder already being
    /// compressed is left alone.
    func compress(_ id: ShelfItem.ID) async -> Outcome {
        guard let item = store.items.first(where: { $0.id == id }),
              !store.compressingItemIDs.contains(id) else { return .failed }
        switch item.kind {
        case .shelfFolder: return await compressShelfFolder(item)
        case .folder: return await compressFolderOnDisk(item)
        case .file, .link, .text: return .failed
        }
    }

    private func compressShelfFolder(_ folder: ShelfItem) async -> Outcome {
        let folderID = folder.id
        let missing = store.missingItemIDs
        let entries = FolderArchive.entries(for: store.items(in: folderID), isMissing: { missing.contains($0) })
        guard !entries.isEmpty else { return .nothingToCompress }

        store.setCompressing(folderID, true)
        defer { store.setCompressing(folderID, false) }
        let name = FolderArchive.archiveName(for: folder.displayName)
        let copies = self.copies
        let result = await Task.detached(priority: .userInitiated) {
            Result { try Self.makeArchive(of: entries, named: name, copies: copies) }
        }.value

        switch result {
        case .success(let zip):
            Log.storage.info("Compressed a shelf folder of \(entries.count, privacy: .public) items")
            // Right after the folder, on the shelf; at the front if the folder went meanwhile.
            guard let added = store.add([ShelfItem.Draft(fileURL: zip, storageMode: .copy)], after: folderID).added.first else {
                if let folderName = copies.folderName(containing: zip.path) {
                    copies.removeFolder(named: folderName)
                }
                return .failed
            }
            return .added(added.id)
        case .failure(let error):
            Log.storage.error("""
                Couldn't compress a shelf folder: \(error.logCode, privacy: .public), \
                \(error.localizedDescription, privacy: .private)
                """)
            return .failed
        }
    }

    /// A folder inside a folder on disk opened in the panel (a temporary item, not on
    /// the shelf): its zip goes next to it, where the open folder shows it, with no
    /// tile. One whose folder can't be written to is kept in Polka and goes on the
    /// shelf, as it would from a tile there.
    func compressOnDisk(_ item: ShelfItem) async -> Outcome {
        guard item.kind == .folder, !store.compressingItemIDs.contains(item.id) else { return .failed }
        return await compressFolderOnDisk(item, addsPlacedTile: false)
    }

    /// A folder on disk: the one its tile opens (a kept copy's original while it can be
    /// found), zipped as it is, under its real name, not the tile's label.
    private func compressFolderOnDisk(_ item: ShelfItem, addsPlacedTile: Bool = true) async -> Outcome {
        guard !store.missingItemIDs.contains(item.id), !store.copyingItemIDs.contains(item.id) else { return .failed }
        let folder = item.urlToOpen()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return .failed }

        store.setCompressing(item.id, true)
        defer { store.setCompressing(item.id, false) }
        let name = folder.lastPathComponent
        let copies = self.copies
        let result = await Task.detached(priority: .userInitiated) {
            Result { () throws -> URL in
                let output = try copies.makeFolder()
                let zip = output.appendingPathComponent(FolderArchive.zipName(for: name))
                do {
                    try Self.zipFolder(folder, to: zip)
                } catch {
                    copies.removeFolder(named: output.lastPathComponent)
                    throw error
                }
                return zip
            }
        }.value

        let zip: URL
        switch result {
        case .success(let made):
            zip = made
        case .failure(let error):
            Log.storage.error("""
                Couldn't compress a folder: \(error.logCode, privacy: .public), \
                \(error.localizedDescription, privacy: .private)
                """)
            return .failed
        }

        // A folder that lives in Polka's folder has no folder of yours to go next to.
        let livesInPolka = copies.folderName(containing: folder.path) != nil
        let placed = livesInPolka ? nil : await NextToFile.move(zip, into: folder.deletingLastPathComponent()) {
            FolderArchive.zipName(for: name, attempt: $0)
        }
        let outputFolder = copies.folderName(containing: zip.path)
        let draft: ShelfItem.Draft
        if let placed {
            if let outputFolder { copies.removeFolder(named: outputFolder) }
            guard addsPlacedTile else { return .placed(placed) }
            draft = ShelfItem.Draft(fileURL: placed)
        } else {
            draft = ShelfItem.Draft(fileURL: zip, storageMode: .copy)
        }
        Log.storage.info("Compressed a folder, \(placed == nil ? "kept in Polka" : "next to it", privacy: .public)")
        // Right after the folder; at the front if the folder went meanwhile.
        guard let added = store.add([draft], after: item.id).added.first else {
            // Only a zip of Polka's own is deleted; one next to the folder stays.
            if placed == nil, let outputFolder { copies.removeFolder(named: outputFolder) }
            return .failed
        }
        return placed == nil && !livesInPolka ? .keptInPolka(added.id) : .added(added.id)
    }

    /// Lays the entries out in a folder called `name` inside a new copy folder, zips
    /// it as "`name`.zip" into another, and returns the zip. The layout is deleted
    /// either way, and so is a zip that didn't finish.
    nonisolated static func makeArchive(of entries: [FolderArchive.Entry],
                                        named name: String,
                                        copies: ShelfCopies) throws -> URL {
        let fileManager = FileManager.default
        let staging = try copies.makeFolder()
        defer { copies.removeFolder(named: staging.lastPathComponent) }
        let root = staging.appendingPathComponent(name, isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        for entry in entries {
            let destination = root.appendingPathComponent(entry.name)
            switch entry.content {
            case .file(let url):
                try fileManager.copyItem(at: url, to: destination)
            case .link(let url):
                try FolderArchive.weblocData(for: url).write(to: destination)
            case .text(let text):
                try Data(text.utf8).write(to: destination)
                TextPreviewFile.markAsUTF8(destination)
            }
        }

        let output = try copies.makeFolder()
        let zip = output.appendingPathComponent(name + ".zip")
        do {
            try zipFolder(root, to: zip)
        } catch {
            copies.removeFolder(named: output.lastPathComponent)
            throw error
        }
        return zip
    }

    /// `ditto -c -k --sequesterRsrc --keepParent`, what Finder's Compress does: a zip
    /// with the folder itself at its top, and each file's extended attributes and
    /// resource fork kept the Mac way, so a Mac unzips it just as it was.
    nonisolated private static func zipFolder(_ folder: URL, to zip: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", folder.path, zip.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure(status: process.terminationStatus) }
    }
}
