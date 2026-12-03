import AVFoundation
import Foundation
import ImageIO
import PDFKit

/// "Reduce File Size" in a file tile's menu: makes a smaller copy of a picture, PDF,
/// video or audio file and puts it on the shelf right after the original.
///
/// Like Convert to PDF and the picture actions, the copy goes next to the original
/// ("photo reduced.jpg"), so it stays on disk when the tile is removed, under the next
/// number while a name is taken, never over anything; the original is never changed.
/// An original that only lives in Polka's folder, or whose folder can't be written
/// to, has its copy go to the "Save new files to" folder, and if that fails, Polka
/// keeps it. Each copy is made in a copy folder first, so a half-written one never
/// shows up in your folders, and one that isn't at least 5% smaller is thrown away
/// there (`FileReduction.isWorthKeeping`).
@MainActor
final class FileReducer {
    /// What happened to a batch, for the panel's message.
    struct Outcome: Equatable {
        /// The new items, in the order they were made.
        var added: [ShelfItem.ID] = []
        /// How many smaller copies were made, here or in a folder from disk.
        var reducedCount = 0
        /// The originals' size and the copies' together, for "Saved 3.2 MB (68%)".
        var originalBytes: Int64 = 0
        var reducedBytes: Int64 = 0
        /// The names of the files that couldn't be read or written.
        var failed: [String] = []
        /// Files whose copy came out less than 5% smaller, so none was kept.
        var notSmaller: [String] = []
        /// Copies Polka keeps in its own folder, since neither the original's folder
        /// nor the save folder could be written to.
        var keptInPolka: [String] = []
        /// Copies in the save folder, since the original's folder couldn't be written to.
        var inSaveFolder: [String] = []
        /// The save folder's name, for the message; nil without one (in tests).
        var saveFolderName: String?
        /// Copies next to originals in a folder opened in the panel, which show up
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

    /// Works through the files one after another. Each tile says "Reducing…" until its
    /// copy is on the shelf; one already busy is skipped.
    func run(on ids: [ShelfItem.ID]) async -> Outcome {
        let ids = ids.filter { !store.convertingItemIDs.contains($0) }
        ids.forEach { store.setConverting($0, true, as: .reducing) }
        var outcome = Outcome(saveFolderName: saver?.folderName)
        for id in ids {
            // Removed from the shelf while it waited: nothing to put it next to.
            if let item = store.items.first(where: { $0.id == id }) {
                await run(on: item, into: &outcome)
            }
            store.setConverting(id, false)
        }
        return outcome
    }

    /// The same for files in a folder on disk opened in the panel (temporary items,
    /// not on the shelf): each copy goes next to its original, where the folder shows
    /// it, and no tile is added.
    func runOnDisk(on items: [ShelfItem]) async -> Outcome {
        let items = items.filter { !store.convertingItemIDs.contains($0.id) }
        items.forEach { store.setConverting($0.id, true, as: .reducing) }
        var outcome = Outcome(saveFolderName: saver?.folderName)
        for item in items {
            await run(on: item, into: &outcome, addsPlacedTile: false)
            store.setConverting(item.id, false)
        }
        return outcome
    }

    private func run(on item: ShelfItem, into outcome: inout Outcome, addsPlacedTile: Bool = true) async {
        let original = item.url
        guard let kind = FileReduction.kind(of: item) else {
            outcome.failed.append(item.displayName)
            return
        }
        let staging: URL
        do {
            staging = try copies.makeFolder()
        } catch {
            Log.storage.error("No folder to make a smaller copy in: \(error.logCode, privacy: .public)")
            outcome.failed.append(item.displayName)
            return
        }
        let originalName = original.lastPathComponent
        let made: URL
        do {
            made = try await FileReducerWork.reduce(original, as: kind, into: staging) {
                FileReduction.reducedName(for: originalName, fileExtension: $0)
            }
        } catch {
            copies.removeFolder(named: staging.lastPathComponent)
            Log.storage.error("Couldn't make a smaller copy of a file: \(error.logCode, privacy: .public)")
            outcome.failed.append(item.displayName)
            return
        }

        let originalBytes = Self.size(of: original)
        let reducedBytes = Self.size(of: made)
        guard FileReduction.isWorthKeeping(original: originalBytes, reduced: reducedBytes) else {
            copies.removeFolder(named: staging.lastPathComponent)
            Log.storage.info("A smaller copy wasn't smaller enough to keep")
            outcome.notSmaller.append(item.displayName)
            return
        }
        outcome.reducedCount += 1
        outcome.originalBytes += originalBytes
        outcome.reducedBytes += reducedBytes

        let fileExtension = made.pathExtension
        let (placement, livesInPolka) = await NextToFile.place(made, madeFrom: original,
                                                               copies: copies, saver: saver) {
            FileReduction.reducedName(for: originalName, fileExtension: fileExtension, attempt: $0)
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
        Log.storage.info("Made a smaller copy of a file and put it on the shelf")
        outcome.added += store.add([draft], after: item.id).added.map(\.id)
    }

    private static func size(of url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }
}

/// The work behind Reduce File Size, off the main thread, since a video takes a while.
/// The original is only ever read.
enum FileReducerWork {
    enum Failure: Error {
        /// The file couldn't be read (a damaged or locked one).
        case unreadable
        /// The smaller copy couldn't be written.
        case unwritable
    }

