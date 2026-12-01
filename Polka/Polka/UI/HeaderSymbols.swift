import AppKit
import SwiftUI

// The header's buttons and how they move: the + turns into an × while its menu is
// open, the sort arrows part and come back on a press, the gear spins and swells, and
// the coffee cup left of the notch puffs steam as it turns on. Each moves inside its
// glass (`GlassHeaderGlyph`), so the light stays on top. With Reduce Motion nothing
// moves: the + fades into the ×, and the others only brighten for a moment.

/// What a press animates, frame by frame.
struct HeaderPress {
    /// How far each sort arrow moves away from the middle, up or down.
    var spread: CGFloat = 0
    /// The gear's turn, in degrees.
    var angle: Double = 0
    var scale: Double = 1
    /// The brief glow that stands in for movement under Reduce Motion.
    var flash: Double = 0
}

// MARK: - +

/// A + that turns 45° into an × while the menu is open, and back when it closes.
///
/// A keyframe animation, not `.animation(_:value:)`: the menu opens right after the
/// change, and while AppKit tracks it the panel didn't draw an implicit animation at
/// all, so the + stayed a + until the menu closed. Keyframes are drawn frame by frame
/// throughout (checked by capturing a harness window while its menu was open).
struct PlusCrossGlyph: View {
    let isCross: Bool

    /// 11.55 pt tall at the symbols' 14 pt, so a touch bigger to be
    /// `Glass.headerSymbolHeight` tall like the others.
    static let font = Font.system(size: 14 * Glass.headerSymbolHeight / 11.55, weight: .semibold)

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // 0 is the +, 1 the ×. Every run starts from `initialValue`, not from where the
        // last one ended, so each begins with a jump to the other end: without it, the
        // way back started at the + already and the × snapped back.
        KeyframeAnimator(initialValue: 0.0, trigger: isCross) { progress in
            Group {
                if reduceMotion {
                    ZStack {
                        Image(systemName: "plus").opacity(1 - progress)
                        Image(systemName: "xmark").opacity(progress)
                    }
                } else {
                    Image(systemName: "plus")
                        .rotationEffect(.degrees(45 * progress))
                }
            }
            .font(Self.font)
        } keyframes: { _ in
            KeyframeTrack(\.self) {
                MoveKeyframe(isCross ? 0 : 1)
                SpringKeyframe(isCross ? 1 : 0,
                               duration: reduceMotion ? 0.2 : 0.35,
                               spring: .init(duration: reduceMotion ? 0.2 : 0.35, bounce: reduceMotion ? 0 : 0.2))
            }
        }
    }
}

// MARK: - Sort

/// The sort symbol, whose arrows part on each press: the up arrow rises, the down
/// arrow drops, and both spring back.
struct SortArrowsSymbol: View {
    /// Counts presses; each new value plays the animation once.
    let presses: Int
    var tint: Color?
    let height: CGFloat
    let isGlowing: Bool

    /// How far each arrow travels.
    static let spread: CGFloat = 3
    /// 13.1 pt tall at the symbols' 14 pt, so a little smaller to be
    /// `Glass.headerSymbolHeight` tall like the others.
    static let font = Font.system(size: 14 * Glass.headerSymbolHeight / 13.1, weight: .semibold)

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        KeyframeAnimator(initialValue: HeaderPress(), trigger: presses) { press in
            GlassHeaderGlyph(tint: tint, height: height, isGlowing: isGlowing, flash: press.flash, lift: Glass.headerSymbolLift) {
                SplitArrows(spread: press.spread)
            }
        } keyframes: { _ in
            KeyframeTrack(\.spread) {
                MoveKeyframe(0)
                CubicKeyframe(reduceMotion ? 0 : Self.spread, duration: 0.16, startVelocity: 0, endVelocity: 0)
                SpringKeyframe(0, duration: 0.4, spring: .init(duration: 0.4, bounce: 0.25))
            }
            KeyframeTrack(\.flash) { Self.flash(if: reduceMotion) }
        }
    }

    /// A glow that comes and goes in about a third of a second, or nothing.
    @KeyframeTrackContentBuilder<Double>
    static func flash(if wanted: Bool) -> some KeyframeTrackContent<Double> {
        MoveKeyframe(0)
        LinearKeyframe(wanted ? 1 : 0, duration: 0.1)
        LinearKeyframe(0, duration: 0.25)
    }
}

