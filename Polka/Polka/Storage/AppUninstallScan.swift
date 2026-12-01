import Foundation

// Clean's Uninstaller (FR-29): the apps you've installed, and the files each leaves
// in a Library, which an uninstall deletes with it, for good, as CleanMyMac does.
// Reading only; deleting is the App layer's (`Uninstaller`). No AppKit here.

/// An app in /Applications or ~/Applications.
struct InstalledApp: Identifiable, Sendable, Equatable {
    let url: URL
    /// The name Finder shows, without ".app".
    let name: String
    let bundleID: String
    let version: String?
    /// The app belongs to another account (root, for most App Store and installer
    /// apps), so deleting it takes an administrator's password.
    let needsAdmin: Bool
    /// Apps grouped under this one, uninstalled with it: Creative Cloud's helpers
    /// (`grouped`). Empty for most apps.
    var parts: [InstalledApp] = []

    var id: String { url.path }
}

/// Where a leftover lives, one row title on the app's page.
enum AppLeftoverKind: String, CaseIterable, Sendable {
    case applicationSupport
    case caches
    case preferences
    case containers
    case groupContainers
    case applicationScripts
    case savedState
    case logs
    case httpStorage
    case webKit
    case cookies
    case launchAgents
    case launchDaemons
    case helperTools

    var title: String {
        switch self {
        case .applicationSupport: return "Application Support"
        case .caches: return "Caches"
        case .preferences: return "Preferences"
        case .containers: return "Container"
        case .groupContainers: return "Group Container"
        case .applicationScripts: return "Application Scripts"
        case .savedState: return "Saved State"
        case .logs: return "Logs"
        case .httpStorage: return "Web Data"
        case .webKit: return "WebKit Data"
        case .cookies: return "Cookies"
        case .launchAgents: return "Launch Agent"
        case .launchDaemons: return "Launch Daemon"
        case .helperTools: return "Helper Tool"
        }
    }

    var symbol: String {
        switch self {
        case .applicationSupport: return "folder"
        case .caches: return "shippingbox"
        case .preferences: return "gearshape"
        case .containers, .groupContainers: return "cube"
        case .applicationScripts: return "applescript"
        case .savedState: return "macwindow"
        case .logs: return "doc.text"
        case .httpStorage, .webKit, .cookies: return "globe"
        case .launchAgents, .launchDaemons, .helperTools: return "gearshape.2"
        }
    }

    /// The folder, inside a Library, whose contents are looked through.
    var folder: String {
        switch self {
        case .applicationSupport: return "Application Support"
        case .caches: return "Caches"
        case .preferences: return "Preferences"
        case .containers: return "Containers"
        case .groupContainers: return "Group Containers"
        case .applicationScripts: return "Application Scripts"
        case .savedState: return "Saved Application State"
        case .logs: return "Logs"
        case .httpStorage: return "HTTPStorages"
        case .webKit: return "WebKit"
        case .cookies: return "Cookies"
        case .launchAgents: return "LaunchAgents"
        case .launchDaemons: return "LaunchDaemons"
        case .helperTools: return "PrivilegedHelperTools"
        }
    }

    /// Looked for in your own Library.
    static let inYourLibrary: [AppLeftoverKind] = [.applicationSupport, .caches, .preferences, .containers,
                                                    .groupContainers, .applicationScripts, .savedState, .logs,
                                                    .httpStorage, .webKit, .cookies, .launchAgents]
    /// Looked for in the Mac's Library, /Library, shared by every account. Deleted
    /// with an administrator's password.
    static let inMacLibrary: [AppLeftoverKind] = [.applicationSupport, .caches, .preferences,
                                                   .launchAgents, .launchDaemons, .helperTools]

    /// Found by the app's name as well as its bundle ID: a folder named "Figma" in
    /// Application Support. Only in your own Library, and unchecked at first, since
    /// another app could use the same name.
    var isFoundByName: Bool {
        self == .applicationSupport || self == .caches || self == .logs
    }

