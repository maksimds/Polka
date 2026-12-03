import Foundation
import Testing
@testable import Polka

/// A throwaway Mac: a home folder with a Library and Applications, and a Mac's Library.
private final class FakeMac {
    let root: URL
    var home: URL { root.appendingPathComponent("home", isDirectory: true) }
    var apps: URL { root.appendingPathComponent("Applications", isDirectory: true) }
    var macLibrary: URL { root.appendingPathComponent("MacLibrary", isDirectory: true) }

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("UninstallerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    var scanner: AppUninstallScan {
        AppUninstallScan(home: home, macLibrary: macLibrary, appFolders: [apps], ownBundleID: "com.maksimds.Polka")
    }

    /// An app bundle with an Info.plist and a 10 KB executable.
    @discardableResult
    func app(_ path: String, bundleID: String, version: String = "1.0") throws -> URL {
        let url = apps.appendingPathComponent(path, isDirectory: true)
        let contents = url.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": bundleID, "CFBundleShortVersionString": version]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        try Data(repeating: 1, count: 10_000).write(to: contents.appendingPathComponent("MacOS/app"))
        return url
    }

    @discardableResult
    func file(_ path: String, in base: URL? = nil, bytes: Int = 10_000) throws -> URL {
        let file = (base ?? home).appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: file)
        return file
    }

    func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }
}

/// Which apps the Uninstaller lists, and what it counts as each one's leftovers.
struct AppUninstallScanTests {
    @Test func listsAppsAndVendorFoldersButNotApplesOrPolka() throws {
        let mac = try FakeMac()
        try mac.app("Figma.app", bundleID: "com.figma.Desktop")
        try mac.app("Adobe/Photoshop.app", bundleID: "com.adobe.Photoshop")
        try mac.app("Pages.app", bundleID: "com.apple.iWork.Pages")
        try mac.app("Polka.app", bundleID: "com.maksimds.Polka")
        // Not an app: no Info.plist.
        try FileManager.default.createDirectory(at: mac.apps.appendingPathComponent("Broken.app"), withIntermediateDirectories: true)
        // A link to an app isn't the app.
        try FileManager.default.createSymbolicLink(at: mac.apps.appendingPathComponent("Alias.app"),
                                                   withDestinationURL: mac.apps.appendingPathComponent("Figma.app"))

        let apps = mac.scanner.apps()

        #expect(apps.map(\.name) == ["Figma", "Photoshop"])
        #expect(apps.first?.version == "1.0")
        // Yours, so no password.
        #expect(apps.allSatisfy { !$0.needsAdmin })
    }

    @Test func findsAppsDeepInFoldersAndWhereSpotlightSaysYouKeepThem() throws {
        let mac = try FakeMac()
        try mac.app("Utilities/Adobe Creative Cloud/ACC/Creative Cloud.app", bundleID: "com.adobe.acc.AdobeCreativeCloud")
        // Two Pythons' IDLE: one bundle ID, both listed.
        try mac.app("Python 3.10/IDLE.app", bundleID: "org.python.IDLE")
        try mac.app("Python 3.7/IDLE.app", bundleID: "org.python.IDLE")
        let onDesktop = try mac.app("../home/Desktop/Visual Studio Code.app", bundleID: "com.microsoft.VSCode")
        let inLibrary = try mac.app("../home/Library/Application Support/Figma/FigmaAgent.app", bundleID: "com.figma.agent")
        let built = try mac.app("../home/Projects/Build/Products/Debug/Thing.app", bundleID: "com.example.Thing")
        let inTrash = try mac.app("../home/.Trash/Old.app", bundleID: "com.example.Old")
        let helper = try mac.app("../home/Desktop/Visual Studio Code.app/Contents/Helper.app", bundleID: "com.microsoft.VSCode.helper")

        let apps = mac.scanner.apps(alsoAt: [onDesktop, inLibrary, built, inTrash, helper])
        let names = apps.map(\.name)

        #expect(names == ["Creative Cloud", "IDLE", "IDLE", "Visual Studio Code"])
    }

