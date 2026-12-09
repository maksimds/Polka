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
///
/// The magnifier searches your whole home folder by name, wherever Explorer is: the
/// field comes out over the path, and the list shows what matches, biggest first, each
/// with the folder it's in. A folder found opens where it is.
///
/// The row right-clicked is highlighted while its menu is open, and while the question
/// its Move to Trash asks is up. Once it's in the Trash it turns to dust, as a removed
/// tile does on the shelf, and the rows below close the gap as the dust rises.
struct ExplorerView: View {
    @ObservedObject var explorer: Explorer
    let actions: ExplorerActions
    /// Where removed tiles, and rows moved to the Trash, turn to dust.
    let dust: DustField
    /// Typing in the search field, which needs the panel to take the keys.
    let typing: CleanTyping

    static let rowHeight: CGFloat = 26

    /// The row whose right-click menu is open.
    @State private var menuRowID: String?
    /// True while the rows close the gap dust left, which they do slowly.
    @State private var isClosingGap = false
    /// Where the rows and the list are, for the dust.
    @State private var frames = ExplorerRowFrames()

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.self) private var environment

    var body: some View {
        VStack(spacing: 6) {
            pathBar
                // Over the list, so the tooltips hanging under its buttons are too.
                .zIndex(1)
            content
        }
        .overlay { questionCard }
        .animation(.easeOut(duration: 0.15), value: explorer.question)
        .onAppear { explorer.appear() }
        // Leaving Explorer for another tab, or the panel closing, ends a search.
        .onDisappear { closeSearch() }
    }

    private func closeSearch() {
        explorer.closeSearch()
        typing.set(false)
    }

    /// The list shows search results rather than the open folder.
    private var isShowingSearch: Bool {
        explorer.isSearchOpen && !explorer.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - Path bar

    /// Where you are ("Home › Library › Caches"), each a way back, and the folder's
    /// size or what just happened, then Full Disk Access if it would help, the search,
    /// and Measure Again. No back button, at the user's request: the path is the way
    /// back. The search's magnifier stretches out into its field to the left, and the
    /// path makes room, folding up more than usual meanwhile.
    private var pathBar: some View {
        HStack(spacing: 6) {
            breadcrumbs
                .layoutPriority(explorer.isSearchOpen ? 0 : 1)
            Spacer(minLength: 6)
            folderStatus
            if explorer.needsFullDiskAccess {
                CleanGlassButton(title: "Allow Full Access…", isSmall: true) { explorer.openFullDiskAccessSettings() }
                    .help("Polka needs Full Disk Access to measure other apps' data in your Library")
            }
            HStack(spacing: Glass.headerSymbolSpacing) {
                CleanSearchField(isOpen: explorer.isSearchOpen, text: $explorer.searchQuery,
                                 prompt: "Search Home", help: "Search your home folder", typing: typing,
                                 isEnabled: !explorer.isWorking,
                                 onOpen: {
                                     explorer.openSearch()
                                     typing.set(true)
                                 },
                                 onClose: closeSearch)
                CleanGlassSymbolButton(symbol: "arrow.clockwise", label: "Measure Again",
                                       tooltip: "Measure sizes again", isSmall: true,
                                       isEnabled: !explorer.isWorking) {
                    explorer.measureAgain()
                }
            }
            .padding(.leading, CleanView.symbolLeadingGap)
        }
        // As tall as its buttons, so the gap above it is the gap to what you see.
        .frame(height: 20)
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .snappy(duration: 0.25), value: explorer.isSearchOpen)
    }

    /// The trail of folders, each a way back to it. Past three, the middle ones fold
    /// into "…", which goes up a level; past two while the search field takes room.
    private var breadcrumbs: some View {
        let titles = explorer.titles
        let last = titles.count - 1
        let isNarrow = explorer.isSearchOpen
        let shown: [Int] = isNarrow
            ? (titles.count > 2 ? [0, -1, last] : Array(titles.indices))
            : (titles.count > 3 ? [0, -1, last - 1, last] : Array(titles.indices))
        return HStack(spacing: 4) {
            ForEach(Array(shown.enumerated()), id: \.offset) { position, index in
                if position > 0 {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.35))
                }
                if index == -1 {
                    crumb("\u{2026}", isLast: false) { explorer.goTo(last - 1 - (isNarrow ? 0 : 1)) }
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
                .frame(maxWidth: explorer.isSearchOpen ? 80 : 110, alignment: .leading)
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
            } else if explorer.isSearchOpen {
                searchStatus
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

    /// How many things match, "200 of 1,234" past the most listed, with a spinner
    /// while the walk through your home folder goes on.
    @ViewBuilder
    private var searchStatus: some View {
        let total = explorer.searchTotal
        let shown = explorer.searchResults.count
        let count = total > shown ? "\(shown) of \(total.formatted())" : "\(total.formatted()) found"
        HStack(spacing: 5) {
            if explorer.isIndexing {
                CleanSpinner()
            }
            if isShowingSearch {
                Text(count)
                    .monospacedDigit()
            } else if explorer.isIndexing {
                Text("Reading your files…")
            }
        }
    }

    // MARK: - The list

    /// The open folder's list. Going into a folder or back swaps the whole list with a
    /// fade, the new one growing from 0.97, as a folder opens on the shelf (each folder
    /// its own list, by its path, so rows don't slide over from the last one). Within a
    /// folder, rows slide to their places as sizes come in and change the order, as
    /// tiles do when the shelf is sorted.
    private var content: some View {
        // The search's results are a place of their own, swapped in the same way.
        let place = isShowingSearch ? "search" : explorer.folder.path
        return ZStack {
            Group {
                if isShowingSearch {
                    searchList
                } else {
                    list
                }
            }
            .id(place)
            .transition(placeTransition)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .easeOut(duration: 0.2), value: place)
        // The last row leaving, or a folder found empty after all.
        .animation(.easeOut(duration: 0.2), value: explorer.entries.isEmpty)
        .animation(.easeOut(duration: 0.2), value: explorer.searchResults.isEmpty)
    }

    /// The shelf's `placeTransition`.
    private var placeTransition: AnyTransition {
        let arrival: AnyTransition = reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97))
        return .asymmetric(insertion: arrival, removal: .opacity)
    }

    /// The shelf's tile reflow: slow while rows close the gap dust left, so they settle
    /// as it rises; otherwise quick. Reduce Motion gets a plain ease.
    private var rowAnimation: Animation {
        if reduceMotion { return .easeInOut(duration: 0.2) }
        if isClosingGap { return .smooth(duration: ShelfGridView.dustGapDuration) }
        return .snappy(duration: 0.28)
    }

    @ViewBuilder
    private var list: some View {
        if explorer.cantRead {
            message("Polka can't read this folder")
        } else if explorer.entries.isEmpty {
            message("This folder is empty")
        } else {
            rowList(explorer.rows)
        }
    }

    /// What the search found, or why there's nothing yet.
    @ViewBuilder
    private var searchList: some View {
        if !explorer.searchResults.isEmpty {
            rowList(explorer.searchResults)
        } else if explorer.isIndexing {
            VStack(spacing: 10) {
                CleanSpinner()
                Text("Searching your home folder…")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.6))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            message("Nothing in your home folder is called that")
        }
    }

    /// The rows, biggest first, each with a bar for its share of the biggest, so the
    /// biggest fills its bar.
    private func rowList(_ rows: [Explorer.Row]) -> some View {
        let biggest = max(rows.compactMap(\.bytes).max() ?? 0, 1)
        return ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(rows) { row in
                    ExplorerRow(row: row,
                                share: Double(row.bytes ?? 0) / Double(biggest),
                                protection: explorer.protection(row.entry.url),
                                isHighlighted: isHighlighted(row),
                                explorer: explorer,
                                actions: actions,
                                onMenu: { isOpen in menuRowID = isOpen ? row.id : nil })
                        .onGeometryChange(for: CGRect.self) { proxy in
                            proxy.frame(in: .global)
                        } action: { frame in
                            frames.rows[row.id] = frame
                        }
                        // A row turning to dust hides at once; without the dust,
                        // it fades.
                        .transition(isClosingGap ? .identity : .opacity)
                }
            }
            .animation(rowAnimation, value: rows.map(\.id))
        }
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { frame in
            frames.viewport = frame
        }
        // Dimmed while a move takes a moment, but not for one about to turn to
        // dust, which would only flicker before it.
        .opacity(explorer.isWorking && !isClosingGap ? 0.5 : 1)
        .animation(.easeOut(duration: 0.15), value: explorer.isWorking)
        .allowsHitTesting(!explorer.isWorking)
        .onChange(of: explorer.isWorking) { _, working in
            if !working { dissolveIfGone() }
        }
    }

    /// Lit while its menu is open, and while its Move to Trash asks.
    private func isHighlighted(_ row: Explorer.Row) -> Bool {
        if menuRowID == row.id { return true }
        if case .moveToTrash(let url, _) = explorer.question { return url.path == row.id }
        return false
    }

    // MARK: - Turning to dust

    /// Move to Trash, confirmed: a picture of the row is taken now, while it's still
    /// there, as it looks without the highlight. If the move works and the row leaves,
    /// the picture turns to dust where the row was (`dissolveIfGone`). With Reduce
    /// Motion, or without the dust's view, the row just fades.
    private func confirmMoveToTrash() {
        frames.leaving = nil
        if case .moveToTrash(let url, _) = explorer.question, !reduceMotion, dust.canScatter,
           let row = shownRows.first(where: { $0.id == url.path }),
           let frame = frames.rows[row.id] {
            let biggest = max(shownRows.compactMap(\.bytes).max() ?? 0, 1)
            let face = ExplorerRowFace(row: row, share: Double(row.bytes ?? 0) / Double(biggest),
                                       isHighlighted: false)
                .frame(width: frame.width, height: frame.height)
                .environment(\.self, environment)
            let renderer = ImageRenderer(content: face)
            renderer.scale = environment.displayScale
            if let picture = renderer.cgImage {
                frames.leaving = ExplorerRowFrames.Leaving(id: row.id, picture: picture, scale: renderer.scale,
                                                          origin: frame.origin)
                // Already on when the row leaves, so the rows below take the slow
                // animation and the row hides at once rather than fading.
                isClosingGap = true
            }
        }
        explorer.confirm()
    }

    /// The rows on screen: the search's, or the open folder's.
    private var shownRows: [Explorer.Row] {
        isShowingSearch ? explorer.searchResults : explorer.rows
    }

    /// The move is done. If the row left the list, its picture turns to dust, and the
    /// rows below take as long as the dust to close the gap; if it's still there (the
    /// move failed), nothing happens.
    private func dissolveIfGone() {
        guard let leaving = frames.leaving else { return }
        frames.leaving = nil
        guard !explorer.isListed(leaving.id) else {
            isClosingGap = false
            return
        }
        dust.scatter(leaving.picture, scale: leaving.scale, at: leaving.origin, within: frames.viewport)
        Task {
            try? await Task.sleep(for: .seconds(ShelfGridView.dustGapDuration))
            isClosingGap = false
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
                              onConfirm: { confirmMoveToTrash() })
        }
    }
}

