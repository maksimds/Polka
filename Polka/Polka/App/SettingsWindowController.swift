import AppKit
import Combine
import SwiftUI

/// The Settings window, opened from the menu bar menu or the gear in the panel.
///
/// It's a plain AppKit window rather than a SwiftUI `Settings` scene so that Polka
/// controls how it comes forward and goes away. Its tabs are a SwiftUI segmented bar at
/// the top (`SettingsTabBar`), under a title bar that shows no title, and the window
/// takes each tab's height.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    typealias Tab = SettingsTab

    private let loginItem: LoginItem
    private let screenshots: ScreenshotCatcher?
    private let downloads: DownloadCatcher?
    /// Looks for Macs nearby only while the Nearby Sharing tab shows, for its list.
    private let nearby: NearbyService
    private var isBrowsing = false
    /// Gives focus back to the app you were in once Settings closes.
    private let focus: FocusReturner
    private(set) var window: PolkaWindow?
    private let tabModel = SettingsTabModel()
    /// The room the window last opened in, for refitting it when the tab changes.
    private var area: NSRect?
    private var hasBeenPlaced = false
    /// Each tab's whole form height, measured once, and again when the remembered
    /// Macs change, since each one is a row.
    private var formHeights: [Tab: CGFloat] = [:]
    private var rememberedCount: AnyCancellable?
    /// Room kept between the window and the screen's edges when it has to shrink.
    private static let screenMargin: CGFloat = 8
    /// Runs once the window has closed. The shelf stays open while Settings is, and
    /// this lets it go.
    var onClose: (@MainActor () -> Void)?

    init(loginItem: LoginItem,
         screenshots: ScreenshotCatcher?,
         downloads: DownloadCatcher? = nil,
         nearby: NearbyService,
         focus: FocusReturner) {
        self.loginItem = loginItem
        self.screenshots = screenshots
        self.downloads = downloads
        self.nearby = nearby
        self.focus = focus
        super.init()
        rememberedCount = nearby.$rememberedMacs
            .map(\.count)
            .removeDuplicates()
            .dropFirst()
            // `@Published` reports a change before it's made, so measured a tick later.
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.rememberedMacsChanged() }
            }
    }

    private func rememberedMacsChanged() {
        formHeights[.nearby] = nil
        guard let window, window.isVisible, selectedTab == .nearby else { return }
        fit(window, animate: true)
    }

    /// Opens on `screen` (the pointer's if nil), clear of `shelf` if given: the open
    /// shelf's window, which floats above normal windows and would cover Settings' top.
    ///
    /// It opens over the app you're in, on the Space you're on, full-screen apps
    /// included, without making Polka the active app (`PolkaWindow`), rather than
    /// macOS taking you to the desktop.
    func show(on screen: NSScreen? = nil, avoiding shelf: CGRect? = nil) {
        focus.rememberFrontmostApp()
        let window = self.window ?? makeWindow()
        self.window = window
        let isOpening = !window.isVisible
        if isOpening {
            let screen = screen ?? NotchGeometry.screen(containing: NSEvent.mouseLocation)
            area = screen.map { Self.area(on: $0, avoiding: shelf) }
            fit(window, animate: false)
            place(window, area: area)
        }
        loginItem.refresh()
        // The Screenshot toolbar may have picked another save location since.
        screenshots?.refresh()
        // Access to Downloads may have been allowed since.
        downloads?.refresh()

        window.show()
        if isOpening {
            clearCaret(in: window)
        }
        updateBrowsing()
    }

    /// The tab showing, or the one the window opens on.
    var selectedTab: Tab { tabModel.tab }

    func select(_ tab: Tab) {
        if window == nil { window = makeWindow() }
        tabModel.tab = tab
    }

    // MARK: - NSWindowDelegate

    /// If Polka was the active app (Settings chosen from its own menu bar), macOS would
    /// leave it active with nothing to type into once Settings closes. Hand focus back
    /// instead. `handBack` does nothing while another app is active.
    func windowWillClose(_ notification: Notification) {
        focus.handBack(after: "Settings")
        updateBrowsing(isClosing: true)
        // A tick later, once the window is off screen.
        DispatchQueue.main.async { [weak self] in self?.onClose?() }
    }

    /// The screen's room for windows, clear of the shelf's window.
    static func area(on screen: NSScreen, avoiding shelf: CGRect?) -> NSRect {
        area(in: screen.visibleFrame, avoiding: shelf)
    }

    /// Under a shelf hanging from the top of the screen, as it always was. A shelf moved
    /// elsewhere on a screen without a notch (FR-32) leaves room beside it, above it or
    /// below it: the tallest of those Settings fits across, else the largest.
    static func area(in visible: NSRect, avoiding shelf: CGRect?) -> NSRect {
        guard let shelf, shelf.intersects(visible) else { return visible }
        var below = visible
        below.size.height = max(0, shelf.minY - visible.minY)
        if shelf.maxY >= visible.maxY, below.height > 0 { return below }
        var above = visible
        above.origin.y = min(visible.maxY, shelf.maxY)
        above.size.height = visible.maxY - above.minY
        var left = visible
        left.size.width = max(0, shelf.minX - visible.minX)
        var right = visible
        right.origin.x = min(visible.maxX, shelf.maxX)
        right.size.width = visible.maxX - right.minX
        let parts = [below, above, left, right]
        if let tallest = parts.filter({ $0.width >= SettingsView.width + 40 && $0.height > 0 })
            .max(by: { $0.height < $1.height }) {
            return tallest
        }
        return parts.max { $0.width * $0.height < $1.width * $1.height } ?? visible
    }

    // MARK: - Private

    private func makeWindow() -> PolkaWindow {
        let content = NSHostingController(rootView: root(showing: tabModel))
        // Polka sizes the window itself (`fit`), rather than the window taking the
        // form's full height, which can be taller than a small screen.
        content.sizingOptions = []
        tabModel.onChange = { [weak self] _ in self?.tabChanged() }
        let window = SettingsWindow(contentViewController: content)
        window.styleMask = [.titled, .closable]
        // The tab bar says where you are, so the title bar shows only the window's
        // buttons, in the window's own color. The title still names the window in
        // the Window menu, Mission Control and VoiceOver.
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.title = "Polka Settings"
        window.isReleasedWhenClosed = false
        window.delegate = self
        Log.app.info("Settings window created")
        return window
    }

    private func root(showing model: SettingsTabModel) -> SettingsRootView {
        SettingsRootView(model: model, loginItem: loginItem, screenshots: screenshots, downloads: downloads, nearby: nearby)
    }

    private func tabChanged() {
        guard let window, window.isVisible else { return }
        fit(window, animate: true)
        clearCaret(in: window)
        updateBrowsing()
    }

    /// Browsing keeps the Wi-Fi radio hopping to the peer-to-peer channel, so only
    /// while the Nearby Sharing tab is on screen.
    private func updateBrowsing(isClosing: Bool = false) {
        let wanted = !isClosing && window?.isVisible == true && selectedTab == .nearby
        guard wanted != isBrowsing else { return }
        isBrowsing = wanted
        if wanted { nearby.beginBrowsing() } else { nearby.endBrowsing() }
    }

    /// AppKit puts the caret in a form's first text field when it shows, and here
    /// that's the hex code or the name, which you rarely want to type. SwiftUI may
    /// place it a moment later, hence once more on the next pass.
    private func clearCaret(in window: NSWindow) {
        window.makeFirstResponder(nil)
        DispatchQueue.main.async { window.makeFirstResponder(nil) }
    }

    /// As tall as the tab's whole form, or as tall as the screen allows, with the form
    /// scrolling. The top edge stays put, so a window reopened where you left it
    /// doesn't jump, and switching tabs grows or shrinks it downward.
    private func fit(_ window: NSWindow, animate: Bool) {
        let frame = window.frame
        // The title bar.
        let chrome = frame.height - window.contentRect(forFrameRect: frame).height
        var height = measuredFormHeight(for: selectedTab)
        if let area {
            height = min(height, area.height - chrome - Self.screenMargin * 2)
        }
        let size = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: SettingsView.width, height: height)).size
        let target = NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height)
        guard animate, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            window.setFrame(target, display: true)
            return
        }
        // Through the animator rather than `setFrame(_:display:animate:)`, which holds
        // the main thread until it's done, so SwiftUI couldn't draw the new tab meanwhile.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            window.animator().setFrame(target, display: true)
        }
    }

    /// A tab's full height, tab bar included, from a copy that doesn't scroll and so
    /// takes all the room it needs.
    func measuredFormHeight(for tab: Tab) -> CGFloat {
        if let height = formHeights[tab] { return height }
        let copy = NSHostingView(rootView: root(showing: SettingsTabModel(tab))
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true))
        // Rounded up with 2 pt to spare: the live form can come out a point taller
        // than its copy, and with scroll bars set to show always, that point showed one.
        let height = copy.fittingSize.height.rounded(.up) + 2
        formHeights[tab] = height
        return height
    }

    /// A little above the middle of the area like `NSWindow.center()`, and never past
    /// its top (the menu bar or the shelf) or the screen's bottom. Reopened on the
    /// same screen, it stays where you left it, moved down if the shelf would cover it.
    private func place(_ window: NSWindow, area: NSRect?) {
        let frame = window.frame
        guard let area else {
            if !hasBeenPlaced { window.center() }
            hasBeenPlaced = true
            return
        }
        if hasBeenPlaced, area.contains(CGPoint(x: frame.midX, y: frame.midY)) {
            // Back where you left it, though it may have grown since, or been left
            // where the shelf now is.
            if frame.maxY > area.maxY - Self.screenMargin {
                window.setFrameOrigin(CGPoint(x: frame.minX, y: area.maxY - Self.screenMargin - frame.height))
            } else if frame.minY < area.minY {
                window.setFrameOrigin(CGPoint(x: frame.minX, y: area.minY + Self.screenMargin))
            }
            return
        }
        hasBeenPlaced = true
        let lifted = area.midY - frame.height / 2 + area.height / 10
        let y = max(min(lifted, area.maxY - Self.screenMargin - frame.height), area.minY + Self.screenMargin)
        window.setFrameOrigin(CGPoint(x: area.midX - frame.width / 2, y: y))
    }
}

/// Closes with Cmd-W and opens over the app you're in (`PolkaWindow`).
private final class SettingsWindow: PolkaWindow {
    /// A click anywhere but the field being typed in ends the typing and applies it, as
    /// in Finder. On its own, AppKit keeps the field going when you click a control
    /// that doesn't take typing, such as a swatch, or the window's background.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown,
           let field = (firstResponder as? NSTextView)?.delegate as? NSView,
           !field.convert(field.bounds, to: nil).contains(event.locationInWindow) {
            makeFirstResponder(nil)
        }
        super.sendEvent(event)
    }
}
