import CryptoKit
import Foundation

/// What a folder on disk holds, as the panel shows it when the folder is opened there:
/// each file and folder in it as a tile, hidden files left out, as Finder lists them.
///
/// The tiles are temporary items, never stored on the shelf. Each one's id comes from
/// its path (`id(forPath:)`), so a tile keeps its id, and stays selected, when the
/// folder is read again after a change.
///
/// Polka builds every tile and its thumbnail up front, so a large folder shows its
/// first `maxItems`, A to Z, and says how many there are in all.
struct DiskFolderListing: Equatable {
    /// The most tiles a folder shows.
    static let maxItems = 300

    /// The folder that was read.
    let folder: URL
    /// Its files and folders, A to Z by name, at most `maxItems`.
    let items: [ShelfItem]
    /// How many it holds in all, hidden files aside.
    let totalCount: Int

    /// True when there's more in the folder than it shows.
    var isCut: Bool {
        totalCount > items.count
    }

    /// "Showing 300 of 2,340 items", while there's more than it shows.
    var cutNote: String? {
        guard isCut else { return nil }
        let total = totalCount.formatted(.number)
        return "Showing \(items.count.formatted(.number)) of \(total) items"
    }

    /// Reads the folder. Waits on the disk, and in Desktop, Documents or Downloads on
    /// macOS asking for access the first time, so it isn't for the main thread.
    static func read(_ folder: URL, limit: Int = maxItems) throws -> DiskFolderListing {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .addedToDirectoryDateKey, .creationDateKey]
        let urls = try FileManager.default.contentsOfDirectory(at: folder,
                                                               includingPropertiesForKeys: keys,
                                                               options: [.skipsHiddenFiles])
        let sorted = urls.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
        let items = sorted.prefix(limit).enumerated().map { index, url -> ShelfItem in
            let values = try? url.resourceValues(forKeys: Set(keys))
            // An app or other package is technically a folder, but it reads as one file.
            let isFolder = values?.isDirectory == true && values?.isPackage != true
            return item(at: url,
                        isFolder: isFolder,
                        addedAt: values?.addedToDirectoryDate ?? values?.creationDate ?? .distantPast,
                        index: index)
        }
        return DiskFolderListing(folder: folder, items: items, totalCount: urls.count)
    }

    /// The tile for one file or folder: pointing at it, as a dropped one would, but
    /// with no bookmark, since it's never stored. "Date Added" is when it came into
    /// the folder, as Finder's Date Added column has it.
    static func item(at url: URL, isFolder: Bool, addedAt: Date, index: Int) -> ShelfItem {
        let path = url.standardizedFileURL.path
        return ShelfItem(id: id(forPath: path),
                         kind: isFolder ? .folder : .file,
                         title: url.lastPathComponent,
                         source: .file(path: path, bookmark: nil),
                         storageMode: .reference,
                         createdAt: addedAt,
                         sortOrder: index)
    }

    /// The same id for the same path every time, from its SHA-256, so it never meets
    /// the random ids of the shelf's own items.
    static func id(forPath path: String) -> UUID {
        let digest = Array(SHA256.hash(data: Data("polka-disk-folder:\(path)".utf8)))
        return UUID(uuid: (digest[0], digest[1], digest[2], digest[3], digest[4], digest[5], digest[6], digest[7],
                           digest[8], digest[9], digest[10], digest[11], digest[12], digest[13], digest[14], digest[15]))
    }

    static func id(for url: URL) -> UUID {
        id(forPath: url.standardizedFileURL.path)
    }
}
