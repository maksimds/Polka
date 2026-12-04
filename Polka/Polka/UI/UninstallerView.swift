import AppKit
import SwiftUI

/// Clean's Uninstaller page (FR-29): your apps, biggest first with their leftovers
/// counted, each a way to its own page. There the app and each file it left in a
/// Library has a checkbox, and Uninstall deletes what's checked for good, after a
/// question in red.
struct UninstallerView: View {
    @ObservedObject var uninstaller: Uninstaller
    let actions: ExplorerActions
    /// Typing in the search field, which needs the panel to take the keys.
    let typing: CleanTyping

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let rowHeight: CGFloat = 26

    var body: some View {
        VStack(spacing: 6) {
            topBar
                // Over the list, so the tooltips hanging under its buttons are too.
                .zIndex(1)
            ZStack {
                if let app = uninstaller.openApp {
                    UninstallerAppPage(app: app, uninstaller: uninstaller, actions: actions)
                        .transition(.opacity)
                } else {
                    list
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeOut(duration: 0.15), value: uninstaller.openAppID)
        }
        .overlay { questionCard }
        .animation(.easeOut(duration: 0.15), value: uninstaller.question)
        .onAppear { uninstaller.scanIfStale() }
        // Leaving the Uninstaller for another tab, or the panel closing, ends a search.
        .onDisappear { closeSearch() }
    }

    private func closeSearch() {
        uninstaller.closeSearch()
        typing.set(false)
    }

    /// The search field shows on the list, not on an app's page, where its query waits.
    private var isSearchShown: Bool {
        uninstaller.isSearchOpen && uninstaller.openApp == nil
    }

    private var isFiltering: Bool {
        isSearchShown && !uninstaller.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - Top line

    /// "Apps", or "Apps › Figma" on an app's page, "Apps" being the way back; then
    /// what's going on, the search, and Scan Again. The search's magnifier stretches
    /// out into its field to the left, as in Explorer.
    private var topBar: some View {
        HStack(spacing: 6) {
            path
                .layoutPriority(1)
            Spacer(minLength: 6)
            status
            if uninstaller.needsAppManagement {
                CleanGlassButton(title: "Allow…", isSmall: true) { uninstaller.openAppManagementSettings() }
                    .help("Open App Management in System Settings, where Polka can be allowed to delete apps")
            }
            if uninstaller.openApp == nil {
                HStack(spacing: Glass.headerSymbolSpacing) {
                    CleanSearchField(isOpen: isSearchShown, text: $uninstaller.searchQuery,
                                     prompt: "Search Apps", help: "Search your apps", typing: typing,
                                     onOpen: {
                                         uninstaller.openSearch()
                                         typing.set(true)
                                     },
                                     onClose: closeSearch)
                    CleanGlassSymbolButton(symbol: "arrow.clockwise", label: "Scan Again",
                                           tooltip: "Scan for apps again", isSmall: true,
                                           isEnabled: uninstaller.phase != .scanning && !uninstaller.isWorking) {
                        uninstaller.scan()
                    }
                }
                .padding(.leading, CleanView.symbolLeadingGap)
                .transition(.opacity)
            }
        }
        .frame(height: 20)
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .snappy(duration: 0.25), value: isSearchShown)
    }

    /// "Apps", or "Apps › Figma" on an app's page.
    private var path: some View {
        HStack(spacing: 4) {
            crumb("Apps", isLast: uninstaller.openApp == nil) { uninstaller.backToList() }
            if let app = uninstaller.openApp {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.35))
                crumb(app.name, isLast: true) {}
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
                .frame(maxWidth: 160, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
                .contentShape(Rectangle())
        }
        .buttonStyle(CleanPressStyle())
        .disabled(isLast)
    }

    @ViewBuilder
    private var status: some View {
        Group {
            if uninstaller.isWorking {
                HStack(spacing: 5) {
                    CleanSpinner()
                    Text("Uninstalling…")
                }
            } else if let outcome = uninstaller.outcome {
                Text(outcome)
                    .truncationMode(.middle)
            } else if uninstaller.openApp == nil {
                if uninstaller.phase == .scanning {
                    HStack(spacing: 5) {
                        CleanSpinner()
                        Text("Measuring…")
                    }
                } else if isFiltering {
                    Text("\(uninstaller.shownRows.count) of \(uninstaller.apps.count) apps")
                        .monospacedDigit()
                } else if !uninstaller.apps.isEmpty {
                    Text(listSummary)
                        .monospacedDigit()
                }
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.white.opacity(0.6))
        .lineLimit(1)
    }

    /// "32 apps, 14.2 GB".
    private var listSummary: String {
        let count = uninstaller.apps.count
        let apps = count == 1 ? "1 app" : "\(count) apps"
        return uninstaller.allBytes.map { "\(apps), \(TidyUp.size($0))" } ?? apps
    }

    // MARK: - The list

    @ViewBuilder
    private var list: some View {
        if uninstaller.apps.isEmpty {
            VStack(spacing: 10) {
                if uninstaller.phase == .done {
                    Text("No apps to uninstall")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.55))
                } else {
                    CleanSpinner()
                    Text("Looking for your apps…")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if isFiltering, uninstaller.shownRows.isEmpty {
            Text("No apps are called that")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.55))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let rows = isSearchShown ? uninstaller.shownRows : uninstaller.rows
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(rows) { app in
                        UninstallerAppRow(app: app, uninstaller: uninstaller, actions: actions)
                            .transition(.opacity)
                    }
                }
                // Apps not matching fade, and the rest slide together, as tiles do.
                .animation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy(duration: 0.28),
                           value: rows.map(\.id))
            }
            .opacity(uninstaller.isWorking ? 0.5 : 1)
            .allowsHitTesting(!uninstaller.isWorking)
        }
    }

    // MARK: - Questions

    @ViewBuilder
    private var questionCard: some View {
        if case .uninstall(let appID, let bytes, let includesApp, let needsPassword) = uninstaller.question,
           let app = uninstaller.apps.first(where: { $0.id == appID }) {
            let what = includesApp ? "\(app.name) and the files checked" : "The files checked"
            let password = needsPassword ? " macOS will ask for an administrator's password." : ""
            CleanQuestionCard(title: includesApp ? "Uninstall \u{201C}\(app.name)\u{201D}?" : "Delete \(app.name)'s files?",
                              detail: "\(what), \(TidyUp.size(bytes)), will be deleted for good. This can't be undone.\(password)",
                              confirm: includesApp ? "Uninstall" : "Delete",
                              tint: CleanQuestionCard.deleteColor,
                              onCancel: { uninstaller.cancelQuestion() },
                              onConfirm: { uninstaller.confirm() })
        }
    }
}

