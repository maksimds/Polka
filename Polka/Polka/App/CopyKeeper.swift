import AppKit
import Combine

/// Keeps Polka's copies in step with the shelf. It receives the files apps hand over
/// by promise, saves pictures pasted from the clipboard, hands both on to the "Save new
/// files to" folder, and deletes a copy once no item uses it: when the item is removed,
/// or, for a kept copy from before Keep a Copy was removed, goes back to its original.
/// A screenshot goes to the Trash instead, so one that was still needed can be found
/// again.
///
/// Originals are never deleted. Only copy folders inside Polka's Copies folder are.
@MainActor
final class CopyKeeper {
    private let store: ShelfStore
    private let copies: ShelfCopies
    /// Copy folders the shelf used at the last change, so a folder that drops out of
    /// use can be removed, each with whether it goes to the Trash (a screenshot's) or is
    /// deleted. A folder still being written isn't in use yet, so it is never removed
    /// from under the copy.
    private var foldersInUse: [String: Bool] = [:]
    private var watcher: AnyCancellable?
    /// Moves promised files, pasted pictures and files from nearby Macs out to the
    /// "Save new files to" folder once they're whole. Without it (in tests) they stay
    /// copies with no original, as they all were before that setting.
    var saver: FileSaver?
    /// Where apps write promised files from. The files land in the Copies folder.
    private let promiseQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        return queue
    }()

    init(store: ShelfStore, copies: ShelfCopies) {
        self.store = store
        self.copies = copies
    }

    func start() {
        removeLeftovers()
        foldersInUse = folders(usedBy: store.items)
        // Removed items that Undo could still bring back keep their copies.
        watcher = store.itemsInUse.sink { [weak self] items in
            self?.removeCopiesNoLongerUsed(by: items)
        }
    }

    /// Polka is quitting: what Undo still held is let go now, so a removed
    /// screenshot's copy goes to the Trash rather than being deleted as a leftover at
    /// the next launch.
    func letGoOfUndo() {
        store.forgetRemoval()
    }

    // MARK: - Kept copies, from before Keep a Copy was removed

    /// Tidies up the kept copies a shelf saved before "Keep a Copy" was removed
    /// (2026-11-29) may still hold, once, at launch. A tile whose original can be found
    /// points back at it, and its copy, no longer used, is deleted. One whose original
    /// is gone has its copy, the only one left, moved to the "Save new files to"
    /// folder and points at it there, a file of yours; if that fails, it stays a copy
    /// with no original, like a promised file. An original on a disk that isn't
    /// connected counts as gone.
    func retireKeptCopies() async {
        let ids = store.keptCopyIDs
        guard !ids.isEmpty else { return }
        var returned = 0
        for id in ids {
            if store.returnToOriginal(id: id) {
                returned += 1
                continue
            }
            guard let item = store.items.first(where: { $0.id == id }),
                  case .file(let path, _) = item.source else { continue }
            let copy = URL(fileURLWithPath: path)
            let saved = FileManager.default.fileExists(atPath: copy.path) ? await saver?.save(copy) : nil
            store.retireKeptCopy(id: id, savedAt: saved)
        }
        Log.storage.info("""
            Tidied up \(ids.count, privacy: .public) kept copies, \(returned, privacy: .public) back to their originals
            """)
    }

    // MARK: - File promises

    /// Asks the app a drag came from to write its promised files into new copy folders.
    /// Each file is added to the shelf when it arrives, which can be a moment later.
    ///
    /// Call it during the drop itself (`performDragOperation`): a promise has to be
    /// asked for while the drag is still going.
    ///
    /// They go into the shelf folder `folderID` (FR-26), or onto the shelf with nil.
    func receive(_ promises: [NSFilePromiseReceiver],
                 in folderID: ShelfItem.ID? = nil,
                 onFailure: @escaping @MainActor (_ fileName: String?) -> Void) {
        receive(promises, onFailure: onFailure) { [weak self] url, failure in
            self?.promisedFileArrived(at: url, failure: failure, in: folderID, onFailure: onFailure)
        }
    }

    /// The same, for promised files headed into a folder on disk opened in the panel:
    /// each is written into a new copy folder first, and handed to `onArrival` once
    /// it's there, to be moved into place. Nothing is added to the shelf.
    func receive(_ promises: [NSFilePromiseReceiver],
                 onFailure: @escaping @MainActor (_ fileName: String?) -> Void,
                 onArrival: @escaping @MainActor (URL) -> Void) {
        receive(promises, onFailure: onFailure) { url, failure in
            let name = url.lastPathComponent.isEmpty ? nil : url.lastPathComponent
            guard failure == nil, FileManager.default.fileExists(atPath: url.path) else {
                Log.drop.error("A promised file for a folder didn't arrive")
                onFailure(name)
                return
            }
            onArrival(url)
        }
    }

    private func receive(_ promises: [NSFilePromiseReceiver],
                         onFailure: @escaping @MainActor (_ fileName: String?) -> Void,
                         arrived: @escaping @MainActor (URL, String?) -> Void) {
        for promise in promises {
            let destination: URL
            do {
                destination = try copies.makeFolder()
            } catch {
                Log.drop.error("No folder for a promised file: \(error.logCode, privacy: .public), \(error.localizedDescription, privacy: .private)")
                onFailure(nil)
                continue
            }
            // The reader runs on `promiseQueue`, once per file, after the app has written it.
            promise.receivePromisedFiles(atDestination: destination,
                                         options: [:],
                                         operationQueue: promiseQueue) { url, error in
                let failure = error?.localizedDescription
                Task { @MainActor in
                    arrived(url, failure)
                }
            }
        }
    }

    /// Adds a promised file once the app has written it. If it failed, the empty
    /// folder is cleared away at the next launch.
    func promisedFileArrived(at url: URL,
                             failure: String?,
                             in folderID: ShelfItem.ID? = nil,
                             onFailure: @MainActor (_ fileName: String?) -> Void) {
        let name = url.lastPathComponent.isEmpty ? nil : url.lastPathComponent
        if let failure {
            Log.drop.error("A promised file didn't arrive: \(failure, privacy: .private)")
            onFailure(name)
            return
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            Log.drop.error("A promised file was reported but isn't on disk")
            onFailure(name)
            return
        }
        // Apps write where they're asked, but anything that lands elsewhere is only
        // ever referenced, so Polka never deletes it.
        let isCopy = copies.folderName(containing: url.path) != nil
        Log.drop.info("Received promised file \(url.lastPathComponent, privacy: .private)")
        guard isCopy, let saver else {
            // A folder removed meanwhile means the shelf itself.
            store.add([ShelfItem.Draft(fileURL: url, storageMode: isCopy ? .copy : .reference)], in: folderID)
            return
        }
        Task {
            let draft = await saver.draft(for: url)
            store.add([draft], in: folderID)
        }
    }

    // MARK: - Pasted pictures

    /// "Paste Image": saves a picture from the clipboard into a new copy folder in the
    /// background, then adds it to the shelf like a photo dragged in from Photos: moved
    /// to the "Save new files to" folder, or a copy with no original if it can't go
    /// there, in the shelf folder `folderID` if one was open (FR-26).
    /// Returns the new item, or nil if the picture couldn't be saved.
    func addPastedImage(_ image: PastedImage,
                        in folderID: ShelfItem.ID? = nil,
                        at date: Date = Date()) async -> ShelfItem? {
        guard let file = await savePastedImage(image, at: date) else { return nil }
        let draft = await saver?.draft(for: file) ?? ShelfItem.Draft(fileURL: file, storageMode: .copy)
        return store.add([draft], in: folderID).added.first
    }

    // MARK: - Files from nearby Macs

    /// What an accepted offer brought, with each file moved out of its copy folder to
    /// the "Save new files to" folder, as AirDrop puts files in Downloads. It stays
    /// quarantined (`NearbyFileSink`). A file that can't go there stays a copy.
    func save(_ received: [NearbyReceivedItem]) async -> [NearbyReceivedItem] {
        guard let saver else { return received }
        var result: [NearbyReceivedItem] = []
        var kept: [String] = []
        for item in received {
            guard case let .file(url) = item else {
                result.append(item)
                continue
            }
            if let saved = await saver.save(url) {
                result.append(.savedFile(saved))
            } else {
                result.append(item)
                kept.append(url.lastPathComponent)
            }
        }
        if let message = FileSaver.keptMessage(for: kept, folderName: saver.folderName) {
            saver.onNotice?(message)
        }
        return result
    }

    /// Saves a picture from the clipboard into a new copy folder, as "Pasted Image …",
    /// without adding it to the shelf: for a folder on disk opened in the panel, which
    /// it's then moved into. Nil if it couldn't be saved.
    func savePastedImage(_ image: PastedImage, at date: Date = Date()) async -> URL? {
        let copies = self.copies
        // Turning a large TIFF into a PNG takes a moment, so it runs off the main thread.
        let result = await Task.detached(priority: .userInitiated) { () -> Result<URL, Error> in
            Result {
                guard let encoded = image.encoded() else { throw PastedImage.Unreadable() }
                return try copies.write(encoded.data, named: PastedImage.fileName(at: date, fileExtension: encoded.fileExtension))
            }
        }.value

        switch result {
        case .success(let file):
            Log.drop.info("Pasted picture saved as \(file.lastPathComponent, privacy: .private)")
            return file
        case .failure(let error):
            Log.drop.error("Could not save a pasted picture: \(error.logCode, privacy: .public), \(error.localizedDescription, privacy: .private)")
            return nil
        }
    }

    /// Deletes the copy folder a file Polka made is in, once the file has gone to a
    /// folder of yours or wasn't needed after all. Only ever one of Polka's own copy
    /// folders, and only when no item uses it.
    func discardCopyFolder(containing file: URL) {
        guard let name = copies.folderName(containing: file.path),
              folders(usedBy: store.items)[name] == nil else { return }
        copies.removeFolder(named: name)
    }

    /// True for a file inside one of Polka's copy folders.
    func isCopy(_ file: URL) -> Bool {
        copies.folderName(containing: file.path) != nil
    }

    // MARK: - Cleaning up

    /// Each copy folder the items use, and whether it goes to the Trash once no item does.
    private func folders(usedBy items: [ShelfItem]) -> [String: Bool] {
        var folders: [String: Bool] = [:]
        for item in items {
            guard item.storageMode == .copy,
                  case .file(let path, _) = item.source,
                  let name = copies.folderName(containing: path) else { continue }
            folders[name] = item.origin == .screenshot
        }
        return folders
    }

    private func removeCopiesNoLongerUsed(by items: [ShelfItem]) {
        let used = folders(usedBy: items)
        for (name, goesToTrash) in foldersInUse where used[name] == nil {
            if goesToTrash {
                copies.trashFolder(named: name)
            } else {
                copies.removeFolder(named: name)
            }
        }
        foldersInUse = used
    }

    /// Clears out copy folders no item uses, left behind when Polka quit mid-copy or an
    /// app didn't deliver a promised file. Skipped when the saved shelf couldn't be
    /// read, because the items in it may still need their copies.
    private func removeLeftovers() {
        guard !store.loadFailed else {
            Log.storage.info("The shelf couldn't be read, so leftover copies are kept")
            return
        }
        let used = folders(usedBy: store.items)
        let leftovers = copies.folderNames().filter { used[$0] == nil }
        for name in leftovers {
            copies.removeFolder(named: name)
        }
        if !leftovers.isEmpty {
            Log.storage.info("Removed \(leftovers.count) unused copy folder(s)")
        }
    }
}
