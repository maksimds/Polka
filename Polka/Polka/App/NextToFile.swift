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
