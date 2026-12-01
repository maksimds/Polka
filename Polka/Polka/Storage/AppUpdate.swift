import Foundation

/// A version number such as "2.3.1", or a release tag such as "v2.3.1", compared
/// number by number, so 2.10 is newer than 2.9 and "2.3" is the same as "2.3.0".
struct AppVersion: Comparable, CustomStringConvertible {
    let parts: [Int]

    /// Nil for anything that isn't one to four whole numbers between dots, after an
    /// optional "v": "v2.4-beta" or "latest" is no version.
    init?(_ text: String) {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.first == "v" || text.first == "V" { text.removeFirst() }
        let pieces = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(pieces.count) else { return nil }
        var parts: [Int] = []
        for piece in pieces {
            guard !piece.isEmpty, piece.allSatisfy(\.isASCII), piece.allSatisfy(\.isNumber),
                  let number = Int(piece) else { return nil }
            parts.append(number)
        }
        self.parts = parts
    }

    var description: String {
        parts.map(String.init).joined(separator: ".")
    }

    static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        for index in 0..<max(lhs.parts.count, rhs.parts.count) {
            let left = lhs.part(at: index), right = rhs.part(at: index)
            if left != right { return left < right }
        }
        return false
    }

    static func == (lhs: AppVersion, rhs: AppVersion) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }

    private func part(at index: Int) -> Int {
        index < parts.count ? parts[index] : 0
    }
}

/// The newest published release on GitHub, as much of it as the update check needs.
struct LatestRelease: Equatable {
    let version: AppVersion
    /// The release's page on GitHub, where the person downloads it.
    let page: URL

    /// Where releases are listed, for a reply whose page isn't on github.com.
    static let releasesPage = URL(string: "https://github.com/maksimds/Polka/releases")!

    /// Reads GitHub's reply for the latest release. Nil for anything else: a draft, a
    /// pre-release (GitHub's "latest" leaves both out, but the reply is checked
    /// anyway), or a tag that isn't a version. The page is opened in the browser, so
    /// only an https page on github.com is used; anything else gets the releases list.
    static func decode(_ data: Data) -> LatestRelease? {
        struct Reply: Decodable {
            let tag_name: String
            let html_url: String?
            let draft: Bool?
            let prerelease: Bool?
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data),
              reply.draft != true, reply.prerelease != true,
              let version = AppVersion(reply.tag_name) else { return nil }
        var page = releasesPage
        if let text = reply.html_url, let url = URL(string: text),
           url.scheme == "https", url.host == "github.com" {
            page = url
        }
        return LatestRelease(version: version, page: page)
    }
}

/// When Polka offers an update (FR-30): the header's Update button, and the sign on
/// the closed notch before that.
enum UpdateOffer {
    /// The Update button shows for a release newer than the running Polka, unless
    /// its × skipped this release or a newer one.
    static func isOffered(_ latest: AppVersion, current: AppVersion, skipped: AppVersion?) -> Bool {
        guard latest > current else { return false }
        if let skipped, latest <= skipped { return false }
        return true
    }

    /// The sign on the closed notch shows for an offered release until the shelf has
    /// been opened once with it offered.
    static func isSignShown(_ latest: AppVersion, current: AppVersion,
                            skipped: AppVersion?, seen: AppVersion?) -> Bool {
        guard isOffered(latest, current: current, skipped: skipped) else { return false }
        if let seen, latest <= seen { return false }
        return true
    }
}
