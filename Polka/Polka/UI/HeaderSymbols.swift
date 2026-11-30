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
