import Foundation
import Testing
@testable import Polka

/// Clean's protected locations: what no part of Clean removes, and what it warns
/// about because a cloud syncs it.
struct CleanProtectionTests {
    private let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)

    private func verdict(_ path: String, ubiquitous: Bool = false) -> CleanProtection.Verdict {
        CleanProtection.verdict(for: home.appendingPathComponent(path), home: home, isUbiquitous: { _ in ubiquitous })
    }

    private func isProtected(_ path: String) -> Bool {
        verdict(path).isProtected
    }

    @Test func keepsYourPrivateThingsWithEverythingInside() {
        for path in ["Library/Keychains", "Library/Keychains/login.keychain-db",
                     "Library/Mail/V10/Inbox.mbox", "Library/Messages/chat.db",
                     "Library/Application Support/AddressBook", "Library/Safari/Bookmarks.plist",
                     ".ssh", ".ssh/id_ed25519", ".gnupg/pubring.kbx",
                     "Pictures/Photos Library.photoslibrary", "Pictures/Photos Library.photoslibrary/database",
                     "Desktop/Old/Trip.photoslibrary", "Music/Music/Music Library.musiclibrary"] {
            #expect(isProtected(path), "\(path)")
        }
    }

    @Test func keepsApplesAppsDataButNotOtherApps() {
        #expect(isProtected("Library/Containers/com.apple.Notes"))
        #expect(isProtected("Library/Group Containers/group.com.apple.notes/NoteStore.sqlite"))
        #expect(isProtected("Library/Group Containers/243LU875E5.groups.com.apple.podcasts"))
        #expect(!isProtected("Library/Containers/com.figma.Desktop"))
        #expect(!isProtected("Library/Group Containers/UBF8T346G9.Office"))
        // Mail's copies of opened attachments may be tidied.
        #expect(!isProtected("Library/Containers/com.apple.mail/Data/Library/Mail Downloads/ABC-123"))
        #expect(isProtected("Library/Containers/com.apple.mail/Data/Library/Mail Downloads"))
    }

    @Test func keepsFoldersThatHoldEverythingButLetsTheirContentsGo() {
        for path in ["Library", "Library/Caches", "Library/Preferences", "Library/Application Support",
                     "Library/Containers", "Documents", "Downloads", "Library/Developer"] {
            #expect(isProtected(path), "\(path)")
        }
        for path in ["Library/Caches/com.spotify.client", "Library/Preferences/com.figma.Desktop.plist",
                     "Library/Application Support/Figma", "Documents/Old", "Downloads/setup.dmg",
                     "Library/Developer/Xcode/DerivedData", "old.dmg"] {
            #expect(!isProtected(path), "\(path)")
        }
    }

    @Test func aFolderHoldingSomethingKeptIsKeptToo() {
        // Library holds Keychains; Music/Music holds the music library.
        #expect(verdict("Library") == .protected(reason: CleanProtection.mainFolder))
        #expect(isProtected("Music/Music"))
        #expect(isProtected("Library/Application Support"))
    }

    @Test func theHomeFolderAndTheTrashAreKept() {
        #expect(CleanProtection.verdict(for: home, home: home).isProtected)
        #expect(isProtected(".Trash"))
        #expect(isProtected(".Trash/old.txt"))
    }

    @Test func keepsMacOSsOwnLibraryFolders() {
        for path in ["Library/Autosave Information/Unsaved Doc.rtf", "Library/KeyboardServices/TextReplacements.db",
                     "Library/Shortcuts", "Library/com.apple.iTunesCloud", "Library/Suggestions/x",
                     "Library/Keyboard Layouts", "Library/Fonts"] {
            #expect(isProtected(path), "\(path)")
        }
        // An app's own folder in Library, and a font you installed, may go.
        #expect(!isProtected("Library/Parallels"))
        #expect(!isProtected("Library/Fonts/Inter.ttf"))
        #expect(!isProtected("Library/WebKit/com.figma.Desktop"))
    }

    @Test func caseDoesntCount() {
        #expect(isProtected("library/KEYCHAINS"))
        #expect(isProtected("Library/Containers/COM.APPLE.Notes"))
    }

    @Test func syncedFilesCanGoWithAWarning() {
        #expect(verdict("Library/Mobile Documents/com~apple~CloudDocs/Essay.pages") == .synced(service: "iCloud Drive"))
        #expect(verdict("Library/CloudStorage/GoogleDrive-me@example.com/My Drive/a.pdf") == .synced(service: "Google Drive"))
        #expect(verdict("Library/CloudStorage/OneDrive-Personal/x") == .synced(service: "OneDrive"))
        #expect(verdict("Library/CloudStorage/Dropbox/x") == .synced(service: "Dropbox"))
        #expect(verdict("Dropbox/Shared/x") == .synced(service: "Dropbox"))
        // A Desktop in iCloud.
        #expect(verdict("Desktop/notes.txt", ubiquitous: true) == .synced(service: "iCloud Drive"))
        #expect(verdict("Desktop/notes.txt") == .allowed)
    }

    @Test func aCloudsOwnFolderIsKeptWhole() {
        #expect(isProtected("Library/Mobile Documents"))
        #expect(isProtected("Library/Mobile Documents/com~apple~CloudDocs"))
        #expect(isProtected("Library/CloudStorage/GoogleDrive-me@example.com"))
        #expect(isProtected("Dropbox"))
    }

    @Test func outsideTheHomeFolderIsLeftToTheOtherRules() {
        #expect(CleanProtection.verdict(for: URL(fileURLWithPath: "/Library/LaunchDaemons/x.plist"), home: home) == .allowed)
        #expect(isProtected("Documents/../Library/Keychains"))
    }
}