/// `arrow.up.arrow.down` cut down the middle, so each arrow can move on its own
/// while together they're exactly the symbol as it always was.
private struct SplitArrows: View {
    let spread: CGFloat

    var body: some View {
        let symbol = Image(systemName: "arrow.up.arrow.down").font(SortArrowsSymbol.font)
        ZStack {
            symbol
                .mask { half(leading: true) }
                .offset(y: -spread)
            symbol
                .mask { half(leading: false) }
                .offset(y: spread)
        }
    }

    private func half(leading: Bool) -> some View {
        HStack(spacing: 0) {
            Color.black.opacity(leading ? 1 : 0)
            Color.black.opacity(leading ? 0 : 1)
        }
    }
}

// MARK: - Gear

/// The Settings gear, which spins once and swells a little on each press, shrinking
/// back as the turn ends.
struct GearSymbol: View {
    let presses: Int
    let height: CGFloat
    let isGlowing: Bool

    static let swell = 1.2
    /// 1 pt taller than the other symbols, at the user's request: at their 12 pt the
    /// gear looked a little small beside them.
    static let height: CGFloat = 13
    /// 14.7 pt tall at the symbols' 14 pt, so smaller to be `height` tall.
    static let font = Font.system(size: 14 * height / 14.7, weight: .semibold)
    /// Puts the gear's top level with the other symbols' tops, at the user's request,
    /// so the extra point hangs below them. Measured; negative, so it's lowered a touch.
    static let lift: CGFloat = -0.15

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        KeyframeAnimator(initialValue: HeaderPress(), trigger: presses) { press in
            GlassHeaderGlyph(height: height, isGlowing: isGlowing, flash: press.flash, lift: Self.lift) {
                Image(systemName: "gearshape.fill")
                    .font(Self.font)
                    .rotationEffect(.degrees(press.angle))
                    .scaleEffect(press.scale)
            }
        } keyframes: { _ in
            // A full turn, slow at both ends. It starts again from 0, which looks the
            // same as the 360 the last press ended on.
            KeyframeTrack(\.angle) {
                MoveKeyframe(0)
                CubicKeyframe(reduceMotion ? 0 : 360, duration: 0.6, startVelocity: 0, endVelocity: 0)
            }
            KeyframeTrack(\.scale) {
                MoveKeyframe(1)
                CubicKeyframe(reduceMotion ? 1 : Self.swell, duration: 0.25, startVelocity: 0, endVelocity: 0)
                SpringKeyframe(1, duration: 0.35, spring: .init(duration: 0.35, bounce: 0.2))
            }
            KeyframeTrack(\.flash) { SortArrowsSymbol.flash(if: reduceMotion) }
        }
    }
}

// MARK: - Coffee cup

/// The caffeinate cup (FR-28), left of the notch: clear glass while off, coffee-brown
/// glass while caffeinate keeps the display awake. Turning it on puffs steam out of
/// the cup once; turning it off only fades the brown away. With Reduce Motion there's
/// no steam, just a brief glow.
struct CoffeeCupSymbol: View {
    let isOn: Bool
    /// Counts turning on; each new value puffs the steam once.
    let puffs: Int
    let height: CGFloat
    let isGlowing: Bool

