import AppKit

/// Where the notch is on a screen, in global screen coordinates (origin bottom-left).
/// Screens without a notch get a pill instead (FR-14), wherever it has been dragged
/// (FR-32): in the menu bar, upright against a side, or floating.
struct NotchGeometry {
    let screen: NSScreen
    /// The notch, or the pill: upright against a side of the screen.
    let notchRect: CGRect
    let hasNotch: Bool
    /// Where the pill is. Always `.standard` on a screen with a notch.
    let placement: PillPlacement
    /// The pill's arithmetic; nil with a notch, which never moves.
    let pillLayout: PillLayout?

    /// The pill where it was last put on this screen.
    init(screen: NSScreen) {
        self.init(screen: screen,
                  placement: ShelfSettings().pillPlacement(forDisplay: Self.displayKey(for: screen)))
    }

    init(screen: NSScreen, placement: PillPlacement) {
        self.screen = screen
        let frame = screen.frame
        let topInset = Self.pretendsNoNotch ? 0 : screen.safeAreaInsets.top

        if topInset > 0,
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            let width = frame.width - left.width - right.width
            notchRect = CGRect(x: frame.minX + left.width,
                               y: frame.maxY - topInset,
                               width: width,
                               height: topInset)
            hasNotch = true
            self.placement = .standard
            pillLayout = nil
        } else {
            // A pill as tall as the menu bar and about as wide, relative to its height,
            // as the MacBook's notch, so it reads as the same thing.
            let menuBarHeight = max(frame.maxY - screen.visibleFrame.maxY, 24)
            let layout = PillLayout(frame: frame, visible: screen.visibleFrame, thickness: menuBarHeight)
            notchRect = layout.pillRect(for: placement)
            hasNotch = false
            self.placement = placement
            pillLayout = layout
        }
    }

    /// Where the pill is, and so which way the shelf opens: from the top for a notch.
    var edge: PillPlacement.Edge { placement.edge }

    /// A floating pill with no room under it for something of `size` opens it upward.
    func opensUpward(_ size: CGSize) -> Bool {
        pillLayout?.openRect(size: size, for: placement).opensUpward ?? false
    }

    /// A Debug build can treat the notch as missing, to try the pill (FR-32) on a
    /// MacBook with one: `defaults write com.maksimds.Polka debugPretendNoNotch -bool YES`.
    static var pretendsNoNotch: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "debugPretendNoNotch")
        #else
        false
        #endif
    }

    /// The display's own identifier, which outlives unplugging and restarting, to keep
    /// its pill's place by. Its number if it has none.
    static func displayKey(for screen: NSScreen) -> String {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return screen.localizedName
        }
        let id = CGDirectDisplayID(number.uint32Value)
        if let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
           let string = CFUUIDCreateString(nil, uuid) {
            return string as String
        }
        return String(id)
    }

    /// The built-in notch display if there is one, otherwise the main display.
    static func preferredScreen() -> NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main
    }

    /// Where Settings opens, with the shelf beside it: the built-in notch display, or
    /// the main display (the one with the menu bar) when the lid is closed. It's also
    /// the only screen the panel is on while "Show on all displays" is off.
    static func settingsScreen() -> NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first
    }

    /// The screen the pointer is on, or nil if it's on none of them.
    static func screen(containing point: CGPoint) -> NSScreen? {
        let screens = NSScreen.screens
        return frameIndex(containing: point, in: screens.map(\.frame)).map { screens[$0] }
    }

    /// Which of the frames holds a pointer location. `NSMouseInRect` counts a frame's
    /// top edge as inside and its bottom edge as outside (`CGRect.contains` does the
    /// opposite). That matters with a display placed above the MacBook: the pointer
    /// resting on the notch, at the very top of the built-in screen, must still count
    /// as on the built-in screen, not on the bottom edge of the one above.
    static func frameIndex(containing point: CGPoint, in frames: [CGRect]) -> Int? {
        frames.firstIndex { NSMouseInRect(point, $0, false) }
    }

    /// Area that opens the panel when the pointer stays in it: the notch plus the
    /// margin the Hover area setting asks for. `extraBelow` reaches further down, over
    /// whatever the closed shape shows under the notch (the update sign, FR-30).
    func hoverRect(area: HoverArea, extraBelow: CGFloat = 0) -> CGRect {
        var notch = notchRect
        notch.origin.y -= extraBelow
        notch.size.height += extraBelow
        return Self.hoverRect(around: notch, area: area, edge: edge)
    }

    /// Every size keeps 4 points past the screen's edge the notch or pill is on. The
    /// pointer at the very top of a screen sits on the rect's top edge, which
    /// `CGRect.contains` leaves out. Against a side, "below" reaches into the screen
    /// and "side" along the edge; a floating pill gets "below" all around.
    static func hoverRect(around notch: CGRect, area: HoverArea, edge: PillPlacement.Edge = .top) -> CGRect {
        let side: CGFloat
        let below: CGFloat
        switch area {
        case .small: (side, below) = (0, 0)
        case .medium: (side, below) = (12, 4)
        case .large: (side, below) = (32, 12)
        }
        let beyondEdge: CGFloat = 4
        switch edge {
        case .top:
            return CGRect(x: notch.minX - side,
                          y: notch.minY - below,
                          width: notch.width + 2 * side,
                          height: notch.height + below + beyondEdge)
        case .left:
            return CGRect(x: notch.minX - beyondEdge,
                          y: notch.minY - side,
                          width: notch.width + below + beyondEdge,
                          height: notch.height + 2 * side)
        case .right:
            return CGRect(x: notch.minX - below,
                          y: notch.minY - side,
                          width: notch.width + below + beyondEdge,
                          height: notch.height + 2 * side)
        case .floating:
            return notch.insetBy(dx: -side, dy: -below)
        }
    }

    /// Area the expanded panel (or anything the notch opens into) covers: hanging down
    /// from the top of the screen, or wherever the pill opens it.
    func expandedRect(size: CGSize) -> CGRect {
        if let pillLayout {
            return pillLayout.openRect(size: size, for: placement).rect
        }
        return CGRect(x: notchRect.midX - size.width / 2,
                      y: screen.frame.maxY - size.height,
                      width: size.width,
                      height: size.height)
    }
}
