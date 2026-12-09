import Foundation

/// Preferences kept in UserDefaults and changed in the Settings window. They can also
/// be set with `defaults write com.maksimds.Polka <key> <value>`.
struct ShelfSettings {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: - Displays

    static let showOnAllDisplaysKey = "showOnAllDisplays"
    static let defaultShowOnAllDisplays = true

    /// Whether the panel follows the pointer onto every display. Off, it stays on
    /// Polka's own screen (`NotchGeometry.settingsScreen`) and other displays get no
    /// notch, hover or drop zone. On until turned off.
    var showsOnAllDisplays: Bool {
        get { defaults.object(forKey: Self.showOnAllDisplaysKey) as? Bool ?? Self.defaultShowOnAllDisplays }
        nonmutating set { defaults.set(newValue, forKey: Self.showOnAllDisplaysKey) }
    }

    static let pillPlacementsKey = "pillPlacements"

    /// Where the pill sits on each screen without a notch (FR-32), by the display's
    /// identifier (`NotchGeometry.displayKey`). Nothing kept, or something unreadable,
    /// is the standard place, in the middle of the menu bar.
    func pillPlacement(forDisplay key: String) -> PillPlacement {
        pillPlacements[key] ?? .standard
    }

    func setPillPlacement(_ placement: PillPlacement, forDisplay key: String) {
        var all = pillPlacements
        all[key] = placement == .standard ? nil : placement
        storePillPlacements(all)
    }

    /// Some screen's pill has been moved from the standard place.
    var hasMovedPill: Bool { !pillPlacements.isEmpty }

    /// Settings' Reset: every pill back in the middle of its menu bar. The panel hears
    /// of it through `pillPlacementsResetNotification`.
    func resetPillPlacements() {
        defaults.removeObject(forKey: Self.pillPlacementsKey)
        NotificationCenter.default.post(name: Self.pillPlacementsResetNotification, object: nil)
    }

    static let pillPlacementsResetNotification = Notification.Name("PolkaPillPlacementsReset")

    private var pillPlacements: [String: PillPlacement] {
        guard let data = defaults.data(forKey: Self.pillPlacementsKey),
              let all = try? JSONDecoder().decode([String: PillPlacement].self, from: data) else { return [:] }
        return all
    }

    private func storePillPlacements(_ all: [String: PillPlacement]) {
        if all.isEmpty {
            defaults.removeObject(forKey: Self.pillPlacementsKey)
        } else if let data = try? JSONEncoder().encode(all) {
            defaults.set(data, forKey: Self.pillPlacementsKey)
        }
    }

    // MARK: - Hover

    static let hoverDelayKey = "hoverDelayMilliseconds"
    static let defaultHoverDelay = 250
    /// The delays Settings offers, in milliseconds. A stored value outside it counts
    /// as the nearest end.
    static let hoverDelayRange = 0...800

    /// How long the pointer has to stay on the notch before the panel opens, in
    /// milliseconds. Zero opens it right away.
    var hoverDelay: Int {
        get { Self.hoverDelay(stored: defaults.object(forKey: Self.hoverDelayKey) as? Int) }
        nonmutating set { defaults.set(newValue, forKey: Self.hoverDelayKey) }
    }

    /// The delay a stored value stands for. Nothing stored means the default; zero is
    /// a real choice, opening at once.
    static func hoverDelay(stored: Int?) -> Int {
        guard let stored else { return defaultHoverDelay }
        return min(max(stored, hoverDelayRange.lowerBound), hoverDelayRange.upperBound)
    }

    static let hoverAreaKey = "hoverArea"
    static let defaultHoverArea = HoverArea.small

