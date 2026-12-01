import AppKit
import Combine

/// Clean's Explorer (FR-29, CL-8 to CL-10): your home folder, biggest first, folder
/// by folder. Sizes are measured in the background, a few folders at a time, the
/// open folder's first, and kept for the session, so going back or further in is
/// instant. Owned by the app delegate, so what's measured outlives the panel closing.
///
/// What it removes goes to the Trash, after a question in the panel. Clean's
/// protected locations (`CleanProtection`), such as your passwords, mail and Library
/// itself, can't be.
@MainActor
final class Explorer: ObservableObject {
    /// A row: something in the open folder, with its room once known.
    struct Row: Identifiable, Equatable {
        let entry: DiskUsageEntry
        /// Nil while it's being measured.
        let bytes: Int64?
        /// Part of it couldn't be measured without Full Disk Access, so this is the
        /// least it takes.
        let isPartial: Bool

        var id: String { entry.id }
    }

    enum Question: Equatable {
        case moveToTrash(URL, bytes: Int64?)
    }

    /// The folders opened, from your home folder to the one shown.
    @Published private(set) var trail: [URL]
    @Published private(set) var entries: [DiskUsageEntry] = []
    /// The open folder couldn't be read.
    @Published private(set) var cantRead = false
    @Published private(set) var sizes: [String: Int64] = [:]
    @Published private(set) var partial: Set<String> = []
    @Published private(set) var question: Question?
    @Published private(set) var isWorking = false
    /// What the last action did, shown in the path bar until you go elsewhere.
    @Published private(set) var outcome: String?