    /// #B5793F, a latte brown: a darker coffee color vanished on the black shelf.
    static let onColor = Color(.sRGB, red: 0xB5 / 255, green: 0x79 / 255, blue: 0x3F / 255)
    /// How long the steam takes, from the first wisp appearing to the last fading.
    static let steamDuration = 1.6
    /// Outlined, since filled at the other symbols' size it was 23 pt across and
    /// looked heavier than the gear. 11.8 pt tall at 12 pt, so sized to be
    /// `Glass.headerSymbolHeight` tall like the others.
    static let font = Font.system(size: 12 * Glass.headerSymbolHeight / 11.8, weight: .semibold)
    /// The symbol's width at that size: 18.75 pt at 12 pt, measured.
    static let symbolWidth: CGFloat = 18.75 * Glass.headerSymbolHeight / 11.8
    /// A touch narrower than Apple draws it, at the user's request.
    static let narrowing: CGFloat = 0.92

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        KeyframeAnimator(initialValue: SteamPuff(), trigger: puffs) { puff in
            GlassHeaderGlyph(tint: isOn ? Self.onColor : nil,
                             height: height,
                             isGlowing: isGlowing,
                             flash: puff.flash,
                             lift: Glass.headerSymbolLift) {
                Image(systemName: "cup.and.saucer")
                    .font(Self.font)
                    .scaleEffect(x: Self.narrowing, y: 1)
                    // A scale doesn't change the frame; this does, so the cup's edge
                    // stays where the gap to the notch is measured from.
                    .frame(width: Self.symbolWidth * Self.narrowing)
            }
            // Over the cup, outside the symbol's frame, so the frame (and the click
            // area around it) stays just the cup.
            .overlay {
                CoffeeSteam(time: puff.time)
                    .frame(width: CoffeeSteam.size.width, height: CoffeeSteam.size.height)
                    .offset(x: CoffeeSteam.offset.width, y: CoffeeSteam.offset.height - Glass.headerSymbolLift)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        } keyframes: { _ in
            KeyframeTrack(\.time) {
                MoveKeyframe(0)
                LinearKeyframe(reduceMotion ? 0 : 1, duration: Self.steamDuration)
            }
            KeyframeTrack(\.flash) { SortArrowsSymbol.flash(if: reduceMotion) }
        }
        .animation(.easeOut(duration: 0.25), value: isOn)
    }
}

/// What the cup's puff animates.
struct SteamPuff {
    /// From 0 to 1 over the whole puff. Nothing shows at either end.
    var time: Double = 0
    var flash: Double = 0
}

/// Three thin wisps of steam over the cup, each rising out of it, swaying as it
/// goes and fading at the top, one a little after the other.
struct CoffeeSteam: View {
    let time: Double

    /// The room the wisps rise in, and where it sits from the cup's middle: over the
    /// cup itself, left of the handle.
    static let size = CGSize(width: 9, height: 10)
    static let offset = CGSize(width: -1.2, height: -9)

    /// Each wisp: where it rises across the room (0 to 1), when it starts in the puff,
    /// and how far it sways, in points. All sway the same way, so they never cross.
    private static let wisps: [(x: Double, start: Double, sway: Double)] = [
        (0.15, 0.0, 1.1),
        (0.5, 0.18, 1.3),
        (0.85, 0.08, 1.1),
    ]
    /// How much of the puff each wisp lasts.
    private static let span = 0.75

