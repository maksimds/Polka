import AppKit
import SwiftUI

/// The Polka Help window, opened from the Help menu, and the About panel.
///
/// Both are reached from Polka's own menu bar, which only shows while Polka is the
/// active app, so unlike Settings neither needs to bring Polka forward first. Polka
/// still activates, for a topic picked from the Help menu's search a moment after.
@MainActor
final class HelpWindowController: NSObject, NSWindowDelegate {
    private let focus: FocusReturner
    private let model = HelpModel()
    private var window: NSWindow?

    init(focus: FocusReturner) {
        self.focus = focus
    }

    /// Opens the window on `topic` (where it was if nil), or with `search` in the
    /// sidebar's search field.
    func show(topic: HelpTopic.ID? = nil, search: String? = nil) {
        focus.rememberFrontmostApp()
        if let search {
            model.query = search
            model.selection = HelpTopic.search(search).first?.id ?? model.selection
        } else if let topic {
            model.query = ""
            model.selection = topic
        }
        let window = self.window ?? makeWindow()
        if self.window == nil {
            window.center()
            self.window = window
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    /// macOS's own About window, with a line about Polka and its GitHub page under
    /// the version. The copyright line comes from the Info.plist.
    func showAbout() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [.credits: Self.credits])
    }

    // MARK: - NSWindowDelegate

    /// As with Settings: Polka has no other window to type into once this one closes.
    func windowWillClose(_ notification: Notification) {
        focus.handBack(after: "Help")
    }

    // MARK: - Private

    private func makeWindow() -> NSWindow {
        let content = NSHostingController(rootView: HelpView(model: model))
        // The split view's sidebar button and the search field go in the window's
        // toolbar, which SwiftUI only fills in an AppKit window when asked to.
        content.sceneBridgingOptions = [.toolbars, .title]
        let window = HelpWindow(contentViewController: content)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.title = "Polka Help"
        window.setContentSize(NSSize(width: 820, height: 580))
        window.contentMinSize = HelpView.minSize
        window.isReleasedWhenClosed = false
        // Remembers its size and place between launches.
        window.setFrameAutosaveName("PolkaHelp")
        window.delegate = self
        Log.app.info("Help window created")
        return window
    }

    /// Small, centered and in the label color, as the About window's own lines are,
    /// with the GitHub address as a link.
    static var credits: NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph,
        ]
        let text = NSMutableAttributedString(
            string: "Your files, links and text, one hover away in the notch.\n\n",
            attributes: attributes)
        var link = attributes
        link[.link] = PolkaLinks.repository
        text.append(NSAttributedString(string: "Polka on GitHub", attributes: link))
        // Real-ESRGAN's license asks for its notice wherever the app is described; the
        // whole text is in the app too ("Real-ESRGAN LICENSE.txt").
        text.append(NSAttributedString(string: "\n\nEnhance Image Quality uses Real-ESRGAN, \u{00A9} 2021 Xintao Wang, under the ",
                                       attributes: attributes))
        link[.link] = PolkaLinks.realESRGANLicense
        text.append(NSAttributedString(string: "BSD 3-Clause License", attributes: link))
        text.append(NSAttributedString(string: ".", attributes: attributes))
        return text
    }
}

/// Polka's pages on GitHub, for the Help menu and the About window.
enum PolkaLinks {
    static let repository = URL(string: "https://github.com/maksimds/Polka")!
    static let releases = URL(string: "https://github.com/maksimds/Polka/releases")!
    static let newIssue = URL(string: "https://github.com/maksimds/Polka/issues/new")!
    /// The license of the model behind Enhance Image Quality, for the About window.
    static let realESRGANLicense = URL(string: "https://github.com/xinntao/Real-ESRGAN/blob/master/LICENSE")!

    @MainActor
    static func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }
}

/// Polka's menu bar has no File menu, so no Close item, and the window handles
/// Cmd-W itself, like Settings.
private final class HelpWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Puts Polka Help's topics in the Help menu's search field, under the menu items it
/// finds, as Finder's and Safari's help topics show there. macOS may search on a
/// background thread, so this only reads the topics, which are plain values, and
/// opens one on the main thread.
final class HelpSearch: NSObject, NSUserInterfaceItemSearching, @unchecked Sendable {
    private let open: @MainActor (_ topic: HelpTopic.ID?, _ search: String?) -> Void

    init(open: @escaping @MainActor (_ topic: HelpTopic.ID?, _ search: String?) -> Void) {
        self.open = open
    }

    func searchForItems(withSearch searchString: String, resultLimit: Int,
                        matchedItemHandler handleMatchedItems: @escaping ([Any]) -> Void) {
        let found = HelpTopic.search(searchString).prefix(resultLimit).map(\.id)
        handleMatchedItems(Array(found))
    }

    func localizedTitles(forItem item: Any) -> [String] {
        guard let id = item as? String, let topic = HelpTopic.topic(id) else { return [] }
        return [topic.title]
    }

    func performAction(forItem item: Any) {
        guard let id = item as? String else { return }
        let open = self.open
        DispatchQueue.main.async { MainActor.assumeIsolated { open(id, nil) } }
    }

    /// "Show All Help Topics" at the bottom of the results.
    func showAllHelpTopics(forSearch searchString: String) {
        let open = self.open
        DispatchQueue.main.async { MainActor.assumeIsolated { open(nil, searchString) } }
    }
}
