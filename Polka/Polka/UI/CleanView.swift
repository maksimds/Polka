import SwiftUI

// The Clean screen (FR-29, `CleanPRD.md`): what the open shelf turns into when the
// broom left of the coffee cup is clicked. Its header ("Clean" and the ×) is drawn by
// `NotchView`, in the header strip beside the notch; this is everything under it.

/// The parts of Clean, picked from the bar at its top.
enum CleanTab: Int, CaseIterable {
    /// "Tidy Up": junk in your own Library, such as caches, logs, crash reports and
    /// Xcode's leftovers.
    case tidyUp
    /// What takes up space, folder by folder, biggest first.
    case explorer

    var title: String {
        switch self {
        case .tidyUp: return "Tidy Up"
        case .explorer: return "Explorer"
        }
    }

    /// Shown left of the part's name.
    var symbol: String {
        switch self {
        case .tidyUp: return "sparkles"
        case .explorer: return "internaldrive"
        }
    }
}

/// Everything on the Clean screen under its header: the bar picking a part, then
/// that part.
struct CleanView: View {
    let tab: CleanTab
    let headerHeight: CGFloat
    let onChoose: @MainActor (CleanTab) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 10) {
            CleanTabBar(selection: tab, onChoose: onChoose)
            ZStack {
                page
                    .id(tab)
                    .transition(.opacity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeOut(duration: reduceMotion ? 0.1 : 0.15), value: tab)
        }
        .padding(.top, headerHeight + 8)
        .padding(.horizontal, NotchView.sideInset)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var page: some View {
        switch tab {
        case .tidyUp:
            CleanPlaceholder(symbol: "sparkles",
                             title: "Find junk you don't need",
                             detail: "Caches, logs, crash reports and Xcode's leftovers in your Library")
        case .explorer:
            CleanPlaceholder(symbol: "internaldrive",
                             title: "See what takes up space",
                             detail: "Your folders and files, biggest first")
        }
    }
}

/// What a part shows before it has anything: its symbol in glass and two lines.
private struct CleanPlaceholder: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 8) {
            GlassGlyph(gloss: GlassHeaderSymbol.gloss) {
                Image(systemName: symbol)
                    .font(.system(size: 26, weight: .medium))
            }
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.55))
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 6)
    }
}

/// The bar at the top of Clean, after Settings' tab bar but drawn for the dark
/// panel: a faint rounded groove split into equal parts, each its symbol left of its
/// name, and the chosen one on a segment of glass that slides over when another is
/// picked. Narrower than the panel and centered, since it only holds two.
struct CleanTabBar: View {
    let selection: CleanTab
    let onChoose: @MainActor (CleanTab) -> Void

    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let height: CGFloat = 26
    static let width: CGFloat = 240
    /// Between the groove's edge and the chosen part's segment.
    static let inset: CGFloat = 2
    static let cornerRadius: CGFloat = 8

    var body: some View {
        HStack(spacing: 0) {
            ForEach(CleanTab.allCases, id: \.self) { tab in
                item(tab)
            }
        }
        .padding(Self.inset)
        .frame(width: Self.width, height: Self.height)
        .background { groove }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Clean")
    }

    private var groove: some View {
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        return shape
            .fill(Color.white.opacity(0.06))
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.05), .white.opacity(0.12)],
                                                  startPoint: .top, endPoint: .bottom),
                                   lineWidth: 0.75)
            }
    }

    private func item(_ tab: CleanTab) -> some View {
        let isSelected = tab == selection
        return Button {
            guard tab != selection else { return }
            withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(duration: 0.35, bounce: 0.15)) {
                onChoose(tab)
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 11, weight: .medium))
                Text(tab.title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
            }
            .foregroundStyle(.white.opacity(isSelected ? 1 : 0.65))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(CleanTabPressStyle())
        // Behind the button rather than in its label, so a press dims only the label.
        .background {
            if isSelected {
                GlassSurface(RoundedRectangle(cornerRadius: Self.cornerRadius - Self.inset, style: .continuous))
                    .matchedGeometryEffect(id: "selection", in: namespace)
            }
        }
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

private struct CleanTabPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
