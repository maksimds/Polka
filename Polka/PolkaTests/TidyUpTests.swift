import Foundation
import Testing
@testable import Polka

/// A throwaway home folder with a Library in it.
private final class FakeHome {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("TidyUpTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        // Unlock anything a test locked, so it can be removed.
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        if let all = FileManager.default.enumerator(atPath: url.path) {
            for case let path as String in all {
                try? FileManager.default.setAttributes([.posixPermissions: 0o755],
                                                       ofItemAtPath: url.appendingPathComponent(path).path)
            }
        }
        try? FileManager.default.removeItem(at: url)
    }

    /// Writes a file of `bytes` bytes at `path` inside the home folder.
    @discardableResult
    func file(_ path: String, bytes: Int = 10_000) throws -> URL {
        let file = url.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: file)
        return file
    }

    func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: url.appendingPathComponent(path).path)
    }
}

/// What Tidy Up counts as junk, and what it leaves alone (CL-5).
struct TidyUpScanTests {
    private func names(_ finding: TidyUpFinding) -> [String] {
        finding.items.map(\.lastPathComponent)
    }

    @Test func eachKindFindsWhatsInItsFolders() throws {
        let home = try FakeHome()
        try home.file("Library/Caches/com.example.Editor/cache.db")
        try home.file("Library/Logs/Editor/run.log")
        try home.file("Library/Logs/DiagnosticReports/Editor-2026-11-30.ips")
        try home.file("Library/Developer/Xcode/DerivedData/Polka-abc/info.plist")
        try home.file("Library/Developer/Xcode/iOS DeviceSupport/18.1/Symbols")
        try home.file(".Trash/old.txt")
        let scan = TidyUpScan(home: home.url, runningApps: [])

        #expect(names(scan.finding(for: .caches)) == ["com.example.Editor"])
        // Crash reports are their own kind, not logs.
        #expect(names(scan.finding(for: .logs)) == ["Editor"])
        #expect(names(scan.finding(for: .crashReports)) == ["Editor-2026-11-30.ips"])
        #expect(names(scan.finding(for: .xcode)) == ["Polka-abc", "18.1"])
        #expect(names(scan.finding(for: .trash)) == ["old.txt"])
        #expect(scan.finding(for: .mailDownloads).isEmpty)
    }

    @Test func sizesCountEverythingInside() throws {
        let home = try FakeHome()
        try home.file("Library/Caches/com.example.Editor/a", bytes: 50_000)
        try home.file("Library/Caches/com.example.Editor/deep/b", bytes: 50_000)
        let finding = TidyUpScan(home: home.url, runningApps: []).finding(for: .caches)
        #expect(finding.bytes >= 100_000)
    }

    /// macOS's own caches stay, whatever runs.
    @Test func systemCachesAreLeftAlone() throws {
        let home = try FakeHome()
        try home.file("Library/Caches/com.apple.Safari/x")
        try home.file("Library/Caches/CloudKit/x")
        try home.file("Library/Caches/Homebrew/x")
        let finding = TidyUpScan(home: home.url, runningApps: []).finding(for: .caches)
        #expect(names(finding) == ["Homebrew"])
    }

    /// An app keeps its caches and logs open while it runs.
    @Test func aRunningAppsCachesAndLogsAreLeftAlone() throws {
        let home = try FakeHome()
        try home.file("Library/Caches/com.google.Chrome/x")
        try home.file("Library/Caches/Google/x")
        try home.file("Library/Caches/com.google.Chrome.helper/x")
        try home.file("Library/Caches/com.example.Other/x")
        try home.file("Library/Logs/Slack/x")
        let running: Set<TidyUpRunningApp> = [TidyUpRunningApp(bundleID: "com.google.Chrome", name: "Google Chrome"),
                                              TidyUpRunningApp(bundleID: "com.tinyspeck.slackmacgap", name: "Slack")]
        let scan = TidyUpScan(home: home.url, runningApps: running)
        #expect(names(scan.finding(for: .caches)) == ["com.example.Other"])
        #expect(scan.finding(for: .logs).isEmpty)
    }

    /// Words as common as "com" or "app" don't tie a folder to an app.
    @Test func commonPartsOfABundleIDDontCount() {
        let running: Set<TidyUpRunningApp> = [TidyUpRunningApp(bundleID: "com.example.app", name: nil)]
        #expect(!TidyUpScan.belongsToRunningApp("com", running))
        #expect(!TidyUpScan.belongsToRunningApp("app", running))
        #expect(TidyUpScan.belongsToRunningApp("example", running))
    }

