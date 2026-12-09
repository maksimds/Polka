import AppKit
import SwiftUI

// MARK: - Showing

/// Decides which of the panel's tooltips shows, if any. There's one for the whole
/// panel, as with macOS's own tooltips: one shows after the pointer has rested on a
/// button for `delay`, and once one has shown, moving on to the next button shows
/// its tooltip at once (within `warmTime` of the last one going).
///
/// macOS's own tooltips (`.help`) only show while their app is active, and Polka
/// almost never is, so the panel draws its own.
///
/// Any press in Polka hides the tooltip, and the button pressed shows none again
/// until the pointer has left it: a press opens a menu, turns the shelf into Clean,
/// or starts something, and the tooltip would only be in the way.
@MainActor
final class TooltipCenter: ObservableObject {
    static let shared = TooltipCenter()

    /// The tooltip showing, by the id of the button it belongs to.
    @Published private(set) var shownID: UUID?

    /// How long the pointer rests on a button before its tooltip shows.
    static let delay: TimeInterval = 1.2
    /// How soon after one tooltip goes the next shows without waiting.
    static let warmTime: TimeInterval = 0.5

    private var hoveredID: UUID?
    /// Pressed while hovered: shows nothing until the pointer leaves it.
    private var pressedID: UUID?
    private var pending: DispatchWorkItem?
    private var lastHidden = Date.distantPast
    private var pressMonitor: Any?

    private init() {
        // Local, so only presses in Polka's own windows: the panel, and Settings.
        pressMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { event in
            MainActor.assumeIsolated { TooltipCenter.shared.pressed() }
            return event
        }
    }

    /// The pointer came onto a button with a tooltip, or left it. Enter and leave can
    /// arrive in either order when the pointer moves straight from one to the next.
    func hover(_ id: UUID, _ isHovered: Bool) {
        if isHovered {
            hoveredID = id
            pending?.cancel()
            pending = nil
            guard pressedID != id else { return }
            // Settings' "Show tooltips (hints)", read afresh each time.
            guard ShelfSettings().showsTooltips else { return }
            if shownID != nil || Date().timeIntervalSince(lastHidden) < Self.warmTime {
                show(id)
            } else {
                let work = DispatchWorkItem { [weak self] in
                    guard let self, self.hoveredID == id else { return }
                    // A drag is going on: no tooltips under it.
                    guard NSEvent.pressedMouseButtons == 0 else { return }
                    self.show(id)
                }
                pending = work
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.delay, execute: work)
            }
        } else {
            if pressedID == id { pressedID = nil }
            guard hoveredID == id else { return }
            hoveredID = nil
            pending?.cancel()
            pending = nil
            if shownID == id { hide() }
        }
    }

    private func pressed() {
        pending?.cancel()
        pending = nil
        pressedID = hoveredID
        if shownID != nil { hide() }
    }

    private func show(_ id: UUID) {
        guard shownID != id else { return }
        shownID = id
    }

    private func hide() {
        shownID = nil
        lastHidden = Date()
    }
}

// MARK: - Placing

/// The room the panel's tooltips stay inside: the open panel, named as a coordinate
/// space, and its width in the environment. A tooltip under a button near the
/// panel's edge slides inward rather than being cut off by the panel's outline.
enum TooltipRoom {
    static let space = "Polka.tooltipRoom"
    /// How close a tooltip comes to the panel's side.
    static let margin: CGFloat = 10
}

private struct TooltipRoomWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

extension EnvironmentValues {
    /// The width of the room tooltips stay inside, or nil to leave them centered.
    var tooltipRoomWidth: CGFloat? {
        get { self[TooltipRoomWidthKey.self] }
        set { self[TooltipRoomWidthKey.self] = newValue }
    }
}

extension View {
    /// Makes this view, the open panel, the room its tooltips stay inside.
    func tooltipRoom(width: CGFloat) -> some View {
        coordinateSpace(.named(TooltipRoom.space))
            .environment(\.tooltipRoomWidth, width)
    }