    /// Other apps' data, which macOS keeps from Polka without Full Disk Access.
    var isOtherAppsData: Bool {
        self == .containers || self == .groupContainers
    }
}

/// A file or folder an app left in a Library.
struct AppLeftover: Identifiable, Sendable, Equatable {
    let url: URL
    let kind: AppLeftoverKind
    /// In the Mac's Library (/Library): deleted with an administrator's password.
    let isInMacLibrary: Bool
    /// Named after the app rather than its bundle ID: unchecked at first.
    let isFoundByName: Bool

    var id: String { url.path }
}

/// Finds apps and their leftovers.
struct AppUninstallScan: Sendable {
    let home: URL
    /// /Library, swapped for a throwaway folder in tests.
    let macLibrary: URL
    /// Where apps are looked for.
    let appFolders: [URL]
    /// Polka's own bundle ID, left out of the list.
    let ownBundleID: String?

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
         macLibrary: URL = URL(fileURLWithPath: "/Library", isDirectory: true),
         appFolders: [URL]? = nil,
         ownBundleID: String? = Bundle.main.bundleIdentifier) {
        self.home = home
        self.macLibrary = macLibrary
        self.appFolders = appFolders ?? [URL(fileURLWithPath: "/Applications", isDirectory: true),
                                         home.appendingPathComponent("Applications", isDirectory: true)]
        self.ownBundleID = ownBundleID
    }

    // MARK: - Apps

    /// Every app you've installed, A to Z: those in the app folders, however deep
    /// (`/Applications/Utilities/Adobe Creative Cloud/ACC/Creative Cloud.app`), and
    /// those `alsoAt`, the apps Spotlight knows, wherever `isInstallPlace` allows (an
    /// app kept on the Desktop). Not Apple's own apps, which macOS keeps or would put
    /// back, and not Polka. Two copies of one app (two Pythons' IDLE) are both listed.
    func apps(alsoAt candidates: [URL] = []) -> [InstalledApp] {
        var urls: [URL] = []
        for folder in appFolders { collectApps(in: folder, depth: 0, into: &urls) }
        urls += candidates.filter { isInstallPlace($0.standardizedFileURL.path) }
        var found: [InstalledApp] = []
        var seen = Set<String>()
        for url in urls {
            let path = url.standardizedFileURL.path
            guard seen.insert(path).inserted, let app = app(at: URL(fileURLWithPath: path, isDirectory: true)) else { continue }
            found.append(app)
        }
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Groups an app family's helpers under its main app (FR-29, at the user's
    /// request): apps two or more folders deep in the same top folder of an app
    /// folder, from one vendor (the first two parts of the bundle ID, `com.adobe`),
    /// such as Creative Cloud's in `/Applications/Utilities`. The main app is the one
    /// whose name its own vendor folder's name holds ("Creative Cloud" in "Adobe
    /// Creative Cloud"); a family without one stays apart. Word and Teams, both
    /// Microsoft's but directly in /Applications, are never grouped.
    func grouped(_ apps: [InstalledApp]) -> [InstalledApp] {
        let roots = appFolders.map { $0.standardizedFileURL.path }
        // The app folder an app is in, and the folders between it and the app.
        func place(_ app: InstalledApp) -> (root: String, folders: [String])? {
            let path = app.url.standardizedFileURL.path
            guard let root = roots.first(where: { path.hasPrefix($0 + "/") }) else { return nil }
            let parts = path.dropFirst(root.count + 1).split(separator: "/").map(String.init)
            return (root, Array(parts.dropLast()))
        }
        var families: [String: [Int]] = [:]
        for (index, app) in apps.enumerated() {
            guard let place = place(app), place.folders.count >= 2 else { continue }
            let vendor = app.bundleID.lowercased().split(separator: ".").prefix(2).joined(separator: ".")
            families[[place.root, place.folders[0], vendor].joined(separator: "\n"), default: []].append(index)
        }
        var mainOf: [Int: Int] = [:]
        for indices in families.values where indices.count >= 2 {
            let mains = indices.filter { index in
                guard let folders = place(apps[index])?.folders else { return false }
                return folders[1].localizedCaseInsensitiveContains(apps[index].name)
            }
            guard let main = mains.max(by: { apps[$0].name.count < apps[$1].name.count }) else { continue }
            for index in indices where index != main { mainOf[index] = main }
        }
        return apps.indices.filter { mainOf[$0] == nil }.map { index in
            var app = apps[index]
            app.parts = apps.indices.filter { mainOf[$0] == index }.map { apps[$0] }
            return app
        }
    }

    /// How many folders deep apps are looked for in an app folder.
    static let appFolderDepth = 4

    private func collectApps(in folder: URL, depth: Int, into urls: inout [URL]) {
        for url in Self.contents(of: folder) {
            if url.pathExtension.lowercased() == "app" {
                urls.append(url)
            } else if depth < Self.appFolderDepth, Self.isPlainFolder(url) {
                collectApps(in: url, depth: depth + 1, into: &urls)
            }
        }
    }

    /// Where an app Spotlight found counts as installed by you: in an app folder, or
    /// in your home folder outside its Library. Not inside another app or package,
    /// not in a hidden folder (the Trash), and not something Xcode built.
    func isInstallPlace(_ path: String) -> Bool {
        guard path.lowercased().hasSuffix(".app") else { return false }
        let homePath = home.standardizedFileURL.path
        let roots = appFolders.map { $0.standardizedFileURL.path } + [homePath]
        guard let root = roots.first(where: { path.hasPrefix($0 + "/") }) else { return false }
        if root == homePath, path.hasPrefix(homePath + "/Library/") { return false }
        let inside = path.dropFirst(root.count + 1).split(separator: "/").map(String.init)
        // The folders between the root and the app.
        for part in inside.dropLast() {
            let lower = part.lowercased()
            if part.hasPrefix(".") || lower.hasSuffix(".app") || lower.hasSuffix(".framework")
                || lower.hasSuffix(".bundle") || lower.hasSuffix(".appbundle") {
                return false
            }
        }
        return !path.contains("/Build/Products/")
    }

    func app(at url: URL) -> InstalledApp? {
        // A link to an app isn't the app: deleting it would leave the app.
        guard let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey]),
              values.isSymbolicLink != true, values.isDirectory == true else { return nil }
        let plist = url.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let bundleID = info["CFBundleIdentifier"] as? String,
              Self.isUsableBundleID(bundleID) else { return nil }
        let lower = bundleID.lowercased()
        if lower.hasPrefix("com.apple.") { return nil }
        if let ownBundleID, lower == ownBundleID.lowercased() { return nil }
        let version = (info["CFBundleShortVersionString"] as? String) ?? (info["CFBundleVersion"] as? String)
        return InstalledApp(url: url,
                            name: url.deletingPathExtension().lastPathComponent,
                            bundleID: bundleID,
                            version: version,
                            needsAdmin: Self.needsAdmin(url))
    }

    /// A bundle ID with at least two parts, so matching files by it can't sweep up
    /// whole folders of things ("com" alone would match half a Library).
    static func isUsableBundleID(_ id: String) -> Bool {
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count >= 2 && !parts.contains(where: \.isEmpty) && !id.contains("/")
    }

    /// Deleting the app takes an administrator: it belongs to another account, or its
    /// folder or contents can't be changed by you.
    static func needsAdmin(_ app: URL) -> Bool {
        let manager = FileManager.default
        guard let attributes = try? manager.attributesOfItem(atPath: app.path),
              let owner = attributes[.ownerAccountID] as? NSNumber else { return true }
        if owner.uint32Value != getuid() { return true }
        if !manager.isWritableFile(atPath: app.deletingLastPathComponent().path) { return true }
        let contents = app.appendingPathComponent("Contents").path
        return manager.fileExists(atPath: contents) && !manager.isWritableFile(atPath: contents)
    }

    private static func contents(of folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder,
                                                      includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                                      options: [.skipsHiddenFiles])) ?? []
    }

    private static func isPlainFolder(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]) else { return false }
        return values.isDirectory == true && values.isSymbolicLink != true && values.isPackage != true
    }

    // MARK: - Leftovers

    /// What's in each Library folder leftovers are looked for in, read once for every
    /// app. Only names: listing Containers doesn't make macOS ask, reading inside does.
    struct LibraryIndex: Sendable {
        /// Per Library (your own, then the Mac's), per kind, the names inside.
        fileprivate let yours: [AppLeftoverKind: [String]]
        fileprivate let mac: [AppLeftoverKind: [String]]
        fileprivate let byHost: [String]
    }

    func libraryIndex() -> LibraryIndex {
        let library = home.appendingPathComponent("Library", isDirectory: true)
        var yours: [AppLeftoverKind: [String]] = [:]
        for kind in AppLeftoverKind.inYourLibrary {
            yours[kind] = Self.names(in: library.appendingPathComponent(kind.folder, isDirectory: true))
        }
        var mac: [AppLeftoverKind: [String]] = [:]
        for kind in AppLeftoverKind.inMacLibrary {
            mac[kind] = Self.names(in: macLibrary.appendingPathComponent(kind.folder, isDirectory: true))
        }
        let byHost = Self.names(in: library.appendingPathComponent("Preferences/ByHost", isDirectory: true))
        return LibraryIndex(yours: yours, mac: mac, byHost: byHost)
    }

    private static func names(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0 != ".DS_Store" && $0 != ".localized" }
            .sorted()
    }

    /// What `app` left in either Library. `otherBundleIDs` are the other installed
    /// apps', so a file that belongs to one of them more closely stays: uninstalling
    /// Chrome (`com.google.Chrome`) leaves Chrome Canary's `com.google.Chrome.canary`.
    func leftovers(of app: InstalledApp, in index: LibraryIndex, otherBundleIDs: [String]) -> [AppLeftover] {
        let library = home.appendingPathComponent("Library", isDirectory: true)
        let others = otherBundleIDs.map { $0.lowercased() }.filter { $0 != app.bundleID.lowercased() }
        var found: [AppLeftover] = []
        for kind in AppLeftoverKind.inYourLibrary {
            let folder = library.appendingPathComponent(kind.folder, isDirectory: true)
            for name in index.yours[kind] ?? [] {
                if Self.matches(name, bundleID: app.bundleID, kind: kind, otherBundleIDs: others) {
                    found.append(AppLeftover(url: folder.appendingPathComponent(name), kind: kind,
                                             isInMacLibrary: false, isFoundByName: false))
                } else if kind.isFoundByName, Self.matchesName(name, app.name) {
                    found.append(AppLeftover(url: folder.appendingPathComponent(name), kind: kind,
                                             isInMacLibrary: false, isFoundByName: true))
                }
            }
            if kind == .preferences {
                let byHost = folder.appendingPathComponent("ByHost", isDirectory: true)
                for name in index.byHost where Self.matches(name, bundleID: app.bundleID, kind: kind, otherBundleIDs: others) {
                    found.append(AppLeftover(url: byHost.appendingPathComponent(name), kind: kind,
                                             isInMacLibrary: false, isFoundByName: false))
                }
            }
        }
        // Clean's protected locations stay, whatever matches their names.
        found.removeAll { CleanProtection.verdict(for: $0.url, home: home, isUbiquitous: { _ in false }).isProtected }
        for kind in AppLeftoverKind.inMacLibrary {
            let folder = macLibrary.appendingPathComponent(kind.folder, isDirectory: true)
            for name in index.mac[kind] ?? []
            where Self.matches(name, bundleID: app.bundleID, kind: kind, otherBundleIDs: others) {
                found.append(AppLeftover(url: folder.appendingPathComponent(name), kind: kind,
                                         isInMacLibrary: true, isFoundByName: false))
            }
        }
        return found
    }

    /// A file or folder named by the bundle ID: the ID itself, or the ID followed by a
    /// dot and more (`com.figma.Desktop.plist`, `com.figma.Desktop.savedState`, an
    /// extension's `com.figma.Desktop.helper`). Group containers also go by
    /// `group.<ID>` and `<team>.<ID>`. Case doesn't count, as on a Mac's disk. A name
    /// that's another installed app's ID, or starts with it, is that app's.
    static func matches(_ name: String, bundleID: String, kind: AppLeftoverKind, otherBundleIDs: [String]) -> Bool {
        let lower = name.lowercased()
        let id = bundleID.lowercased()
        func isOwn(_ text: String) -> Bool { text == id || text.hasPrefix(id + ".") }
        var isMatch = isOwn(lower)
        if !isMatch, kind == .groupContainers {
            if lower.hasPrefix("group.") { isMatch = isOwn(String(lower.dropFirst("group.".count))) }
            // "<team ID>.<bundle ID>", the team ID being ten letters and digits.
            if !isMatch, let dot = lower.firstIndex(of: "."), lower.distance(from: lower.startIndex, to: dot) == 10 {
                isMatch = isOwn(String(lower[lower.index(after: dot)...]))
            }
        }
        guard isMatch else { return false }
        return !otherBundleIDs.contains { other in
            other.hasPrefix(id + ".") && (lower.contains(other + ".") || lower.hasSuffix(other))
        }
    }

    /// A folder named exactly as the app, case aside.
    static func matchesName(_ name: String, _ appName: String) -> Bool {
        !appName.isEmpty && name.compare(appName, options: [.caseInsensitive]) == .orderedSame
    }

    // MARK: - Deleting as administrator

    /// The Mac's Library folders a leftover may be deleted from as administrator.
    static let adminLibraryFolders: [String] = AppLeftoverKind.inMacLibrary.map { "/Library/" + $0.folder }

    /// Whether `path`, written in full with links resolved, may be deleted with an
    /// administrator's password: an app directly inside /Applications or a folder in
    /// it, or something directly inside one of the Mac's Library folders leftovers are
    /// found in. Nothing else, whatever asks, since it's deleted as root.
    static func isSafeAdminTarget(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard path.hasPrefix("/"), !parts.dropFirst().contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }),
              let last = parts.last else { return false }
        if parts.count >= 3, parts[1] == "Applications" {
            // /Applications/X.app, or one in folders inside it, as deep as apps are
            // looked for there, but never one inside another app.
            let folders = parts.dropFirst(2).dropLast()
            return folders.count <= appFolderDepth
                && !folders.contains { $0.lowercased().hasSuffix(".app") }
                && last.lowercased().hasSuffix(".app") && last.count > 4
        }
        let parent = parts.dropLast().joined(separator: "/")
        return adminLibraryFolders.contains(parent)
    }

    /// `text` in single quotes for the shell, any single quote inside written as
    /// `'\''`, so a name can never be read as a command.
    static func shellQuoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The command run as administrator: unloads the launch daemons among `paths`
    /// (a running one would otherwise keep going until the Mac restarts), then deletes
    /// every path.
    static func adminCommand(deleting paths: [String]) -> String {
        let daemons = paths.filter { $0.hasPrefix("/Library/LaunchDaemons/") }
        let unload = daemons.map { "/bin/launchctl bootout system \(shellQuoted($0)) 2>/dev/null; " }.joined()
        return unload + "/bin/rm -rf -- " + paths.map(shellQuoted).joined(separator: " ")
    }
}
