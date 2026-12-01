import AppKit
import Combine

/// Clean's Tidy Up (FR-29, CL-5 to CL-7, CL-10): looks through your Library for junk,
/// keeps which kinds you've checked, asks before acting, moves what's checked to the
/// Trash, and empties the Trash through Finder.
///
/// Nothing is deleted here: checked things go to the Trash (`FileManager.trashItem`),
/// where they can be put back, and only Empty Trash, after its own question, deletes
/// for good, by asking Finder to. Owned by the app delegate, so the last scan is kept
/// while the panel closes and opens, and Clean shows it again at once.
@MainActor
final class TidyUp: ObservableObject {
    enum Phase: Equatable {
        /// Never scanned yet.
        case idle
        case scanning
        case done
    }

    /// What the panel is asking, over the list, before anything is moved or deleted.
    enum Question: Equatable {
        case moveToTrash(bytes: Int64)
        /// Nil when the Trash can't be read without Full Disk Access.
        case emptyTrash(bytes: Int64?)
    }

    enum EmptyTrashResult: Equatable, Sendable {
        case emptied
        /// Polka hasn't been allowed to control Finder (System Settings › Privacy &
        /// Security › Automation).
        case notAllowed
        case failed
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var findings: [TidyUpFinding] = []
    @Published private(set) var checked = Set(TidyUpCategory.allCases.filter(\.isCheckedAtFirst))
    @Published private(set) var question: Question?
    /// Moving to the Trash or emptying it.
    @Published private(set) var isWorking = false
    /// What the last action did, in a line under the list.
    @Published private(set) var outcome: String?

    /// A scan younger than this is shown as it is when Tidy Up opens again; an older
    /// one is done again.
    static let freshFor: TimeInterval = 5 * 60