    let home: URL
    private let hasFullDiskAccess: () -> Bool
    private let moveToTrash: @Sendable (URL) throws -> Void
    private let isUbiquitous: (URL) -> Bool
    /// Folders waiting to be measured, the next first.
    private var waiting: [URL] = []
    private var running: Set<String> = []
    /// How many folders are measured at once.
    static let parallelMeasures = 3

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
         hasFullDiskAccess: @escaping () -> Bool = Explorer.liveHasFullDiskAccess,
         moveToTrash: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) },
         isUbiquitous: @escaping (URL) -> Bool = CleanProtection.liveIsUbiquitous) {
        self.home = home
        self.hasFullDiskAccess = hasFullDiskAccess
        self.moveToTrash = moveToTrash
        self.isUbiquitous = isUbiquitous
        trail = [home]
    }

    var folder: URL { trail.last ?? home }

    var holdsPanelOpen: Bool {
        question != nil || isWorking
    }

    // MARK: - Going places

    /// Explorer opened: shows your home folder the first time, and reads the open
    /// folder again after that, since things may have come and gone.
    func appear() {
        load()
    }

    func open(_ url: URL) {
        guard !isWorking else { return }
        question = nil
        trail.append(url)
        outcome = nil
        load()
    }

    /// The path bar: back to the folder at `index` in the trail.
    func goTo(_ index: Int) {
        guard !isWorking, trail.indices.contains(index), index < trail.count - 1 else { return }
        question = nil
        trail.removeLast(trail.count - index - 1)
        outcome = nil
        load()
    }

    /// Measures the open folder again from scratch.
    func measureAgain() {
        guard !isWorking else { return }
        let prefix = folder.path
        sizes = sizes.filter { !Self.isInside($0.key, prefix) }
        partial = partial.filter { !Self.isInside($0, prefix) }
        outcome = nil
        load()
    }

    private func load() {
        let folder = self.folder
        do {
            entries = try DiskUsage.listing(of: folder)
            cantRead = false
        } catch {
            entries = []
            cantRead = true
            Log.clean.error("Explorer couldn't read a folder: \(error.logCode, privacy: .public)")
        }
        // What's in this folder goes first, ahead of anything still waiting.
        let wanted = entries.filter { $0.needsMeasuring && sizes[$0.id] == nil && !isCovered($0.id) }.map(\.url)
        waiting.removeAll { url in wanted.contains(url) }
        waiting.insert(contentsOf: wanted, at: 0)
        startMeasuring()
    }

    /// Already being measured, as itself or inside a folder being measured.
    private func isCovered(_ path: String) -> Bool {
        running.contains { Self.isInside(path, $0) }
            || waiting.contains { Self.isInside(path, $0.path) }
    }

    static func isInside(_ path: String, _ folder: String) -> Bool {
        path == folder || path.hasPrefix(folder + "/")
    }

    private func startMeasuring() {
        let skip = skipRule()
        while running.count < Self.parallelMeasures, !waiting.isEmpty {
            let url = waiting.removeFirst()
            running.insert(url.path)
            Task { [weak self] in
                let measured = await Task.detached(priority: .userInitiated) {
                    DiskUsage.measure(url, skipping: skip)
                }.value
                self?.finished(url, measured)
            }
        }
    }

    private func finished(_ url: URL, _ measured: DiskUsageMeasure) {
        running.remove(url.path)
        sizes.merge(measured.sizes) { _, new in new }
        partial.formUnion(measured.partial)
        startMeasuring()
    }

    /// Without Full Disk Access, other apps' data in Containers and Group Containers
    /// is left out: reading it makes macOS ask about every app, or refuse.
    private func skipRule() -> @Sendable (URL) -> Bool {
        guard !hasFullDiskAccess() else { return { _ in false } }
        // By the folders' names rather than whole paths, which macOS may write with
        // or without links resolved: an app's folder in your Library's Containers.
        let homeName = home.lastPathComponent
        return { url in
            let holder = url.deletingLastPathComponent()
            let library = holder.deletingLastPathComponent()
            return ["Containers", "Group Containers"].contains(holder.lastPathComponent)
                && library.lastPathComponent == "Library"
                && library.deletingLastPathComponent().lastPathComponent == homeName
        }
    }

    // MARK: - Rows

    /// The open folder's contents, biggest first; still being measured last, by name.
    var rows: [Row] {
        entries.map { entry in
            Row(entry: entry,
                bytes: entry.needsMeasuring ? sizes[entry.id] : entry.fileBytes,
                isPartial: partial.contains(entry.id))
        }
        .sorted { a, b in
            switch (a.bytes, b.bytes) {
            case let (x?, y?) where x != y: return x > y
            case (nil, _?): return false
            case (_?, nil): return true
            default: return a.entry.name.localizedStandardCompare(b.entry.name) == .orderedAscending
            }
        }
    }

    /// The open folder's room, once everything in it is measured.
    var folderBytes: Int64? {
        let all = rows
        guard !all.contains(where: { $0.bytes == nil }) else { return nil }
        return all.reduce(0) { $0 + ($1.bytes ?? 0) }
    }

    var isMeasuring: Bool {
        entries.contains { $0.needsMeasuring && sizes[$0.id] == nil }
    }

    /// Something shown is partial: Full Disk Access would let Polka measure it all.
    var needsFullDiskAccess: Bool {
        partial.contains(folder.path) || rows.contains(where: \.isPartial)
    }

    /// The path bar's names: "Home", then each folder's.
    var titles: [String] {
        ["Home"] + trail.dropFirst().map(\.lastPathComponent)
    }

    // MARK: - Moving to the Trash

    /// Whether Clean's protected locations (`CleanProtection`) let `url` go, why
    /// not, or which cloud it's synced to. Only what's in your home folder can go.
    func protection(_ url: URL) -> CleanProtection.Verdict {
        // Paths as written, not standardized: Explorer's are all built from `home`,
        // and standardizing rewrites some only when they exist (/private/var to /var).
        let path = url.path
        guard Self.isInside(path, home.path), !path.contains("/../") else {
            return .protected(reason: "Outside your home folder")
        }
        return CleanProtection.verdict(for: url, home: home, isUbiquitous: isUbiquitous)
    }

    func canMoveToTrash(_ url: URL) -> Bool {
        !protection(url).isProtected
    }

    func askToMoveToTrash(_ url: URL) {
        guard !isWorking, canMoveToTrash(url) else { return }
        let bytes = rows.first { $0.entry.id == url.path }?.bytes
        question = .moveToTrash(url, bytes: bytes)
    }

    /// Says how something done from a row went, such as Add to Shelf, in the path bar.
    func report(_ text: String) {
        outcome = text
    }

    func cancelQuestion() {
        question = nil
    }

    func confirm() {
        guard case .moveToTrash(let url, let bytes) = question else { return }
        question = nil
        isWorking = true
        let move = moveToTrash
        Task { [weak self] in
            let failure = await Task.detached(priority: .userInitiated) { () -> Error? in
                do {
                    try move(url)
                    return nil
                } catch {
                    return error
                }
            }.value
            guard let self else { return }
            self.isWorking = false
            if let failure {
                Log.clean.error("Explorer couldn't move an item to the Trash: \(failure.logCode, privacy: .public)")
                self.outcome = "Couldn't move \(url.lastPathComponent) to the Trash"
                return
            }
            self.removed(url, bytes: bytes ?? 0)
            self.outcome = "Moved \(url.lastPathComponent) to the Trash"
        }
    }

    /// Something left: out of the list, and its room out of every folder holding it.
    private func removed(_ url: URL, bytes: Int64) {
        let path = url.path
        entries.removeAll { $0.id == path }
        sizes = sizes.filter { !Self.isInside($0.key, path) }
        partial = partial.filter { !Self.isInside($0, path) }
        for holder in trail where sizes[holder.path] != nil {
            sizes[holder.path, default: 0] -= bytes
        }
    }

    // MARK: - System Settings

    func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Full Disk Access shows as being allowed to read macOS's own record of what
    /// each app may do, which no app can read without it.
    nonisolated static func liveHasFullDiskAccess() -> Bool {
        let record = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db")
        guard let handle = try? FileHandle(forReadingFrom: record) else { return false }
        try? handle.close()
        return true
    }
}
