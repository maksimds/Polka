import AppKit
import SwiftUI

/// A symbol in the panel's header that opens a menu, like the sort and + buttons.
///
/// The menu is AppKit's, opened by an AppKit layer over the symbol, rather than a
/// SwiftUI `Menu`, so Polka decides where it goes: right under the symbol, with its
/// right edge lined up with the symbol's. That keeps it over the panel. Opened to
/// the right, it would hang past the panel's edge, and the panel collapses once the
/// pointer has been out there. Menus don't need their window to be key, so this
/// works in the never-key panel, like the tiles' right-click menu.
///
/// The symbol is drawn by the caller, told whether the menu is open (the + turns into
/// an × meanwhile) and whether to glow: under the pointer, or while its menu is open.
struct HeaderMenuButton<Symbol: View>: View {
    /// What VoiceOver calls the button.
    let label: String
    /// What the button does, in a few words: its tooltip, and VoiceOver's hint.
    var tooltip: String?
    /// The shelf is open. Hover only counts then, since the header stays in place,
    /// unseen, while the panel is closed.
    let isActive: Bool
    /// Built each time the menu opens, so it always shows the current state.
    let makeMenu: @MainActor () -> NSMenu
    /// Runs on each press, as the menu is about to open.
    var onPress: @MainActor () -> Void = {}
    @ViewBuilder let symbol: (_ isMenuOpen: Bool, _ isGlowing: Bool) -> Symbol

    @State private var isHovered = false
    @State private var isMenuOpen = false

    /// Like the gear: the frame is just the symbol, and the area you can click
    /// reaches this much further around it.
    static var clickMargin: CGFloat { Glass.headerClickMargin }

    var body: some View {
        symbol(isMenuOpen, isActive && (isHovered || isMenuOpen))
            .accessibilityHidden(true)
            .overlay {
                HeaderHoverArea(isActive: isActive) { isHovered = $0 }
                    .padding(-Self.clickMargin)
            }
            .overlay {
                HeaderMenuArea(label: label, hint: tooltip, makeMenu: makeMenu) { isOpen in
                    if isOpen { onPress() }
                    isMenuOpen = isOpen
                }
                .padding(-Self.clickMargin)
            }
            // The AppKit layer is what VoiceOver sees, so it gives the hint.
            .panelTooltip(tooltip, isHovered: isActive && isHovered,
                          gap: PanelTooltip.headerGap, isAccessibilityHint: false)
    }
}

private struct HeaderMenuArea: NSViewRepresentable {
    let label: String
    let hint: String?
    let makeMenu: @MainActor () -> NSMenu
    let onMenuChange: @MainActor (Bool) -> Void

    func makeNSView(context: Context) -> HeaderMenuView {
        HeaderMenuView()
    }

    func updateNSView(_ view: HeaderMenuView, context: Context) {
        view.label = label
        view.hint = hint
        view.makeMenu = makeMenu
        view.onMenuChange = onMenuChange
    }
}

/// Takes the press on a header symbol and shows its menu.
final class HeaderMenuView: NSView {
    var label = ""
    var hint: String?
    var makeMenu: (@MainActor () -> NSMenu)?
    /// True as the menu is about to open, false once it has closed.
    var onMenuChange: (@MainActor (Bool) -> Void)?
    private var isShowingMenu = false

    /// Measured from the top, so placing the menu below reads top to bottom.
    override var isFlipped: Bool { true }

    /// The panel is never the key window, so without this the first click would
    /// only be taken as bringing the window forward.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    /// Opens on the press, as menu buttons do. AppKit then follows the pointer
    /// itself, so pressing, sliding to a choice and letting go works too.
    override func mouseDown(with event: NSEvent) {
        showMenu()
    }

    /// How far above the point it's opened at a menu's window starts (measured: the
    /// window's top is 5 pt above it, the room above the first item).
    private static let menuWindowTopInset: CGFloat = 5

    /// The symbol hears first, then the menu opens a run-loop pass later, so SwiftUI
    /// has drawn the start of the symbol's animation (the + turning) before AppKit
    /// starts following the pointer for the menu.
    private func showMenu() {
        guard !isShowingMenu else { return }
        isShowingMenu = true
        onMenuChange?(true)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.popUpMenu()
            self.isShowingMenu = false
            self.onMenuChange?(false)
        }
    }

    private func popUpMenu() {
        guard let menu = makeMenu?() else { return }
        // The symbol is the click area minus its margin. The menu's top left goes
        // where its right edge lines up with the symbol's, just under the header.
        let margin = Glass.headerClickMargin
        let location = NSPoint(x: bounds.maxX - margin - menu.size.width,
                               y: bounds.maxY - margin + 4)
        // Returns once the menu has closed, after any choice has run.
        menu.popUp(positioning: nil, at: belowMenuBar(location), in: self)
    }

    /// The header sits in the menu bar's strip, so just under a symbol is still inside
    /// the menu bar, where menus aren't allowed. Opened with a click, AppKit slides the
    /// menu down below the menu bar. Opened by a press that's still held, as here, it
    /// can trim the part over the menu bar off the menu's window instead, so the last
    /// item is cut off behind a scroll arrow until you scroll. Asking for the spot
    /// AppKit would slide it to leaves it nothing to fix, and looks the same.
    private func belowMenuBar(_ location: NSPoint) -> NSPoint {
        guard let window, let screen = window.screen else { return location }
        var onScreen = window.convertPoint(toScreen: convert(location, to: nil))
        let highest = screen.visibleFrame.maxY - Self.menuWindowTopInset
        guard onScreen.y > highest else { return location }
        onScreen.y = highest
        return convert(window.convertPoint(fromScreen: onScreen), from: nil)
    }

    // MARK: - Accessibility

    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .menuButton
    }

    override func accessibilityLabel() -> String? {
        label
    }

    /// VoiceOver reads this as the button's hint.
    override func accessibilityHelp() -> String? {
        hint
    }

    override func accessibilityPerformPress() -> Bool {
        showMenu()
        return true
    }
}

extension NSMenuItem {
    /// A menu item that runs `action` when chosen.
    @MainActor
    convenience init(title: String, action: @escaping @MainActor () -> Void) {
        let target = MenuItemAction(action)
        self.init(title: title, action: #selector(MenuItemAction.run), keyEquivalent: "")
        self.target = target
        // An item only holds its target weakly; this keeps it alive as long as the item.
        representedObject = target
    }
}

@MainActor
private final class MenuItemAction: NSObject {
    private let action: @MainActor () -> Void

    init(_ action: @escaping @MainActor () -> Void) {
        self.action = action
    }

    @objc func run() {
        action()
    }
}