    /// How far around the notch the pointer opens the panel.
    var hoverArea: HoverArea {
        get { defaults.string(forKey: Self.hoverAreaKey).flatMap(HoverArea.init(rawValue:)) ?? Self.defaultHoverArea }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.hoverAreaKey) }
    }

    static let showTooltipsKey = "showTooltips"
    static let defaultShowTooltips = true

    /// Whether the panel's buttons show their tooltips (hints) when the pointer rests
    /// on them. On until turned off.
    var showsTooltips: Bool {
        get { defaults.object(forKey: Self.showTooltipsKey) as? Bool ?? Self.defaultShowTooltips }
        nonmutating set { defaults.set(newValue, forKey: Self.showTooltipsKey) }
    }

    // MARK: - Appearance

    static let panelTransparencyKey = "panelTransparencyPercent"
    /// Solid black, as the panel always was.
    static let defaultPanelTransparency = 0
    static let panelTransparencyRange = 0...100

    /// How see-through the open panel is, in percent: 0 is solid black, 100 is the
    /// blurred glass alone.
    var panelTransparency: Int {
        get { Self.panelTransparency(stored: defaults.integer(forKey: Self.panelTransparencyKey)) }
        nonmutating set { defaults.set(newValue, forKey: Self.panelTransparencyKey) }
    }

    /// The transparency a stored value stands for. Nothing stored reads as 0, which is
    /// the default; a value outside the range counts as the nearest end.
    static func panelTransparency(stored: Int) -> Int {
        min(max(stored, panelTransparencyRange.lowerBound), panelTransparencyRange.upperBound)
    }

    static let panelColorKey = "panelColor"

    /// The color the open panel's glass is made from, kept as its hex code. Nil is
    /// black, the panel as it always was.
    var panelColor: PanelColor? {
        get { Self.panelColor(stored: defaults.string(forKey: Self.panelColorKey) ?? "") }
        nonmutating set { defaults.set(Self.storedValue(for: newValue), forKey: Self.panelColorKey) }
    }

    /// The color a stored value stands for. Nothing stored, a code Polka can't read,
    /// or #000000 is black.
    static func panelColor(stored: String) -> PanelColor? {
        guard let color = PanelColor(hex: stored), color != .black else { return nil }
        return color
    }

    /// What's stored for a color: its hex code, or nothing for black.
    static func storedValue(for color: PanelColor?) -> String {
        guard let color, color != .black else { return "" }
        return color.hex
    }

    // MARK: - Sorting

    static let shelfSortKey = "shelfSort"

    /// The "Sort By" choice from the header's sort menu. Nothing stored, or a value
    /// Polka doesn't know, means `none`.
    var shelfSort: ShelfSort {
        get { defaults.string(forKey: Self.shelfSortKey).flatMap(ShelfSort.init(rawValue:)) ?? .none }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.shelfSortKey) }
    }

    static let diskFolderSortKey = "diskFolderSort"

    /// The "Sort By" choice for folders on disk opened in the panel, one for all of
    /// them, since nothing is stored per folder. Name by default, as Finder lists a
    /// folder; nothing stored, or a value Polka doesn't know, means that.
    var diskFolderSort: ShelfSort {
        get { defaults.string(forKey: Self.diskFolderSortKey).flatMap(ShelfSort.init(rawValue:)) ?? .name }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.diskFolderSortKey) }
    }

    // MARK: - Saving new files

    static let saveFolderPathKey = "saveFolderPath"
    static let saveFolderBookmarkKey = "saveFolderBookmark"

    /// "Save new files to": the folder picked in Settings with "Other…", or nil for
    /// Documents, the default, which is also what nothing stored means. Kept as its path
    /// and a bookmark, so a folder renamed or moved on the same disk is still found;
    /// reading it then stores the new path, which Settings shows. A folder that can't
    /// be found (a disk that isn't connected, a folder deleted) keeps its old path, so
    /// saving there fails and Polka keeps the file instead (see `FileSaver`).
    var saveFolder: URL? {
        get {
            guard let path = defaults.string(forKey: Self.saveFolderPathKey), !path.isEmpty else { return nil }
            let bookmark = defaults.data(forKey: Self.saveFolderBookmarkKey)
            if case let .updated(newPath, newBookmark) = FileReference.locate(path: path, bookmark: bookmark) {
                defaults.set(newPath, forKey: Self.saveFolderPathKey)
                defaults.set(newBookmark, forKey: Self.saveFolderBookmarkKey)
                return URL(fileURLWithPath: newPath, isDirectory: true)
            }
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        nonmutating set {
            // Picking Documents itself is the default again.
            guard let folder = newValue,
                  folder.standardizedFileURL.path != Self.documentsFolder.standardizedFileURL.path else {
                defaults.removeObject(forKey: Self.saveFolderPathKey)
                defaults.removeObject(forKey: Self.saveFolderBookmarkKey)
                return
            }
            defaults.set(folder.standardizedFileURL.path, forKey: Self.saveFolderPathKey)
            defaults.set(FileReference.bookmark(for: folder), forKey: Self.saveFolderBookmarkKey)
        }
    }

    /// Where new files go: the folder picked, or Documents.
    var saveFolderOrDocuments: URL {
        saveFolder ?? Self.documentsFolder
    }

    /// The Documents folder in your home folder.
    static var documentsFolder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents", isDirectory: true)
    }

    // MARK: - Nearby Sharing

    static let nearbySharingKey = "nearbySharingEnabled"
    static let nearbyNameKey = "nearbyDisplayName"
    static let nearbyReceiveFromKey = "nearbyReceiveFrom"

    /// Nearby Sharing's switch (NS-1). Off by default: until it's turned on, Polka
    /// doesn't advertise, browse or listen, and nobody nearby can see or reach it.
    var nearbySharingEnabled: Bool {
        get { defaults.bool(forKey: Self.nearbySharingKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.nearbySharingKey) }
    }

    /// The name others see, as typed in Settings (NS-2). Empty means the Mac's name.
    var nearbyName: String {
        get { defaults.string(forKey: Self.nearbyNameKey) ?? "" }
        nonmutating set { defaults.set(newValue, forKey: Self.nearbyNameKey) }
    }

    /// Who can see this Mac and send to it (NS-3). Everyone by default.
    var nearbyReceiveFrom: NearbyReceiveFrom {
        get { defaults.string(forKey: Self.nearbyReceiveFromKey).flatMap(NearbyReceiveFrom.init(rawValue:)) ?? .everyone }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.nearbyReceiveFromKey) }
    }

    /// The name others see: what was typed, cleaned as any name is, or else the Mac's
    /// name, or else "Mac".
    static func nearbyName(typed: String, macName: String) -> String {
        NearbyName.clean(typed) ?? NearbyName.clean(macName) ?? "Mac"
    }

    // MARK: - Updates

    static let skippedUpdateKey = "updateSkippedVersion"
    static let updateSignSeenKey = "updateSignSeenVersion"

    /// The release whose Update button was dismissed with its × (FR-30). It, and
    /// anything older, isn't offered again.
    var skippedUpdate: AppVersion? {
        get { defaults.string(forKey: Self.skippedUpdateKey).flatMap(AppVersion.init) }
        nonmutating set { defaults.set(newValue?.description, forKey: Self.skippedUpdateKey) }
    }

    /// The release the closed notch's sign was last shown for until the shelf opened.
    /// The sign shows once per release.
    var updateSignSeen: AppVersion? {
        get { defaults.string(forKey: Self.updateSignSeenKey).flatMap(AppVersion.init) }
        nonmutating set { defaults.set(newValue?.description, forKey: Self.updateSignSeenKey) }
    }
}

/// Settings' "Receive From" for Nearby Sharing.
enum NearbyReceiveFrom: String, CaseIterable {
    /// Anyone nearby with Polka can see this Mac's name and send to it.
    case everyone
    /// Only remembered Macs can. Everyone else gets no name and no answer.
    case remembered

    var title: String {
        switch self {
        case .everyone: return "Everyone"
        case .remembered: return "Remembered Macs Only"
        }
    }
}

/// The hover area setting. The sizes in points are in `NotchGeometry`.
enum HoverArea: String, CaseIterable {
    /// Just the notch.
    case small
    /// The notch and a little around it.
    case medium
    /// A wide margin around the notch.
    case large

    var title: String {
        switch self {
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        }
    }
}
