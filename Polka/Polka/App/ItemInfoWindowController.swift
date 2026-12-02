import AppKit
import SwiftUI

/// Right-click > Get Info: Polka's own Info windows (`ItemInfoView`), one per file as
/// in Finder, cascading from the first.
///
/// Polka draws these itself rather than asking Finder for its Info window, because
/// Finder's opens on the desktop: from a full-screen app, macOS would take you there.
/// Polka's open over the app you're in, on its Space, without making Polka the active
/// app (`PolkaWindow`), like Settings. They take the keys (Cmd-W closes one, Cmd-C
/// copies what's selected) while the app you're in keeps its menu bar.
@MainActor
final class ItemInfoWindowController: NSObject, NSWindowDelegate {
    private let focus: FocusReturner
    /// Open windows by file path, so Get Info on a file that has one brings it forward.
    private var windows: [String: ItemInfoWindow] = [:]
    private var models: [ObjectIdentifier: ItemInfoModel] = [:]
    /// More would bury the screen; Finder opens them all, but only after asking.
    static let maxWindows = 10
    private static let cascadeStep: CGFloat = 22

    init(focus: FocusReturner) {
        self.focus = focus
    }

    var isOpen: Bool { !windows.isEmpty }

    /// Opens an Info window for each of `files`, on the screen with the pointer.
    func show(_ files: [URL]) {
        guard !files.isEmpty else { return }
        if windows.isEmpty {
            focus.rememberFrontmostApp()
        }
        let screen = NotchGeometry.screen(containing: NSEvent.mouseLocation) ?? NSScreen.main
        var shown: [ItemInfoWindow] = []
        var newCount = 0
        for url in files.prefix(Self.maxWindows) {
            if let window = windows[url.path] {
                shown.append(window)
                continue
            }
            let window = makeWindow(for: url)
            place(window, number: newCount, on: screen)
            newCount += 1
            windows[url.path] = window
            shown.append(window)
        }
        if files.count > Self.maxWindows {
            Log.app.debug("Get Info opened \(Self.maxWindows) of \(files.count) windows")
        }

        // Over the app you're in, full-screen or not, also for one already open on
        // another Space, with the first file's window on top, holding the keys.
        for window in shown.reversed() {
            window.show()
        }
        Log.app.debug("Get Info showing \(shown.count) window(s)")
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        models.removeValue(forKey: ObjectIdentifier(window))?.stop()
        windows = windows.filter { $0.value !== window }
        guard windows.isEmpty else { return }
        // A tick later, once the window is off screen, so it doesn't count below.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.windows.isEmpty else { return }
            // Settings, Quick Look or Help, if open, keep the focus.
            let anotherIsOpen = NSApp.windows.contains {
                $0.isVisible && $0.styleMask.contains(.titled) && !($0 is ItemInfoWindow)
            }
            if !anotherIsOpen {
                self.focus.handBack(after: "Get Info")
            }
        }
    }

    // MARK: - Private

    private func makeWindow(for url: URL) -> ItemInfoWindow {
        let model = ItemInfoModel(url: url)
        let content = NSHostingController(rootView: ItemInfoView(model: model))
        // The window takes the view's height, and follows it if a line wraps once a
        // folder's size arrives.
        content.sizingOptions = [.preferredContentSize]
        let window = ItemInfoWindow(contentViewController: content)
        window.styleMask = [.titled, .closable, .miniaturizable]
        // Finder's title: "report.pdf Info".
        window.title = "\(url.lastPathComponent) Info"
        window.isReleasedWhenClosed = false
        window.delegate = self
        models[ObjectIdentifier(window)] = model
        model.load()
        return window
    }

    /// The first new window a little above the middle of `screen`, each next one
    /// down and to the right, as Finder cascades them.
    private func place(_ window: NSWindow, number: Int, on screen: NSScreen?) {
        guard let area = screen?.visibleFrame else {
            window.center()
            return
        }
        let size = window.frame.size
        let step = Self.cascadeStep * CGFloat(number)
        var origin = CGPoint(x: area.midX - size.width / 2 + step,
                             y: area.midY + area.height * 0.1 - size.height / 2 - step)
        // Never past the screen's edges.
        origin.x = min(max(origin.x, area.minX), area.maxX - size.width)
        origin.y = min(max(origin.y, area.minY), area.maxY - size.height)
        window.setFrameOrigin(origin)
    }
}

/// An Info window: closes with Cmd-W and opens over the app you're in (`PolkaWindow`).
final class ItemInfoWindow: PolkaWindow {}