/// Where Explorer's rows and list are, in SwiftUI's `.global` space, and the picture of
/// a row on its way to the Trash. A plain class, not state: frames change on every
/// scroll, and nothing is drawn from them.
@MainActor
final class ExplorerRowFrames {
    struct Leaving {
        let id: String
        let picture: CGImage
        let scale: CGFloat
        let origin: CGPoint
    }

    var rows: [String: CGRect] = [:]
    var viewport: CGRect = .zero
    var leaving: Leaving?
}

/// One thing in the open folder. A folder goes in on a click and has a chevron; a file
/// shows in Quick Look on a double-click. A right-click (or Control-click) opens its
/// menu, through an AppKit layer (`ExplorerRowMenuArea`) that takes nothing else, so
/// the row knows when the menu opens and closes.
private struct ExplorerRow: View {
    let row: Explorer.Row
    /// Its room against the biggest row's, 0 to 1.
    let share: Double
    let protection: CleanProtection.Verdict
    let isHighlighted: Bool
    let explorer: Explorer
    let actions: ExplorerActions
    /// The menu opened (true) or closed (false).
    let onMenu: @MainActor (Bool) -> Void

    var body: some View {
        ExplorerRowFace(row: row, share: share, isHighlighted: isHighlighted)
            .contentShape(Rectangle())
            .gesture(tap)
            .overlay {
                ExplorerRowMenuArea(makeMenu: menu, onMenu: onMenu)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(row.entry.isFolder ? .isButton : [])
            .accessibilityAction(named: "Quick Look") { actions.quickLook(row.entry.url) }
            .accessibilityAction(named: "Show in Finder") { actions.showInFinder(row.entry.url) }
            .accessibilityAction(named: "Move to Trash") {
                if !protection.isProtected { explorer.askToMoveToTrash(row.entry.url) }
            }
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

    /// Open for a folder, Quick Look, Show in Finder, Add to Shelf, then Move to Trash,
    /// greyed out for what Polka keeps, with why on a line under it.
    private func menu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let url = row.entry.url
        let explorer = explorer, actions = actions
        if row.entry.isFolder {
            menu.addItem(NSMenuItem(title: "Open") { explorer.open(url) })
        }
        menu.addItem(NSMenuItem(title: "Quick Look") { actions.quickLook(url) })
        menu.addItem(NSMenuItem(title: "Show in Finder") { actions.showInFinder(url) })
        menu.addItem(NSMenuItem(title: "Add to Shelf") { explorer.report(actions.addToShelf(url)) })
        menu.addItem(.separator())
        let trash = NSMenuItem(title: "Move to Trash") { explorer.askToMoveToTrash(url) }
        trash.isEnabled = !protection.isProtected
        menu.addItem(trash)
        if case .protected(let reason) = protection {
            let why = NSMenuItem(title: "Polka keeps this: \(reason.prefix(1).lowercased() + reason.dropFirst())",
                                 action: nil, keyEquivalent: "")
            why.isEnabled = false
            menu.addItem(why)
        }
        return menu
    }
}

/// What a row shows: its icon, name, share bar, size and a folder's chevron, on a
/// faint rounded plate, which brightens and gets a blue ring while it's highlighted,
/// as Finder rings the item you right-click. Also what the dust's picture is taken of.
struct ExplorerRowFace: View {
    let row: Explorer.Row
    let share: Double
    let isHighlighted: Bool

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
                .layoutPriority(1)
            // A search result's folder, dimmer, giving way to the name.
            if let location = row.location {
                Text(location)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.4))
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: 8)
            bar
            size
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.white.opacity(row.entry.isFolder ? 0.4 : 0))
        }
        .padding(.horizontal, 8)
        .frame(height: ExplorerView.rowHeight)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(.white.opacity(isHighlighted ? 0.1 : 0.04)))
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(SortMenuButton.activeColor, lineWidth: 1.5)
                .opacity(isHighlighted ? 1 : 0)
        }
        // On at once, so it's drawn before the menu opens; off with a quick fade.
        .animation(isHighlighted ? nil : .easeOut(duration: 0.15), value: isHighlighted)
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

}

