import AppKit
import Combine

/// Looks for a newer Polka on GitHub (FR-30): at launch, then every 3 hours. A newer
/// release puts a sign on the closed notch ("New update available") until the shelf
/// is next opened, and a blue Update button in the open shelf's header, in place of
/// the broom and the coffee cup, until it's installed or skipped with its ×.
///
/// The check asks GitHub's public API for the latest release, which leaves out drafts
/// and pre-releases. Nothing about the person or their Mac goes with it. When it
/// fails (no internet, GitHub's limit of 60 an hour per address), it tries again in
/// 15 minutes. Waiting uses a clock that keeps counting while the Mac sleeps, so a
/// check that fell due during sleep runs on waking.
@MainActor
final class UpdateChecker: ObservableObject {
    /// The release the Update button offers, or nil while Polka is up to date, the
    /// newest release was skipped, or no check has worked yet.
    @Published private(set) var offered: LatestRelease?
    /// The sign on the closed notch.
    @Published private(set) var isSignShown = false

    static let interval: Duration = .seconds(3 * 60 * 60)
    static let retryInterval: Duration = .seconds(15 * 60)

    private let current: AppVersion?
    private let settings: ShelfSettings
    private let fetch: @Sendable () async throws -> Data
    private var latest: LatestRelease?
    private var task: Task<Void, Never>?

    /// The running Polka's version. A Debug build can pretend to be an older one, to
    /// try the sign and the button against the real latest release:
    /// `defaults write com.maksimds.Polka debugPretendVersion 2.0`.
    nonisolated static var runningVersion: String? {
        #if DEBUG
        if let pretend = UserDefaults.standard.string(forKey: "debugPretendVersion") { return pretend }
        #endif
        return Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    }

    init(current: String? = UpdateChecker.runningVersion,
         settings: ShelfSettings = ShelfSettings(),
         fetch: @escaping @Sendable () async throws -> Data = GitHubLatestRelease.fetch) {
        self.current = current.flatMap(AppVersion.init)
        self.settings = settings
        self.fetch = fetch
    }

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let worked = await self?.check() else { return }
                try? await Task.sleep(for: worked ? Self.interval : Self.retryInterval)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    /// One check. False when GitHub couldn't be reached or its reply couldn't be read.
    @discardableResult
    func check() async -> Bool {
        let data: Data
        do {
            data = try await fetch()
        } catch {
            Log.app.error("Couldn't check for updates: \(error.logCode, privacy: .public)")
            return false
        }
        guard let release = LatestRelease.decode(data) else {
            Log.app.error("Couldn't read the latest release from GitHub")
            return false
        }
        latest = release
        refresh()
        Log.app.info("""
            Latest release \(release.version.description, privacy: .public), \
            running \(self.current?.description ?? "?", privacy: .public), \
            offered: \(self.offered != nil), sign: \(self.isSignShown)
            """)
        return true
    }

    /// The shelf was opened: the closed notch's sign has done its job for this release.
    func signSeen() {
        guard isSignShown, let latest else { return }
        settings.updateSignSeen = latest.version
        refresh()
    }

    /// The header's ×: this release isn't offered again; a newer one will be.
    func skip() {
        guard let offered else { return }
        settings.skippedUpdate = offered.version
        Log.app.info("Skipped update \(offered.version.description, privacy: .public)")
        refresh()
    }

    /// The header's Update button: the release's page in the browser, where it's
    /// downloaded. The button stays until the new version is running.
    func openReleasePage() {
        guard let offered else { return }
        NSWorkspace.shared.open(offered.page)
    }

    private func refresh() {
        var newOffer: LatestRelease?
        var newSign = false
        if let latest, let current {
            let skipped = settings.skippedUpdate
            if UpdateOffer.isOffered(latest.version, current: current, skipped: skipped) {
                newOffer = latest
            }
            newSign = UpdateOffer.isSignShown(latest.version, current: current,
                                              skipped: skipped, seen: settings.updateSignSeen)
        }
        if offered != newOffer { offered = newOffer }
        if isSignShown != newSign { isSignShown = newSign }
    }
}

/// GitHub's latest release of Polka, fetched on its own ephemeral session.
enum GitHubLatestRelease {
    static let url = URL(string: "https://api.github.com/repos/maksimds/Polka/releases/latest")!
    /// A release's reply is a few kilobytes; anything past this isn't one.
    static let maxBytes = 1_000_000

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        return URLSession(configuration: configuration)
    }()

    @Sendable
    static func fetch() async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            Log.app.error("GitHub answered the update check with status \(status, privacy: .public)")
            throw URLError(.badServerResponse)
        }
        guard data.count <= maxBytes else { throw URLError(.dataLengthExceedsMaximum) }
        return data
    }
}
