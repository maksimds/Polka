import Foundation

// Clean's protected locations (FR-29): the places in your home folder that Clean
// never moves to the Trash or deletes, whatever is picked, after CleanMyMac's Safety
// Database. One list for every part of Clean: Explorer refuses them, and Tidy Up and
// the Uninstaller leave them out even if a rule of theirs would match. Also which
// files are synced to a cloud, so removing them removes them from every device.

enum CleanProtection {
    enum Verdict: Equatable {
        case allowed
        /// Allowed, but it's in a synced folder: removing it removes it from the
        /// cloud and every device signed in to it.
        case synced(service: String)
        /// Never removed. `reason` says why, in a few words for a menu.
        case protected(reason: String)

        var isProtected: Bool {
            if case .protected = self { return true }
            return false
        }
    }

    /// A protected location, relative to your home folder.
    struct Place {
        let path: String
        /// What's inside may go (Preferences' files, a Cache folder); only the
        /// folder itself stays. Otherwise everything inside is protected too.
        let isFolderOnly: Bool
        let reason: String

        static func whole(_ path: String, _ reason: String) -> Place {
            Place(path: path, isFolderOnly: false, reason: reason)
        }

        static func folder(_ path: String, _ reason: String) -> Place {
            Place(path: path, isFolderOnly: true, reason: reason)
        }
    }

    static let mainFolder = "One of your main folders"
    static let appleData = "Holds data macOS and Apple's apps use"

    /// Kept, with everything inside them.
    static let places: [Place] = [
        .whole("Library/Keychains", "Holds your passwords"),
        .whole("Library/Accounts", "Holds your accounts"),
        .whole("Library/Mail", "Holds your mail"),
        .whole("Library/Messages", "Holds your messages"),
        .whole("Library/Calendars", "Holds your calendars"),
        .whole("Library/Reminders", "Holds your reminders"),
        .whole("Library/Safari", "Holds Safari's bookmarks and history"),
        .whole("Library/Application Support/AddressBook", "Holds your contacts"),
        .whole("Library/Application Support/CallHistoryDB", "Holds your call history"),
        .whole("Library/Application Support/com.apple.TCC", "Holds what each app may do"),
        .whole("Library/Application Support/Knowledge", appleData),
        .whole("Library/Application Support/FileProvider", appleData),
        .whole("Library/FileProvider", appleData),
        .whole("Library/Daemon Containers", appleData),
        .whole("Library/Biome", appleData),
        .whole("Library/IdentityServices", appleData),
        .whole("Library/Sharing", appleData),
        .whole("Library/Passes", "Holds your Wallet passes"),
        .whole("Library/StickiesDatabase", "Holds your stickies"),
        .whole("Library/Autosave Information", "Holds documents you haven't saved"),
        .whole("Library/KeyboardServices", "Holds your text replacements"),
        .whole("Library/Spelling", "Holds words you taught your Mac"),
        .whole("Library/Shortcuts", "Holds your shortcuts"),
        .whole("Library/HomeKit", "Holds your Home"),
        .whole("Library/Finance", "Holds Wallet's data"),
        .whole("Library/FinanceBackup", "Holds Wallet's data"),
        .whole("Library/Photos", "Holds data Photos uses"),
        .whole("Library/Metadata", "Holds what Spotlight knows"),
        .whole("Pictures/Photos Library.photoslibrary", "Holds your photo library"),
        .whole("Music/Music/Music Library.musiclibrary", "Holds your music library"),
        .whole(".ssh", "Holds your SSH keys"),
        .whole(".gnupg", "Holds your encryption keys"),
        .whole(".Trash", "The Trash"),
        // Kept as folders; what's in them may go, and Clean's other parts say so.
        .folder("Library", mainFolder),
        .folder("Library/Application Support", "Holds every app's data"),
        .folder("Library/Caches", "Where apps keep their caches"),
        .folder("Library/Preferences", "Holds every app's settings"),
        .folder("Library/Containers", "Holds every app's data"),
        .folder("Library/Group Containers", "Holds every app's data"),
        .folder("Library/Application Scripts", "Holds every app's scripts"),
        .folder("Library/Saved Application State", "Holds every app's open windows"),
        .folder("Library/LaunchAgents", "Holds what starts when you log in"),
        .folder("Library/Logs", "Where apps keep their logs"),
        .folder("Library/Developer", "Holds Xcode's files"),
        .folder("Library/Fonts", "Holds fonts you installed"),
        .folder("Library/Audio", "Holds sounds and audio plug-ins"),
        .folder("Library/Internet Plug-Ins", "Holds browser plug-ins"),
        .folder("Library/PreferencePanes", "Holds settings panes apps added"),
        .folder("Library/Services", "Holds services you added"),
        .folder("Library/Dictionaries", "Holds dictionaries you added"),
        .folder("Library/Screen Savers", "Holds screen savers you added"),
        .folder("Library/Scripts", "Holds your scripts"),
        .folder("Library/Workflows", "Holds your workflows"),
        .folder("Library/HTTPStorages", "Holds every app's web data"),
        .folder("Library/WebKit", "Holds every app's web data"),
        .folder("Library/Cookies", "Holds every app's cookies"),
        .folder("Library/Mobile Documents", "Holds iCloud Drive"),
        .folder("Library/CloudStorage", "Holds your cloud storage"),
        .folder("Desktop", mainFolder),
        .folder("Documents", mainFolder),
        .folder("Downloads", mainFolder),
        .folder("Pictures", mainFolder),
        .folder("Movies", mainFolder),
        .folder("Music", mainFolder),
        .folder("Public", mainFolder),
        .folder("Applications", mainFolder),
        .folder("Sites", mainFolder),
        .folder("Dropbox", "Holds your Dropbox"),
    ]

