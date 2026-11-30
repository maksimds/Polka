import Foundation

/// "Save new files to" (Settings, General): puts the files Polka makes or receives,
/// which have no other place on disk, into that folder, Documents unless another was
/// picked. That's files apps hand over by promise (Photos, Mail, a browser's
/// images), pictures pasted from the clipboard, zips from Compress, PDFs that can't go
/// next to their documents, files from nearby Macs, and screenshots.
///
/// Once there they're files of yours: the tile points at the file as at any file
/// dragged in, and removing the tile leaves it where it is. Each one is made or
/// received in a copy folder first and only moved once it's whole, so a half-written
/// file never shows up in your folder. If the folder can't be written to (a disk that
/// isn't connected, a folder deleted, access refused), the file stays in its copy
/// folder, a copy Polka keeps as before, and the panel says so.
@MainActor
final class FileSaver {
    private let copies: ShelfCopies
    private let settings: ShelfSettings
    /// Shows a message in the panel; set once the panel exists.
    var onNotice: ((String) -> Void)?

    init(copies: ShelfCopies, settings: ShelfSettings = ShelfSettings()) {
        self.copies = copies
        self.settings = settings
    }

    /// The folder files go to now.
    var folder: URL {
        settings.saveFolderOrDocuments
    }

    /// The folder's name as Finder shows it, for messages: "Documents".
    var folderName: String {
        FileManager.default.displayName(atPath: folder.path)
    }

    /// Moves `file` into the folder under its own name, or the first free numbered one
    /// ("photo 2.jpg"), never over anything, and deletes the copy folder it came from
    /// once that's empty. Returns where it went, or nil, leaving it where it was, if the
    /// folder can't be used. Off the main thread, since the first save into Documents
    /// waits for macOS to ask you for access, and another disk means copying.
    func save(_ file: URL) async -> URL? {
        let values = try? file.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        let isFolder = values?.isDirectory == true && values?.isPackage != true
        let name = file.lastPathComponent
        guard let saved = await NextToFile.move(file, into: folder, name: {
            SavedFileName.name(name, isFolder: isFolder, attempt: $0)
        }) else {
            Log.storage.error("Couldn't save a file to the save folder, so Polka keeps it")
            return nil
        }
        removeEmptyCopyFolder(around: file)
        Log.storage.info("Saved \(saved.lastPathComponent, privacy: .private) to the save folder")
        return saved
    }

    /// Tiles for files Polka just made or received in its copy folders: each saved to
    /// the folder and pointed at there, or, if that fails, kept as a copy with no
    /// original, as before, with one message for them all.
    func drafts(for files: [URL]) async -> [ShelfItem.Draft] {
        var drafts: [ShelfItem.Draft] = []
        var kept: [String] = []
        for file in files {
            if let saved = await save(file) {
                drafts.append(ShelfItem.Draft(fileURL: saved))
            } else {
                drafts.append(ShelfItem.Draft(fileURL: file, storageMode: .copy))
                kept.append(file.lastPathComponent)
            }
        }
        if let message = Self.keptMessage(for: kept, folderName: folderName) {
            onNotice?(message)
        }
        return drafts
    }

    /// The same for one file.
    func draft(for file: URL) async -> ShelfItem.Draft {
        await drafts(for: [file])[0]
    }

    /// "Couldn't save photo.jpg to Documents, so Polka keeps it", or nil when nothing was kept.
    static func keptMessage(for names: [String], folderName: String) -> String? {
        switch names.count {
        case 0: return nil
        case 1: return "Couldn't save \(names[0]) to \(folderName), so Polka keeps it"
        default: return "Couldn't save \(names.count) files to \(folderName), so Polka keeps them"
        }
    }

    /// A copy folder holds one file, so once it's moved out the folder goes too.
    private func removeEmptyCopyFolder(around file: URL) {
        guard let name = copies.folderName(containing: file.path) else { return }
        let folder = copies.folder.appendingPathComponent(name, isDirectory: true)
        guard let left = try? FileManager.default.contentsOfDirectory(atPath: folder.path), left.isEmpty else { return }
        copies.removeFolder(named: name)
    }
}