    @Test func xcodesFilesWaitWhileXcodeIsOpen() throws {
        let home = try FakeHome()
        try home.file("Library/Developer/Xcode/DerivedData/Polka-abc/info.plist", bytes: 20_000)
        let xcode = TidyUpRunningApp(bundleID: TidyUpScan.xcodeBundleID, name: "Xcode")
        let finding = TidyUpScan(home: home.url, runningApps: [xcode]).finding(for: .xcode)
        #expect(finding.isInUse)
        #expect(finding.items.isEmpty)
        #expect(finding.bytes >= 20_000)
    }

    @Test func aFolderMacOSKeepsFromPolkaIsNoted() throws {
        let home = try FakeHome()
        let mail = try home.file("Library/Containers/com.apple.mail/Data/Library/Mail Downloads/x/report.pdf")
        let downloads = mail.deletingLastPathComponent().deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: downloads.path)
        let finding = TidyUpScan(home: home.url, runningApps: []).finding(for: .mailDownloads)
        #expect(finding.needsFullDiskAccess)
        #expect(finding.isEmpty)
    }

    @Test func finderLeftoversArentJunk() throws {
        let home = try FakeHome()
        try home.file("Library/Caches/.DS_Store")
        #expect(TidyUpScan(home: home.url, runningApps: []).finding(for: .caches).isEmpty)
    }
}

/// Checking, asking, and moving to the Trash (CL-6, CL-7).
@MainActor
struct TidyUpModelTests {
    /// A Trash that only notes what was put in it, and removes it from the fake home.
    final class FakeTrash: @unchecked Sendable {
        private let lock = NSLock()
        private var _moved: [String] = []
        var failing: Set<String> = []
        var moved: [String] { lock.withLock { _moved } }

        func move(_ url: URL) throws {
            if failing.contains(url.lastPathComponent) { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.removeItem(at: url)
            lock.withLock { _moved.append(url.lastPathComponent) }
        }
    }

    private func model(_ home: FakeHome, trash: FakeTrash = FakeTrash(),
                       running: Set<TidyUpRunningApp> = [],
                       empty: @escaping @Sendable () async -> TidyUp.EmptyTrashResult = { .emptied }) -> TidyUp {
        TidyUp(home: home.url,
               runningApps: { running },
               moveToTrash: { try trash.move($0) },
               emptyTrash: empty)
    }

    private func scanned(_ tidyUp: TidyUp) async {
        tidyUp.scan()
        await waitFor { tidyUp.phase == .done }
    }