    /// macOS's own folders directly in your Library, kept whole: what's in them is
    /// macOS's, or yours kept by it. Any `com.apple.…` folder there is too.
    static let appleLibraryFolders: Set<String> = [
        "accessibility", "applemediaservices", "assistant", "assistants", "callservices",
        "colorpickers", "colors", "compositions", "containermanager", "corefollowup", "des",
        "datadeliveryservices", "donotdisturb", "duetexpertcenter", "family", "favorites",
        "fontcollections", "frontboard", "gamekit", "input methods", "intelligenceplatform",
        "intents", "keyboard", "keyboard layouts", "languagemodeling", "lockdownmode", "maps",
        "mobiledevice", "news", "pdf services", "personalizationportrait", "personas", "printers",
        "privatecloudcompute", "pubsub", "safarisafebrowsing", "safarisandboxbroker",
        "saved searches", "sounds", "speech", "spotlight", "staging", "statuskit", "suggestions",
        "syncedpreferences", "translation", "trial", "uikitsystem", "unifiedassetframework",
        "voices", "weather", "homeenergyd", "studentd", "contacts", "notes",
    ]

    /// In these folders, what's named for Apple (`com.apple.Notes`,
    /// `group.com.apple.notes`, `243LU875E5.groups.com.apple.podcasts`) is Apple's
    /// apps' data and kept whole: Notes, Mail and Photos keep your own things there.
    static let appleNamedIn: Set<String> = ["library/containers", "library/group containers",
                                            "library/application scripts"]

    /// Libraries kept whole wherever they are, by their kind.
    static let libraryExtensions: [String: String] = [
        "photoslibrary": "Holds a photo library",
        "musiclibrary": "Holds a music library",
        "tvlibrary": "Holds a TV library",
        "photoboothlibrary": "Holds Photo Booth's pictures",
    ]

    /// Inside a kept place, but Clean may tidy them: Tidy Up's Mail Downloads, copies
    /// Mail made of attachments you opened.
    static let exceptions: [String] = [
        "Library/Containers/com.apple.mail/Data/Library/Mail Downloads",
    ]

