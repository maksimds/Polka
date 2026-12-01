import AppKit
import SwiftUI

/// What Explorer's rows can do beyond Explorer itself, from the panel's controller.
struct ExplorerActions {
    /// Collapses the panel and shows the file in Quick Look.
    var quickLook: @MainActor (URL) -> Void = { _ in }
    /// Collapses the panel and shows the file selected in a Finder window.
    var showInFinder: @MainActor (URL) -> Void = { _ in }
    /// Adds the file or folder to the shelf itself as a tile, and says how that went.
    var addToShelf: @MainActor (URL) -> String = { _ in "" }
}

/// Clean's Explorer page (FR-29, CL-8 to CL-10): a path bar, then what's in the open
/// folder, biggest first, each with its icon, name, a bar for its share of the folder,
/// and its size. A click on a folder goes into it; a double-click on a file shows it
/// in Quick Look; a right-click has Quick Look, Show in Finder, Add to Shelf and Move
/// to Trash, which asks first.
struct ExplorerView: View {
    @ObservedObject var explorer: Explorer
    let actions: ExplorerActions

    static let rowHeight: CGFloat = 26

    var body: some View {
        VStack(spacing: 6) {
            pathBar
            content
        }
        .overlay { questionCard }
        .animation(.easeOut(duration: 0.15), value: explorer.question)
        .onAppear { explorer.appear() }
    }

    // MARK: - Path bar

    /// Where you are ("Home › Library › Caches"), each a way back, and the folder's
    /// size or what just happened, then Full Disk Access if it would help, and Measure
    /// Again. No back button, at the user's request: the path is the way back.
    private var pathBar: some View {
        HStack(spacing: 6) {
            breadcrumbs
                .layoutPriority(1)
            Spacer(minLength: 6)
            folderStatus
            if explorer.needsFullDiskAccess {
                CleanGlassButton(title: "Allow Full Access…", isSmall: true) { explorer.openFullDiskAccessSettings() }
                    .help("Polka needs Full Disk Access to measure other apps' data in your Library")
            }
            CleanGlassButton(symbol: "arrow.clockwise", label: "Measure Again", isSmall: true,
                             isEnabled: !explorer.isWorking) {
                explorer.measureAgain()
            }
        }
        // As tall as its buttons, so the gap above it is the gap to what you see.
        .frame(height: 20)
    }

    /// The trail of folders, each a way back to it. Past three, the middle ones fold
    /// into "…", which goes up a level.
    private var breadcrumbs: some View {
        let titles = explorer.titles
        let last = titles.count - 1
        let shown: [Int] = titles.count > 3 ? [0, -1, last - 1, last] : Array(titles.indices)
        return HStack(spacing: 4) {
            ForEach(Array(shown.enumerated()), id: \.offset) { position, index in
                if position > 0 {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.35))
                }
                if index == -1 {
                    crumb("\u{2026}", isLast: false) { explorer.goTo(last - 2) }
                } else {
                    crumb(titles[index], isLast: index == last) { explorer.goTo(index) }
                }
            }
        }
    }

    private func crumb(_ title: String, isLast: Bool, action: @escaping @MainActor () -> Void) -> some View {
        Button {
            action()
        } label: {
            Text(title)
                .font(.system(size: 12, weight: isLast ? .semibold : .regular))
                .foregroundStyle(.white.opacity(isLast ? 0.95 : 0.6))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 110, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
                .contentShape(Rectangle())
        }
        .buttonStyle(CleanPressStyle())
        .disabled(isLast)
    }

    @ViewBuilder
    private var folderStatus: some View {
        Group {
            if let outcome = explorer.outcome {
                Text(outcome)
                    .truncationMode(.middle)
            } else if explorer.isWorking {
                HStack(spacing: 5) {
                    CleanSpinner()
                    Text("Moving to the Trash…")
                }
            } else if let bytes = explorer.folderBytes {
                Text(TidyUp.size(bytes))
                    .monospacedDigit()
            } else if explorer.isMeasuring {
                HStack(spacing: 5) {
                    CleanSpinner()
                    Text("Measuring…")
                }
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.white.opacity(0.6))
        .lineLimit(1)
    }

    // MARK: - The list

    @ViewBuilder
    private var content: some View {
        if explorer.cantRead {
            message("Polka can't read this folder")
        } else if explorer.entries.isEmpty {
            message("This folder is empty")
        } else {
            let rows = explorer.rows
            // The bars are shares of the biggest row, so the biggest fills its bar.
            let biggest = max(rows.compactMap(\.bytes).max() ?? 0, 1)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(rows) { row in
                        ExplorerRow(row: row,
                                    share: Double(row.bytes ?? 0) / Double(biggest),
                                    protection: explorer.protection(row.entry.url),
                                    explorer: explorer,
                                    actions: actions)
                    }
                }
            }
            .opacity(explorer.isWorking ? 0.5 : 1)
            .allowsHitTesting(!explorer.isWorking)
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.white.opacity(0.55))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Questions

    @ViewBuilder
    private var questionCard: some View {
        if case .moveToTrash(let url, let bytes) = explorer.question {
            let size = bytes.map { "It takes \(TidyUp.size($0)). " } ?? ""
            let synced: String = {
                if case .synced(let service) = explorer.protection(url) {
                    return "It's in \(service), so it's removed from your other devices too. "
                }
                return ""
            }()
            CleanQuestionCard(title: "Move \u{201C}\(url.lastPathComponent)\u{201D} to the Trash?",
                              detail: "\(size)\(synced)You can put it back from the Trash until you empty it.",
                              confirm: "Move to Trash",
                              tint: SortMenuButton.activeColor,
                              onCancel: { explorer.cancelQuestion() },
                              onConfirm: { explorer.confirm() })
        }
    }
}

