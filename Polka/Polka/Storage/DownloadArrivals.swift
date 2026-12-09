import Foundation

/// "Add Downloads to Polka" (FR-33): which entries in the Downloads folder are new,
/// finished downloads, and which files saved elsewhere are new downloads.
///
/// New means a name that wasn't there before. Dates can't tell: Chrome and Firefox
/// write a download under a temporary name and rename it when it's done, so the
/// finished file carries the date the download started, and a file edited in place
/// gets a new date without being new. So `DownloadCatcher` remembers the names it has
/// seen, starting with everything already there when the setting is turned on.
///
/// Finished means not a browser's file in progress and not still being written.
enum DownloadArrivals {
    /// One entry at the top of the folder.
    struct Entry: Equatable {
        let name: String
        /// When it came into the folder, for putting the newest first.
        var added: Date?
        /// When it was last written to.
        var modified: Date?
    }

    /// The result of one look at the folder.
    struct Sweep: Equatable {
        /// New, finished entries, newest first.
        let arrived: [String]
        /// The names known from now on: those still there, plus what arrived.
        let known: Set<String>
        /// A new entry was still being written, so the folder should be looked at again.
        let isWaiting: Bool
    }

    /// Downloads in progress: Safari's (a package that holds the file until it's done),
    /// Chrome's, Edge's and Arc's, Firefox's, and older Opera's.
    static let unfinishedExtensions: Set<String> = ["download", "crdownload", "part", "partial", "opdownload"]

    /// A browser's file in progress, or Firefox's empty placeholder under the final
    /// name, which sits beside "name.part" until the download is renamed over it.
    static func isUnfinished(_ name: String, among names: Set<String>) -> Bool {
        if name.hasPrefix(".") { return true }
        let ext = (name as NSString).pathExtension.lowercased()
        if unfinishedExtensions.contains(ext) { return true }
        return names.contains(name + ".part")
    }

    /// What's there when the setting is turned on, or when Polka first gets to read
    /// the folder: none of it is new. Downloads in progress are left out, so they
    /// still arrive when they finish.
    static func snapshot(_ entries: [Entry]) -> Set<String> {
        let names = Set(entries.map(\.name))
        return Set(names.filter { !isUnfinished($0, among: names) })
    }

    /// Compares the folder with the names known before. An entry written to less
    /// than `settleTime` ago is left for the next look, unless it was known already
    /// (a file being edited in place isn't new).
    static func sweep(_ entries: [Entry], known: Set<String>, now: Date, settleTime: TimeInterval) -> Sweep {
        let names = Set(entries.map(\.name))
        var arrived: [Entry] = []
        var isWaiting = false
        for entry in entries where !known.contains(entry.name) {
            guard !isUnfinished(entry.name, among: names) else { continue }
            // A date in the future (a clock set wrong) counts as settled.
            if let modified = entry.modified,
               case let age = now.timeIntervalSince(modified), age >= 0, age < settleTime {
                isWaiting = true
                continue
            }
            arrived.append(entry)
        }
        arrived.sort { first, second in
            let a = first.added ?? first.modified ?? .distantPast
            let b = second.added ?? second.modified ?? .distantPast
            return a != b ? a > b : first.name < second.name
        }
        let arrivedNames = arrived.map(\.name)
        return Sweep(arrived: arrivedNames,
                     known: known.intersection(names).union(arrivedNames),
                     isWaiting: isWaiting)
    }

    /// The folder's entries, hidden ones left out. Throws when the folder can't be
    /// read, as when macOS hasn't been allowed to let Polka into Downloads. Reading
    /// it the first time can wait on macOS asking, so call it off the main thread.
    static func entries(in folder: URL, fileManager: FileManager = .default) throws -> [Entry] {
        let keys: [URLResourceKey] = [.addedToDirectoryDateKey, .creationDateKey, .contentModificationDateKey]
        let urls = try fileManager.contentsOfDirectory(at: folder,
                                                       includingPropertiesForKeys: keys,
                                                       options: [.skipsHiddenFiles])
        return urls.map { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            return Entry(name: url.lastPathComponent,
                         added: values?.addedToDirectoryDate ?? values?.creationDate,
                         modified: values?.contentModificationDate)
        }
    }

    // MARK: - Downloads saved elsewhere

    /// macOS's download stamp, the `com.apple.quarantine` attribute that browsers,
    /// Mail, Messages and AirDrop put on what they save: "0083;6b1301e0;Chrome;<UUID>",
    /// its flags, when (seconds since 1970, in hex), the app, and an ID for that
    /// download. Copying or moving the file keeps it, ID and all.
    struct Quarantine: Equatable {
        var date: Date?
        var agent: String
        var eventID: String?
    }

