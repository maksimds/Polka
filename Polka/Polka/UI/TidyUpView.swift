import SwiftUI

/// Clean's Tidy Up page (FR-29, CL-5 to CL-7, CL-10): each kind of junk found in your
/// Library as a row with a checkbox, a note and its size, and under the list what's
/// checked, Empty Trash and Move to Trash, always in sight however far the list
/// scrolls. Anything that moves or deletes asks first, on a card over the list.
struct TidyUpView: View {
    @ObservedObject var tidyUp: TidyUp

    static let rowHeight: CGFloat = 26

    var body: some View {
        VStack(spacing: 8) {
            if tidyUp.phase == .done || !tidyUp.findings.isEmpty {
                list
                bottomBar
            } else {
                lookingThrough
            }
        }
        .overlay { questionCard }
        .animation(.easeOut(duration: 0.15), value: tidyUp.question)
        .animation(.easeOut(duration: 0.15), value: tidyUp.phase)
        .onAppear { tidyUp.scanIfStale() }
    }

    /// The first scan, before there's anything to show.
    private var lookingThrough: some View {
        VStack(spacing: 10) {
            CleanSpinner()
            Text("Looking through your Library…")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.6))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var list: some View {
        let rows = tidyUp.rows
        if rows.isEmpty {
            VStack(spacing: 6) {
                GlassGlyph(gloss: GlassHeaderSymbol.gloss) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 24, weight: .medium))
                }
                Text("Your Library is tidy")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(rows, id: \.category) { finding in
                        TidyUpRow(finding: finding, tidyUp: tidyUp)
                    }
                }
            }
            .scrollIndicators(.automatic)
            .opacity(tidyUp.phase == .scanning || tidyUp.isWorking ? 0.5 : 1)
            .allowsHitTesting(tidyUp.phase != .scanning && !tidyUp.isWorking)
        }
    }

    /// Rescan, what's going on or what's checked, Empty Trash and Move to Trash.
    private var bottomBar: some View {
        HStack(spacing: 10) {
            CleanGlassSymbolButton(symbol: "arrow.clockwise",
                                   label: "Scan Again",
                                   tooltip: "Scan for junk again",
                                   tooltipEdge: .top,
                                   isEnabled: tidyUp.phase != .scanning && !tidyUp.isWorking) {
                tidyUp.scan()
            }
            status
            Spacer(minLength: 8)
            CleanGlassButton(title: "Empty Trash", isEnabled: tidyUp.canEmptyTrash) {
                tidyUp.askToEmptyTrash()
            }
            CleanGlassButton(title: "Move to Trash",
                             tint: SortMenuButton.activeColor,
                             isEnabled: tidyUp.phase == .done && !tidyUp.isWorking && tidyUp.checkedBytes > 0) {
                tidyUp.askToMoveToTrash()
            }
        }
        .frame(height: 26)
    }

    @ViewBuilder
    private var status: some View {
        Group {
            if tidyUp.isWorking {
                HStack(spacing: 6) {
                    CleanSpinner()
                    Text("Working…")
                }
            } else if tidyUp.phase == .scanning {
                HStack(spacing: 6) {
                    CleanSpinner()
                    Text("Looking through your Library…")
                }
            } else if let outcome = tidyUp.outcome {
                Text(outcome)
            } else {
                Text(tidyUp.checkedBytes > 0 ? "\(TidyUp.size(tidyUp.checkedBytes)) selected" : "Nothing selected")
                    .monospacedDigit()
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.white.opacity(0.6))
        .lineLimit(1)
        .truncationMode(.tail)
    }

    // MARK: - Questions

    @ViewBuilder
    private var questionCard: some View {
        if let question = tidyUp.question {
            let text = Self.words(for: question)
            CleanQuestionCard(title: text.title, detail: text.detail, confirm: text.confirm, tint: text.tint,
                              onCancel: { tidyUp.cancelQuestion() },
                              onConfirm: { tidyUp.confirm() })
        }
    }

    static func words(for question: TidyUp.Question) -> (title: String, detail: String, confirm: String, tint: Color) {
        switch question {
        case .moveToTrash(let bytes):
            return ("Move \(TidyUp.size(bytes)) to the Trash?",
                    "You can put things back from the Trash until you empty it.",
                    "Move to Trash",
                    SortMenuButton.activeColor)
        case .emptyTrash(let bytes):
            let what = bytes.map { "Everything in it, \(TidyUp.size($0))," } ?? "Everything in it"
            return ("Empty the Trash?",
                    "\(what) will be deleted for good. This can't be undone.",
                    "Empty Trash",
                    CleanQuestionCard.deleteColor)
        }
    }
}

/// One kind of junk: a checkbox, its symbol, its name and note, and its size, or what
/// stands in the way. A click anywhere on the row checks or unchecks it.
private struct TidyUpRow: View {
    let finding: TidyUpFinding
    @ObservedObject var tidyUp: TidyUp

