import Foundation

/// An image tile's Remove Background, Convert Image and Enhance Image Quality: makes the
/// new picture and puts it on the shelf right after the one it came from.
///
/// Like Convert to PDF, the new file goes next to the picture ("photo no bg.png",
/// "photo.jpg"), so it stays on disk when the tile is removed, under the next number
/// while a name is taken, never over anything; the picture itself is never changed.
/// A picture that only lives in Polka's folder, or whose folder can't be written to,
/// has its new file go to the "Save new files to" folder, and if that fails, Polka
/// keeps it. Each file is made in a copy folder first, so a half-written one never
/// shows up in your folders.
@MainActor
final class ImageConverter {
    enum Action: Equatable, Sendable {
        case removeBackground
        case convert(ImageFormat)
        case enhance(EnhanceScale)

        /// The new file's name for a picture called `fileName`.
        func fileName(for fileName: String, attempt: Int = 1) -> String {
            switch self {
            case .removeBackground: return ImageConversion.cutoutName(for: fileName, attempt: attempt)
            case .convert(let format): return ImageConversion.convertedName(for: fileName, format: format, attempt: attempt)
            case .enhance(let scale): return ImageEnhancing.enhancedName(for: fileName, scale: scale, attempt: attempt)
            }
        }

        var isEnhance: Bool { scale != nil }

        /// Enhance Image Quality's 2x or 4x.
        var scale: EnhanceScale? {
            if case .enhance(let scale) = self { return scale }
            return nil
        }
    }

    /// What happened to a batch, for the panel's message.
    struct Outcome: Equatable {
        /// The new items, in the order they were made.
        var added: [ShelfItem.ID] = []
        /// The names of the pictures that couldn't be read or written.
        var failed: [String] = []
        /// Pictures Remove Background found no subject in.
        var noSubject: [String] = []
        /// Pictures that would come out larger than Enhance Image Quality makes.
        var tooLarge: [String] = []
        /// How much Enhance Image Quality was asked to enlarge, for the message; nil
        /// for the other actions.
        var enhanceScale: EnhanceScale?
        /// New files Polka keeps in its own folder, since neither the picture's folder
        /// nor the save folder could be written to.
        var keptInPolka: [String] = []
        /// New files in the save folder, since the picture's folder couldn't be written to.
        var inSaveFolder: [String] = []
        /// The save folder's name, for the message; nil without one (in tests).
        var saveFolderName: String?
        /// New files next to pictures in a folder opened in the panel, which show up
        /// there rather than as new tiles.
        var placed: [URL] = []
    }

    private let store: ShelfStore
    private let copies: ShelfCopies
    private let saver: FileSaver?

    init(store: ShelfStore, copies: ShelfCopies, saver: FileSaver? = nil) {
        self.store = store
        self.copies = copies
        self.saver = saver
    }

    /// Works through the pictures one after another. Each tile says "Converting…"
    /// ("Enhancing…" for Enhance Image Quality) until its new file is on the shelf; one
    /// already busy is skipped.
    func run(_ action: Action, on ids: [ShelfItem.ID]) async -> Outcome {
        let ids = ids.filter { !store.convertingItemIDs.contains($0) }
        ids.forEach { store.setConverting($0, true, as: action.isEnhance ? .enhancing : .converting) }
        var outcome = Outcome(enhanceScale: action.scale, saveFolderName: saver?.folderName)
        for id in ids {
            // Removed from the shelf while it waited: nothing to put it next to.
            if let item = store.items.first(where: { $0.id == id }) {
                await run(action, on: item, into: &outcome)
            }
            store.setConverting(id, false)
        }
        return outcome
    }

    /// The same for pictures in a folder on disk opened in the panel (temporary items,
    /// not on the shelf): each new file goes next to its picture, where the folder
    /// shows it, and no tile is added.
    func runOnDisk(_ action: Action, on items: [ShelfItem]) async -> Outcome {
        let items = items.filter { !store.convertingItemIDs.contains($0.id) }
        items.forEach { store.setConverting($0.id, true, as: action.isEnhance ? .enhancing : .converting) }
        var outcome = Outcome(enhanceScale: action.scale, saveFolderName: saver?.folderName)
        for item in items {
            await run(action, on: item, into: &outcome, addsPlacedTile: false)
            store.setConverting(item.id, false)
        }
        return outcome
    }

    private func run(_ action: Action, on item: ShelfItem, into outcome: inout Outcome,
                     addsPlacedTile: Bool = true) async {
        let picture = item.url
        let staging: URL
        do {
            staging = try copies.makeFolder()
        } catch {
            Log.storage.error("No folder to make a picture in: \(error.logCode, privacy: .public)")
            outcome.failed.append(item.displayName)
            return
        }
        let pictureName = picture.lastPathComponent
        let made = staging.appendingPathComponent(action.fileName(for: pictureName))
        do {
            switch action {
            case .removeBackground: try await ImageWork.removeBackground(from: picture, to: made)
            case .convert(let format): try await ImageWork.convert(picture, to: made, as: format)
            case .enhance(let scale): try await ImageWork.enhance(picture, to: made, scale: scale)
            }
        } catch {
            copies.removeFolder(named: staging.lastPathComponent)
            if case ImageWork.Failure.noSubject = error {
                outcome.noSubject.append(item.displayName)
            } else if case ImageWork.Failure.tooLarge = error {
                outcome.tooLarge.append(item.displayName)
            } else {
                Log.storage.error("Couldn't make a picture from another: \(error.logCode, privacy: .public)")
                outcome.failed.append(item.displayName)
            }
            return
        }

        let (placement, livesInPolka) = await NextToFile.place(made, madeFrom: picture,
                                                               copies: copies, saver: saver) {
            action.fileName(for: pictureName, attempt: $0)
        }
        let draft: ShelfItem.Draft
        switch placement {
        case .nextToSource(let placed):
            guard addsPlacedTile else {
                outcome.placed.append(placed)
                return
            }
            draft = ShelfItem.Draft(fileURL: placed)
        case .inSaveFolder(let saved):
            if !livesInPolka {
                outcome.inSaveFolder.append(saved.lastPathComponent)
            }
            draft = ShelfItem.Draft(fileURL: saved)
        case .keptInPolka(let kept):
            if !livesInPolka || saver != nil {
                outcome.keptInPolka.append(kept.lastPathComponent)
            }
            draft = ShelfItem.Draft(fileURL: kept, storageMode: .copy)
        }
        Log.storage.info("Made a picture from another and put it on the shelf")
        outcome.added += store.add([draft], after: item.id).added.map(\.id)
    }
}
