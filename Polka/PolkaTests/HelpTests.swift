import AppKit
import Foundation
import Testing
@testable import Polka

/// Polka Help: its topics, the search shared by the sidebar and the Help menu, and
/// the About window's credits.
struct HelpTests {
    @Test func everyTopicHasItsOwnIDAndSomethingToSay() {
        let ids = HelpTopic.all.map(\.id)
        #expect(Set(ids).count == ids.count)
        for topic in HelpTopic.all {
            #expect(!topic.title.isEmpty)
            #expect(!topic.blocks.isEmpty)
        }
        #expect(HelpTopic.topic(HelpTopic.shortcutsID)?.title == "Keyboard Shortcuts")
    }

    /// Keep a Copy is gone from Polka, so help doesn't send anyone looking for it.
    @Test func helpNoLongerMentionsKeepACopy() {
        #expect(!HelpTopic.all.contains { $0.searchText.contains("keep a copy") })
    }

    @Test func anEmptySearchFindsEveryTopicInOrder() {
        #expect(HelpTopic.search("").map(\.id) == HelpTopic.all.map(\.id))
        #expect(HelpTopic.search("   ").map(\.id) == HelpTopic.all.map(\.id))
    }

    @Test func searchFindsWordsAnywhereInATopic() {
        #expect(HelpTopic.search("airdrop").map(\.id).contains("nearby"))
        #expect(HelpTopic.search("PDF").map(\.id).contains("files"))
        #expect(HelpTopic.search("remove background").map(\.id).first == "images")
        #expect(HelpTopic.search("image").map(\.id).first == "images")
        #expect(HelpTopic.search("enhance").map(\.id).first == "images")
        // Bold Markdown doesn't get in the way.
        #expect(HelpTopic.search("rename label").map(\.id).contains("rename"))
        #expect(HelpTopic.search("empty trash").map(\.id).first == "clean")
        #expect(HelpTopic.search("uninstall").map(\.id).contains("clean"))
        #expect(HelpTopic.search("protected").map(\.id).first == "clean")
        #expect(HelpTopic.search("full disk access").map(\.id).contains("trouble"))
        #expect(HelpTopic.search("zzz no such thing").isEmpty)
    }

    @Test func everyWordHasToMatchAndTitlesComeFirst() {
        let found = HelpTopic.search("folders")
        #expect(found.first?.id == "folders")
        #expect(found.count > 1)
        #expect(HelpTopic.search("codes match").map(\.id) == ["nearby"])
    }

    @Test func theHelpMenuSearchReturnsTopicsByID() async {
        let search = HelpSearch { _, _ in }
        let found: [String] = await withCheckedContinuation { done in
            search.searchForItems(withSearch: "shortcuts", resultLimit: 1) { items in
                done.resume(returning: items.compactMap { $0 as? String })
            }
        }
        #expect(found == [HelpTopic.shortcutsID])
        #expect(search.localizedTitles(forItem: HelpTopic.shortcutsID) == ["Keyboard Shortcuts"])
        #expect(search.localizedTitles(forItem: "nope").isEmpty)
    }

    @Test @MainActor func theAboutCreditsLinkToGitHub() {
        let credits = HelpWindowController.credits
        var links: [URL] = []
        credits.enumerateAttribute(.link, in: NSRange(location: 0, length: credits.length)) { value, _, _ in
            if let url = value as? URL { links.append(url) }
        }
        #expect(links == [PolkaLinks.repository, PolkaLinks.realESRGANLicense])
        #expect(credits.string.contains("Polka on GitHub"))
        // Real-ESRGAN's notice, which its license asks for.
        #expect(credits.string.contains("Xintao Wang"))
        #expect(Bundle.main.url(forResource: "Real-ESRGAN LICENSE", withExtension: "txt") != nil)
    }
}