    var body: some View {
        let canCheck = tidyUp.canCheck(finding)
        HStack(spacing: 8) {
            CleanCheckbox(isOn: tidyUp.isChecked(finding))
                .opacity(canCheck ? 1 : 0)
            Image(systemName: finding.category.symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .frame(width: 16)
            Text(finding.category.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .fixedSize()
            Text(note)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 6)
            trailing
        }
        .padding(.horizontal, 8)
        .frame(height: TidyUpView.rowHeight)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.white.opacity(0.04)))
        .contentShape(Rectangle())
        .onTapGesture {
            if canCheck { tidyUp.toggle(finding.category) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(canCheck ? .isButton : [])
        .accessibilityValue(canCheck ? (tidyUp.isChecked(finding) ? "Checked" : "Unchecked") : "")
    }

    private var note: String {
        if finding.needsFullDiskAccess, finding.isEmpty { return "Polka needs Full Disk Access to look here" }
        if finding.isInUse { return "Quit Xcode to tidy these" }
        return finding.category.note
    }

    @ViewBuilder
    private var trailing: some View {
        HStack(spacing: 8) {
            if finding.needsFullDiskAccess, finding.isEmpty {
                CleanGlassButton(title: "Allow…", isSmall: true) { tidyUp.openFullDiskAccessSettings() }
            } else {
                Text(TidyUp.size(finding.bytes))
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
    }
}

/// A checkbox for the dark panel: clear glass when off, blue glass with a white check
/// when on, like the link field's Add once it can add.
struct CleanCheckbox: View {
    let isOn: Bool

    static let side: CGFloat = 14

    var body: some View {
        ZStack {
            GlassSurface(RoundedRectangle(cornerRadius: 4, style: .continuous),
                         tint: isOn ? SortMenuButton.activeColor : nil)
            if isOn {
                Image(systemName: "checkmark")
                    .font(.system(size: 8, weight: .heavy))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: Self.side, height: Self.side)
        .animation(.easeOut(duration: 0.12), value: isOn)
    }
}

/// A button on the Clean screen, in the header symbols' glass: clear, or tinted blue
/// for the main action and red for one that deletes.
struct CleanGlassButton: View {
    let title: String
    var tint: Color?
    var isSmall = false
    var isEnabled = true
    let action: @MainActor () -> Void

    init(title: String, tint: Color? = nil, isSmall: Bool = false, isEnabled: Bool = true,
         action: @escaping @MainActor () -> Void) {
        self.title = title
        self.tint = tint
        self.isSmall = isSmall
        self.isEnabled = isEnabled
        self.action = action
    }

    var body: some View {
        Button {
            action()
        } label: {
            Text(title)
                .font(.system(size: isSmall ? 11 : 12, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(.white.opacity(isEnabled ? 1 : 0.35))
                .padding(.horizontal, isSmall ? 8 : 10)
                .frame(height: isSmall ? 20 : 24)
                .background(
                    GlassSurface(RoundedRectangle(cornerRadius: isSmall ? 5 : 6, style: .continuous),
                                 tint: isEnabled ? tint : nil)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(CleanPressStyle())
        .disabled(!isEnabled)
        .accessibilityLabel(title)
        .animation(.easeOut(duration: 0.15), value: isEnabled)
    }
}

/// A button on the Clean screen that's only a symbol (Scan Again, Measure Again, the
/// search magnifier): the symbol itself is glass, like the header's, with no box
/// behind it, as tall as the header's symbols, and glows under the pointer as they
/// do. Like theirs, its frame is just the symbol and its click area 8 pt larger all
/// round, so two set `Glass.headerSymbolSpacing` apart meet without overlapping.
struct CleanGlassSymbolButton: View {
    let symbol: String
    /// Read by VoiceOver.
    let label: String
    /// What it does, in a few words: shown under it (or over it, `tooltipEdge`) on hover.
    var tooltip: String?
    var tooltipEdge: VerticalEdge = .bottom
    var isSmall = false
    var isEnabled = true
    let action: @MainActor () -> Void

    @State private var isHovered = false

    var body: some View {
        Button {
            action()
        } label: {
            CleanGlassSymbol(symbol: symbol, isSmall: isSmall, isGlowing: isHovered && isEnabled)
                .opacity(isEnabled ? 1 : 0.35)
        }
        .buttonStyle(CleanPressStyle())
        .disabled(!isEnabled)
        .overlay {
            HeaderHoverArea(isActive: true) { isHovered = $0 }
                .padding(-Glass.headerClickMargin)
        }
        .panelTooltip(tooltip, isHovered: isHovered, edge: tooltipEdge)
        .accessibilityLabel(label)
        .animation(.easeOut(duration: 0.15), value: isEnabled)
    }
}

/// The glass symbol of `CleanGlassSymbolButton`, `Glass.headerSymbolHeight` tall like
/// the header's return arrow, in a frame as tall as the bar it sits in.
struct CleanGlassSymbol: View {
    let symbol: String
    var isSmall = false
    var isGlowing = false

    /// How tall SF Symbols draws each at 14 pt semibold, measured against the return
    /// arrow (13.6 pt, `ReturnArrowSymbol.font`), so each comes out 12 pt tall.
    static func font(for symbol: String) -> Font {
        let height: CGFloat = switch symbol {
        case "arrow.clockwise": 13.6 * 15 / 14
        default: 13.6
        }
        return .system(size: 14 * Glass.headerSymbolHeight / height, weight: .semibold)
    }

    var body: some View {
        GlassHeaderGlyph(height: isSmall ? 20 : 24, isGlowing: isGlowing) {
            Image(systemName: symbol)
                .font(Self.font(for: symbol))
        }
        .fixedSize(horizontal: true, vertical: false)
        .contentShape(Rectangle().inset(by: -Glass.headerClickMargin))
    }
}

/// A press dims the button, as Settings' tabs do.
struct CleanPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// macOS's small spinner, drawn for the dark panel whatever the system's appearance.
struct CleanSpinner: View {
    var body: some View {
        ProgressView()
            .controlSize(.small)
            .scaleEffect(0.75)
            .frame(width: 14, height: 14)
            .environment(\.colorScheme, .dark)
    }
}
