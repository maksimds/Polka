import CoreServices
import Foundation

/// What Polka's Get Info window shows about a file or folder, read from disk and from
/// Spotlight. Reading only: nothing here changes the file.
///
/// Polka draws its own Info window, rather than asking Finder for its, so it can open
/// over the app you're in, full-screen apps included: Finder's opens on the desktop.
struct FileInfo: Sendable, Equatable {
    let url: URL
    /// The name Finder shows, without a hidden extension.
    let name: String
    /// Finder's own words for the kind, such as "PDF document" or "Folder".
    let kind: String
    /// A folder you can go into, whose size has to be added up (`FolderTotal`).
    /// Packages such as apps count as files here, as they do in Finder's Get Info.
    let isFolder: Bool
    let isPackage: Bool
    /// A file's (or package's) bytes and the room it takes on disk. Nil for a folder,
    /// and for a package until measured.
    let bytes: Int64?
    let bytesOnDisk: Int64?
    /// The folder it's in, with the home folder written as "~".
    let whereText: String
    let created: Date?
    let modified: Date?
    let lastOpened: Date?
    /// An app's version, from its Info.plist.
    let version: String?
    let tags: [String]

    /// Reads `url`. Nil if it can't be found.
    static func read(_ url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> FileInfo? {
        let keys: Set<URLResourceKey> = [
            .localizedNameKey, .localizedTypeDescriptionKey, .isDirectoryKey, .isPackageKey,
            .fileSizeKey, .totalFileSizeKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
            .creationDateKey, .contentModificationDateKey, .tagNamesKey,
        ]
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        let isDirectory = values.isDirectory == true
        let isPackage = isDirectory && values.isPackage == true
        let isFolder = isDirectory && !isPackage

        let spotlight = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL)
        func attribute(_ name: CFString) -> Any? {
            spotlight.flatMap { MDItemCopyAttribute($0, name) }
        }
        var bytes: Int64?
        var onDisk: Int64?
        if !isDirectory {
            bytes = Int64(values.totalFileSize ?? values.fileSize ?? 0)
            onDisk = Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }

        return FileInfo(
            url: url,
            name: values.localizedName ?? url.lastPathComponent,
            kind: values.localizedTypeDescription ?? (isFolder ? "Folder" : "Document"),
            isFolder: isFolder,
            isPackage: isPackage,
            bytes: bytes,
            bytesOnDisk: onDisk,
            whereText: whereText(for: url, home: home),
            created: values.creationDate,
            modified: values.contentModificationDate,
            lastOpened: attribute(kMDItemLastUsedDate) as? Date,
            version: isPackage ? Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String : nil,
            tags: values.tagNames ?? []
        )
    }

    /// The folder `url` is in: "~/Desktop/Work", or a full path outside the home folder.
    static func whereText(for url: URL, home: URL) -> String {
        let parent = url.deletingLastPathComponent().standardizedFileURL.path
        let homePath = home.standardizedFileURL.path
        if parent == homePath { return "~" }
        if parent.hasPrefix(homePath + "/") {
            return "~" + parent.dropFirst(homePath.count)
        }
        return parent
    }

    // MARK: - Words

    /// Finder's way: "12,345 bytes (16 KB on disk)", "Zero bytes", and for a folder
    /// "… for 23 items".
    static func sizeText(bytes: Int64, onDisk: Int64, items: Int? = nil) -> String {
        var text: String
        if bytes == 0 && onDisk == 0 {
            text = "Zero bytes"
        } else {
            let count = bytes.formatted(.number)
            let unit = bytes == 1 ? "byte" : "bytes"
            let room = ByteCountFormatter.string(fromByteCount: onDisk, countStyle: .file)
            text = "\(count) \(unit) (\(room) on disk)"
        }
        if let items {
            text += " for \(items.formatted(.number)) \(items == 1 ? "item" : "items")"
        }
        return text
    }

    /// The short size beside the name: "16 KB".
    static func shortSize(_ bytes: Int64) -> String {
        bytes == 0 ? "Zero KB" : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// Everything inside a folder or package, added up for its size line.
struct FolderTotal: Sendable, Equatable {
    var bytes: Int64 = 0
    var bytesOnDisk: Int64 = 0
    /// Files and folders inside, at every depth, as Finder counts them.
    var items = 0

    /// Walks `folder` (hidden files included, links not followed), stopping early if
    /// `isCancelled` says so. Slow for a big folder, so run it off the main thread.
    static func measure(_ folder: URL, isCancelled: () -> Bool = { false }) -> FolderTotal {
        var total = FolderTotal()
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .totalFileSizeKey, .fileSizeKey,
                                      .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard let enumerator = FileManager.default.enumerator(at: folder,
                                                              includingPropertiesForKeys: keys,
                                                              options: [],
                                                              errorHandler: { _, _ in true }) else { return total }
        for case let url as URL in enumerator {
            if isCancelled() { break }
            guard url.lastPathComponent != ".DS_Store" else { continue }
            total.items += 1
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true && values?.isSymbolicLink != true { continue }
            total.bytes += Int64(values?.totalFileSize ?? values?.fileSize ?? 0)
            total.bytesOnDisk += Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
        }
        return total
    }
}
