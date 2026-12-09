import SwiftUI

/// Whether you're typing in Clean's search, and how to start or stop: the panel takes
/// the keys only meanwhile (`NotchViewModel.isTypingInSearch`).
struct CleanTyping {
    var isTyping = false
    var set: @MainActor (Bool) -> Void = { _ in }
}

/// The search of Clean's Explorer and Uninstaller, after Notion's toolbar search, at
/// the user's request: a glass magnifier that, clicked, stretches out to its left into
/// a field with no box around it, the magnifier leading it, pushing what's left of it
/// aside. An × shows at the field's end only while something is typed, and clears it.
/// Return or a click elsewhere ends typing and keeps the search; with nothing typed,
/// the field folds back into the magnifier. Esc closes the search.
///
/// The panel can't take a click into a field while it isn't taking the keys, so a
/// click on the field (or the magnifier) while you aren't typing starts typing instead.
struct CleanSearchField: View {
    let isOpen: Bool
    @Binding var text: String
    let prompt: String
    /// The magnifier's tooltip, while the search is closed.
    let help: String
    let typing: CleanTyping
    var isEnabled = true
    let onOpen: @MainActor () -> Void
    let onClose: @MainActor () -> Void

    /// How wide the field is, past the magnifier, × included.
    static let fieldWidth: CGFloat = 150
    /// From the magnifier to the text.
    static let textGap: CGFloat = 6

    @FocusState private var isFocused: Bool
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hasText: Bool { !text.isEmpty }

    var body: some View {
        HStack(spacing: 0) {
            magnifier
            field
                // Laid out at its full width and uncovered from the magnifier, so the
                // text doesn't squeeze as it opens.
                .frame(width: Self.fieldWidth, alignment: .leading)
                .frame(width: isOpen ? Self.fieldWidth : 0, alignment: .leading)
                .clipped()
                .opacity(isOpen ? 1 : 0)
                .allowsHitTesting(isOpen)
                .accessibilityHidden(!isOpen)
        }
        .frame(height: 20)
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .snappy(duration: 0.25), value: isOpen)
        .onAppear {
            if typing.isTyping { focusSoon() }
        }
        .onChange(of: typing.isTyping) { _, isTyping in
            if isTyping {
                focusSoon()
            } else {
                isFocused = false
            }
        }
        // A click elsewhere in the panel ended the editing.
        .onChange(of: isFocused) { _, focused in
            if !focused, typing.isTyping { endTyping() }
        }
    }

    private var magnifier: some View {
        Button {
            if isOpen {
                typing.set(true)
            } else {
                onOpen()
            }
        } label: {
            CleanGlassSymbol(symbol: "magnifyingglass", isSmall: true,
                             isGlowing: isHovered && isEnabled && !isOpen)
                .opacity(isEnabled || isOpen ? 1 : 0.35)
        }
        .buttonStyle(CleanPressStyle())
        .disabled(!isEnabled && !isOpen)
        .overlay {
            HeaderHoverArea(isActive: true) { isHovered = $0 }
                .padding(-Glass.headerClickMargin)
        }
        .panelTooltip(isOpen ? nil : help, isHovered: isHovered)
        .accessibilityLabel("Search")
    }

    private var field: some View {
        HStack(spacing: 4) {
            ZStack(alignment: .leading) {
                TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(.white.opacity(0.35)))
                    .textFieldStyle(.plain)
                    .labelsHidden()
                    .font(.system(size: 12))
                    .foregroundStyle(.white)
                    .autocorrectionDisabled()
                    .focused($isFocused)
                    .onSubmit(endTyping)
                    .onExitCommand(perform: onClose)
                    .allowsHitTesting(typing.isTyping)
                if !typing.isTyping {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { typing.set(true) }
                }
            }
            Button {
                text = ""
                typing.set(true)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.5))
                    .contentShape(Rectangle())
            }
            .buttonStyle(CleanPressStyle())
            .opacity(hasText ? 1 : 0)
            .allowsHitTesting(hasText)
            .accessibilityHidden(!hasText)
            .accessibilityLabel("Clear Search")
            .animation(.easeOut(duration: 0.15), value: hasText)
        }
        .padding(.leading, Self.textGap)
    }

    /// A run-loop pass later, once the panel has become the key window, so the field
    /// can take the keys.
    private func focusSoon() {
        DispatchQueue.main.async { isFocused = true }
    }

    private func endTyping() {
        typing.set(false)
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            onClose()
        }
    }
}
