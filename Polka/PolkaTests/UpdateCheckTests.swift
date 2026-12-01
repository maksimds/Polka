import AppKit
import Testing
@testable import Polka

/// Looking for a newer Polka on GitHub (FR-30): versions, GitHub's reply, and when the
/// sign on the closed notch and the header's Update button show.
@MainActor
struct UpdateCheckTests {
    private func version(_ text: String) throws -> AppVersion {
        try #require(AppVersion(text))
    }

    nonisolated private static func reply(tag: String, page: String = "https://github.com/maksimds/Polka/releases/tag/v2.4",
                       draft: Bool = false, prerelease: Bool = false) -> Data {
        let json: [String: Any] = ["tag_name": tag, "html_url": page, "draft": draft, "prerelease": prerelease,
                                   "body": "Release notes", "assets": []]
        return try! JSONSerialization.data(withJSONObject: json)
    }

    private func withDefaults(_ body: (ShelfSettings) async throws -> Void) async throws {
        let suite = "UpdateCheckTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try await body(ShelfSettings(defaults: defaults))
    }

    // MARK: - Versions

    @Test func versionsCompareNumberByNumber() throws {
        #expect(try version("2.10") > version("2.9"))
        #expect(try version("v2.4") > version("2.3.1"))
        #expect(try version("2.3") == version("2.3.0"))
        #expect(try version("V3") > version("2.99.99"))
        #expect(try !(version("2.3.1") < version("2.3.1")))
    }

    @Test func onlyWholeNumbersBetweenDotsAreVersions() {
        #expect(AppVersion("v2.4-beta") == nil)
        #expect(AppVersion("latest") == nil)
        #expect(AppVersion("") == nil)
        #expect(AppVersion("2..4") == nil)
        #expect(AppVersion("1.2.3.4.5") == nil)
        #expect(AppVersion("２.4") == nil)
        #expect(AppVersion(" v2.4 ")?.description == "2.4")
    }

    // MARK: - GitHub's reply

    @Test func theLatestReleaseIsReadFromGitHubsReply() throws {
        let release = try #require(LatestRelease.decode(Self.reply(tag: "v2.4")))
        #expect(release.version == (try version("2.4")))
        #expect(release.page.absoluteString == "https://github.com/maksimds/Polka/releases/tag/v2.4")
    }

    @Test func draftsPreReleasesAndOtherTagsAreLeftOut() {
        #expect(LatestRelease.decode(Self.reply(tag: "v2.4", draft: true)) == nil)
        #expect(LatestRelease.decode(Self.reply(tag: "v2.4", prerelease: true)) == nil)
        #expect(LatestRelease.decode(Self.reply(tag: "nightly")) == nil)
        #expect(LatestRelease.decode(Data("not json".utf8)) == nil)
    }

    /// The page opens in the browser, so only an https page on github.com is used.
    @Test func aPageElsewhereGetsTheReleasesList() throws {
        for page in ["http://github.com/x", "https://example.com/polka", "file:///Applications", "javascript:1"] {
            let release = try #require(LatestRelease.decode(Self.reply(tag: "v2.4", page: page)))
            #expect(release.page == LatestRelease.releasesPage)
        }
    }

    // MARK: - When it's offered

    @Test func onlyANewerReleaseIsOffered() throws {
        #expect(UpdateOffer.isOffered(try version("2.4"), current: try version("2.3.1"), skipped: nil))
        #expect(!UpdateOffer.isOffered(try version("2.3.1"), current: try version("2.3.1"), skipped: nil))
        #expect(!UpdateOffer.isOffered(try version("2.3"), current: try version("2.3.1"), skipped: nil))
    }

    @Test func aSkippedReleaseIsNotOfferedButANewerOneIs() throws {
        let current = try version("2.3.1")
        #expect(!UpdateOffer.isOffered(try version("2.4"), current: current, skipped: try version("2.4")))
        #expect(UpdateOffer.isOffered(try version("2.5"), current: current, skipped: try version("2.4")))
    }

