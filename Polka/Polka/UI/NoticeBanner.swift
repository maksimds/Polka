import SwiftUI

/// A message inside the panel that stays until the user closes it.
/// It lives in the panel because a system alert would activate Polka and take
/// focus away from the app you're using.
struct NoticeBanner: View {
    let message: String
    let onClose: @MainActor () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(message)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(.white)
            Spacer(minLength: 0)
            Button(action: onClose) {
                GlassCloseMark()
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close message")
        }
        .font(.system(size: 13))
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .padding(.vertical, 3)
        .background(Color(white: 0.2), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// A ring counting down the seconds Undo is still possible, then "report.pdf deleted"
/// after a Remove, in the message's place and look, and the Undo button itself in
/// blue glass like the header's Update button.
struct UndoBanner: View {
    let offer: UndoOffer
    let onUndo: @MainActor () -> Void

    var body: some View {
        HStack(spacing: 8) {
            UndoCountdown(ends: offer.ends)
            Text(offer.message)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(.white)
            Spacer(minLength: 0)
            Button(action: onUndo) {
                Text("Undo")
                    .font(UpdateButtonLabel.font)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .frame(height: UpdateButtonLabel.height)
                    .background(
                        GlassSurface(RoundedRectangle(cornerRadius: 6, style: .continuous),
                                     tint: SortMenuButton.activeColor)
                    )
                    // The banner's full height counts, as the message's × does.
                    .frame(height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Puts back what was just removed from the shelf")
        }
        .font(.system(size: 13))
        // The ring sits as far in from the left as from the top and bottom.
        .padding(.leading, 6)
        .padding(.trailing, 4)
        .padding(.vertical, 3)
        .background(Color(white: 0.2), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// The seconds left to undo, inside a ring that drains as they pass. Worked out from
/// the clock on every frame rather than animated once, so it's right whenever the
/// panel is opened again in the meantime.
private struct UndoCountdown: View {
    let ends: Date

    private static let side: CGFloat = 18

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
            let left = max(0, ends.timeIntervalSince(context.date))
            let fraction = min(1, left / NotchViewModel.undoSeconds)
            ZStack {
                Circle()
                    .stroke(.white.opacity(0.18), lineWidth: 2)
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(.white.opacity(0.85), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(Int(left.rounded(.up)))")
                    .font(.system(size: 9, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.85))
            }
            .frame(width: Self.side, height: Self.side)
        }
        .accessibilityHidden(true)
    }
}

/// Files arriving from another Mac (NS-10): "Receiving 3 items from Alex… 40%", in the
/// message's place and look, filling from the left as they arrive. Its × stops the
/// transfer, and nothing from it is kept.
struct NearbyReceivingBanner: View {
    let receiving: NearbyReceiving
    let onCancel: @MainActor () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(message)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(.white)
                .monospacedDigit()
            Spacer(minLength: 0)
            Button(action: onCancel) {
                GlassCloseMark()
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stop receiving")
        }
        .font(.system(size: 13))
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .padding(.vertical, 3)
        .background {
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            Color(white: 0.2)
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        Color(white: 0.3)
                            .frame(width: proxy.size.width * receiving.fraction)
                            .animation(.linear(duration: 0.2), value: receiving.fraction)
                    }
                }
                .clipShape(shape)
        }
    }

    private var message: String {
        let items = receiving.itemCount == 1 ? "1 item" : "\(receiving.itemCount) items"
        return "Receiving \(items) from \(receiving.senderName)… \(Int(receiving.fraction * 100))%"
    }
}
