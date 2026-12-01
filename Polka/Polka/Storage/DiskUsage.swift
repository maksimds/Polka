import Foundation

// Clean's Explorer (FR-29, CL-8): what takes up room, folder by folder. Reading only:
// a folder's contents, and the room every folder in a tree takes, measured in one
// pass so going into any of them afterwards needs no more reading.

/// One thing in a folder Explorer shows.
struct DiskUsageEntry: Identifiable, Sendable, Equatable {
    let url: URL
    /// A folder Explorer can go into: not a package such as an app, nor a link.
    let isFolder: Bool
    /// A folder or a package, whose room is everything inside it, measured apart.
    let needsMeasuring: Bool
    /// A file's room on disk, read with the listing. Zero for what needs measuring.
    let fileBytes: Int64

    var id: String { url.path }
    var name: String { url.lastPathComponent }
}

/// The room each folder in a tree takes.
struct DiskUsageMeasure: Sendable {
    /// By path, the measured folder and every folder inside it.
    var sizes: [String: Int64] = [:]
    /// Folders left out (see `DiskUsage.measure`), and every folder holding one,
    /// whose size is so only the least it could be.
    var partial: Set<String> = []
}

enum DiskUsage {
    /// What's directly in `folder`, hidden files included, since they take room too.
    static func listing(of folder: URL) throws -> [DiskUsageEntry] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey,
                                      .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [])
        return urls.compactMap { url in
            guard url.lastPathComponent != ".DS_Store" else { return nil }
            let values = try? url.resourceValues(forKeys: Set(keys))
            let isLink = values?.isSymbolicLink == true
            let isDirectory = values?.isDirectory == true && !isLink
            let isPackage = isDirectory && values?.isPackage == true
            let bytes = isDirectory ? 0 : Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
            return DiskUsageEntry(url: url, isFolder: isDirectory && !isPackage, needsMeasuring: isDirectory, fileBytes: bytes)
        }
    }

    /// The room `folder` and every folder inside it take, in one pass. A folder
    /// `skipping` picks isn't gone into: macOS would ask about it, or refuse. It and
    /// everything holding it are noted as partial.
    static func measure(_ folder: URL,
                        skipping: (URL) -> Bool = { _ in false },
                        isCancelled: () -> Bool = { false }) -> DiskUsageMeasure {
        var result = DiskUsageMeasure()
        let root = folder.path
        result.sizes[root] = 0
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard let enumerator = FileManager.default.enumerator(at: folder,
                                                              includingPropertiesForKeys: keys,
                                                              options: [],
                                                              errorHandler: { _, _ in true }) else { return result }
        // The folders from the root down to where the enumerator is, by path. Kept
        // from the names it goes through rather than the paths it gives, so the keys
        // always start with `root` as given.
        var trail: [String] = []
        for case let url as URL in enumerator {
            if isCancelled() { break }
            let level = enumerator.level
            if trail.count >= level { trail.removeLast(trail.count - level + 1) }
            let values = try? url.resourceValues(forKeys: Set(keys))
            let isDirectory = values?.isDirectory == true && values?.isSymbolicLink != true
            let path = (trail.last ?? root) + "/" + url.lastPathComponent
            if isDirectory {
                result.sizes[path] = 0
                trail.append(path)
                if skipping(url) {
                    enumerator.skipDescendants()
                    result.partial.insert(root)
                    result.partial.formUnion(trail)
                }
                continue
            }
            let bytes = Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
            result.sizes[root, default: 0] += bytes
            for holder in trail {
                result.sizes[holder, default: 0] += bytes
            }
        }
        return result
    }
}