    var body: some View {
        Canvas { context, size in
            for wisp in Self.wisps {
                let life = (time - wisp.start) / Self.span
                guard life > 0, life < 1 else { continue }
                // Fades in quickly, out slowly, and rises the whole time.
                let opacity = min(life / 0.25, 1) * (1 - life) * 0.95
                let rise = life * 5
                var path = Path()
                let steps = 12
                for step in 0...steps {
                    let along = Double(step) / Double(steps)
                    let x = size.width * wisp.x
                        + wisp.sway * sin(along * .pi * 1.6 + life * .pi * 2) * (0.4 + along * 0.6)
                    let y = size.height * (1 - along * 0.85) - rise
                    if step == 0 {
                        path.move(to: CGPoint(x: x, y: y))
                    } else {
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                }
                context.opacity = opacity
                // Fainter toward the top, as steam thins.
                context.stroke(path,
                               with: .linearGradient(Gradient(colors: [.white.opacity(0.9), .white.opacity(0)]),
                                                     startPoint: CGPoint(x: 0, y: size.height - rise),
                                                     endPoint: CGPoint(x: 0, y: -rise)),
                               style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
            }
        }
        .blur(radius: 0.3)
    }
}

// MARK: - Broom

/// The Clean button (FR-29), left of the coffee cup: a straw broom, leaning as if in
/// use. A press sweeps it, as if it had started on the dust: a little wind-up, two
/// strokes to the right, each kicking up a puff of dust off the straw's ends, then it
/// settles. It swings from the top of the handle, where a hand would hold it. With
/// Reduce Motion it only glows for a moment.
struct BroomSymbol: View {
    let presses: Int
    let height: CGFloat
    let isGlowing: Bool

    /// The broom's width at `Glass.headerSymbolHeight`, from its shape's proportions.
    static var width: CGFloat { Glass.headerSymbolHeight * BroomShape.aspectRatio }
    /// How long after a press Clean opens: once the first stroke has kicked up its
    /// dust, so the sweep is seen before the shelf turns into Clean.
    static let openDelay = 0.42
    /// From the press to the last of the dust fading.
    static let dustDuration = 1.0
    /// The broom's straw and thin handle give the halo little to spread from, so it
    /// glows harder to look as lit as the gear under the pointer.
    static let haloStrength = 2.6

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        KeyframeAnimator(initialValue: BroomSweep(), trigger: presses) { sweep in
            GlassHeaderGlyph(height: height,
                             isGlowing: isGlowing,
                             flash: sweep.flash,
                             lift: Glass.headerSymbolLift,
                             haloStrength: Self.haloStrength) {
                BroomShape()
                    .frame(width: Self.width, height: Glass.headerSymbolHeight)
                    .rotationEffect(.degrees(sweep.angle), anchor: .topTrailing)
            }
            // Over the broom, outside its frame, so the frame (and the click area
            // around it) stays just the broom.
            .overlay {
                BroomDust(time: sweep.time)
                    .frame(width: BroomDust.size.width, height: BroomDust.size.height)
                    .offset(y: -Glass.headerSymbolLift)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        } keyframes: { _ in
            // Negative swings the straw right, the way it sweeps. A wind-up the other
            // way first, then two strokes, the second a little shorter.
            KeyframeTrack(\.angle) {
                let still = reduceMotion ? 0.0 : 1.0
                MoveKeyframe(0)
                CubicKeyframe(8 * still, duration: 0.1, startVelocity: 0, endVelocity: 0)
                CubicKeyframe(-14 * still, duration: 0.16)
                CubicKeyframe(5 * still, duration: 0.13)
                CubicKeyframe(-10 * still, duration: 0.14)
                SpringKeyframe(0, duration: 0.35, spring: .init(duration: 0.35, bounce: 0.3))
            }
            KeyframeTrack(\.time) {
                MoveKeyframe(0)
                LinearKeyframe(reduceMotion ? 0 : Self.dustDuration, duration: Self.dustDuration)
            }
            KeyframeTrack(\.flash) { SortArrowsSymbol.flash(if: reduceMotion) }
        }
    }
}

/// What the broom's sweep animates.
struct BroomSweep {
    /// The broom's swing, in degrees, from the top of its handle.
    var angle: Double = 0
    /// Seconds since the press, for the dust. Nothing shows at 0.
    var time: Double = 0
    var flash: Double = 0
}

/// The dust a sweep kicks up: at each stroke a few motes fly off the straw's ends to
/// the right and upward, slowing and fading, with a faint cloud swelling behind them.
struct BroomDust: View {
    let time: Double

    /// The room the dust flies in, centered on the broom: mostly to its right, toward
    /// the cup, which is `Glass.headerSymbolSpacing` away.
    static let size = CGSize(width: 44, height: 28)

    /// Each stroke's start, in seconds from the press.
    private static let strokes = [0.12, 0.40]
    /// How long a mote lasts.
    private static let life = 0.5
    /// Each mote: its direction, in degrees above the ground, how far it flies, its
    /// radius, and how long after its stroke it leaves.
    private static let motes: [(angle: Double, distance: Double, radius: Double, delay: Double)] = [
        (8, 9.5, 0.75, 0.00),
        (22, 8.0, 0.6, 0.02),
        (35, 6.5, 0.85, 0.01),
        (50, 5.0, 0.55, 0.04),
        (15, 6.0, 0.5, 0.05),
        (62, 3.5, 0.7, 0.03),
        (28, 10.5, 0.45, 0.06),
    ]

    var body: some View {
        Canvas { context, size in
            guard time > 0 else { return }
            let broom = CGSize(width: BroomSymbol.width, height: Glass.headerSymbolHeight)
            let corner = CGPoint(x: (size.width - broom.width) / 2, y: (size.height - broom.height) / 2)
            let ends = BroomShape.strawEnds(in: broom)
            // From between the middle of the straw's ends and the end that leads the
            // stroke, where the straw meets the ground.
            let origin = CGPoint(x: corner.x + (ends.middle.x + ends.leading.x) / 2,
                                 y: corner.y + (ends.middle.y + ends.leading.y) / 2)
            for (index, stroke) in Self.strokes.enumerated() {
                // A soft cloud swelling where the straw swept.
                let cloudAge = (time - stroke) / (Self.life * 1.4)
                if cloudAge > 0, cloudAge < 1 {
                    let radius = 1.5 + cloudAge * 3.5
                    let center = CGPoint(x: origin.x + 2 + cloudAge * 4, y: origin.y - 1 - cloudAge * 2)
                    context.opacity = 0.22 * (1 - cloudAge) * min(cloudAge / 0.15, 1)
                    context.fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                                        width: radius * 2, height: radius * 2)),
                                 with: .color(.white))
                }
                for (number, mote) in Self.motes.enumerated() {
                    // The second stroke's motes fly a little lower and shorter.
                    let scale = index == 0 ? 1.0 : 0.8
                    let age = (time - stroke - mote.delay) / Self.life
                    guard age > 0, age < 1 else { continue }
                    // Fast off the straw, slowing as it goes, sinking a touch at the end.
                    let travel: Double = 1 - (1 - age) * (1 - age)
                    let angle: Double = (mote.angle - Double(index) * 6) * .pi / 180
                    let distance: Double = mote.distance * scale * travel
                    let x: Double = origin.x + cos(angle) * distance + Double(number % 3) * 0.4
                    let y: Double = origin.y - sin(angle) * distance + age * age * 1.5
                    let fadeIn: Double = min(age / 0.1, 1)
                    context.opacity = 0.85 * fadeIn * (1 - age)
                    let r: Double = mote.radius
                    context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                                 with: .color(.white))
                }
            }
        }
        .blur(radius: 0.25)
    }
}

