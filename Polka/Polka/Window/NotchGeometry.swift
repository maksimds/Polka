import AppKit

/// Where the notch is on a screen, in global screen coordinates (origin bottom-left).
/// Screens without a notch get a pill-sized area at the top center instead.
struct NotchGeometry {
    let screen: NSScreen
    let notchRect: CGRect
    let hasNotch: Bool

    init(screen: NSScreen) {
        self.screen = screen
        let frame = screen.frame
        let topInset = screen.safeAreaInsets.top

        if topInset > 0,
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            let width = frame.width - left.width - right.width
            notchRect = CGRect(x: frame.minX + left.width,
                               y: frame.maxY - topInset,
                               width: width,
                               height: topInset)
            hasNotch = true
        } else {
            // A pill (FR-14) as tall as the menu bar and about as wide, relative to its
            // height, as the MacBook's notch, so it reads as the same thing.
            let menuBarHeight = max(frame.maxY - screen.visibleFrame.maxY, 24)
            let width: CGFloat = 160
            notchRect = CGRect(x: frame.midX - width / 2,
                               y: frame.maxY - menuBarHeight,
                               width: width,
                               height: menuBarHeight)
            hasNotch = false
        }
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
        return Self.hoverRect(around: notch, area: area)
    }

    /// Every size keeps 4 points above the notch. The pointer at the very top of a
    /// screen sits on the rect's top edge, which `CGRect.contains` leaves out.
    static func hoverRect(around notch: CGRect, area: HoverArea) -> CGRect {
        let side: CGFloat
        let below: CGFloat
        switch area {
        case .small: (side, below) = (0, 0)
        case .medium: (side, below) = (12, 4)
        case .large: (side, below) = (32, 12)
        }
        let above: CGFloat = 4
        return CGRect(x: notch.minX - side,
                      y: notch.minY - below,
                      width: notch.width + 2 * side,
                      height: notch.height + below + above)
    }

    /// Area the expanded panel covers, hanging down from the top of the screen.
    func expandedRect(size: CGSize) -> CGRect {
        CGRect(x: notchRect.midX - size.width / 2,
               y: screen.frame.maxY - size.height,
               width: size.width,
               height: size.height)
    }
}
