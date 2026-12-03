import Foundation

/// Explorer's search (FR-29): the name of everything in your home folder, gathered in
/// one walk in the background, so each search is a look through names in memory.
///
/// Searches can run while the walk goes on, and find what it has reached so far. A
/// package, such as an app, is one item, its room everything inside it, whose own
/// files aren't listed, as Finder's search leaves them out. A folder's room is known
/// once the walk has left it. Folders the skipping rule picks aren't gone into, and
/// they and everything holding them are partial, as when Explorer measures.
///
/// Safe to use from any thread: the walk adds what it finds under a lock, a batch at
/// a time, and searches read under it.
final class DiskSearchIndex: @unchecked Sendable {
    /// Something whose name matches.
    struct Match: Sendable, Equatable {
        let url: URL
        /// A folder Explorer can go into: not a package, nor a link.
        let isFolder: Bool
        /// A file's room, or a folder's or package's once the walk has left it.
        let bytes: Int64?
        /// Something inside was left out (see the skipping rule), so it takes at least this.
        let isPartial: Bool

        var path: String { url.path }
    }

    /// What a search found: the biggest matches, and how many there are in all.
    struct Found: Sendable, Equatable {
        var matches: [Match] = []
        var total = 0
    }

    private struct Flags: OptionSet {
        let rawValue: UInt8
        static let folder = Flags(rawValue: 1)
        static let package = Flags(rawValue: 2)
        /// A folder or package the walk has left, so its room is all counted.
        static let done = Flags(rawValue: 4)
        /// Moved to the Trash since: left out of searches.
        static let gone = Flags(rawValue: 8)
        static let partial = Flags(rawValue: 16)
    }

    let root: URL
    private let lock = NSLock()
    // One entry per item, the root first, in the order the walk found them, so every
    // folder comes before what's in it.
    private var names: [String] = []
    /// The names without case or accents, as searches compare them.
    private var folded: [String] = []
    private var parents: [Int32] = []
    private var flags: [Flags] = []
    private var bytes: [Int64] = []
    private var complete = false
    private var cancelled = false

    init(root: URL) {
        self.root = root
        names = [root.lastPathComponent]
        folded = [Self.fold(root.lastPathComponent)]
        parents = [-1]
        flags = [.folder]
        bytes = [0]
    }

    /// True once the walk has been everywhere.
    var isComplete: Bool { lock.withLock { complete } }

    /// How many things the walk has found so far.
    var count: Int { lock.withLock { names.count - 1 } }

    /// Stops the walk at its next step.
    func cancel() {
        lock.withLock { cancelled = true }
    }

    // MARK: - The walk

    /// Goes through everything under `root`, adding it a batch at a time. Hidden files
    /// count, as they take room too; `.DS_Store` doesn't. Folder links aren't followed.
    func build(skipping: (URL) -> Bool = { _ in false }) {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey,
                                      .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                              options: [], errorHandler: { _, _ in true }) else {
            finish()
            return
        }
        // Gathered here and added under the lock every few thousand.
        var batch: [(name: String, parent: Int32, flags: Flags, bytes: Int64)] = []
        // The folders from the root down to where the walk is, as item numbers.
        var trail: [Int32] = [0]
        // Inside a package, its number and the walk's level there: what's inside only
        // adds to its room.
        var package: (index: Int32, level: Int)?
        var nextIndex = Int32(1)
        // Room found since the last batch, by item, added to each holder when it goes in.
        var pendingBytes: [Int32: Int64] = [:]

        func flush() {
            lock.withLock {
                for item in batch {
                    names.append(item.name)
                    folded.append(Self.fold(item.name))
                    parents.append(item.parent)
                    flags.append(item.flags)
                    bytes.append(item.bytes)
                }
                for (index, added) in pendingBytes {
                    bytes[Int(index)] += added
                }
            }
            batch.removeAll(keepingCapacity: true)
            pendingBytes.removeAll(keepingCapacity: true)
        }

        /// Marks folders the walk has left, down to `level`.
        func leave(to level: Int) {
            while trail.count > level {
                let left = trail.removeLast()
                markDone(left, batch: &batch, firstBatchIndex: nextIndex - Int32(batch.count))
            }
        }

        for case let url as URL in enumerator {
            if lock.withLock({ cancelled }) { break }
            let level = enumerator.level
            if let open = package, level <= open.level {
                markDone(open.index, batch: &batch, firstBatchIndex: nextIndex - Int32(batch.count))
                package = nil
            }
            let values = try? url.resourceValues(forKeys: Set(keys))
            let isDirectory = values?.isDirectory == true && values?.isSymbolicLink != true
            let fileBytes = isDirectory ? 0 : Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)