/// The way back from Clean, where the gear is on the shelf: a return arrow in the
/// header symbols' glass, as tall as they are.
struct ReturnArrowSymbol: View {
    let height: CGFloat
    let isGlowing: Bool

    /// 13.6 pt tall at 14 pt, measured, so smaller to be `Glass.headerSymbolHeight`
    /// tall like the others.
    static let font = Font.system(size: 14 * Glass.headerSymbolHeight / 13.6, weight: .semibold)

    var body: some View {
        GlassHeaderGlyph(height: height, isGlowing: isGlowing, lift: Glass.headerSymbolLift) {
            Image(systemName: "arrow.uturn.backward")
                .font(Self.font)
        }
    }
}

/// A broom drawn by hand, since SF Symbols has none, after a classic straw broom: a
/// long handle, a band wrapped round where the straw is tied on, and the straw
/// fanning out wide, cut by slits that spread like the straws do, the whole leaning
/// left as if in use. Drawn upright, turned, then scaled to fill the frame's height
/// exactly, so it stands as tall as the other header symbols. Filled, so glass shades
/// it like them.
struct BroomShape: Shape {
    /// How far it leans, in degrees, top to the right.
    static let lean = 36.0
    /// Width over height once leaning.
    static let aspectRatio: CGFloat = {
        let bounds = Path(uprightPath()).applying(rotation).boundingRect
        return bounds.width / bounds.height
    }()

    private static var rotation: CGAffineTransform {
        CGAffineTransform(rotationAngle: lean * .pi / 180)
    }

    /// Where the straw ends, in the frame's own points from its top left, for the
    /// dust a sweep kicks up: the middle of the straw's ends, and the end that leads
    /// a sweep to the right.
    static func strawEnds(in size: CGSize) -> (middle: CGPoint, leading: CGPoint) {
        let transform = fitting(in: CGRect(origin: .zero, size: size))
        return (CGPoint(x: 0, y: 25).applying(transform), CGPoint(x: 10, y: 24.2).applying(transform))
    }

    func path(in rect: CGRect) -> Path {
        Path(Self.uprightPath()).applying(Self.fitting(in: rect))
    }

