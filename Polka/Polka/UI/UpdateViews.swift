import SwiftUI

/// "New update available" under the closed notch (FR-30): a blue dot and a line of
/// white text on the black strip the closed shape grows to hold it.
struct UpdateSign: View {
    /// The dot's size, and how far it sits from the words.
    static let dotSide: CGFloat = 6
    static let dotSpacing: CGFloat = 5
    /// A touch above the strip's middle, since its bottom corners are rounded.
    static let lift: CGFloat = 1

    var body: some View {
        HStack(spacing: Self.dotSpacing) {
            Circle()
                .fill(SortMenuButton.activeColor)
                .frame(width: Self.dotSide, height: Self.dotSide)
                .shadow(color: SortMenuButton.activeColor.opacity(0.8), radius: 3)
            Text("New update available")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .fixedSize()
        }
        .offset(y: -Self.lift)
        .accessibilityElement(children: .combine)
    }
}

/// The open shelf's Update button (FR-30): blue glass like an active sort or the link
/// field's Add button, with its label in white. Under the pointer it brightens a
/// little, as the header's symbols glow.
struct UpdateButtonLabel: View {
    let isGlowing: Bool

    static let font = Font.system(size: 11, weight: .semibold)
    static let height: CGFloat = 20
    static let sidePadding: CGFloat = 7

    var body: some View {
        Text("Update")
            .font(Self.font)
            .foregroundStyle(.white)
            .padding(.horizontal, Self.sidePadding)
            .frame(height: Self.height)
            .background(
                GlassSurface(RoundedRectangle(cornerRadius: 6, style: .continuous),
                             tint: SortMenuButton.activeColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(.white.opacity(isGlowing ? 0.1 : 0))
                    .allowsHitTesting(false)
            )
            .animation(.easeOut(duration: 0.2), value: isGlowing)
    }
}

/// The × right of the Update button: a glass × like the link field's, at the size of
/// the header's other symbols.
struct UpdateDismissSymbol: View {
    let height: CGFloat
    let isGlowing: Bool

    /// Smaller than the header's symbols, so it reads as the button's dismiss mark.
    static let font = Font.system(size: 10, weight: .semibold)

    var body: some View {
        GlassHeaderGlyph(height: height, isGlowing: isGlowing, lift: Glass.headerSymbolLift) {
            Image(systemName: "xmark")
                .font(Self.font)
        }
    }
}
