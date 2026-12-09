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
    /// Your apps, each deleted for good with the files it left in a Library.
    case uninstaller

    var title: String {
        switch self {
        case .tidyUp: return "Tidy Up"
        case .explorer: return "Explorer"
        case .uninstaller: return "Uninstaller"
        }
    }

    /// What the part is for, in a few words: its tab's tooltip.
    var tooltip: String {
        switch self {
        case .tidyUp: return "Remove junk files"
        case .explorer: return "See what takes space"
        case .uninstaller: return "Delete apps completely"
        }
    }

    /// Shown left of the part's name.
    var symbol: String {
        switch self {
        case .tidyUp: return "sparkles"
        case .explorer: return "internaldrive"
        case .uninstaller: return "xmark.app"
        }
    }
}

/// Everything on the Clean screen under its header: the bar picking a part, then
/// that part.
struct CleanView: View {
    let tab: CleanTab
    let tidyUp: TidyUp
    let explorer: Explorer
    let explorerActions: ExplorerActions
    /// Where rows moved to the Trash turn to dust, over the whole panel.
    let dust: DustField
    /// Typing in Explorer's or the Uninstaller's search field.
    let typing: CleanTyping
    let uninstaller: Uninstaller
    let headerHeight: CGFloat
    /// From the panel's sides to the page's edges: where the shelf's first and last
    /// pictures start and end, so the lists line up with "Polka" and the arrow above
    /// them, as the tiles do on the shelf.
    let sideInset: CGFloat
    let onChoose: @MainActor (CleanTab) -> Void

    /// Added to a bar's 6 pt spacing before its glass symbols (the search and the
    /// arrow), so the text beside them has 10 pt, as in Tidy Up's bottom bar.
    static let symbolLeadingGap: CGFloat = 4

    /// From the screen's top to the top of "Polka"'s letters, which sit 5.7 pt above
    /// the middle of the header strip (measured, at `GlassTitle`'s 15 pt bold), the
    /// strip itself `NotchView.headerDrop` below the notch's middle. The tab bar sits
    /// this far under the notch, and the page this far under the tab bar, at the
    /// user's request.
    static func gap(headerHeight: CGFloat) -> CGFloat {
        headerHeight / 2 + NotchView.headerDrop - titleCapHalf
    }

    /// Half the height of "Polka"'s capitals, from the middle of its line, measured.
    static let titleCapHalf: CGFloat = 5.7

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let gap = Self.gap(headerHeight: headerHeight)
        VStack(spacing: gap) {
            CleanTabBar(selection: tab, onChoose: onChoose)
                // Over the page, so the tabs' tooltips are too.
                .zIndex(1)
            ZStack {
                page
                    .id(tab)
                    .transition(.opacity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeOut(duration: reduceMotion ? 0.1 : 0.15), value: tab)
        }
        .padding(.top, headerHeight + gap)
        .padding(.horizontal, sideInset)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var page: some View {
        switch tab {
        case .tidyUp:
            TidyUpView(tidyUp: tidyUp)
        case .explorer:
            ExplorerView(explorer: explorer, actions: explorerActions, dust: dust, typing: typing)
        case .uninstaller:
            UninstallerView(uninstaller: uninstaller, actions: explorerActions, typing: typing)
        }
    }
}

/// A question over a Clean page, before anything is moved or deleted: the page dims,
/// and a card in the header symbols' glass asks, with Cancel and the action, tinted
/// blue, or red for what deletes for good. A click on the dimmed page cancels.
/// Asked in the panel, since a system alert would take the focus from your app.
struct CleanQuestionCard: View {
    let title: String
    let detail: String
    let confirm: String
    let tint: Color
    let onCancel: @MainActor () -> Void
    let onConfirm: @MainActor () -> Void

    /// #FF6B5E, the pin's red: for what deletes for good.
    static let deleteColor = GlassPinBadge.tint
    /// How far the dim reaches past the page, and its corners' radius.
    static let dimOutset: CGFloat = 8
    static let dimRadius: CGFloat = 14

    var body: some View {
        ZStack {
            // Dims the page, and takes the clicks meant for it. Reaches a little past
            // the page, with rounder corners, so the buttons on the page's corners are
            // dimmed whole rather than cut off by the dim's own corners.
            Color.black.opacity(0.55)
                .clipShape(RoundedRectangle(cornerRadius: Self.dimRadius, style: .continuous))
                .padding(-Self.dimOutset)
                .onTapGesture { onCancel() }
            VStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.65))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    CleanGlassButton(title: "Cancel") { onCancel() }
                    CleanGlassButton(title: confirm, tint: tint) { onConfirm() }
                }
                .padding(.top, 6)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(width: 300)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(white: 0.1))
                    GlassSurface(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .shadow(color: .black.opacity(0.5), radius: 10, y: 3)
            }
        }
        .transition(.opacity)
    }
}

/// The bar at the top of Clean, after Settings' tab bar but drawn for the dark
/// panel: a faint rounded groove split into equal parts, each its symbol left of its
/// name, and the chosen one on a segment of glass that slides over when another is
/// picked. Narrower than the panel and centered, since it only holds three.
struct CleanTabBar: View {
    let selection: CleanTab
    let onChoose: @MainActor (CleanTab) -> Void

    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The part under the pointer, for its tooltip.
    @State private var hoveredTab: CleanTab?

    static let height: CGFloat = 26
    /// Wide enough for three parts' names beside their symbols.
    static let width: CGFloat = 340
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
        .overlay {
            HeaderHoverArea(isActive: true) { isHovered in
                if isHovered {
                    hoveredTab = tab
                } else if hoveredTab == tab {
                    hoveredTab = nil
                }
            }
        }
        // From the groove's edge, 2 pt past the segment.
        .panelTooltip(tab.tooltip, isHovered: hoveredTab == tab, gap: PanelTooltip.gap + Self.inset)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

private struct CleanTabPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