    /// Turns the upright broom to lean, and scales it to fill `rect`'s height.
    private static func fitting(in rect: CGRect) -> CGAffineTransform {
        let bounds = Path(uprightPath()).applying(rotation).boundingRect
        let scale = min(rect.height / bounds.height, rect.width / bounds.width)
        return rotation
            .concatenating(CGAffineTransform(translationX: -bounds.midX, y: -bounds.midY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: rect.midX, y: rect.midY))
    }

    /// The broom standing up, in its own units, y down: the handle's top at 0, the
    /// straw's ends at about 25.
    private static func uprightPath() -> CGPath {
        let handle = CGPath(roundedRect: CGRect(x: -1.4, y: 0, width: 2.8, height: 11.4),
                            cornerWidth: 1.4, cornerHeight: 1.4, transform: nil)
        // The band, a little wider than the handle, with a groove round its middle
        // where the cord is wrapped.
        let band = CGPath(roundedRect: CGRect(x: -3.0, y: 10.4, width: 6.0, height: 3.4),
                          cornerWidth: 1.0, cornerHeight: 1.0, transform: nil)
        let groove = CGPath(rect: CGRect(x: -3.3, y: 11.8, width: 6.6, height: 0.65), transform: nil)
        // The straw: narrow under the band, flaring more and more toward its ends,
        // which bow out a little.
        let straw = CGMutablePath()
        straw.move(to: CGPoint(x: -3.0, y: 14.2))
        straw.addLine(to: CGPoint(x: 3.0, y: 14.2))
        straw.addQuadCurve(to: CGPoint(x: 10.0, y: 24.2), control: CGPoint(x: 4.4, y: 19.6))
        straw.addQuadCurve(to: CGPoint(x: -10.0, y: 24.2), control: CGPoint(x: 0, y: 26.2))
        straw.addQuadCurve(to: CGPoint(x: -3.0, y: 14.2), control: CGPoint(x: -4.4, y: 19.6))
        straw.closeSubpath()
        // Slits fanning out from under the band, as the straws spread, running out
        // past the ends so those come out ragged.
        let slits = CGMutablePath()
        let apex = CGPoint(x: 0, y: 10)
        for end in [-6.6, -2.2, 2.2, 6.6] {
            let bottom = CGPoint(x: end, y: 27)
            let start = 17.2
            let along = (start - apex.y) / (bottom.y - apex.y)
            slits.move(to: CGPoint(x: apex.x + (bottom.x - apex.x) * along, y: start))
            slits.addLine(to: bottom)
        }
        let cuts = slits.copy(strokingWithWidth: 1.0, lineCap: .butt, lineJoin: .miter, miterLimit: 4)
        return handle
            .union(band.subtracting(groove))
            .union(straw.subtracting(cuts))
    }
}

// MARK: - Hover

/// Tells a header button when the pointer is over it, through an AppKit tracking
/// area. SwiftUI's own hover only follows the pointer while the app is active, and
/// Polka almost never is. It takes no clicks (`hitTest` is nil), so they reach the
/// button underneath.
///
/// The shelf's views stay in place while the panel is closed, so the hover is only
/// reported while `isActive` (the shelf is open), and checked afresh when it opens.
struct HeaderHoverArea: NSViewRepresentable {
    let isActive: Bool
    let onChange: @MainActor (Bool) -> Void

    func makeNSView(context: Context) -> HeaderHoverView {
        HeaderHoverView()
    }

    func updateNSView(_ view: HeaderHoverView, context: Context) {
        view.onChange = onChange
        view.isActive = isActive
    }
}

final class HeaderHoverView: NSView {
    var onChange: (@MainActor (Bool) -> Void)?
    var isActive = false {
        didSet {
            guard isActive != oldValue else { return }
            // Opened or closed: where's the pointer now? Tracking areas only report
            // crossing an edge, and the pointer may have crossed none.
            report(isActive && isPointerInside)
        }
    }
    private var isHovered = false

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        report(isActive)
    }

    override func mouseExited(with event: NSEvent) {
        report(false)
    }

    private var isPointerInside: Bool {
        guard let window else { return false }
        return bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    private func report(_ hovered: Bool) {
        guard hovered != isHovered else { return }
        isHovered = hovered
        // A tick later: this can run while SwiftUI is updating the view.
        DispatchQueue.main.async { [onChange] in onChange?(hovered) }
    }
}
