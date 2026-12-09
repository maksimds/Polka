import SwiftUI

/// Where the panel's shape sits in the panel's window (FR-32): which screen edge it
/// meets, and where it's attached while closed and while open, in the window's SwiftUI
/// space (origin at the top left). The shape grows from that point: down from the top
/// edge, inward from a side, down or up from a floating pill.
///
/// With a notch, or the pill in its standard place, both points are the middle of the
/// window's top, as the panel always was.
struct PanelShapeLayout: Equatable {
    var edge: PillPlacement.Edge = .top
    /// A floating pill with no room below opens upward, its shape attached at the bottom.
    var opensUpward = false
    var closedAnchor = CGPoint.zero
    var openAnchor = CGPoint.zero

    /// The top left corner of a shape of `size`, closed (notch-sized) or not.
    func origin(of size: CGSize, isClosed: Bool) -> CGPoint {
        let anchor = isClosed ? closedAnchor : openAnchor
        switch edge {
        case .top:
            return CGPoint(x: anchor.x - size.width / 2, y: anchor.y)
        case .left:
            return CGPoint(x: anchor.x, y: anchor.y - size.height / 2)
        case .right:
            return CGPoint(x: anchor.x - size.width, y: anchor.y - size.height / 2)
        case .floating:
            return CGPoint(x: anchor.x - size.width / 2,
                           y: opensUpward ? anchor.y - size.height : anchor.y)
        }
    }

    /// The side of the shape it grows from, for the shelf's scale as it opens.
    var growthAnchor: UnitPoint {
        switch edge {
        case .top: return .top
        case .left: return .leading
        case .right: return .trailing
        case .floating: return opensUpward ? .bottom : .top
        }
    }

    /// The update sign (FR-30) hangs under the closed shape, which only has room for it
    /// when it opens downward.
    var hasRoomForUpdateSign: Bool {
        edge == .top || (edge == .floating && !opensUpward)
    }
}