/// One thing in the open folder. A folder goes in on a click and has a chevron; a file
/// shows in Quick Look on a double-click.
private struct ExplorerRow: View {
    let row: Explorer.Row
    /// Its room against the biggest row's, 0 to 1.
    let share: Double
    let protection: CleanProtection.Verdict
    let explorer: Explorer
    let actions: ExplorerActions

    static let barWidth: CGFloat = 90

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: row.entry.url.path))
                .resizable()
                .frame(width: 16, height: 16)
            Text(row.entry.name)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            bar
            size
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.white.opacity(row.entry.isFolder ? 0.4 : 0))
        }
        .padding(.horizontal, 8)
        .frame(height: ExplorerView.rowHeight)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.white.opacity(0.04)))
        .contentShape(Rectangle())
        .gesture(tap)
        .contextMenu { menu }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(row.entry.isFolder ? .isButton : [])
    }

    private var tap: some Gesture {
        TapGesture(count: row.entry.isFolder ? 1 : 2).onEnded {
            if row.entry.isFolder {
                explorer.open(row.entry.url)
            } else {
                actions.quickLook(row.entry.url)
            }
        }
    }

    /// The row's share of the biggest row, in blue glass.
    private var bar: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.08))
            Capsule()
                .fill(SortMenuButton.activeColor.opacity(0.85))
                .frame(width: max(Self.barWidth * share, row.bytes ?? 0 > 0 ? 3 : 0))
        }
        .frame(width: Self.barWidth, height: 5)
        .animation(.easeOut(duration: 0.25), value: share)
    }

    @ViewBuilder
    private var size: some View {
        HStack(spacing: 3) {
            if row.isPartial {
                Image(systemName: "lock.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(.white.opacity(0.45))
                    .help("Part of this needs Full Disk Access to be measured, so it takes at least this much")
            }
            if let bytes = row.bytes {
                Text(TidyUp.size(bytes))
                    .monospacedDigit()
            } else {
                CleanSpinner()
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(.white.opacity(0.75))
        .frame(width: 74, alignment: .trailing)
    }

    @ViewBuilder
    private var menu: some View {
        if row.entry.isFolder {
            Button("Open") { explorer.open(row.entry.url) }
        }
        Button("Quick Look") { actions.quickLook(row.entry.url) }
        Button("Show in Finder") { actions.showInFinder(row.entry.url) }
        Button("Add to Shelf") { explorer.report(actions.addToShelf(row.entry.url)) }
        Divider()
        Button("Move to Trash") { explorer.askToMoveToTrash(row.entry.url) }
            .disabled(protection.isProtected)
        // Why it can't go, as a line under the greyed-out item.
        if case .protected(let reason) = protection {
            Text("Polka keeps this: \(reason.prefix(1).lowercased() + reason.dropFirst())")
        }
    }
}