    /// A short tooltip (four words at most) for a button in the open panel, shown while
    /// `isHovered` after the pointer has rested on it (see `TooltipCenter`), under
    /// the button (or over it, for one at the panel's bottom), centered on it unless
    /// that would run past the panel's side. Nil shows none. VoiceOver reads it as
    /// the button's hint, unless `isAccessibilityHint` is off for a button that
    /// gives its hint another way.
    ///
    /// `gap` is from the view's frame, not what's drawn in it: a header symbol's
    /// frame is as tall as the notch, so it takes `PanelTooltip.headerGap`.
    func panelTooltip(_ text: String?,
                      isHovered: Bool,
                      edge: VerticalEdge = .bottom,
                      gap: CGFloat = PanelTooltip.gap,
                      isAccessibilityHint: Bool = true) -> some View {
        modifier(PanelTooltip(text: text, isHovered: isHovered, edge: edge, gap: gap,
                              isAccessibilityHint: isAccessibilityHint))
    }
}

struct PanelTooltip: ViewModifier {
    let text: String?
    let isHovered: Bool
    let edge: VerticalEdge
    let gap: CGFloat
    let isAccessibilityHint: Bool

    /// From a button's frame to its tooltip.
    static let gap: CGFloat = 4
    /// For the header's symbols and titles, whose frames are as tall as the notch and
    /// sit `NotchView.headerDrop` (2 pt) below it: the tooltip's top is 6 pt under the
    /// notch, clear of it (at -2 it touched the notch's bottom edge), and about 14 pt
    /// under the glyph, which sits about 10 pt above its frame's bottom.
    static let headerGap: CGFloat = 4

    @ObservedObject private var center = TooltipCenter.shared
    @State private var id = UUID()
    /// Where the button is in the panel.
    @State private var anchor = CGRect.zero
    @Environment(\.tooltipRoomWidth) private var roomWidth
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let isShown = text != nil && center.shownID == id
        content
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .named(TooltipRoom.space))
            } action: { frame in
                anchor = frame
            }
            .overlay(alignment: edge == .bottom ? .bottom : .top) {
                ZStack {
                    if isShown, let text {
                        TooltipBubble(text: text)
                            .transition(transition)
                    }
                }
                .fixedSize()
                .alignmentGuide(HorizontalAlignment.center) { d in
                    centerGuide(width: d.width)
                }
                .alignmentGuide(edge == .bottom ? VerticalAlignment.bottom : VerticalAlignment.top) { d in
                    edge == .bottom ? d[.top] - gap : d[.bottom] + gap
                }
                .animation(isShown ? .easeOut(duration: 0.15) : .easeOut(duration: 0.1), value: isShown)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .onChange(of: isHovered && text != nil) { _, hovered in
                center.hover(id, hovered)
            }
            .onAppear {
                if isHovered, text != nil { center.hover(id, true) }
            }
            .onDisappear {
                center.hover(id, false)
            }
            .accessibilityHint(isAccessibilityHint ? (text ?? "") : "")
    }

    /// Where along the tooltip the button's middle falls: its own middle, unless
    /// that would put it past the panel's side, when it slides inward.
    private func centerGuide(width: CGFloat) -> CGFloat {
        guard let roomWidth, anchor != .zero else { return width / 2 }
        let centered = anchor.midX - width / 2
        let lowest = TooltipRoom.margin
        let highest = roomWidth - TooltipRoom.margin - width
        let minX = highest < lowest ? centered : min(max(centered, lowest), highest)
        return anchor.midX - minX
    }

    /// Grows out of the button a little as it fades in. Reduce Motion fades only.
    private var transition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .opacity.combined(with: .scale(scale: 0.94, anchor: edge == .bottom ? .top : .bottom))
    }
}

/// The tooltip itself, drawn like a macOS menu in dark mode, at the user's request
/// (measured from a screenshot of the Window menu): a grey body, #3E3D3B, a 0.5 pt
/// near-black outline with a 1 pt light rim just inside it, 7 pt corners, the menu's
/// 13 pt text in 90% white, and a menu's soft shadow. A touch see-through, like the
/// menu's material; solid with Reduce Transparency.
struct TooltipBubble: View {
    let text: String

    static let cornerRadius: CGFloat = 7
    static let fill = Color(.sRGB, red: 0x3E / 255, green: 0x3D / 255, blue: 0x3B / 255)

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(.white.opacity(0.9))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background {
                shape
                    .fill(Self.fill.opacity(reduceTransparency ? 1 : 0.97))
                    // The light rim, just inside the outline.
                    .overlay { shape.inset(by: 0.5).strokeBorder(.white.opacity(0.26), lineWidth: 1) }
                    // The outline: half a point of near black at the very edge.
                    .overlay { shape.strokeBorder(.black.opacity(0.9), lineWidth: 0.5) }
                    .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
            }
    }
}