    @Test func groupsAVendorsHelpersUnderTheirMainApp() throws {
        let mac = try FakeMac()
        try mac.app("Utilities/Adobe Creative Cloud/ACC/Creative Cloud.app", bundleID: "com.adobe.acc.AdobeCreativeCloud")
        try mac.app("Utilities/Adobe Creative Cloud/ACC/Creative Cloud Uninstaller.app", bundleID: "com.adobe.ACCC.Uninstaller")
        try mac.app("Utilities/Adobe Creative Cloud Experience/CCXProcess/CCXProcess.app", bundleID: "com.adobe.CCXProcess")
        try mac.app("Utilities/Adobe Sync/CoreSync/Core Sync.app", bundleID: "com.adobe.accmac")
        // Another vendor in the same folder, and Adobe's own apps in folders of their own.
        try mac.app("Utilities/Other/Tools/Helper.app", bundleID: "com.other.Helper")
        try mac.app("Adobe Photoshop 2026/Adobe Photoshop 2026.app", bundleID: "com.adobe.Photoshop")
        // One vendor directly in /Applications: never grouped.
        try mac.app("Microsoft Word.app", bundleID: "com.microsoft.Word")
        try mac.app("Microsoft Teams.app", bundleID: "com.microsoft.teams")
        // A family with no main app stays apart.
        try mac.app("Python 3.10/Extras/IDLE.app", bundleID: "org.python.IDLE")
        try mac.app("Python 3.10/Extras/Python Launcher.app", bundleID: "org.python.PythonLauncher")

        let grouped = mac.scanner.grouped(mac.scanner.apps())
        let names = grouped.map(\.name)
        let creativeCloud = try #require(grouped.first { $0.name == "Creative Cloud" })
        let parts = creativeCloud.parts.map(\.name)

        #expect(names == ["Adobe Photoshop 2026", "Creative Cloud", "Helper", "IDLE",
                          "Microsoft Teams", "Microsoft Word", "Python Launcher"])
        #expect(parts == ["CCXProcess", "Core Sync", "Creative Cloud Uninstaller"])
    }

    @Test func findsLeftoversByBundleIDInEveryPlace() throws {
        let mac = try FakeMac()
        let appURL = try mac.app("Figma.app", bundleID: "com.figma.Desktop")
        let app = try #require(mac.scanner.app(at: appURL))
        let found = [
            "Library/Application Support/com.figma.Desktop/data",
            "Library/Caches/com.figma.Desktop.ShipIt/update",
            "Library/Preferences/com.figma.Desktop.plist",
            "Library/Preferences/ByHost/com.figma.Desktop.1234-ABCD.plist",
            "Library/Containers/com.figma.Desktop.helper/Data/x",
            "Library/Group Containers/group.com.figma.Desktop/x",
            "Library/Group Containers/ABCDE12345.com.figma.Desktop/x",
            "Library/Saved Application State/com.figma.Desktop.savedState/window",
            "Library/HTTPStorages/com.figma.Desktop.binarycookies",
            "Library/LaunchAgents/com.figma.Desktop.updater.plist",
        ]
        for path in found { try mac.file(path) }
        // Someone else's, and an ID that only starts the same way.
        try mac.file("Library/Caches/com.figma.DesktopBeta/x")
        try mac.file("Library/Caches/com.other.App/x")
        try mac.file("Library/Group Containers/ABCDE12345.com.other.App/x")

        let leftovers = mac.scanner.leftovers(of: app, in: mac.scanner.libraryIndex(), otherBundleIDs: [])
        let paths = Set(leftovers.map { $0.url.path.replacingOccurrences(of: mac.home.path + "/", with: "") })

        let expected = Set(found.map { path -> String in
            // The thing directly inside the place's folder.
            let parts = path.split(separator: "/").map(String.init)
            let depth = path.contains("/ByHost/") ? 4 : 3
            return parts.prefix(depth).joined(separator: "/")
        })
        #expect(paths == expected)
        #expect(leftovers.allSatisfy { !$0.isFoundByName && !$0.isInMacLibrary })
    }

    @Test func aFolderNamedLikeTheAppIsFoundButUnchecked() throws {
        let mac = try FakeMac()
        let appURL = try mac.app("Figma.app", bundleID: "com.figma.Desktop")
        let app = try #require(mac.scanner.app(at: appURL))
        try mac.file("Library/Application Support/Figma/x")
        try mac.file("Library/Logs/figma/x")
        // Preferences go by bundle ID only.
        try mac.file("Library/Preferences/Figma")

        let leftovers = mac.scanner.leftovers(of: app, in: mac.scanner.libraryIndex(), otherBundleIDs: [])

        let names = leftovers.map(\.url.lastPathComponent).sorted()
        #expect(names == ["Figma", "figma"])
        #expect(leftovers.allSatisfy { $0.isFoundByName })
    }

    @Test func leavesWhatBelongsToAnotherInstalledApp() throws {
        let mac = try FakeMac()
        let chromeURL = try mac.app("Chrome.app", bundleID: "com.google.Chrome")
        let chrome = try #require(mac.scanner.app(at: chromeURL))
        try mac.file("Library/Preferences/com.google.Chrome.plist")
        try mac.file("Library/Preferences/com.google.Chrome.canary.plist")
        try mac.file("Library/Caches/com.google.Chrome.canary/x")

        let leftovers = mac.scanner.leftovers(of: chrome, in: mac.scanner.libraryIndex(),
                                              otherBundleIDs: ["com.google.Chrome", "com.google.Chrome.canary"])

        #expect(leftovers.map(\.url.lastPathComponent) == ["com.google.Chrome.plist"])
    }

    @Test func findsTheMacsLibraryByBundleIDOnly() throws {
        let mac = try FakeMac()
        let appURL = try mac.app("Zoom.app", bundleID: "us.zoom.xos")
        let app = try #require(mac.scanner.app(at: appURL))
        try mac.file("LaunchDaemons/us.zoom.ZoomDaemon.plist", in: mac.macLibrary)
        try mac.file("LaunchDaemons/us.zoom.xos.daemon.plist", in: mac.macLibrary)
        try mac.file("PrivilegedHelperTools/us.zoom.xos.helper", in: mac.macLibrary)
        try mac.file("Application Support/Zoom/x", in: mac.macLibrary)

        let leftovers = mac.scanner.leftovers(of: app, in: mac.scanner.libraryIndex(), otherBundleIDs: [])

        let names = leftovers.map(\.url.lastPathComponent).sorted()
        #expect(names == ["us.zoom.xos.daemon.plist", "us.zoom.xos.helper"])
        #expect(leftovers.allSatisfy { $0.isInMacLibrary })
    }

    @Test func onlyAppsAndTheMacsLibraryCanBeDeletedAsAdministrator() {
        #expect(AppUninstallScan.isSafeAdminTarget("/Applications/Figma.app"))
        #expect(AppUninstallScan.isSafeAdminTarget("/Applications/Adobe/Photoshop.app"))
        #expect(AppUninstallScan.isSafeAdminTarget("/Library/LaunchDaemons/us.zoom.daemon.plist"))
        #expect(AppUninstallScan.isSafeAdminTarget("/Library/Application Support/com.figma.Desktop"))

        #expect(!AppUninstallScan.isSafeAdminTarget("/Applications"))
        #expect(!AppUninstallScan.isSafeAdminTarget("/Applications/.app"))
        #expect(!AppUninstallScan.isSafeAdminTarget("/Applications/Notes.txt"))
        #expect(AppUninstallScan.isSafeAdminTarget("/Applications/Utilities/Adobe Creative Cloud/ACC/Creative Cloud.app"))
        #expect(!AppUninstallScan.isSafeAdminTarget("/Applications/a/b/c/d/e/X.app"))
        #expect(!AppUninstallScan.isSafeAdminTarget("/Applications/Xcode.app/Contents/Developer/Simulator.app"))
        #expect(!AppUninstallScan.isSafeAdminTarget("/Applications/../System/X.app"))
        #expect(!AppUninstallScan.isSafeAdminTarget("/Applications/Figma.app/"))
        #expect(!AppUninstallScan.isSafeAdminTarget("/Library/LaunchDaemons"))
        #expect(!AppUninstallScan.isSafeAdminTarget("/Library/Application Support/x/y"))
        #expect(!AppUninstallScan.isSafeAdminTarget("/Library/Frameworks/x"))
        #expect(!AppUninstallScan.isSafeAdminTarget("/System/Applications/Notes.app"))
        #expect(!AppUninstallScan.isSafeAdminTarget("Applications/X.app"))
    }

    @Test func theAdministratorsCommandQuotesEveryPath() {
        let command = AppUninstallScan.adminCommand(deleting: ["/Applications/It's; rm -rf ~.app",
                                                               "/Library/LaunchDaemons/a.plist"])
        #expect(command == "/bin/launchctl bootout system '/Library/LaunchDaemons/a.plist' 2>/dev/null; "
                + "/bin/rm -rf -- '/Applications/It'\\''s; rm -rf ~.app' '/Library/LaunchDaemons/a.plist'")
    }
}