/// An app in the list: its icon, name, when it was last opened, and its room with its
/// leftovers. A click opens its page.
private struct UninstallerAppRow: View {
    let app: InstalledApp
    @ObservedObject var uninstaller: Uninstaller
    let actions: ExplorerActions

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                .resizable()
                .frame(width: 18, height: 18)
            Text(app.name)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
            if !app.parts.isEmpty {
                Text(app.parts.count == 1 ? "and 1 helper app" : "and \(app.parts.count) helper apps")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.4))
                    .lineLimit(1)
            } else if let opened = uninstaller.lastOpened[app.id] {
                Text("Opened \(UninstallerAppRow.relative(opened))")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.4))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Group {
                if let bytes = uninstaller.totalBytes(of: app) {
                    Text(TidyUp.size(bytes))
                        .monospacedDigit()
                } else {
                    CleanSpinner()
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(.white.opacity(0.75))
            .frame(width: 74, alignment: .trailing)
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.white.opacity(0.4))
        }
        .padding(.horizontal, 8)
        .frame(height: UninstallerView.rowHeight)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.white.opacity(0.04)))
        .contentShape(Rectangle())
        .onTapGesture { uninstaller.open(app) }
        .contextMenu {
            Button("Show Files") { uninstaller.open(app) }
            Button("Show in Finder") { actions.showInFinder(app.url) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    /// "3 months ago", "yesterday".
    static func relative(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        formatter.dateTimeStyle = .named
        if Date().timeIntervalSince(date) < 60 { return "just now" }
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

/// An app's page: the app itself and any helper apps grouped under it, then each file
/// they left, checkboxes on all, and under them what's checked and Uninstall, or what
/// stands in the way.
private struct UninstallerAppPage: View {
    let app: InstalledApp
    @ObservedObject var uninstaller: Uninstaller
    let actions: ExplorerActions

    var body: some View {
        VStack(spacing: 8) {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(uninstaller.members(of: app)) { member in
                        appRow(member)
                    }
                    ForEach(uninstaller.pageLeftovers(of: app)) { leftover in
                        leftoverRow(leftover)
                    }
                }
            }
            .opacity(uninstaller.isWorking ? 0.5 : 1)
            .allowsHitTesting(!uninstaller.isWorking)
            bottomBar
        }
    }

    private func appRow(_ member: InstalledApp) -> some View {
        row(id: member.id, url: member.url,
            icon: AnyView(Image(nsImage: NSWorkspace.shared.icon(forFile: member.url.path))
                .resizable()
                .frame(width: 16, height: 16)),
            title: member.name,
            note: note(for: member),
            bytes: uninstaller.sizes[member.id],
            isUnmeasured: false)
    }

    /// "Version 1.95", where it is when that's not an Applications folder, and for a
    /// helper, whose it is.
    private func note(for member: InstalledApp) -> String {
        var parts = [member.version.map { "Version \($0)" } ?? "Application"]
        if member.id != app.id { parts.insert("Part of \(app.name)", at: 0) }
        let folder = member.url.deletingLastPathComponent()
        if !folder.path.hasPrefix("/Applications"), folder.lastPathComponent != "Applications" {
            parts.append("in \(FileManager.default.displayName(atPath: folder.path))")
        }
        return parts.joined(separator: " · ")
    }

    private func leftoverRow(_ leftover: AppLeftover) -> some View {
        var note = leftover.url.lastPathComponent
        if leftover.isInMacLibrary { note = "Mac's Library · " + note }
        if leftover.isFoundByName { note += " · named like the app" }
        if uninstaller.members(of: app).contains(where: uninstaller.hasAnotherCopy) { note += " · another copy uses this too" }
        return row(id: leftover.id, url: leftover.url,
                   icon: AnyView(Image(systemName: leftover.kind.symbol)
                       .font(.system(size: 11, weight: .medium))
                       .foregroundStyle(.white.opacity(0.6))
                       .frame(width: 16)),
                   title: leftover.kind.title,
                   note: note,
                   bytes: uninstaller.sizes[leftover.id],
                   isUnmeasured: uninstaller.unmeasured.contains(leftover.id))
    }

    private func row(id: String, url: URL, icon: AnyView, title: String, note: String,
                     bytes: Int64?, isUnmeasured: Bool) -> some View {
        let isChecked = uninstaller.checked.contains(id)
        return HStack(spacing: 8) {
            CleanCheckbox(isOn: isChecked)
            icon
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .fixedSize()
            Text(note)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 6)
            Group {
                if isUnmeasured {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.white.opacity(0.45))
                        .help("Polka needs Full Disk Access to measure another app's data")
                } else if let bytes {
                    Text(TidyUp.size(bytes))
                        .monospacedDigit()
                } else {
                    CleanSpinner()
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(.white.opacity(0.75))
        }
        .padding(.horizontal, 8)
        .frame(height: UninstallerView.rowHeight)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.white.opacity(0.04)))
        .contentShape(Rectangle())
        .onTapGesture { uninstaller.toggle(id) }
        .contextMenu {
            Button("Show in Finder") { actions.showInFinder(url) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(isChecked ? "Checked" : "Unchecked")
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            Group {
                if let running = uninstaller.runningMember(of: app) {
                    Text("Quit \(running.name) to uninstall it")
                } else if uninstaller.checkedBytes > 0 {
                    Text("\(TidyUp.size(uninstaller.checkedBytes)) selected")
                        .monospacedDigit()
                } else {
                    Text("Nothing selected")
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.white.opacity(0.6))
            .lineLimit(1)
            .truncationMode(.middle)
            Spacer(minLength: 8)
            if uninstaller.needsFullDiskAccess {
                CleanGlassButton(title: "Allow Full Access…") { uninstaller.openFullDiskAccessSettings() }
                    .help("Polka needs Full Disk Access to measure and delete other apps' data")
            }
            if let running = uninstaller.runningMember(of: app) {
                CleanGlassButton(title: "Quit \(running.name)") { uninstaller.quit(app) }
            }
            CleanGlassButton(title: uninstaller.includesApp ? "Uninstall" : "Delete Files",
                             tint: CleanQuestionCard.deleteColor,
                             isEnabled: uninstaller.canUninstall) {
                uninstaller.askToUninstall()
            }
        }
        .frame(height: 26)
    }
}