    private let home: URL
    private let runningApps: @MainActor () -> Set<TidyUpRunningApp>
    private let moveToTrash: @Sendable (URL) throws -> Void
    private let emptyTrashAction: @Sendable () async -> EmptyTrashResult
    private let now: () -> Date
    private var scannedAt: Date?
    private var scanTask: Task<Void, Never>?

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
         runningApps: @escaping @MainActor () -> Set<TidyUpRunningApp> = TidyUp.liveRunningApps,
         moveToTrash: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) },
         emptyTrash: @escaping @Sendable () async -> EmptyTrashResult = TidyUp.emptyTrashWithFinder,
         now: @escaping () -> Date = Date.init) {
        self.home = home
        self.runningApps = runningApps
        self.moveToTrash = moveToTrash
        self.emptyTrashAction = emptyTrash
        self.now = now
    }

    /// While the panel asks something or is working, it stays open wherever the
    /// pointer goes, as it does under a menu, so the question isn't lost.
    var holdsPanelOpen: Bool {
        question != nil || isWorking
    }

    // MARK: - Scanning

    /// Tidy Up opened: scans unless a recent scan is still showing.
    func scanIfStale() {
        guard phase != .scanning, !isWorking else { return }
        if let scannedAt, now().timeIntervalSince(scannedAt) < Self.freshFor { return }
        scan()
    }

    func scan() {
        scanTask?.cancel()
        phase = .scanning
        let scan = TidyUpScan(home: home, runningApps: runningApps())
        scanTask = Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) {
                scan.findings(isCancelled: { Task.isCancelled })
            }.value
            guard let self, !Task.isCancelled else { return }
            self.findings = found
            self.phase = .done
            self.scannedAt = self.now()
            let total = found.reduce(Int64(0)) { $0 + $1.bytes }
            Log.clean.info("Tidy Up found \(found.filter { !$0.isEmpty }.count, privacy: .public) kinds, \(total, privacy: .public) bytes")
        }
    }

    /// The rows the list shows: kinds that take room, or that couldn't be read, in the
    /// list's order. Not the Trash, which has Empty Trash under the list.
    var rows: [TidyUpFinding] {
        findings.filter { $0.category != .trash && ($0.bytes > 0 || $0.needsFullDiskAccess || $0.isInUse) }
    }

    /// Empty Trash can be chosen: there's something in the Trash, or Polka can't see.
    var canEmptyTrash: Bool {
        guard !isWorking, phase == .done, let trash else { return false }
        return !trash.isEmpty || trash.needsFullDiskAccess
    }

    /// Some kind couldn't be read without Full Disk Access.
    var needsFullDiskAccess: Bool {
        findings.contains(where: \.needsFullDiskAccess)
    }

    var trash: TidyUpFinding? {
        findings.first { $0.category == .trash }
    }

    /// Whether a row's checkbox can be used: not the Trash, not something left alone
    /// for now, and not a kind that frees no room (a folder of empty files, which
    /// read "Zero KB").
    func canCheck(_ finding: TidyUpFinding) -> Bool {
        finding.category != .trash && !finding.isInUse && !finding.isEmpty && finding.bytes > 0
    }

    func isChecked(_ finding: TidyUpFinding) -> Bool {
        canCheck(finding) && checked.contains(finding.category)
    }

    func toggle(_ category: TidyUpCategory) {
        guard !isWorking, question == nil else { return }
        if checked.contains(category) {
            checked.remove(category)
        } else {
            checked.insert(category)
        }
    }

    /// What's checked, ready to move.
    private var checkedFindings: [TidyUpFinding] {
        findings.filter(isChecked)
    }

    var checkedBytes: Int64 {
        checkedFindings.reduce(0) { $0 + $1.bytes }
    }

    // MARK: - Questions

    func askToMoveToTrash() {
        guard phase == .done, !isWorking, checkedBytes > 0 else { return }
        question = .moveToTrash(bytes: checkedBytes)
    }

    func askToEmptyTrash() {
        guard canEmptyTrash, let trash else { return }
        question = .emptyTrash(bytes: trash.needsFullDiskAccess ? nil : trash.bytes)
    }

    func cancelQuestion() {
        question = nil
    }

    /// The question's own button: does what it asked.
    func confirm() {
        guard let question else { return }
        self.question = nil
        switch question {
        case .moveToTrash: moveCheckedToTrash()
        case .emptyTrash: emptyTrash()
        }
    }

    // MARK: - Acting

    private func moveCheckedToTrash() {
        // Looked at again now, since an app may have opened since the scan: anything
        // that belongs to it now is left alone.
        let fresh = TidyUpScan(home: home, runningApps: runningApps())
        let home = self.home
        let items = checkedFindings.flatMap { finding in
            finding.items.filter { fresh.isItem($0.lastPathComponent, of: finding.category) }
        }
        // Clean's protected locations, whatever a kind's folders hold.
        .filter { !CleanProtection.verdict(for: $0, home: home, isUbiquitous: { _ in false }).isProtected }
        guard !items.isEmpty else { return }
        isWorking = true
        outcome = nil
        let move = moveToTrash
        Task { [weak self] in
            let (moved, failed) = await Task.detached(priority: .userInitiated) { () -> (Int64, Int) in
                var moved: Int64 = 0
                var failed = 0
                for item in items {
                    let size = TidyUpScan.allocatedSize(of: item)
                    do {
                        try move(item)
                        moved += size
                    } catch {
                        failed += 1
                        Log.clean.error("Couldn't move an item to the Trash: \(error.logCode, privacy: .public)")
                    }
                }
                return (moved, failed)
            }.value
            guard let self else { return }
            Log.clean.info("Tidy Up moved \(moved, privacy: .public) bytes to the Trash, \(failed, privacy: .public) failed")
            self.isWorking = false
            self.outcome = Self.movedLine(bytes: moved, failed: failed)
            self.scan()
        }
    }

    private func emptyTrash() {
        isWorking = true
        outcome = nil
        let empty = emptyTrashAction
        Task { [weak self] in
            let result = await empty()
            guard let self else { return }
            Log.clean.info("Empty Trash: \(String(describing: result), privacy: .public)")
            self.isWorking = false
            switch result {
            case .emptied: self.outcome = "The Trash is empty"
            case .notAllowed: self.outcome = "Allow Polka to control Finder in System Settings to empty the Trash"
            case .failed: self.outcome = "The Trash couldn't be emptied"
            }
            self.scan()
        }
    }

    /// "Moved 3.1 GB to the Trash", with how many things stayed, if any.
    nonisolated static func movedLine(bytes: Int64, failed: Int) -> String {
        let moved = bytes > 0 ? "Moved \(size(bytes)) to the Trash" : nil
        let stayed = failed == 0 ? nil : (failed == 1 ? "1 item couldn't be moved" : "\(failed) items couldn't be moved")
        return [moved, stayed].compactMap { $0 }.joined(separator: ". ")
    }

    /// "3.1 GB", as Finder writes sizes.
    nonisolated static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    // MARK: - System Settings

    /// Opens Privacy & Security › Full Disk Access, and scans afresh the next time
    /// Tidy Up opens, since what Polka can read may change.
    func openFullDiskAccessSettings() {
        scannedAt = nil
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Live

    static func liveRunningApps() -> Set<TidyUpRunningApp> {
        Set(NSWorkspace.shared.runningApplications.map {
            TidyUpRunningApp(bundleID: $0.bundleIdentifier, name: $0.localizedName)
        })
    }

    /// Asks Finder to empty the Trash, as its own Empty Trash does: every disk's
    /// Trash, locked items handled the way Finder handles them. The first time, macOS
    /// asks whether Polka may control Finder. Run through `osascript` off the main
    /// thread, so the panel keeps drawing while macOS asks and Finder works.
    nonisolated static func emptyTrashWithFinder() async -> EmptyTrashResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", "with timeout of 3600 seconds",
                                     "-e", "tell application \"Finder\" to empty trash",
                                     "-e", "end timeout"]
                let errors = Pipe()
                process.standardError = errors
                process.standardOutput = FileHandle.nullDevice
                do {
                    try process.run()
                } catch {
                    Log.clean.error("Couldn't run osascript: \(error.logCode, privacy: .public)")
                    continuation.resume(returning: .failed)
                    return
                }
                let message = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                process.waitUntilExit()
                if process.terminationStatus == 0 {
                    continuation.resume(returning: .emptied)
                } else if message.contains("-1743") {
                    continuation.resume(returning: .notAllowed)
                } else {
                    Log.clean.error("Finder didn't empty the Trash, status \(process.terminationStatus, privacy: .public)")
                    continuation.resume(returning: .failed)
                }
            }
        }
    }
}