    static func parseQuarantine(_ value: String) -> Quarantine? {
        let fields = value.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
        guard fields.count >= 3 else { return nil }
        let date = UInt64(fields[1], radix: 16).map { Date(timeIntervalSince1970: TimeInterval($0)) }
        let eventID = fields.count >= 4 && !fields[3].isEmpty ? fields[3] : nil
        return Quarantine(date: date, agent: fields[2], eventID: eventID)
    }

    static func quarantine(of url: URL) -> Quarantine? {
        let name = "com.apple.quarantine"
        let size = getxattr(url.path, name, nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard getxattr(url.path, name, &bytes, size, 0, 0) == size,
              let value = String(bytes: bytes, encoding: .utf8) else { return nil }
        return parseQuarantine(value)
    }

    /// How long before the watch began a download may have been stamped and still
    /// count: one finishing just as the setting is turned on or Polka starts.
    static let freshness: TimeInterval = 300

    /// Stamped as a download since Polka last looked. A copy of an older download
    /// keeps its old stamp, so it isn't taken for a new one.
    static func isFresh(_ quarantine: Quarantine?, since: Date) -> Bool {
        guard let date = quarantine?.date else { return false }
        return date >= since.addingTimeInterval(-freshness)
    }

    /// Where downloads outside Downloads are taken from: the home folder, but not the
    /// Downloads folder (watched on its own, and an unzipped folder's insides would
    /// all look like downloads), the Library (apps' own downloaded caches), or
    /// anything hidden, the Trash included.
    static func isSearchedPlace(_ path: String, home: String, downloads: String) -> Bool {
        guard path.hasPrefix(home + "/") else { return false }
        if path == downloads || path.hasPrefix(downloads + "/") { return false }
        let inside = path.dropFirst(home.count + 1).split(separator: "/")
        guard let first = inside.first, first != "Library" else { return false }
        return !inside.contains { $0.hasPrefix(".") }
    }

    /// Inside a package, a folder Finder shows as one file: the Photos library, an app,
    /// a Final Cut or Logic library. The apps that own them write their own files
    /// there, some with a fresh download stamp (Photos' iCloud caches), and they're
    /// never downloads of yours. A package saved on its own is reported by its own
    /// path, which this doesn't refuse. Asks the disk, since whether a folder is a
    /// package depends on what macOS knows of its extension, so call it off the main
    /// thread.
    static func isInsidePackage(_ file: URL, home: String) -> Bool {
        var folder = file.deletingLastPathComponent()
        while folder.path.hasPrefix(home + "/") {
            if (try? folder.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true { return true }
            folder = folder.deletingLastPathComponent()
        }
        return false
    }

    /// What to do with a file changed outside Downloads.
    enum Verdict: Equatable {
        case take(Quarantine)
        /// Still being written: look again in a moment.
        case wait
        case skip
    }

    static func verdict(for file: URL,
                        home: String,
                        downloads: String,
                        since: Date,
                        now: Date,
                        settleTime: TimeInterval) -> Verdict {
        guard isSearchedPlace(file.path, home: home, downloads: downloads),
              !isInsidePackage(file, home: home) else { return .skip }
        let name = file.lastPathComponent
        let siblings = Set([name, name + ".part"].filter {
            FileManager.default.fileExists(atPath: file.deletingLastPathComponent().appendingPathComponent($0).path)
        })
        guard !isUnfinished(name, among: siblings),
              let values = try? file.resourceValues(forKeys: [.contentModificationDateKey]) else { return .skip }
        if let modified = values.contentModificationDate,
           case let age = now.timeIntervalSince(modified), age >= 0, age < settleTime {
            return .wait
        }
        guard let quarantine = quarantine(of: file), isFresh(quarantine, since: since) else { return .skip }
        return .take(quarantine)
    }

    // MARK: - What has been seen, on disk

    /// Kept in Polka's folder between launches.
    struct Seen: Equatable {
        /// The names in Downloads. Nil until the folder has been read once.
        var names: Set<String>?
        /// The downloads put on the shelf lately, by their stamp's ID, and when, so a
        /// copy of one (a tile dragged out to the Desktop) isn't taken for a new one.
        var events: [String: Date] = [:]
    }

    private struct SeenFile: Codable {
        var names: [String]?
        var events: [String: Date]?
    }

    /// Nil when there's no file or it can't be read: then the folder's next look is
    /// taken as a fresh start, not as all of it arriving.
    static func loadSeen(from file: URL) -> Seen? {
        guard let data = try? Data(contentsOf: file),
              let seen = try? JSONDecoder().decode(SeenFile.self, from: data) else { return nil }
        return Seen(names: seen.names.map(Set.init), events: seen.events ?? [:])
    }

    static func saveSeen(_ seen: Seen, to file: URL) throws {
        let data = try JSONEncoder().encode(SeenFile(names: seen.names?.sorted(), events: seen.events))
        try data.write(to: file, options: .atomic)
    }
}
