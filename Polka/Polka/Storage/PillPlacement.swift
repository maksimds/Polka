import CoreGraphics
import Foundation

/// Where the pill sits on a screen without a notch (FR-32). It's dragged there with
/// Command held: along the top edge, where it starts; flush against the left or right
/// edge, where it turns vertical; or anywhere else, floating. Each display keeps its
/// own, as shares of the screen, so a change of resolution keeps it in the same place.
struct PillPlacement: Codable, Equatable {
    enum Edge: String, Codable {
        case top
        case left
        case right
        /// Away from every edge, a capsule of its own.
        case floating

        /// The pill stands upright against a side of the screen.
        var isVertical: Bool { self == .left || self == .right }
    }

    var edge: Edge
    /// The pill's middle as a share of the screen, from its left (0) to its right (1).
    /// Unused against a side, where the pill is always flush with it.
    var x: Double
    /// The pill's middle as a share of the screen, from its top (0) to its bottom (1).
    /// Unused at the top, where the pill is always in the menu bar.
    var y: Double

    /// Where it always was: in the menu bar, in the middle.
    static let standard = PillPlacement(edge: .top, x: 0.5, y: 0)
}

/// The pill's and the open shelf's rectangles on one screen, in AppKit's screen points
/// (origin at the bottom left), for wherever the pill has been put. Plain arithmetic, so
/// it's checked by tests without a screen.
struct PillLayout {
    /// The pill's length, along its edge: about as wide, for its height, as a notch.
    static let length: CGFloat = 160
    /// How near an edge the pill's middle has to come to snap onto it.
    static let snapDistance: CGFloat = 40
    /// How far a floating pill, or the shelf, keeps from the screen's sides.
    static let margin: CGFloat = 8
    /// The outward curves the open shelf has where it meets an edge, which reach past
    /// its sides and must stay on screen too (`NotchShape.openTopRadius`).
    static let earRoom: CGFloat = 14

    /// The whole screen.
    let frame: CGRect
    /// The screen less the menu bar and the Dock.
    let visible: CGRect
    /// The pill's other measure: the menu bar's height.
    let thickness: CGFloat

    /// The pill, upright against a side, lying flat elsewhere.
    func pillRect(for placement: PillPlacement) -> CGRect {
        switch placement.edge {
        case .top:
            let mid = clamp(frame.minX + placement.x * frame.width,
                            frame.minX + Self.length / 2 + Self.margin,
                            frame.maxX - Self.length / 2 - Self.margin)
            return CGRect(x: mid - Self.length / 2, y: frame.maxY - thickness,
                          width: Self.length, height: thickness)
        case .left, .right:
            let mid = clamp(frame.maxY - placement.y * frame.height,
                            visible.minY + Self.length / 2 + Self.margin,
                            visible.maxY - Self.length / 2 - Self.margin)
            let x = placement.edge == .left ? frame.minX : frame.maxX - thickness
            return CGRect(x: x, y: mid - Self.length / 2, width: thickness, height: Self.length)
        case .floating:
            let midX = clamp(frame.minX + placement.x * frame.width,
                             visible.minX + Self.length / 2 + Self.margin,
                             visible.maxX - Self.length / 2 - Self.margin)
            let midY = clamp(frame.maxY - placement.y * frame.height,
                             visible.minY + thickness / 2 + Self.margin,
                             visible.maxY - thickness / 2 - Self.margin)
            return CGRect(x: midX - Self.length / 2, y: midY - thickness / 2,
                          width: Self.length, height: thickness)
        }
    }

    /// The placement for a pill dragged with its middle at `center` by a pointer at
    /// `pointer`: snapped onto the nearest edge the pointer is within `snapDistance` of
    /// (the bottom, the Dock's, never), floating otherwise. The pointer decides, not the
    /// middle: a pill picked up by its end has its middle up to half its length away,
    /// and the pointer can't go past the screen's edge to bring it there.
    func placement(forCenter center: CGPoint, pointer: CGPoint) -> PillPlacement {
        let x = clamp((center.x - frame.minX) / frame.width, 0, 1)
        let y = clamp((frame.maxY - center.y) / frame.height, 0, 1)
        // How far the pointer is from the middle of a pill on each edge.
        let distances: [(PillPlacement.Edge, CGFloat)] = [
            (.top, frame.maxY - thickness / 2 - pointer.y),
            (.left, pointer.x - frame.minX - thickness / 2),
            (.right, frame.maxX - thickness / 2 - pointer.x),
        ]
        let nearest = distances.min { $0.1 < $1.1 }
        if let nearest, nearest.1 <= Self.snapDistance {
            return PillPlacement(edge: nearest.0, x: x, y: y)
        }
        return PillPlacement(edge: .floating, x: x, y: y)
    }

    /// The open shelf (or anything the pill opens into) of `size`, and whether it opens
    /// upward. At the top it hangs from the screen's edge; against a side it's flush with
    /// it; floating, it opens down from the pill's top, or up from its bottom when there's
    /// no room below. It's lined up with the pill as far as the screen allows.
    func openRect(size: CGSize, for placement: PillPlacement) -> (rect: CGRect, opensUpward: Bool) {
        let pill = pillRect(for: placement)
        switch placement.edge {
        case .top:
            let x = clamp(pill.midX - size.width / 2,
                          frame.minX + Self.earRoom, frame.maxX - Self.earRoom - size.width)
            return (CGRect(x: x, y: frame.maxY - size.height, width: size.width, height: size.height), false)
        case .left, .right:
            let y = clamp(pill.midY - size.height / 2,
                          visible.minY + Self.earRoom, visible.maxY - Self.earRoom - size.height)
            let x = placement.edge == .left ? frame.minX : frame.maxX - size.width
            return (CGRect(x: x, y: y, width: size.width, height: size.height), false)
        case .floating:
            let x = clamp(pill.midX - size.width / 2,
                          visible.minX + Self.margin, visible.maxX - Self.margin - size.width)
            let roomBelow = pill.maxY - size.height >= visible.minY + Self.margin
            let y = roomBelow
                ? pill.maxY - size.height
                : clamp(pill.minY, visible.minY + Self.margin, visible.maxY - Self.margin - size.height)
            return (CGRect(x: x, y: y, width: size.width, height: size.height), !roomBelow)
        }
    }

    /// High wins over low when they cross, as on a screen too short for the shelf,
    /// which then keeps to the top, under the menu bar.
    private func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
        min(max(value, low), high)
    }
}
