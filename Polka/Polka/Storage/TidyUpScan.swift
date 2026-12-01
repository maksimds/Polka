import Foundation

// Tidy Up (FR-29, CL-5): the kinds of junk that build up in your own Library, where
// each lives, what's left alone, and how much room each takes. Only your own Library:
// nothing here needs admin rights. Reading only; moving things to the Trash is the
// App layer's (`TidyUp`).

/// A kind of junk Tidy Up looks for, one row in its list.
enum TidyUpCategory: String, CaseIterable, Identifiable, Sendable {
    case caches
    case logs
    case crashReports
    case xcode
    case mailDownloads
    case iosBackups
    /// Shown with its size and its own Empty Trash, never checked: what Tidy Up
    /// removes goes there.
    case trash

    var id: String { rawValue }

    var title: String {
        switch self {
        case .caches: return "User Caches"
        case .logs: return "Logs"
        case .crashReports: return "Crash Reports"
        case .xcode: return "Xcode Junk"
        case .mailDownloads: return "Mail Downloads"
        case .iosBackups: return "iOS Backups"
        case .trash: return "Trash"
        }
    }

    /// What it is, in a few words, under or beside the title.
    var note: String {
        switch self {
        case .caches: return "Apps make these again when they need them"
        case .logs: return "Records apps keep of what they did"
        case .crashReports: return "Reports from apps that quit unexpectedly"
        case .xcode: return "Build files and device support Xcode makes again"
        case .mailDownloads: return "Copies of attachments you opened in Mail"
        case .iosBackups: return "Backups of an iPhone or iPad, which can't be made again"
        case .trash: return "Deleted for good when you empty it"
        }
    }

    var symbol: String {
        switch self {
        case .caches: return "shippingbox"
        case .logs: return "doc.text"
        case .crashReports: return "exclamationmark.triangle"
        case .xcode: return "hammer"
        case .mailDownloads: return "paperclip"
        case .iosBackups: return "iphone"
        case .trash: return "trash"
        }
    }

    /// Checked when first found. Backups can't be made again, so they wait to be
    /// picked; the Trash isn't checked at all.
    var isCheckedAtFirst: Bool {
        switch self {
        case .iosBackups, .trash: return false
        default: return true
        }
    }

    /// The folders, inside your home folder, whose contents are this kind's junk.
    /// Each thing directly inside one is an item, moved to the Trash whole.
    var folders: [String] {
        switch self {
        case .caches: return ["Library/Caches"]
        case .logs: return ["Library/Logs"]
        case .crashReports: return ["Library/Logs/DiagnosticReports"]
        case .xcode:
            return ["Library/Developer/Xcode/DerivedData",
                    "Library/Developer/Xcode/iOS DeviceSupport",
                    "Library/Developer/Xcode/watchOS DeviceSupport",
                    "Library/Developer/Xcode/tvOS DeviceSupport",
                    "Library/Developer/Xcode/visionOS DeviceSupport",
                    "Library/Developer/CoreSimulator/Caches"]
        case .mailDownloads: return ["Library/Containers/com.apple.mail/Data/Library/Mail Downloads"]
        case .iosBackups: return ["Library/Application Support/MobileSync/Backup"]
        case .trash: return [".Trash"]
        }
    }
}

/// An app that's running, by what its files are usually named after.
struct TidyUpRunningApp: Hashable, Sendable {
    let bundleID: String?
    let name: String?
}

/// What Tidy Up found of one kind.
struct TidyUpFinding: Sendable, Equatable {
    let category: TidyUpCategory
    /// The things to move to the Trash, each directly inside one of the kind's folders.
    let items: [URL]
    /// The room they take on disk, in bytes.
    let bytes: Int64
    /// A folder couldn't be read: macOS keeps it from apps without Full Disk Access.
    let needsFullDiskAccess: Bool
    /// Left alone for now: Xcode's files while Xcode is open.
    let isInUse: Bool

    var isEmpty: Bool { items.isEmpty }
}