    @Test func theSignShowsOncePerRelease() throws {
        let current = try version("2.3.1")
        #expect(UpdateOffer.isSignShown(try version("2.4"), current: current, skipped: nil, seen: nil))
        #expect(!UpdateOffer.isSignShown(try version("2.4"), current: current, skipped: nil, seen: try version("2.4")))
        #expect(UpdateOffer.isSignShown(try version("2.5"), current: current, skipped: nil, seen: try version("2.4")))
        #expect(!UpdateOffer.isSignShown(try version("2.4"), current: current, skipped: try version("2.4"), seen: nil))
    }

    // MARK: - The checker

    @Test func aNewerReleaseShowsTheSignAndTheButton() async throws {
        try await withDefaults { settings in
            let checker = UpdateChecker(current: "2.3.1", settings: settings) { Self.reply(tag: "v2.4") }
            #expect(await checker.check())
            #expect(checker.offered?.version.description == "2.4")
            #expect(checker.isSignShown)
        }
    }

    @Test func upToDateShowsNothing() async throws {
        try await withDefaults { settings in
            let checker = UpdateChecker(current: "2.4", settings: settings) { Self.reply(tag: "v2.4") }
            #expect(await checker.check())
            #expect(checker.offered == nil)
            #expect(!checker.isSignShown)
        }
    }

    /// Opening the shelf hides the sign for good for that release, and the button stays.
    @Test func openingTheShelfHidesTheSignButKeepsTheButton() async throws {
        try await withDefaults { settings in
            let checker = UpdateChecker(current: "2.3.1", settings: settings) { Self.reply(tag: "v2.4") }
            await checker.check()
            checker.signSeen()
            #expect(!checker.isSignShown)
            #expect(checker.offered != nil)

            let relaunched = UpdateChecker(current: "2.3.1", settings: settings) { Self.reply(tag: "v2.4") }
            await relaunched.check()
            #expect(!relaunched.isSignShown)
            #expect(relaunched.offered != nil)
        }
    }

    @Test func theCrossSkipsThisReleaseUntilANewerOne() async throws {
        try await withDefaults { settings in
            let checker = UpdateChecker(current: "2.3.1", settings: settings) { Self.reply(tag: "v2.4") }
            await checker.check()
            checker.skip()
            #expect(checker.offered == nil)
            #expect(!checker.isSignShown)
            #expect(settings.skippedUpdate?.description == "2.4")

            let later = UpdateChecker(current: "2.3.1", settings: settings) { Self.reply(tag: "v2.5") }
            await later.check()
            #expect(later.offered?.version.description == "2.5")
            #expect(later.isSignShown)
        }
    }

    /// No internet, or GitHub saying no, changes nothing that's showing.
    @Test func aFailedCheckKeepsWhatWasShowing() async throws {
        try await withDefaults { settings in
            nonisolated(unsafe) var fails = false
            let checker = UpdateChecker(current: "2.3.1", settings: settings) {
                if fails { throw URLError(.notConnectedToInternet) }
                return Self.reply(tag: "v2.4")
            }
            await checker.check()
            fails = true
            #expect(!(await checker.check()))
            #expect(checker.offered?.version.description == "2.4")
            #expect(checker.isSignShown)
        }
    }
}

/// The sign under the closed notch makes the closed shape taller, and the area that
/// opens the shelf reaches over it.
@MainActor
struct UpdateSignShapeTests {
    @Test func theClosedShapeGrowsToHoldTheSign() {
        let model = NotchViewModel(store: ShelfStore())
        model.notchSize = CGSize(width: 179, height: 32)
        #expect(model.currentSize == CGSize(width: 179, height: 32))
        model.isUpdateSignShown = true
        #expect(model.currentSize == CGSize(width: 179, height: 32 + NotchViewModel.updateSignHeight))
        model.state = .draggingOut
        #expect(model.currentSize == CGSize(width: 179, height: 32))
    }

    @Test func theHoverAreaReachesOverTheSign() throws {
        let geometry = NotchGeometry(screen: try #require(NSScreen.screens.first))
        let plain = geometry.hoverRect(area: .small)
        let grown = geometry.hoverRect(area: .small, extraBelow: NotchViewModel.updateSignHeight)
        #expect(grown.minY == plain.minY - NotchViewModel.updateSignHeight)
        #expect(grown.maxY == plain.maxY)
        #expect(grown.minX == plain.minX && grown.maxX == plain.maxX)
    }
}
