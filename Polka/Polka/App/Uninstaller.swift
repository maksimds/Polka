import AppKit
import Combine
import CoreServices

/// Clean's Uninstaller (FR-29): the apps you've installed, biggest first with their
/// leftovers counted, and for each a page listing the app and every file it left in a
/// Library, checked to be deleted with it.
///
/// Unlike the rest of Clean, an uninstall deletes for good, not to the Trash, as
/// CleanMyMac does, at the user's choice, after a question in the panel. What's yours
/// is deleted by Polka; an app that belongs to another account (most App Store and
/// installer apps), and leftovers in the Mac's own Library, are deleted as
/// administrator, after macOS's own password dialog, which Polka never sees into.
/// Owned by the app delegate, so the last scan outlives the panel closing.
@MainActor
final class Uninstaller: ObservableObject {
    enum Phase: Equatable {
        case idle
        case scanning
        case done
    }

    enum Question: Equatable {
        /// Deleting what's checked on the app's page.
        case uninstall(appID: String, bytes: Int64, includesApp: Bool, needsPassword: Bool)
    }

    /// How deleting as administrator went.
    enum AdminResult: Equatable, Sendable {
        case deleted
        /// The password dialog was cancelled: nothing was deleted.
        case cancelled
        /// macOS refused even so: App Management (System Settings › Privacy &
        /// Security) keeps Polka from changing other developers' apps.
        case notPermitted
        case failed
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var apps: [InstalledApp] = []
    /// Each app's leftovers, by the app's id.
    @Published private(set) var leftovers: [String: [AppLeftover]] = [:]
    /// Each app's and each leftover's room on disk, by path, once measured.
    @Published private(set) var sizes: [String: Int64] = [:]
    /// Leftovers that couldn't be measured without Full Disk Access.
    @Published private(set) var unmeasured: Set<String> = []
    @Published private(set) var lastOpened: [String: Date] = [:]
    /// The app whose page is open, or nil for the list.
    @Published private(set) var openAppID: String?
    /// The paths checked on the open app's page.
    @Published private(set) var checked: Set<String> = []
    @Published private(set) var runningBundleIDs: Set<String> = []
    @Published private(set) var question: Question?
    @Published private(set) var isWorking = false
    /// What the last uninstall did, on the list's top line.
    @Published private(set) var outcome: String?
    /// The last uninstall was kept from an app by App Management.
    @Published private(set) var needsAppManagement = false

    static let freshFor: TimeInterval = 5 * 60

    private let scanner: AppUninstallScan
    private let hasFullDiskAccess: () -> Bool
    private let runningApps: @MainActor () -> Set<String>
    private let remove: @Sendable (URL) throws -> Void
    private let deleteAsAdmin: @Sendable ([String], String) async -> AdminResult
    private let lastUsed: @Sendable (URL) -> Date?
    private let spotlightApps: @Sendable () -> [URL]
    private let now: () -> Date
    private var scannedAt: Date?
    private var scanTask: Task<Void, Never>?
    private var workspaceObservers: [NSObjectProtocol] = []