/// The Uninstaller's page: what starts checked, and what an uninstall deletes.
@MainActor
struct UninstallerTests {
    private func uninstaller(_ mac: FakeMac,
                             running: Set<String> = [],
                             admin: @escaping @Sendable ([String], String) async -> Uninstaller.AdminResult = { _, _ in .deleted })
        -> Uninstaller {
        Uninstaller(scanner: mac.scanner,
                    hasFullDiskAccess: { true },
                    runningApps: { running },
                    deleteAsAdmin: admin,
                    lastUsed: { _ in nil },
                    spotlightApps: { [] },
                    watchesWorkspace: false)
    }

    private func scanned(_ uninstaller: Uninstaller) async throws {
        uninstaller.scan()
        for _ in 0..<500 where uninstaller.phase != .done {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(uninstaller.phase == .done)
    }

    private func waitUntilDone(_ uninstaller: Uninstaller) async throws {
        for _ in 0..<500 where uninstaller.isWorking {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    @Test func listsAppsBiggestFirstWithTheirLeftovers() async throws {
        let mac = try FakeMac()
        try mac.app("Small.app", bundleID: "com.example.Small")
        try mac.app("Big.app", bundleID: "com.example.Big")
        try mac.file("Library/Application Support/com.example.Big/data", bytes: 2_000_000)
        let uninstaller = uninstaller(mac)

        try await scanned(uninstaller)

        #expect(uninstaller.rows.map(\.name) == ["Big", "Small"])
        let big = try #require(uninstaller.rows.first)
        #expect((uninstaller.totalBytes(of: big) ?? 0) > 2_000_000)
    }

    @Test func searchShowsOnlyAppsWhoseNamesMatch() async throws {
        let mac = try FakeMac()
        try mac.app("Figma.app", bundleID: "com.figma.Desktop")
        try mac.app("Firefox.app", bundleID: "org.mozilla.firefox")
        try mac.app("Notion.app", bundleID: "notion.id")
        let uninstaller = uninstaller(mac)
        try await scanned(uninstaller)

        uninstaller.openSearch()
        uninstaller.searchQuery = "fi"
        #expect(Set(uninstaller.shownRows.map(\.name)) == ["Figma", "Firefox"])
        uninstaller.searchQuery = "NOTION "
        #expect(uninstaller.shownRows.map(\.name) == ["Notion"])
        uninstaller.closeSearch()
        #expect(uninstaller.shownRows.count == 3)
    }

    @Test func uninstallingDeletesTheAppAndWhatsCheckedForGood() async throws {
        let mac = try FakeMac()
        let appURL = try mac.app("Figma.app", bundleID: "com.figma.Desktop")
        let prefs = try mac.file("Library/Preferences/com.figma.Desktop.plist")
        let byName = try mac.file("Library/Application Support/Figma/x").deletingLastPathComponent()
        let uninstaller = uninstaller(mac)
        try await scanned(uninstaller)
        let app = try #require(uninstaller.apps.first)

        uninstaller.open(app)
        // What's only named like the app waits to be picked.
        #expect(uninstaller.checked == [app.id, prefs.path])
        uninstaller.askToUninstall()
        #expect(uninstaller.question == .uninstall(appID: app.id, bytes: uninstaller.checkedBytes,
                                                   includesApp: true, needsPassword: false))
        uninstaller.confirm()
        try await waitUntilDone(uninstaller)

        #expect(!mac.exists(appURL))
        #expect(!mac.exists(prefs))
        #expect(mac.exists(byName))
        // Deleted, not moved to the Trash.
        #expect(!FileManager.default.fileExists(atPath: mac.home.appendingPathComponent(".Trash/Figma.app").path))
        #expect(uninstaller.apps.isEmpty)
        #expect(uninstaller.openAppID == nil)
        #expect(uninstaller.outcome?.hasPrefix("Uninstalled Figma") == true)
    }

    @Test func twoCopiesOfAnAppLeaveTheirSharedFilesUnchecked() async throws {
        let mac = try FakeMac()
        try mac.app("Python 3.10/IDLE.app", bundleID: "org.python.IDLE")
        try mac.app("Python 3.7/IDLE.app", bundleID: "org.python.IDLE")
        try mac.file("Library/Preferences/org.python.IDLE.plist")
        let uninstaller = uninstaller(mac)
        try await scanned(uninstaller)
        let app = try #require(uninstaller.apps.first)

        uninstaller.open(app)

        #expect(uninstaller.hasAnotherCopy(app))
        #expect(uninstaller.leftovers[app.id]?.count == 1)
        #expect(uninstaller.checked == [app.id])
    }

    @Test func uninstallingAFamilyDeletesItsHelpersAndTheirFiles() async throws {
        let mac = try FakeMac()
        let main = try mac.app("Utilities/Adobe Creative Cloud/ACC/Creative Cloud.app", bundleID: "com.adobe.acc.AdobeCreativeCloud")
        let helper = try mac.app("Utilities/Adobe Sync/CoreSync/Core Sync.app", bundleID: "com.adobe.accmac")
        let helperPrefs = try mac.file("Library/Preferences/com.adobe.accmac.plist")
        let uninstaller = uninstaller(mac, running: ["com.adobe.accmac"])
        try await scanned(uninstaller)
        let app = try #require(uninstaller.apps.first)
        #expect(uninstaller.apps.count == 1)

        uninstaller.open(app)
        #expect(uninstaller.checked == [main.path, helper.path, helperPrefs.path])
        // An open helper stops it too.
        #expect(uninstaller.runningMember(of: app)?.name == "Core Sync")
        #expect(!uninstaller.canUninstall)
    }

    @Test func aHelperLeftBehindIsListedOnItsOwn() async throws {
        let mac = try FakeMac()
        let main = try mac.app("Utilities/Adobe Creative Cloud/ACC/Creative Cloud.app", bundleID: "com.adobe.acc.AdobeCreativeCloud")
        let helper = try mac.app("Utilities/Adobe Sync/CoreSync/Core Sync.app", bundleID: "com.adobe.accmac")
        let uninstaller = uninstaller(mac)
        try await scanned(uninstaller)
        let app = try #require(uninstaller.apps.first)

        uninstaller.open(app)
        uninstaller.toggle(helper.path)
        uninstaller.askToUninstall()
        uninstaller.confirm()
        try await waitUntilDone(uninstaller)

        #expect(!mac.exists(main))
        #expect(mac.exists(helper))
        #expect(uninstaller.apps.map(\.name) == ["Core Sync"])
    }

    @Test func anOpenAppCantBeUninstalled() async throws {
        let mac = try FakeMac()
        try mac.app("Figma.app", bundleID: "com.figma.Desktop")
        let uninstaller = uninstaller(mac, running: ["com.figma.desktop"])
        try await scanned(uninstaller)
        let app = try #require(uninstaller.apps.first)

        uninstaller.open(app)

        #expect(uninstaller.isRunning(app))
        #expect(!uninstaller.canUninstall)
        uninstaller.askToUninstall()
        #expect(uninstaller.question == nil)
    }

    @Test func aCancelledPasswordDialogDeletesNothing() async throws {
        let mac = try FakeMac()
        let appURL = try mac.app("Zoom.app", bundleID: "us.zoom.xos")
        let prefs = try mac.file("Library/Preferences/us.zoom.xos.plist")
        try mac.file("LaunchDaemons/us.zoom.xos.daemon.plist", in: mac.macLibrary)
        let uninstaller = uninstaller(mac, admin: { _, _ in .cancelled })
        try await scanned(uninstaller)
        let app = try #require(uninstaller.apps.first)

        uninstaller.open(app)
        uninstaller.askToUninstall()
        guard case .uninstall(_, _, _, let needsPassword) = uninstaller.question else {
            Issue.record("No question")
            return
        }
        #expect(needsPassword)
        uninstaller.confirm()
        try await waitUntilDone(uninstaller)

        #expect(mac.exists(appURL))
        #expect(mac.exists(prefs))
        #expect(uninstaller.outcome == "Nothing was deleted")
        #expect(uninstaller.apps.count == 1)
    }

    @Test func pathsOutsideTheAllowedPlacesNeverReachTheAdministrator() {
        let paths = Uninstaller.adminPaths([URL(fileURLWithPath: "/Applications/Figma.app"),
                                            URL(fileURLWithPath: "/Users/someone/Library/x"),
                                            URL(fileURLWithPath: "/Library/LaunchDaemons/a.plist")])
        #expect(paths == ["/Applications/Figma.app", "/Library/LaunchDaemons/a.plist"])
    }
}