    /// Whether Clean may remove `url`, and what to say. Paths outside `home` are
    /// allowed here; the Uninstaller's admin rules (`AppUninstallScan.isSafeAdminTarget`)
    /// cover those. Case doesn't count, as on a Mac's disk. `isUbiquitous` says whether
    /// iCloud syncs a file (a Desktop and Documents in iCloud), asked of the disk by
    /// default.
    static func verdict(for url: URL, home: URL,
                        isUbiquitous: (URL) -> Bool = Self.liveIsUbiquitous) -> Verdict {
        // Paths as written: standardizing rewrites some only when they exist
        // (/private/var to /var), which would part a missing file from its home. A
        // ".." is refused below instead of being resolved.
        let path = url.path
        let homePath = home.path
        if path == homePath { return .protected(reason: "Your home folder") }
        guard path.hasPrefix(homePath + "/") else { return .allowed }
        let relative = String(path.dropFirst(homePath.count + 1)).lowercased()
        guard !relative.isEmpty, !relative.split(separator: "/").contains(where: { $0 == ".." }) else {
            return .protected(reason: "Not a place Polka can check")
        }

        if exceptions.contains(where: { relative.hasPrefix($0.lowercased() + "/") }) {
            return .allowed
        }
        let parts = relative.split(separator: "/").map(String.init)
        if parts.count >= 2, parts[0] == "library",
           parts[1].hasPrefix("com.apple.") || appleLibraryFolders.contains(parts[1]) {
            return .protected(reason: appleData)
        }
        // The place itself; something inside a place kept whole; then something that
        // holds a place and would take it along.
        if let place = places.first(where: { $0.path.lowercased() == relative }) {
            return .protected(reason: place.reason)
        }
        if let place = places.first(where: { !$0.isFolderOnly && relative.hasPrefix($0.path.lowercased() + "/") }) {
            return .protected(reason: place.reason)
        }
        if let place = places.first(where: { $0.path.lowercased().hasPrefix(relative + "/") }) {
            return .protected(reason: place.reason)
        }
        // A cloud's own folder: all of iCloud Drive (`com~apple~CloudDocs`), an app's
        // iCloud folder, or a provider's folder in CloudStorage.
        if parts.count == 3, parts[0] == "library", parts[1] == "mobile documents" {
            return .protected(reason: "Holds iCloud Drive")
        }
        if parts.count == 3, parts[0] == "library", parts[1] == "cloudstorage" {
            return .protected(reason: "Holds your cloud storage")
        }
        for (index, part) in parts.enumerated() {
            let folder = parts[..<index].joined(separator: "/")
            if appleNamedIn.contains(folder), part.contains("com.apple.") {
                return .protected(reason: appleData)
            }
            if let dot = part.lastIndex(of: "."),
               let reason = libraryExtensions[String(part[part.index(after: dot)...])] {
                return .protected(reason: reason)
            }
        }

        if let service = syncService(relative: relative, original: path, homePath: homePath) {
            return .synced(service: service)
        }
        return isUbiquitous(url) ? .synced(service: "iCloud Drive") : .allowed
    }

    /// The cloud a file inside a synced folder goes to: "iCloud Drive", or the
    /// provider's name from its folder in CloudStorage ("GoogleDrive-me@x.com" is
    /// "Google Drive").
    private static func syncService(relative: String, original: String, homePath: String) -> String? {
        if relative.hasPrefix("library/mobile documents/") { return "iCloud Drive" }
        if relative.hasPrefix("dropbox/") { return "Dropbox" }
        let cloud = "library/cloudstorage/"
        guard relative.hasPrefix(cloud) else { return nil }
        // The provider's folder as written, not lowercased.
        let rest = original.dropFirst(homePath.count + 1 + cloud.count)
        guard let folder = rest.split(separator: "/").first else { return nil }
        let provider = folder.split(separator: "-").first.map(String.init) ?? String(folder)
        return spaced(provider)
    }

    /// "GoogleDrive" as "Google Drive", "OneDrive" as it is.
    private static func spaced(_ name: String) -> String {
        if name == "OneDrive" { return name }
        var result = ""
        for character in name {
            if character.isUppercase, let last = result.last, last.isLowercase { result.append(" ") }
            result.append(character)
        }
        return result
    }

    static func liveIsUbiquitous(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem == true
    }
}