/// The AppKit layer over a row that opens its menu. It only takes a right-click or a
/// Control-click: for anything else its `hitTest` returns nil, so AppKit passes the
/// press on to the row's SwiftUI tap, as the tiles' `TileDragView` does. The row is
/// told the menu is opening, and the menu opens a run-loop pass later, so the
/// highlight is drawn before AppKit starts following the pointer for the menu.
private struct ExplorerRowMenuArea: NSViewRepresentable {
    let makeMenu: @MainActor () -> NSMenu
    let onMenu: @MainActor (Bool) -> Void

    func makeNSView(context: Context) -> ExplorerRowMenuView {
        ExplorerRowMenuView()
    }

    func updateNSView(_ view: ExplorerRowMenuView, context: Context) {
        view.makeMenu = makeMenu
        view.onMenu = onMenu
    }
}

final class ExplorerRowMenuView: NSView {
    var makeMenu: (@MainActor () -> NSMenu)?
    var onMenu: (@MainActor (Bool) -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let event = NSApp.currentEvent, Self.opensMenu(event) else { return nil }
        return super.hitTest(point)
    }

    override func rightMouseDown(with event: NSEvent) {
        openMenu(for: event)
    }

    override func mouseDown(with event: NSEvent) {
        if Self.opensMenu(event) {
            openMenu(for: event)
        }
    }

    private static func opensMenu(_ event: NSEvent) -> Bool {
        event.type == .rightMouseDown
            || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
    }

    private func openMenu(for event: NSEvent) {
        guard let menu = makeMenu?() else { return }
        onMenu?(true)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // Returns once the menu has closed, chosen from or not.
            NSMenu.popUpContextMenu(menu, with: event, for: self)
            self.onMenu?(false)
        }
    }
}
