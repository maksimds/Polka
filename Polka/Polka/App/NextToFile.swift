import Foundation

/// Moves a file Polka has just made (a PDF, a zip) out of its copy folder and into one
/// of your folders, next to the file or folder it was made from, under the first free
/// name: "report.pdf", then "report 2.pdf" and so on, as Finder numbers copies.
/// Nothing is ever overwritten. Made in Polka's folder first and only moved once
/// finished, so a half-written file never shows up in your folders. `FileSaver` uses
/// it for the "Save new files to" folder too.
enum NextToFile {
    /// How many numbered names to try before giving up on the folder.
    static let maxNameAttempts = 1000

    /// Moves `file` into `folder` as `name(1)`, or `name(2)` if that's taken, and so on.
    /// Returns where it went, or nil, leaving it where it was, if the folder can't be
    /// written to: a locked disk, or access refused. Off the main thread, since writing
    /// to Desktop, Documents or Downloads can wait on macOS asking you for access.
    static func move(_ file: URL, into folder: URL, name: @escaping @Sendable (Int) -> String) async -> URL? {
        await Task.detached(priority: .userInitiated) {
            let fileManager = FileManager.default
            for attempt in 1...maxNameAttempts {
                let destination = folder.appendingPathComponent(name(attempt))
                if fileManager.fileExists(atPath: destination.path) { continue }
                do {
                    // Refuses to replace a file that appeared since the check.
                    try fileManager.moveItem(at: file, to: destination)
                    return destination
                } catch let error as CocoaError where error.code == .fileWriteFileExists {
                    continue
                } catch {
                    Log.storage.error("Couldn't move a file Polka made into a folder: \(error.logCode, privacy: .public)")
                    return nil
                }
            }
            return nil
        }.value
    }
}

/// Where a file Polka made from another one (a PDF of a document, a converted image)
/// ended up.
enum MadeFilePlacement: Equatable {
    /// Next to the file it was made from, a file of yours.
    case nextToSource(URL)
    /// In the "Save new files to" folder, since the source's folder couldn't be
    /// written to, or the source only lives in Polka's folder.
    case inSaveFolder(URL)
    /// Still in its copy folder, a copy Polka keeps, since neither worked.
    case keptInPolka(URL)
}

extension NextToFile {
    /// Moves `made`, finished in a copy folder of its own, next to `source` under the
    /// first free name, and deletes the emptied copy folder. A source that only lives
    /// in Polka's folder has no folder of yours to go next to, so then, and when its
    /// folder can't be written to, it goes to the save folder; failing that, it stays
    /// where it is. Also says whether the source lives in Polka, which changes what
    /// the panel says about it.
    @MainActor
    static func place(_ made: URL,
                      madeFrom source: URL,
                      copies: ShelfCopies,
                      saver: FileSaver?,
                      name: @escaping @Sendable (Int) -> String) async -> (placement: MadeFilePlacement, livesInPolka: Bool) {
        let livesInPolka = copies.folderName(containing: source.path) != nil
        if !livesInPolka, let placed = await move(made, into: source.deletingLastPathComponent(), name: name) {
            if let staging = copies.folderName(containing: made.path) {
                copies.removeFolder(named: staging)
            }
            return (.nextToSource(placed), livesInPolka)
        }
        if let saved = await saver?.save(made) {
            return (.inSaveFolder(saved), livesInPolka)
        }
        return (.keptInPolka(made), livesInPolka)
    }
}