    private func waitFor(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<200 where !condition() {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test func backupsAndTheTrashStartUnchecked() async throws {
        let home = try FakeHome()
        try home.file("Library/Caches/com.example.Editor/x")
        try home.file("Library/Application Support/MobileSync/Backup/00008110-ABC/Manifest.db")
        try home.file(".Trash/old.txt")
        let tidyUp = model(home)
        await scanned(tidyUp)
        let rows = Dictionary(uniqueKeysWithValues: tidyUp.rows.map { ($0.category, $0) })
        #expect(tidyUp.isChecked(try #require(rows[.caches])))
        #expect(!tidyUp.isChecked(try #require(rows[.iosBackups])))
        // The Trash is emptied from under the list, never checked.
        #expect(rows[.trash] == nil)
        #expect(!tidyUp.canCheck(try #require(tidyUp.trash)))
        #expect(tidyUp.canEmptyTrash)
    }

    @Test func nothingMovesUntilTheQuestionIsAnswered() async throws {
        let home = try FakeHome()
        try home.file("Library/Caches/com.example.Editor/x", bytes: 40_000)
        let trash = FakeTrash()
        let tidyUp = model(home, trash: trash)
        await scanned(tidyUp)

        tidyUp.askToMoveToTrash()
        guard case .moveToTrash(let bytes) = tidyUp.question else {
            Issue.record("No question")
            return
        }
        #expect(bytes >= 40_000)
        #expect(tidyUp.holdsPanelOpen)
        tidyUp.cancelQuestion()
        #expect(trash.moved.isEmpty)
        #expect(home.exists("Library/Caches/com.example.Editor"))

        tidyUp.askToMoveToTrash()
        tidyUp.confirm()
        await waitFor { !tidyUp.isWorking && tidyUp.phase == .done }
        #expect(trash.moved == ["com.example.Editor"])
        #expect(tidyUp.outcome?.hasPrefix("Moved ") == true)
    }

    @Test func onlyCheckedKindsMove() async throws {
        let home = try FakeHome()
        try home.file("Library/Caches/com.example.Editor/x")
        try home.file("Library/Logs/Editor/run.log")
        try home.file("Library/Application Support/MobileSync/Backup/00008110-ABC/Manifest.db")
        let trash = FakeTrash()
        let tidyUp = model(home, trash: trash)
        await scanned(tidyUp)
        tidyUp.toggle(.logs)
        tidyUp.askToMoveToTrash()
        tidyUp.confirm()
        await waitFor { !tidyUp.isWorking && tidyUp.phase == .done }
        #expect(trash.moved == ["com.example.Editor"])
        #expect(home.exists("Library/Logs/Editor"))
        #expect(home.exists("Library/Application Support/MobileSync/Backup/00008110-ABC"))
    }

    /// An app opened since the scan keeps its caches.
    @Test func anAppOpenedSinceTheScanKeepsItsCaches() async throws {
        let home = try FakeHome()
        try home.file("Library/Caches/com.example.Editor/x")
        try home.file("Library/Caches/com.example.Other/x")
        let trash = FakeTrash()
        var running: Set<TidyUpRunningApp> = []
        let tidyUp = TidyUp(home: home.url, runningApps: { running }, moveToTrash: { try trash.move($0) })
        await scanned(tidyUp)
        running = [TidyUpRunningApp(bundleID: "com.example.Editor", name: "Editor")]
        tidyUp.askToMoveToTrash()
        tidyUp.confirm()
        await waitFor { !tidyUp.isWorking && tidyUp.phase == .done }
        #expect(trash.moved == ["com.example.Other"])
    }

    @Test func whatCouldntMoveIsCounted() async throws {
        let home = try FakeHome()
        try home.file("Library/Caches/com.example.Editor/x")
        try home.file("Library/Caches/com.example.Locked/x")
        let trash = FakeTrash()
        trash.failing = ["com.example.Locked"]
        let tidyUp = model(home, trash: trash)
        await scanned(tidyUp)
        tidyUp.askToMoveToTrash()
        tidyUp.confirm()
        await waitFor { !tidyUp.isWorking && tidyUp.phase == .done }
        #expect(tidyUp.outcome?.hasSuffix("1 item couldn't be moved") == true)
    }

    @Test func emptyTrashAsksFirstThenTellsHowItWent() async throws {
        let home = try FakeHome()
        try home.file(".Trash/old.txt")
        let emptied = Counter()
        let tidyUp = model(home, empty: { emptied.add(); return .notAllowed })
        await scanned(tidyUp)
        tidyUp.askToEmptyTrash()
        guard case .emptyTrash = tidyUp.question else {
            Issue.record("No question")
            return
        }
        #expect(emptied.count == 0)
        tidyUp.confirm()
        await waitFor { !tidyUp.isWorking && tidyUp.phase == .done }
        #expect(emptied.count == 1)
        #expect(tidyUp.outcome?.contains("Allow Polka to control Finder") == true)
    }

    @Test func aRecentScanIsKeptAndAnOldOneDoneAgain() async throws {
        let home = try FakeHome()
        try home.file("Library/Caches/com.example.Editor/x")
        var now = Date(timeIntervalSince1970: 1_000_000)
        let tidyUp = TidyUp(home: home.url, runningApps: { [] }, now: { now })
        await scanned(tidyUp)
        try home.file("Library/Caches/com.example.New/x")
        tidyUp.scanIfStale()
        #expect(tidyUp.phase == .done)
        #expect(tidyUp.rows.first?.items.count == 1)
        now += TidyUp.freshFor + 1
        tidyUp.scanIfStale()
        await waitFor { tidyUp.phase == .done }
        #expect(tidyUp.rows.first?.items.count == 2)
    }

    /// A kind holding only empty files frees nothing, so it isn't shown or moved.
    @Test func aKindThatFreesNoRoomIsHidden() async throws {
        let home = try FakeHome()
        try home.file("Library/Logs/DiagnosticReports/empty.ips", bytes: 0)
        try home.file("Library/Caches/com.example.Editor/x")
        let trash = FakeTrash()
        let tidyUp = model(home, trash: trash)
        await scanned(tidyUp)
        #expect(tidyUp.rows.map(\.category) == [.caches])
        tidyUp.askToMoveToTrash()
        tidyUp.confirm()
        await waitFor { !tidyUp.isWorking && tidyUp.phase == .done }
        #expect(trash.moved == ["com.example.Editor"])
    }

    @Test func theMovedLineSaysWhatHappened() {
        #expect(TidyUp.movedLine(bytes: 0, failed: 2) == "2 items couldn't be moved")
        #expect(TidyUp.movedLine(bytes: 2_000_000, failed: 0).hasPrefix("Moved 2"))
    }
}

/// Counts calls from any thread.
final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    func add() { lock.withLock { value += 1 } }
}