            if let open = package {
                // Inside a package: its room grows, and so does every folder holding it.
                if fileBytes > 0 {
                    pendingBytes[open.index, default: 0] += fileBytes
                    for holder in trail { pendingBytes[holder, default: 0] += fileBytes }
                }
                continue
            }
            leave(to: level)
            let name = url.lastPathComponent
            guard name != ".DS_Store" else { continue }
            let parent = trail.last ?? 0
            let index = nextIndex
            nextIndex += 1
            if isDirectory {
                let isPackage = values?.isPackage == true
                var itemFlags: Flags = isPackage ? .package : .folder
                if skipping(url) {
                    enumerator.skipDescendants()
                    itemFlags.insert([.partial, .done])
                    batch.append((name, parent, itemFlags, 0))
                    for holder in trail { markPartial(holder, batch: &batch, firstBatchIndex: nextIndex - Int32(batch.count)) }
                    continue
                }
                batch.append((name, parent, itemFlags, 0))
                if isPackage {
                    package = (index, level)
                } else {
                    trail.append(index)
                }
            } else {
                batch.append((name, parent, [], fileBytes))
                for holder in trail { pendingBytes[holder, default: 0] += fileBytes }
            }
            if batch.count >= 2000 { flush() }
        }
        if let open = package {
            markDone(open.index, batch: &batch, firstBatchIndex: nextIndex - Int32(batch.count))
        }
        leave(to: 0)
        flush()
        finish()
    }

    private func finish() {
        lock.withLock {
            flags[0].insert(.done)
            complete = true
        }
    }

    /// Sets a flag on an item, in the batch still being gathered or already added.
    private func insert(_ flag: Flags, on index: Int32,
                        batch: inout [(name: String, parent: Int32, flags: Flags, bytes: Int64)],
                        firstBatchIndex: Int32) {
        if index >= firstBatchIndex {
            batch[Int(index - firstBatchIndex)].flags.insert(flag)
        } else {
            lock.withLock { _ = flags[Int(index)].insert(flag) }
        }
    }

    private func markDone(_ index: Int32, batch: inout [(name: String, parent: Int32, flags: Flags, bytes: Int64)],
                          firstBatchIndex: Int32) {
        insert(.done, on: index, batch: &batch, firstBatchIndex: firstBatchIndex)
    }

    private func markPartial(_ index: Int32, batch: inout [(name: String, parent: Int32, flags: Flags, bytes: Int64)],
                             firstBatchIndex: Int32) {
        insert(.partial, on: index, batch: &batch, firstBatchIndex: firstBatchIndex)
    }

    // MARK: - Searching

    /// Everything whose name holds `query`, case and accents aside, biggest first
    /// (what isn't measured yet last, by name), at most `limit`, with how many match in
    /// all. The root itself isn't searched.
    func search(_ query: String, limit: Int = 200) -> Found {
        let wanted = Self.fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !wanted.isEmpty else { return Found() }
        return lock.withLock {
            var hits: [Int] = []
            for index in 1..<names.count where folded[index].contains(wanted) && !isGone(index) {
                hits.append(index)
            }
            let measured = { (index: Int) -> Int64? in
                self.flags[index].isDisjoint(with: [.folder, .package]) || self.flags[index].contains(.done)
                    ? self.bytes[index] : nil
            }
            let sorted = hits.sorted { a, b in
                switch (measured(a), measured(b)) {
                case let (x?, y?) where x != y: return x > y
                case (nil, _?): return false
                case (_?, nil): return true
                default: return names[a].localizedStandardCompare(names[b]) == .orderedAscending
                }
            }
            let matches = sorted.prefix(limit).map { index in
                Match(url: URL(fileURLWithPath: path(of: index)),
                      isFolder: flags[index].contains(.folder),
                      bytes: measured(index),
                      isPartial: flags[index].contains(.partial))
            }
            return Found(matches: matches, total: hits.count)
        }
    }

    /// Something moved to the Trash: it and everything in it are left out of searches
    /// from now on, and its room comes off every folder holding it.
    func remove(path: String) {
        lock.withLock {
            guard let index = (1..<names.count).first(where: { self.path(of: $0) == path }) else { return }
            flags[index].insert(.gone)
            let room = bytes[index]
            var holder = Int(parents[index])
            while holder >= 0 {
                bytes[holder] -= room
                holder = Int(parents[holder])
            }
        }
    }

    /// Whether the item or a folder holding it is gone. Called under the lock.
    private func isGone(_ index: Int) -> Bool {
        var current = index
        while current > 0 {
            if flags[current].contains(.gone) { return true }
            current = Int(parents[current])
        }
        return false
    }

    /// The item's path, from the root as given. Called under the lock.
    private func path(of index: Int) -> String {
        var parts: [String] = []
        var current = index
        while current > 0 {
            parts.append(names[current])
            current = Int(parents[current])
        }
        return ([root.path] + parts.reversed()).joined(separator: "/")
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}
