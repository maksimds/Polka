import Foundation

/// Puts what's dropped or pasted on a folder from disk, opened in the panel, into that
/// folder itself: files are copied in, never moved, even from the same disk, where
/// Finder would move them; a link becomes a .webloc file and text a .txt file, as
/// Compress lays them out; a file Polka has just made (a pasted picture, a promised
/// file) is moved in out of its copy folder.
///
/// Nothing is ever overwritten: a name that's taken gets a number, as Finder numbers
/// copies ("report 2.pdf"). The work happens off the main thread, through a file
/// coordinator, as Rename File does, since in Desktop, Documents or Downloads macOS may
/// first ask for access.
enum DiskFolderWriter {
    enum Piece: Sendable, Equatable {
        /// A file or folder of yours, copied in under its own name.
        case copy(URL)
        /// A file Polka made in one of its copy folders, moved in under its own name.
        case move(URL)
        /// A link, as a .webloc file named after its tile.
        case link(URL, title: String)
        /// Text, as a UTF-8 .txt file named after its first line.
        case text(String)
    }

    struct Outcome: Sendable, Equatable {
        /// What was written, in the order given.
        var written: [URL] = []
        /// The names of what couldn't be.
        var failed: [String] = []
    }

    /// How many times a name is tried again when another file takes it at the last moment.
    static let maxAttempts = 50

    static func write(_ pieces: [Piece], into folder: URL) async -> Outcome {
        await Task.detached(priority: .userInitiated) {
            var outcome = Outcome()
            for piece in pieces {
                if let url = write(piece, into: folder) {
                    outcome.written.append(url)
                } else {
                    outcome.failed.append(name(of: piece))
                }
            }
            return outcome
        }.value
    }

    /// The name a piece is written under, before any number.
    static func name(of piece: Piece) -> String {
        switch piece {
        case .copy(let url), .move(let url):
            return url.lastPathComponent
        case .link(_, let title):
            return FolderArchive.fileName(for: title, fallback: "Link") + ".webloc"
        case .text(let text):
            return FolderArchive.fileName(for: ShelfItem.Draft.title(forText: text), fallback: "Text") + ".txt"
        }
    }

    /// True when copying `source` into `folder` would copy a folder into itself.
    static func isInside(_ folder: URL, of source: URL) -> Bool {
        let inner = folder.standardizedFileURL.pathComponents
        let outer = source.standardizedFileURL.pathComponents
        return inner.count >= outer.count && Array(inner.prefix(outer.count)) == outer
    }

    /// One piece, under the first free name. Nil if it couldn't be written.
    private static func write(_ piece: Piece, into folder: URL) -> URL? {
        if case .copy(let source) = piece, isInside(folder, of: source) {
            Log.storage.error("Didn't copy a folder into itself")
            return nil
        }
        let wanted = name(of: piece)
        for _ in 0..<maxAttempts {
            let taken = Set(((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).map { $0.lowercased() })
            let destination = folder.appendingPathComponent(FolderArchive.freeName(wanted, taken: taken))
            do {
                try put(piece, at: destination)
                return destination
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                continue
            } catch {
                Log.storage.error("""
                    Couldn't put something into a folder: \(error.logCode, privacy: .public), \
                    \(error.localizedDescription, privacy: .private)
                    """)
                return nil
            }
        }
        return nil
    }

    /// Writes the piece at `destination`, failing rather than replacing anything there.
    private static func put(_ piece: Piece, at destination: URL) throws {
        switch piece {
        case .copy(let source):
            try coordinated(reading: source, writing: destination) { from, to in
                try FileManager.default.copyItem(at: from, to: to)
            }
        case .move(let source):
            try coordinated(reading: source, writing: destination) { from, to in
                try FileManager.default.moveItem(at: from, to: to)
            }
        case .link(let url, _):
            try FolderArchive.weblocData(for: url).write(to: destination, options: .withoutOverwriting)
        case .text(let text):
            try Data(text.utf8).write(to: destination, options: .withoutOverwriting)
            TextPreviewFile.markAsUTF8(destination)
        }
    }

    /// Runs `work` through a file coordinator, so an app with the file open, or an
    /// iCloud download, has its say first.
    private static func coordinated(reading source: URL, writing destination: URL,
                                    _ work: (URL, URL) throws -> Void) throws {
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var workError: Error?
        coordinator.coordinate(readingItemAt: source, options: [],
                               writingItemAt: destination, options: .forReplacing,
                               error: &coordinationError) { from, to in
            do {
                try work(from, to)
            } catch {
                workError = error
            }
        }
        if let error = coordinationError ?? workError {
            throw error
        }
    }
}

/// Watches one folder for files coming, going or being renamed, while the panel shows
/// it, and says so on the main thread.
@MainActor
final class FolderWatcher {
    private var source: DispatchSourceFileSystemObject?

    /// Stops watching any other folder first.
    func watch(_ folder: URL, onChange: @escaping @MainActor () -> Void) {
        stop()
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor,
                                                               eventMask: [.write, .delete, .rename, .extend],
                                                               queue: .main)
        source.setEventHandler {
            MainActor.assumeIsolated { onChange() }
        }
        source.setCancelHandler {
            close(descriptor)
        }
        source.resume()
        self.source = source
    }

    func stop() {
        source?.cancel()
        source = nil
    }
}