    init(scanner: AppUninstallScan = AppUninstallScan(),
         hasFullDiskAccess: @escaping () -> Bool = Explorer.liveHasFullDiskAccess,
         runningApps: @escaping @MainActor () -> Set<String> = Uninstaller.liveRunningBundleIDs,
         remove: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) },
         deleteAsAdmin: @escaping @Sendable ([String], String) async -> AdminResult = { await Uninstaller.deleteWithPassword($0, prompt: $1) },
         lastUsed: @escaping @Sendable (URL) -> Date? = Uninstaller.liveLastUsed,
         spotlightApps: @escaping @Sendable () -> [URL] = Uninstaller.liveSpotlightApps,
         now: @escaping () -> Date = Date.init,
         watchesWorkspace: Bool = true) {
        self.scanner = scanner
        self.hasFullDiskAccess = hasFullDiskAccess
        self.runningApps = runningApps
        self.remove = remove
        self.deleteAsAdmin = deleteAsAdmin
        self.lastUsed = lastUsed
        self.spotlightApps = spotlightApps
        self.now = now
        if watchesWorkspace { watchRunningApps() }
    }

    var holdsPanelOpen: Bool {
        question != nil || isWorking
    }

    // MARK: - Scanning

    func scanIfStale() {
        refreshRunning()
        guard phase != .scanning, !isWorking else { return }
        if let scannedAt, now().timeIntervalSince(scannedAt) < Self.freshFor { return }
        scan()
    }

    /// Finds the apps and their leftovers at once, then measures each app with its
    /// leftovers in the background, the list filling in as they're done.
    func scan() {
        scanTask?.cancel()
        phase = .scanning
        outcome = nil
        needsAppManagement = false
        let scanner = self.scanner
        let measureContainers = hasFullDiskAccess()
        let lastUsed = self.lastUsed
        let spotlightApps = self.spotlightApps
        scanTask = Task { [weak self] in
            let (found, apps, leftovers, opened) = await Task.detached(priority: .userInitiated) { () -> ([InstalledApp], [InstalledApp], [String: [AppLeftover]], [String: Date]) in
                let found = scanner.apps(alsoAt: spotlightApps())
                let index = scanner.libraryIndex()
                let ids = found.map(\.bundleID)
                var leftovers: [String: [AppLeftover]] = [:]
                var opened: [String: Date] = [:]
                for app in found {
                    leftovers[app.id] = scanner.leftovers(of: app, in: index, otherBundleIDs: ids)
                    opened[app.id] = lastUsed(app.url)
                }
                // Helpers under their main app, as one entry.
                return (found, scanner.grouped(found), leftovers, opened)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.apps = apps
            self.leftovers = leftovers
            self.lastOpened = opened
            // Sizes from before stay until measured again, so the list doesn't blink.
            if self.openAppID.map({ id in !apps.contains { $0.id == id } }) == true { self.openAppID = nil }
            await self.measure(found, leftovers: leftovers, measureContainers: measureContainers)
            guard !Task.isCancelled else { return }
            self.phase = .done
            self.scannedAt = self.now()
            Log.clean.info("Uninstaller found \(apps.count, privacy: .public) apps")
        }
    }

    /// Three apps at a time, each with its leftovers, biggest apps' order unknown, so
    /// in A to Z order.
    private func measure(_ apps: [InstalledApp], leftovers: [String: [AppLeftover]], measureContainers: Bool) async {
        var pending = apps[...]
        await withTaskGroup(of: ([String: Int64], Set<String>).self) { group in
            func addNext() -> Bool {
                guard let app = pending.popFirst() else { return false }
                let items = leftovers[app.id] ?? []
                group.addTask(priority: .userInitiated) {
                    var sizes: [String: Int64] = [:]
                    var skipped = Set<String>()
                    if Task.isCancelled { return (sizes, skipped) }
                    sizes[app.id] = TidyUpScan.allocatedSize(of: app.url, isCancelled: { Task.isCancelled })
                    for item in items {
                        // Reading inside another app's container without Full Disk
                        // Access makes macOS ask about every app.
                        if item.kind.isOtherAppsData, !measureContainers {
                            skipped.insert(item.id)
                            continue
                        }
                        sizes[item.id] = TidyUpScan.allocatedSize(of: item.url, isCancelled: { Task.isCancelled })
                    }
                    return (sizes, skipped)
                }
                return true
            }
            for _ in 0..<3 { _ = addNext() }
            for await (sizes, skipped) in group {
                guard !Task.isCancelled else { group.cancelAll(); return }
                self.sizes.merge(sizes) { _, new in new }
                self.unmeasured.subtract(sizes.keys)
                self.unmeasured.formUnion(skipped)
                _ = addNext()
            }
        }
    }

    // MARK: - Families

    /// The app and the apps grouped under it (Creative Cloud's helpers), main first.
    func members(of app: InstalledApp) -> [InstalledApp] {
        [app] + app.parts
    }

    /// Every app found, the parts of families included.
    private var allApps: [InstalledApp] {
        apps.flatMap(members)
    }

    /// What the family left, each once (two parts may name the same file).
    func pageLeftovers(of app: InstalledApp) -> [AppLeftover] {
        var seen = Set<String>()
        return members(of: app).flatMap { leftovers[$0.id] ?? [] }.filter { seen.insert($0.id).inserted }
    }

    /// Every path on the app's page: its apps, then their leftovers.
    private func pagePaths(of app: InstalledApp) -> [String] {
        members(of: app).map(\.id) + pageLeftovers(of: app).map(\.id)
    }

    /// An app's room with its parts and leftovers, once every one of its apps is
    /// measured.
    func totalBytes(of app: InstalledApp) -> Int64? {
        var total: Int64 = 0
        for member in members(of: app) {
            guard let own = sizes[member.id] else { return nil }
            total += own
        }
        return pageLeftovers(of: app).reduce(total) { $0 + (sizes[$1.id] ?? 0) }
    }

    /// The list: biggest first, those still being measured after, A to Z.
    /// True while the search field is out.
    @Published private(set) var isSearchOpen = false
    /// What's typed in it: the list shows only apps whose names hold it.
    @Published var searchQuery = ""

    func openSearch() {
        isSearchOpen = true
    }

    /// Esc, the field's ×, or leaving the Uninstaller: every app shows again.
    func closeSearch() {
        isSearchOpen = false
        searchQuery = ""
    }

    /// The list as shown: `rows`, or those whose names hold what's searched for, case
    /// and accents aside.
    var shownRows: [InstalledApp] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return rows }
        return rows.filter { $0.name.localizedStandardContains(query) }
    }

    var rows: [InstalledApp] {
        apps.sorted { a, b in
            switch (totalBytes(of: a), totalBytes(of: b)) {
            case let (x?, y?) where x != y: return x > y
            case (nil, _?): return false
            case (_?, nil): return true
            default: return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }
    }

    var allBytes: Int64? {
        var total: Int64 = 0
        for app in apps {
            guard let bytes = totalBytes(of: app) else { return nil }
            total += bytes
        }
        return total
    }

    var needsFullDiskAccess: Bool {
        guard let app = openApp else { return false }
        return pageLeftovers(of: app).contains { unmeasured.contains($0.id) }
    }

    // MARK: - An app's page

    var openApp: InstalledApp? {
        openAppID.flatMap { id in apps.first { $0.id == id } }
    }

    func open(_ app: InstalledApp) {
        guard !isWorking else { return }
        question = nil
        outcome = nil
        needsAppManagement = false
        openAppID = app.id
        refreshRunning()
        // The apps and what's named by their bundle IDs; what's only named like one
        // waits to be picked, and so does all of it while another copy uses it too.
        let shared = members(of: app).contains(where: hasAnotherCopy)
        checked = Set(members(of: app).map(\.id)
                      + pageLeftovers(of: app).filter { !$0.isFoundByName && !shared }.map(\.id))
    }

    /// Another installed copy of the app (two Pythons' IDLE) goes by the same bundle
    /// ID, so it uses the same leftovers.
    func hasAnotherCopy(_ app: InstalledApp) -> Bool {
        allApps.contains { $0.id != app.id && $0.bundleID.caseInsensitiveCompare(app.bundleID) == .orderedSame }
    }

    /// "Apps" in the path bar.
    func backToList() {
        guard !isWorking else { return }
        question = nil
        openAppID = nil
    }

    /// The app, or one of its parts, that's open, which stops the uninstall.
    func runningMember(of app: InstalledApp) -> InstalledApp? {
        members(of: app).first { runningBundleIDs.contains($0.bundleID.lowercased()) }
    }

    func isRunning(_ app: InstalledApp) -> Bool {
        runningMember(of: app) != nil
    }

    func toggle(_ id: String) {
        guard !isWorking, question == nil else { return }
        if checked.contains(id) { checked.remove(id) } else { checked.insert(id) }
    }

    var checkedBytes: Int64 {
        guard let app = openApp else { return 0 }
        return pagePaths(of: app).filter(checked.contains).reduce(0) { $0 + (sizes[$1] ?? 0) }
    }

    /// One of the page's apps is checked, not only leftovers.
    var includesApp: Bool {
        guard let app = openApp else { return false }
        return members(of: app).contains { checked.contains($0.id) }
    }

    /// Something's checked, none of the apps is open, and nothing's going on.
    var canUninstall: Bool {
        guard let app = openApp, !isWorking, !isRunning(app) else { return false }
        return pagePaths(of: app).contains(where: checked.contains)
    }

    /// Asks the app and its parts to quit, as their own Quit would; each may ask to
    /// save first.
    func quit(_ app: InstalledApp) {
        for member in members(of: app) {
            for running in NSRunningApplication.runningApplications(withBundleIdentifier: member.bundleID) {
                running.terminate()
            }
        }
    }

    // MARK: - Questions

    func askToUninstall() {
        guard canUninstall, let app = openApp else { return }
        let needsPassword = members(of: app).contains { checked.contains($0.id) && $0.needsAdmin }
            || pageLeftovers(of: app).contains { checked.contains($0.id) && $0.isInMacLibrary }
        question = .uninstall(appID: app.id, bytes: checkedBytes, includesApp: includesApp, needsPassword: needsPassword)
    }

    func cancelQuestion() {
        question = nil
    }

    func confirm() {
        guard case .uninstall(let appID, _, _, _) = question, let app = apps.first(where: { $0.id == appID }) else { return }
        question = nil
        uninstall(app)
    }

    // MARK: - Deleting

    private func uninstall(_ app: InstalledApp) {
        refreshRunning()
        guard !isRunning(app) else { return }
        let checkedApps = members(of: app).filter { checked.contains($0.id) }
        let items = pageLeftovers(of: app).filter { checked.contains($0.id) }
        // As administrator: apps that aren't yours, and the Mac's Library. The rest by
        // Polka itself; your own apps that won't go are tried as administrator after.
        let asAdmin = checkedApps.filter(\.needsAdmin).map(\.url) + items.filter(\.isInMacLibrary).map(\.url)
        let ownApps = checkedApps.filter { !$0.needsAdmin }.map(\.url)
        let asYou = ownApps + items.filter { !$0.isInMacLibrary }.map(\.url)
        isWorking = true
        outcome = nil
        needsAppManagement = false
        let remove = self.remove
        let deleteAsAdmin = self.deleteAsAdmin
        let prompt = "Polka wants to delete \(app.name)."
        Task { [weak self] in
            // First, so a cancelled password dialog leaves everything as it was.
            var adminResult = AdminResult.deleted
            if !asAdmin.isEmpty {
                adminResult = await deleteAsAdmin(Self.adminPaths(asAdmin), prompt)
            }
            var notPermitted = adminResult == .notPermitted
            if adminResult == .deleted {
                let failures = await Task.detached(priority: .userInitiated) { () -> [URL] in
                    asYou.filter { url in
                        do {
                            try remove(url)
                            return false
                        } catch {
                            Log.clean.error("Couldn't delete an app's file: \(error.logCode, privacy: .public)")
                            return true
                        }
                    }
                }.value
                // Something inside them isn't yours, or macOS's App Management guards them.
                let stuckApps = failures.filter(ownApps.contains)
                if !stuckApps.isEmpty {
                    notPermitted = await deleteAsAdmin(Self.adminPaths(stuckApps), prompt) == .notPermitted
                }
            }
            guard let self else { return }
            self.isWorking = false
            self.finish(app, adminResult: adminResult, notPermitted: notPermitted)
        }
    }

    /// Paths for the administrator's command, links in their folders resolved, and
    /// only those `AppUninstallScan.isSafeAdminTarget` allows.
    nonisolated static func adminPaths(_ urls: [URL]) -> [String] {
        urls.compactMap { url in
            let folder = url.deletingLastPathComponent().resolvingSymlinksInPath()
            let path = folder.appendingPathComponent(url.lastPathComponent).path
            guard AppUninstallScan.isSafeAdminTarget(path) else {
                Log.clean.error("Left out a path Polka won't delete as administrator")
                return nil
            }
            return path
        }
    }

    /// Says how it went, judged by what's no longer on disk, and takes that out of the
    /// lists. A part left behind when its main app goes is listed on its own.
    private func finish(_ app: InstalledApp, adminResult: AdminResult, notPermitted: Bool) {
        let tried = pagePaths(of: app).filter(checked.contains)
        let gone = Set(tried.filter { !FileManager.default.fileExists(atPath: $0) })
        let deleted = gone.reduce(Int64(0)) { $0 + (sizes[$1] ?? 0) }
        let failed = tried.count - gone.count
        Log.clean.info("Uninstall: \(String(describing: adminResult), privacy: .public), \(deleted, privacy: .public) bytes, \(failed, privacy: .public) failed")

        for member in members(of: app) {
            leftovers[member.id]?.removeAll { gone.contains($0.id) }
        }
        checked.subtract(gone)
        var listed: [InstalledApp] = []
        for entry in apps {
            var entry = entry
            entry.parts.removeAll { gone.contains($0.id) }
            if gone.contains(entry.id) {
                leftovers[entry.id] = nil
                listed += entry.parts
            } else {
                listed.append(entry)
            }
        }
        apps = listed
        for path in gone { sizes[path] = nil }

        needsAppManagement = notPermitted
        let stayed = failed == 0 ? "" : (failed == 1 ? ". 1 item couldn't be deleted" : ". \(failed) items couldn't be deleted")
        if adminResult == .cancelled, gone.isEmpty {
            outcome = "Nothing was deleted"
        } else if notPermitted {
            outcome = "macOS kept Polka from deleting \(app.name). Allow Polka under App Management"
        } else if gone.contains(app.id) {
            openAppID = nil
            outcome = "Uninstalled \(app.name), \(TidyUp.size(deleted))" + stayed
        } else if gone.isEmpty {
            outcome = adminResult == .failed ? "\(app.name) couldn't be uninstalled" : "Nothing was deleted" + stayed
        } else {
            outcome = "Deleted \(TidyUp.size(deleted)) of \(app.name)'s files" + stayed
        }
    }

    // MARK: - Running apps

    func refreshRunning() {
        runningBundleIDs = runningApps()
    }

    /// Kept current while Clean shows, so the Uninstall button wakes up once an app
    /// quits. Observed with `queue: nil` and handed to the main queue, as everywhere
    /// in Polka (a `.main` queue makes the posting thread wait).
    private func watchRunningApps() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                DispatchQueue.main.async { self?.refreshRunning() }
            })
        }
    }

    // MARK: - System Settings

    func openFullDiskAccessSettings() {
        scannedAt = nil
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    func openAppManagementSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Live

    static func liveRunningBundleIDs() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier?.lowercased() })
    }

    /// Every app Spotlight has indexed, wherever it is. Asked synchronously, off the
    /// main thread; nothing when Spotlight is off, and the app folders are walked anyway.
    nonisolated static func liveSpotlightApps() -> [URL] {
        guard let query = MDQueryCreate(kCFAllocatorDefault,
                                        "kMDItemContentType == 'com.apple.application-bundle'" as CFString,
                                        nil, nil),
              MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
        var urls: [URL] = []
        for index in 0..<MDQueryGetResultCount(query) {
            guard let raw = MDQueryGetResultAtIndex(query, index) else { continue }
            let item = Unmanaged<MDItem>.fromOpaque(raw).takeUnretainedValue()
            if let path = MDItemCopyAttribute(item, kMDItemPath) as? String {
                urls.append(URL(fileURLWithPath: path, isDirectory: true))
            }
        }
        return urls
    }

    /// When the app was last opened, as Spotlight keeps it.
    nonisolated static func liveLastUsed(_ url: URL) -> Date? {
        NSMetadataItem(url: url)?.value(forAttribute: NSMetadataItemLastUsedDateKey) as? Date
    }

    /// Deletes `paths` as root after macOS's own administrator dialog, through
    /// `osascript`'s `do shell script … with administrator privileges`, off the main
    /// thread. The command is handed over as an argument, not written into the
    /// script, and every path in it is quoted (`AppUninstallScan.adminCommand`).
    nonisolated static func deleteWithPassword(_ paths: [String], prompt: String) async -> AdminResult {
        guard !paths.isEmpty else { return .deleted }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", "on run argv",
                                     "-e", "do shell script (item 1 of argv) with prompt (item 2 of argv) with administrator privileges",
                                     "-e", "end run",
                                     AppUninstallScan.adminCommand(deleting: paths), prompt]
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
                    continuation.resume(returning: .deleted)
                } else if message.contains("-128") {
                    continuation.resume(returning: .cancelled)
                } else if message.contains("Operation not permitted") {
                    continuation.resume(returning: .notPermitted)
                } else {
                    Log.clean.error("Deleting as administrator failed, status \(process.terminationStatus, privacy: .public)")
                    continuation.resume(returning: .failed)
                }
            }
        }
    }
}
