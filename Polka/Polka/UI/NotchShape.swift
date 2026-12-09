import SwiftUI

/// The panel's outline: a body hanging from the top edge of the screen with rounded
/// bottom corners, and top corners that curve outward into the screen edge, the way
/// the MacBook's own notch meets the menu bar.
///
/// Those outward curves (the "ears") are drawn outside `rect`, so the body keeps
/// exactly the size it's given and only the top edge is wider. Both radii animate,
/// so the shape can morph smoothly between the closed notch and the open panel.
///
/// A pill moved off the menu bar (FR-32) turns the same outline toward its edge:
/// against the left or right side the ears curve into that side, and floating, it has
/// no edge to meet, so it's rounded all around at `bottomRadius`.
struct NotchShape: Shape {
    /// The ears' radius on the open panel, the widest they get.
    static let openTopRadius: CGFloat = 14

    var topRadius: CGFloat
    var bottomRadius: CGFloat
    /// The screen edge the shape meets.
    var edge: PillPlacement.Edge = .top

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set {
            topRadius = newValue.first
            bottomRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        switch edge {
        case .top:
            // Along the edge is x, away from it is y.
            return path(length: rect.width, depth: rect.height) {
                CGPoint(x: rect.minX + $0, y: rect.minY + $1)
            }
        case .left:
            return path(length: rect.height, depth: rect.width) {
                CGPoint(x: rect.minX + $1, y: rect.minY + $0)
            }
        case .right:
            return path(length: rect.height, depth: rect.width) {
                CGPoint(x: rect.maxX - $1, y: rect.minY + $0)
            }
        case .floating:
            let radius = max(0, min(bottomRadius, rect.width / 2, rect.height / 2))
            return Path(roundedRect: rect, cornerRadius: radius, style: .continuous)
        }
    }

    /// The outline for a body `length` long along the screen edge and reaching `depth`
    /// away from it, drawn through `point`, which turns a place along and away from the
    /// edge into a point in the view. The ears sit outside the body, before its start
    /// and past its end.
    private func path(length: CGFloat, depth: CGFloat, _ point: (CGFloat, CGFloat) -> CGPoint) -> Path {
        // Kept small enough that the curves never cross on a short or narrow shape.
        let top = max(0, min(topRadius, depth / 2))
        let bottom = max(0, min(bottomRadius, length / 2, depth - top))

        var path = Path()
        path.move(to: point(-top, 0))
        // First ear, curving away from the screen edge into the body's side.
        path.addQuadCurve(to: point(0, top), control: point(0, 0))
        path.addLine(to: point(0, depth - bottom))
        path.addQuadCurve(to: point(bottom, depth), control: point(0, depth))
        path.addLine(to: point(length - bottom, depth))
        path.addQuadCurve(to: point(length, depth - bottom), control: point(length, depth))
        path.addLine(to: point(length, top))
        // Second ear.
        path.addQuadCurve(to: point(length + top, 0), control: point(length, 0))
        path.closeSubpath()
        return path
    }
}