/// Looks through your Library for each kind of junk.
struct TidyUpScan: Sendable {
    let home: URL
    let runningApps: Set<TidyUpRunningApp>

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser, runningApps: Set<TidyUpRunningApp>) {
        self.home = home
        self.runningApps = runningApps
    }

    /// Xcode's bundle ID, whose files are left alone while it's open.
    static let xcodeBundleID = "com.apple.dt.Xcode"

    /// Caches left alone whatever runs: macOS's own (`com.apple.…`), which its
    /// services use all the time and some of which it won't let go of, and iCloud's.
    static func isSystemCache(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasPrefix("com.apple.") || lower == "cloudkit" || lower == "familycircle"
            || lower == "geoservices" || lower == "com.crashlytics.data"
    }

    /// Parts of a bundle ID too common to say which app a folder belongs to.
    private static let commonIDParts: Set<String> = ["com", "org", "net", "io", "co", "app", "apps", "mac", "macos", "apple", "de", "uk", "dev"]

    /// True when `name`, a folder or file in Caches or Logs, belongs to a running app:
    /// it's the app's bundle ID or name, starts with its bundle ID, or is a part of
    /// it, such as "Google" for `com.google.Chrome`. Those are left alone, since an
    /// app keeps its caches and logs open while it runs.
    static func belongsToRunningApp(_ name: String, _ apps: Set<TidyUpRunningApp>) -> Bool {
        let lower = name.lowercased()
        for app in apps {
            if let appName = app.name?.lowercased(), !appName.isEmpty, lower == appName {
                return true
            }
            guard let id = app.bundleID?.lowercased(), !id.isEmpty else { continue }
            if lower == id || lower.hasPrefix(id + ".") {
                return true
            }
            let parts = id.split(separator: ".").map(String.init).filter { !commonIDParts.contains($0) }
            if parts.contains(lower) {
                return true
            }
        }
        return false
    }

    var isXcodeRunning: Bool {
        runningApps.contains { $0.bundleID == Self.xcodeBundleID }
    }

    /// Every kind, in the list's order.
    func findings(isCancelled: () -> Bool = { false }) -> [TidyUpFinding] {
        TidyUpCategory.allCases.compactMap { category in
            isCancelled() ? nil : finding(for: category, isCancelled: isCancelled)
        }
    }

    func finding(for category: TidyUpCategory, isCancelled: () -> Bool = { false }) -> TidyUpFinding {
        let isInUse = category == .xcode && isXcodeRunning
        var items: [URL] = []
        var bytes: Int64 = 0
        var needsAccess = false
        for folder in category.folders {
            let url = home.appendingPathComponent(folder, isDirectory: true)
            let entries: [URL]
            do {
                entries = try FileManager.default.contentsOfDirectory(at: url,
                                                                       includingPropertiesForKeys: nil,
                                                                       options: [])
            } catch {
                if Self.isPermissionError(error) { needsAccess = true }
                continue
            }
            for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                if isCancelled() { break }
                guard isItem(entry.lastPathComponent, of: category) else { continue }
                items.append(entry)
                bytes += Self.allocatedSize(of: entry, isCancelled: isCancelled)
            }
        }
        return TidyUpFinding(category: category,
                             items: isInUse ? [] : items,
                             bytes: bytes,
                             needsFullDiskAccess: needsAccess,
                             isInUse: isInUse && !items.isEmpty)
    }

    /// Whether a thing in one of the kind's folders counts as its junk.
    func isItem(_ name: String, of category: TidyUpCategory) -> Bool {
        if name == ".DS_Store" || name == ".localized" { return false }
        switch category {
        case .caches:
            return !Self.isSystemCache(name) && !Self.belongsToRunningApp(name, runningApps)
        case .logs:
            // Crash reports are a kind of their own.
            return name != "DiagnosticReports" && !Self.belongsToRunningApp(name, runningApps)
        default:
            return true
        }
    }

    /// The room a file or folder takes on disk, everything inside included, without
    /// following links.
    static func allocatedSize(of url: URL, isCancelled: () -> Bool = { false }) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isDirectoryKey, .isSymbolicLinkKey]
        guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return 0 }
        if values.isSymbolicLink == true || values.isDirectory != true {
            return Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        var total: Int64 = 0
        guard let enumerator = FileManager.default.enumerator(at: url,
                                                              includingPropertiesForKeys: keys,
                                                              options: [],
                                                              errorHandler: { _, _ in true }) else { return 0 }
        for case let file as URL in enumerator {
            if isCancelled() { break }
            guard let values = try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey]) else { continue }
            total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        return total
    }

    /// macOS refusing to let Polka read a folder, rather than the folder not being there.
    static func isPermissionError(_ error: Error) -> Bool {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain, error.code == NSFileReadNoPermissionError { return true }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError,
           underlying.domain == NSPOSIXErrorDomain,
           underlying.code == Int(EPERM) || underlying.code == Int(EACCES) {
            return true
        }
        return error.domain == NSPOSIXErrorDomain && (error.code == Int(EPERM) || error.code == Int(EACCES))
    }
}
