import AppKit

// Polka's own windows (Settings, Get Info, Quick Look, the Open dialog) open over the
// app you're in, on the Space you're on, full-screen apps included, rather than macOS
// taking you to the desktop to show them.
//
// Two things are needed, found with a harness of two small apps, one full screen:
// - The window is marked "move to active Space" and "full-screen auxiliary". A
//   full-screen app's Space only takes that app's windows and auxiliary ones.
// - Polka doesn't activate itself to show it. Polka has a Dock icon, and macOS
//   switches to the desktop whenever a Dock app activates with an ordinary window,
//   whatever its flags. So each is a non-activating panel, like the notch panel:
//   it takes the keys while the app you're in stays the active app, with its menu bar.

extension NSWindow {
    /// Shows this window on whatever Space is active when it's ordered in, full-screen
    /// apps' Spaces included. A window already on screen elsewhere stays there until
    /// it's shown again.
    func opensOnActiveSpace() {
        var behavior = collectionBehavior
        // Each pair can't be combined: a window either joins every Space or moves to
        // the active one, and is either beside a full-screen window or one itself.
        behavior.remove([.canJoinAllSpaces, .fullScreenPrimary, .fullScreenNone])
        behavior.insert([.moveToActiveSpace, .fullScreenAuxiliary])
        if behavior != collectionBehavior {
            collectionBehavior = behavior
        }
    }
}

extension NSPanel {
    /// Shows the panel in front of the app you're in, holding the keys, without making
    /// Polka the active app. For panels Polka doesn't make itself (Quick Look's, the
    /// Open dialog), which can still be made non-activating after they're created.
    func showOverActiveApp() {
        styleMask.insert(.nonactivatingPanel)
        // A panel hides when its app stops being active, unless told otherwise.
        hidesOnDeactivate = false
        opensOnActiveSpace()
        InactiveAppShortcuts.install()
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
    }
}

/// Settings and Get Info: titled, non-activating panels that open over the app you're
/// in (`show()`), close with Cmd-W, since Polka's menu bar has no File menu, and keep
/// the editing shortcuts working while Polka isn't the active app.
class PolkaWindow: NSPanel {
    override init(contentRect: NSRect,
                  styleMask style: NSWindow.StyleMask,
                  backing backingStoreType: NSWindow.BackingStoreType,
                  defer flag: Bool) {
        super.init(contentRect: contentRect,
                   styleMask: style.union(.nonactivatingPanel),
                   backing: backingStoreType,
                   defer: flag)
        hidesOnDeactivate = false
        // Panels are left out of the Window menu unless told otherwise.
        isExcludedFromWindowsMenu = false
    }

    /// The style mask is set after creation, so the non-activating flag is kept here.
    override var styleMask: NSWindow.StyleMask {
        get { super.styleMask }
        set { super.styleMask = newValue.union(.nonactivatingPanel) }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// In front of the app you're in, on its Space, holding the keys.
    func show() {
        opensOnActiveSpace()
        InactiveAppShortcuts.install()
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        if super.performKeyEquivalent(with: event) { return true }
        // While another app is active, its menus are the ones on screen, so the
        // editing shortcuts are sent to the field here, as in the notch panel.
        if !NSApp.isActive, flags.contains(.command),
           let action = InactiveAppShortcuts.editingAction(for: event.charactersIgnoringModifiers ?? "",
                                                           shift: flags.contains(.shift)) {
            NSApp.sendAction(action, to: nil, from: self)
            return true
        }
        return false
    }
}

/// While one of Polka's panels holds the keys but another app is active, that app's
/// menu bar is on screen. Cmd-Q or Cmd-H would quit or hide a Polka you can't see the
/// menus of, as if pressed in that app, so they're swallowed then.
@MainActor
enum InactiveAppShortcuts {
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard !NSApp.isActive else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags.contains(.command), !flags.contains(.control) else { return event }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "q", "h": return nil
            default: return event
            }
        }
    }

    static func editingAction(for key: String, shift: Bool) -> Selector? {
        switch (key.lowercased(), shift) {
        case ("x", false): return #selector(NSText.cut(_:))
        case ("c", false): return #selector(NSText.copy(_:))
        case ("v", false): return #selector(NSText.paste(_:))
        case ("a", false): return #selector(NSText.selectAll(_:))
        case ("z", false): return Selector(("undo:"))
        case ("z", true): return Selector(("redo:"))
        default: return nil
        }
    }
}