    /// Writes a smaller copy of `source` into `folder`, named by `name` from the
    /// extension it ends up with, and returns where.
    static func reduce(_ source: URL, as kind: FileReduction.Kind, into folder: URL,
                       name: @escaping @Sendable (String) -> String) async throws -> URL {
        switch kind {
        case .picture:
            return try await Task.detached(priority: .userInitiated) {
                try reducePicture(source, into: folder, name: name)
            }.value
        case .pdf:
            return try await Task.detached(priority: .userInitiated) {
                try reducePDF(source, into: folder, name: name)
            }.value
        case .video, .audio:
            return try await reduceMedia(source, as: kind, into: folder, name: name)
        }
    }

    // MARK: - Pictures

    /// Draws the picture upright at most `FileReduction.maxPictureSide` pixels long and
    /// saves it at 70% quality, as JPEG unless it's HEIC, or PNG when it has see-through
    /// parts. When and where it was taken stay with it; its dots per inch too, unless
    /// it was scaled down.
    private static func reducePicture(_ source: URL, into folder: URL,
                                      name: (String) -> String) throws -> URL {
        guard let input = CGImageSourceCreateWithURL(source as CFURL, nil),
              CGImageSourceGetCount(input) > 0 else { throw Failure.unreadable }
        let properties = CGImageSourceCopyPropertiesAtIndex(input, 0, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let longest = max(width, height)
        let side = longest > 0 ? min(longest, FileReduction.maxPictureSide) : FileReduction.maxPictureSide
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(input, 0, options as CFDictionary) else {
            throw Failure.unreadable
        }
        let format = FileReduction.pictureFormat(forExtension: source.pathExtension,
                                                 hasTransparency: hasTransparency(image))
        let url = folder.appendingPathComponent(name(format.fileExtension))
        guard let output = CGImageDestinationCreateWithURL(url as CFURL, format.type.identifier as CFString, 1, nil) else {
            throw Failure.unwritable
        }
        var kept = ImageWork.uprightProperties(from: source, format: format, quality: FileReduction.pictureQuality)
        if side >= longest {
            kept.merge(ImageWork.resolution(of: source)) { _, own in own }
        }
        CGImageDestinationAddImage(output, image, kept as CFDictionary)
        guard CGImageDestinationFinalize(output) else { throw Failure.unwritable }
        return url
    }

    /// True when any pixel is at all see-through. A picture whose format has room for
    /// see-through (most PNGs) but uses none counts as solid, so it can become a JPEG.
    static func hasTransparency(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: break
        }
        let width = image.width, height = image.height
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return true }
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        for index in stride(from: 3, to: width * height * 4, by: 4) where bytes[index] < 255 {
            return true
        }
        return false
    }

    // MARK: - PDFs

    /// Saves the PDF again with PDFKit's screen optimization: its pictures scaled to
    /// what a screen shows and saved as JPEG. Text, links and form fields stay as
    /// they are, still sharp and selectable. A locked PDF can't be read.
    private static func reducePDF(_ source: URL, into folder: URL, name: (String) -> String) throws -> URL {
        guard let document = PDFDocument(url: source), !document.isLocked else { throw Failure.unreadable }
        let url = folder.appendingPathComponent(name(source.pathExtension))
        let options: [PDFDocumentWriteOption: Any] = [
            .saveImagesAsJPEGOption: true,
            .optimizeImagesForScreenOption: true,
        ]
        guard document.write(to: url, withOptions: options) else { throw Failure.unwritable }
        return url
    }

    // MARK: - Video and audio

    /// Exports a video as HEVC at up to 1080p, or audio as AAC, with AVFoundation.
    private static func reduceMedia(_ source: URL, as kind: FileReduction.Kind, into folder: URL,
                                    name: (String) -> String) async throws -> URL {
        let asset = AVURLAsset(url: source)
        let preset = kind == .video ? AVAssetExportPresetHEVC1920x1080 : AVAssetExportPresetAppleM4A
        let fileExtension = FileReduction.fileExtension(for: kind, original: source.pathExtension)
        let fileType: AVFileType = switch fileExtension {
        case "mov": .mov
        case "m4a": .m4a
        default: .mp4
        }
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else { throw Failure.unreadable }
        let url = folder.appendingPathComponent(name(fileExtension))
        session.outputURL = url
        session.outputFileType = fileType
        session.shouldOptimizeForNetworkUse = kind == .video
        await session.export()
        guard session.status == .completed else {
            throw session.error ?? Failure.unwritable
        }
        return url
    }
}
