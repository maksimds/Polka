import SwiftUI

/// One item in the grid: thumbnail or icon, name and type (FR-2).
struct ShelfItemTile: View {
    static let height: CGFloat = 100
    /// The picture's square, centered in its column.
    static let imageSide: CGFloat = 52

    let item: ShelfItem
    /// False when the original file can't be found (FR-15).
    let isAvailable: Bool
    /// True while Polka is making a PDF of the document.
    let isConverting: Bool
    /// While converting, what Polka is doing to the file, which the type line names.
    var convertingWork: ShelfStore.ConvertingWork = .converting
    let isSelected: Bool
    /// True while the tile is being moved, or has just been dropped and its picture
    /// is still gliding into place. It shows as an empty gap.
    let isLifted: Bool
    /// For a shelf folder, how many tiles it holds, for its type line ("3 Items").
    var folderItemCount = 0
    /// For a shelf folder, true while its zip is being made ("Compress").
    var isCompressing = false
    /// "Compress", for a shelf folder. Nil when Polka has nowhere to make zips.
    var onCompress: (@MainActor () -> Void)?
    /// For a shelf folder, true while dragged tiles are over it and would go in: it
    /// lights up and swells a little, as a folder on iPhone does.
    var isDropTarget = false
    /// False while the panel is closed or a drag out is running.
    let isActive: Bool
    /// A tile of a folder on disk opened in the panel: a file or folder in it, not an
    /// item on the shelf. It has no ×, and its menu (`diskMenuEntries`) offers what
    /// fits a file in a folder, with "Add to Shelf", but nothing about how the shelf
    /// keeps it.
    var isOnDisk = false
    let images: ShelfItemImages
    let dragSource: ShelfDragSource
    let onClick: @MainActor (SelectionClick) -> Void
    /// This item, or the whole selection if this item is in it.
    let dragContents: @MainActor () -> ShelfDragContents
    /// The × button: this item alone.
    let onDelete: @MainActor () -> Void
    /// The menu's "Remove": this item, or the whole selection if this item is in it.
    let onRemoveFromMenu: @MainActor () -> Void
    /// Where "Move To" can send this tile, read as the menu opens. Empty leaves it out.
    var moveDestinations: @MainActor () -> [NotchViewModel.MoveDestination] = { [] }
    /// How many selected tiles "Move To" would move, for "Move 3 Items To".
    var movableSelectionCount = 0
    /// "Move To" > a place: this item, or the whole selection if this item is in it,
    /// into that shelf folder, or onto the shelf with nil.
    var onMove: @MainActor (ShelfItem.ID?) -> Void = { _ in }
    /// Set as the tile is removed from the open shelf: it takes a picture of what's
    /// drawn of it, hands it over, and hides, and dust takes its place.
    let isDissolving: Bool
    /// The picture, at the display's scale and `snapshotMargin` larger on every side
    /// than the tile's picture and text. Nil if it couldn't be made.
    let onDissolve: @MainActor (CGImage?, CGFloat) -> Void
    /// How many items are selected, for the menu's "Remove 3 Items".
    let selectionCount: Int
    /// "Pin" or "Unpin": this item alone.
    let onTogglePinned: @MainActor () -> Void
    /// How many selected documents "Convert to PDF" would convert, for the menu's
    /// "Convert 3 Items to PDF".
    let convertibleSelectionCount: Int
    /// This document, or every document in the selection if this item is in it. Nil
    /// when Polka has nowhere to make PDFs.
    let onConvertToPDF: (@MainActor () -> Void)?
    /// Double-click.
    let onOpen: @MainActor () -> Void
    /// This item, or the whole selection if this item is in it.
    let onQuickLook: @MainActor () -> Void
    /// This item, or the whole selection if this item is in it.
    let onShowInfo: @MainActor () -> Void
    /// "Open in Finder", on a folder from disk.
    var onOpenInFinder: @MainActor () -> Void = {}
    /// "Add to Shelf", on a tile of a folder on disk: this item, or the whole
    /// selection if this item is in it.
    var onAddToShelf: @MainActor () -> Void = {}
    /// How many selected pictures the image actions would work on, for "Copy Text
    /// from 3 Images".
    var imageSelectionCount = 0
    /// "Copy Text", on a picture: this one, or every picture in the selection if this
    /// one is in it. Nil leaves the image actions out.
    var onCopyText: (@MainActor () -> Void)?
    /// "Remove Background", or "Convert Image" > a format, the same way. Nil when
    /// Polka has nowhere to make files.
    var onEditImage: (@MainActor (ImageConverter.Action) -> Void)?
    /// How many selected files "Reduce File Size" would work on, for "Reduce 3 Files".
    var reducibleSelectionCount = 0
    /// "Reduce File Size", on a picture, PDF, video or audio file: this one, or every
    /// such file in the selection if this one is in it. Nil when Polka has nowhere to
    /// make files.
    var onReduceFile: (@MainActor () -> Void)?
    /// How many selected tiles "Copy" would copy, for the menu's "Copy 3 Items".
    let copyableSelectionCount: Int
    /// Counts this tile's copies; each new one pulses its picture once.
    let copyPulses: Int
    /// "Copy": this item, or the whole selection if this item is in it, onto the
    /// clipboard as a drag out would carry it.
    let onCopy: @MainActor () -> Void
    /// "Share": this item, or the whole selection if this item is in it, with the
    /// popover pointing at this tile (its drag layer, and the tile as drawn in it).
    let onShare: @MainActor (NSView, NSRect) -> Void
    /// How a Send To of this tile is going ("Waiting for Alex…", "Sent"), shown in
    /// place of the type line. Nil when it isn't being sent.
    let sendingLabel: String?
    /// How many selected tiles "Send To" would offer, for "Send 3 Items To".
    let sendableSelectionCount: Int
    /// The Macs "Send To" lists, read as it opens; nil leaves it out (Nearby Sharing off).
    let sendTargets: @MainActor () -> [NearbySendTarget]?
    /// "Send To" > a Mac: this item, or what can be sent of the selection if this item
    /// is in it.
    let onSend: @MainActor (String) -> Void
    /// True while a Send To of this tile hasn't finished: "Stop Sending" takes Send
    /// To's place.
    let isSending: Bool
    let onStopSending: @MainActor () -> Void
    /// True while the name is a field being typed in ("Rename").
    let isRenaming: Bool
    /// What the field edits while `isRenaming`: the label, the file name or the address.
    let renameKind: RenameKind
    /// A choice from the menu's "Rename": this item alone.
    let onRename: @MainActor (RenameKind) -> Void
    /// The edit ended keeping what's typed: Return, Tab or a click elsewhere.
    let onRenameFinished: @MainActor (String) -> Void
    /// Esc, or the tile went away mid-edit: the name stays as it was.
    let onRenameCancelled: @MainActor () -> Void
    /// Where the picture and text are in the grid's visible area, for the selection
    /// rectangle. Nil once the tile is gone.
    let onPressAreaMoved: @MainActor (CGRect?) -> Void
    /// Where the picture is within the tile's spot, so a dropped picture can glide
    /// to the right place. Every tile lays out the same way.
    let onPictureInSlotMeasured: @MainActor (CGRect) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var loadedThumbnail: NSImage?
    @State private var isHovering = false
    /// The picture and text together, within the tile, for placing the picture.
    @State private var pressArea: CGRect?
    /// The name (with its selection capsule) and the type line, as drawn, within the
    /// tile. Part of the tile's shape for hover and presses.
    @State private var nameFrame: CGRect?
    @State private var typeLineFrame: CGRect?
    /// The tile's width, the most the rename field can grow to.
    @State private var tileWidth: CGFloat = 0
    /// What's typed in the rename field, which the field grows to fit. Nil until
    /// something is typed.
    @State private var typedName: String?
    /// True once the tile has handed its picture to the dust, so it hides.
    @State private var isDissolved = false

    private static let coordinateSpace = "ShelfItemTile"

    /// Room around the picture the dust starts from, so a selected picture's grey
    /// square, which reaches 5 pt past the picture, comes along whole.
    static let snapshotMargin: CGFloat = 8

    /// How much a shelf folder swells while it would take dragged tiles.
    static let dropTargetScale: CGFloat = 1.1

    /// The name's font, as AppKit needs it for the rename field and for measuring.
    /// The same as the `Text` under the picture.
    static let nameFont = NSFont.systemFont(ofSize: 11, weight: .medium)

    private var image: NSImage {
        loadedThumbnail ?? images.image(for: item)
    }

    private var detailLine: String {
        if item.isShelfFolder {
            return isCompressing ? "Compressing…" : Self.folderLine(count: folderItemCount)
        }
        if isConverting {
            switch convertingWork {
            case .converting: return "Converting…"
            case .enhancing: return "Enhancing…"
            case .reducing: return "Reducing…"
            }
        }
        if isCompressing { return "Compressing…" }
        if let sendingLabel { return sendingLabel }
        guard isAvailable else { return "Unavailable" }
        return [item.typeLabel, item.storageMode == .copy ? "Copy" : nil]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    /// Quick Look and Get Info for files and folders, and Quick Look for text, which has
    /// no file to get info on. Then "Copy" and "Rename" for every tile, Rename right
    /// after Get Info and Copy as in Finder. "Share": macOS's share popover takes files as
    /// Finder does, links as Safari does, and text as Notes does. "Send To" (Nearby
    /// Sharing) right after it, for files, links and text but not folders, closes the
    /// group; while the tile is being sent, "Stop Sending" is there instead. Then where
    /// the tile is: "Move To", and "Pin", which reads "Unpin" on a pinned tile as in
    /// Notes and Messages.
    /// Links and text have no file to show or copy, so they skip those. "Remove" comes
    /// last, set apart. A document (docx, doc, rtf, rtfd, odt, txt) also gets "Convert
    /// to PDF" in a group of its own, since it makes a new file rather than changing
    /// this one.
    private var menuEntries: [TileDragView.MenuEntry] {
        if item.isShelfFolder { return folderMenuEntries }
        if isOnDisk { return diskMenuEntries }
        let isFile = item.kind == .file || item.kind == .folder
        var entries: [TileDragView.MenuEntry] = []
        // A folder from disk opens in the panel, as a double-click does, and in
        // Finder, which a double-click used to do. Finder puts Open first too.
        if item.kind == .folder {
            entries.append(TileDragView.MenuEntry(title: "Open", isEnabled: isAvailable, action: onOpen))
            entries.append(TileDragView.MenuEntry(title: "Open in Finder", isEnabled: isAvailable,
                                                  action: onOpenInFinder))
        }
        if isFile {
            entries.append(TileDragView.MenuEntry(title: "Quick Look", isEnabled: isAvailable, action: onQuickLook))
            entries.append(TileDragView.MenuEntry(title: "Get Info", isEnabled: isAvailable, action: onShowInfo))
        } else if item.kind == .text {
            entries.append(TileDragView.MenuEntry(title: "Quick Look", action: onQuickLook))
        }
        // A file that can't be found has nothing to copy; in a selection, it stays
        // behind, as in a drag. The ⌘C says the same works over the shelf.
        let copyCount = isSelected ? max(copyableSelectionCount, 1) : 1
        entries.append(TileDragView.MenuEntry(title: copyCount > 1 ? "Copy \(copyCount) Items" : "Copy",
                                              isEnabled: !isFile || isAvailable,
                                              keyEquivalent: "c",
                                              action: onCopy))
        entries.append(renameEntry)
        // A folder on disk, as in Finder: "Compress \u{201C}Work\u{201D}" right after Rename,
        // named by its real name, as its zip is. This tile alone.
        if item.kind == .folder, let onCompress {
            entries.append(TileDragView.MenuEntry(title: "Compress \u{201C}\(item.url.lastPathComponent)\u{201D}",
                                                  isEnabled: isAvailable && !isCompressing,
                                                  action: onCompress))
        }
        // A file that can't be found has nothing to send. In a selection, missing
        // files stay behind, as in a drag.
        entries.append(TileDragView.MenuEntry(title: "Share",
                                              isEnabled: !isFile || isAvailable,
                                              pointingAtTile: onShare))
        // Nearby Sharing: files, links and text, not folders. In a selection, what
        // can't be sent stays behind. Left out while Nearby Sharing is off.
        if isSending {
            entries.append(TileDragView.MenuEntry(title: "Stop Sending", action: onStopSending))
        } else if item.kind != .folder {
            let sendCount = isSelected ? max(sendableSelectionCount, 1) : 1
            var sendTo = TileDragView.MenuEntry(title: sendCount > 1 ? "Send \(sendCount) Items To" : "Send To",
                                                isEnabled: item.kind != .file || isAvailable,
                                                action: {})
            let targets = sendTargets
            let send = onSend
            sendTo.isShown = { targets() != nil }
            sendTo.submenu = {
                (targets() ?? []).map { target in
                    var entry = TileDragView.MenuEntry(title: target.title, isEnabled: target.isEnabled,
                                                       startsGroup: target.startsGroup) {
                        if let peerID = target.peerID { send(peerID) }
                    }
                    entry.isHeader = target.isHeader
                    return entry
                }
            }
            entries.append(sendTo)
        }
        // Where the tile is on the shelf. Move To is left out when there's nowhere to
        // move it, and Pin starts the group instead.
        entries.append(moveToEntry)
        // Always enabled: past the limit, choosing it says why nothing was pinned.
        entries.append(TileDragView.MenuEntry(title: item.isPinned ? "Unpin" : "Pin",
                                              action: onTogglePinned))
        entries += imageEntries
        entries += reduceEntries(isFree: isAvailable && !isConverting)
        if let onConvertToPDF, PDFConversion.canConvert(item) {
            let convertCount = isSelected ? max(convertibleSelectionCount, 1) : 1
            entries.append(TileDragView.MenuEntry(title: convertCount > 1 ? "Convert \(convertCount) Items to PDF"
                                                                          : "Convert to PDF",
                                                  isEnabled: isAvailable && !isConverting,
                                                  startsGroup: true,
                                                  action: onConvertToPDF))
        }
        // A destructive choice says how much it removes when it's more than this tile.
        let removeCount = isSelected ? max(selectionCount, 1) : 1
        entries.append(TileDragView.MenuEntry(title: removeCount > 1 ? "Remove \(removeCount) Items" : "Remove",
                                              startsGroup: true,
                                              action: onRemoveFromMenu))
        return entries
    }

    /// The menu of a tile in a folder on disk opened in the panel: what Finder offers
    /// for a file in a folder. A folder gets "Open" and "Open in Finder" first; then
    /// Quick Look, Get Info, Copy and Rename, which renames it on disk, since there's no
    /// label to keep; Compress for a folder; Share and Send To; then "Add to Shelf",
    /// set apart; and Convert to PDF for a document, as on the shelf. Nothing about
    /// where the shelf keeps an item (Pin, Move To), and no "Remove", since
    /// Polka never deletes your files.
    private var diskMenuEntries: [TileDragView.MenuEntry] {
        var entries: [TileDragView.MenuEntry] = []
        if item.kind == .folder {
            entries.append(TileDragView.MenuEntry(title: "Open", action: onOpen))
            entries.append(TileDragView.MenuEntry(title: "Open in Finder", action: onOpenInFinder))
        }
        entries.append(TileDragView.MenuEntry(title: "Quick Look", startsGroup: item.kind == .folder,
                                              action: onQuickLook))
        entries.append(TileDragView.MenuEntry(title: "Get Info", action: onShowInfo))
        let copyCount = isSelected ? max(copyableSelectionCount, 1) : 1
        entries.append(TileDragView.MenuEntry(title: copyCount > 1 ? "Copy \(copyCount) Items" : "Copy",
                                              keyEquivalent: "c",
                                              action: onCopy))
        let onRename = onRename
        entries.append(TileDragView.MenuEntry(title: "Rename", isEnabled: !isConverting && !isCompressing,
                                              action: { onRename(.file) }))
        if item.kind == .folder, let onCompress {
            entries.append(TileDragView.MenuEntry(title: "Compress \u{201C}\(item.url.lastPathComponent)\u{201D}",
                                                  isEnabled: !isCompressing,
                                                  action: onCompress))
        }
        entries.append(TileDragView.MenuEntry(title: "Share", pointingAtTile: onShare))
        if isSending {
            entries.append(TileDragView.MenuEntry(title: "Stop Sending", action: onStopSending))
        } else if item.kind == .file {
            let sendCount = isSelected ? max(sendableSelectionCount, 1) : 1
            var sendTo = TileDragView.MenuEntry(title: sendCount > 1 ? "Send \(sendCount) Items To" : "Send To",
                                                action: {})
            let targets = sendTargets
            let send = onSend
            sendTo.isShown = { targets() != nil }
            sendTo.submenu = {
                (targets() ?? []).map { target in
                    var entry = TileDragView.MenuEntry(title: target.title, isEnabled: target.isEnabled,
                                                       startsGroup: target.startsGroup) {
                        if let peerID = target.peerID { send(peerID) }
                    }
                    entry.isHeader = target.isHeader
                    return entry
                }
            }
            entries.append(sendTo)
        }
        let addCount = isSelected ? max(selectionCount, 1) : 1
        entries.append(TileDragView.MenuEntry(title: addCount > 1 ? "Add \(addCount) Items to Shelf" : "Add to Shelf",
                                              startsGroup: true,
                                              action: onAddToShelf))
        entries += imageEntries
        entries += reduceEntries(isFree: !isConverting)
        if let onConvertToPDF, PDFConversion.canConvert(item) {
            let convertCount = isSelected ? max(convertibleSelectionCount, 1) : 1
            entries.append(TileDragView.MenuEntry(title: convertCount > 1 ? "Convert \(convertCount) Items to PDF"
                                                                          : "Convert to PDF",
                                                  isEnabled: !isConverting,
                                                  startsGroup: true,
                                                  action: onConvertToPDF))
        }
        return entries
    }

    /// A picture's own group, set apart like Convert to PDF, since each makes something
    /// new rather than changing the picture: "Copy Text" (what Vision reads, onto the
    /// clipboard), "Remove Background" (a see-through PNG next to it), "Enhance Image
    /// Quality", a submenu of 2x and 4x, and "Convert Image", a submenu of the formats
    /// this Mac writes, Finder's JPEG, PNG and HEIC, the picture's own greyed out. Each acts on every picture in the selection if this one is in it, and says
    /// how many. 4x isn't greyed out for a picture too large for it: choosing it says
    /// why, as Pin does for a sixth tile.
    private var imageEntries: [TileDragView.MenuEntry] {
        guard ImageConversion.isImage(item), let onCopyText else { return [] }
        let count = isSelected ? max(imageSelectionCount, 1) : 1
        var entries = [TileDragView.MenuEntry(title: count > 1 ? "Copy Text from \(count) Images" : "Copy Text from Image",
                                              isEnabled: isAvailable,
                                              startsGroup: true,
                                              action: onCopyText)]
        guard let onEditImage else { return entries }
        let isFree = isAvailable && !isConverting
        entries.append(TileDragView.MenuEntry(title: count > 1 ? "Remove Background from \(count) Images"
                                                               : "Remove Background",
                                              isEnabled: isFree,
                                              action: { onEditImage(.removeBackground) }))
        // Several pictures may be in different formats; those already in the one
        // chosen are skipped.
        let own = count > 1 ? nil : ImageConversion.format(of: item)
        var convert = TileDragView.MenuEntry(title: count > 1 ? "Convert \(count) Images" : "Convert Image",
                                             isEnabled: isFree,
                                             action: {})
        convert.submenu = {
            ImageFormat.writable.map { format in
                TileDragView.MenuEntry(title: format.title, isEnabled: format != own) {
                    onEditImage(.convert(format))
                }
            }
        }
        var enhance = TileDragView.MenuEntry(title: count > 1 ? "Enhance \(count) Images" : "Enhance Image Quality",
                                             isEnabled: isFree,
                                             action: {})
        enhance.submenu = {
            EnhanceScale.allCases.map { scale in
                TileDragView.MenuEntry(title: scale.title) { onEditImage(.enhance(scale)) }
            }
        }
        entries.append(enhance)
        entries.append(convert)
        return entries
    }

    /// "Reduce File Size" for a picture, PDF, video or audio file: a smaller copy next
    /// to it. A picture has it last in its own group, after Convert Image; anything
    /// else gets a group of its own. Acts on every such file in the selection if this
    /// one is in it, and says how many.
    private func reduceEntries(isFree: Bool) -> [TileDragView.MenuEntry] {
        guard let onReduceFile, FileReduction.kind(of: item) != nil else { return [] }
        let count = isSelected ? max(reducibleSelectionCount, 1) : 1
        let isInImageGroup = ImageConversion.isImage(item) && onCopyText != nil
        return [TileDragView.MenuEntry(title: count > 1 ? "Reduce \(count) Files" : "Reduce File Size",
                                       isEnabled: isFree,
                                       startsGroup: !isInImageGroup,
                                       action: onReduceFile)]
    }

    /// A shelf folder's menu (FR-26): "Open", which double-click does too, "Rename" for
    /// its name, which is all it has, and "Compress \u{201C}Work\u{201D}", as Finder names it,
    /// greyed out while it's empty or already being compressed; "Pin"; and "Remove",
    /// which puts its tiles back on the shelf. It isn't a file, so it has no Quick
    /// Look, Copy or Share.
    private var folderMenuEntries: [TileDragView.MenuEntry] {
        let onRename = onRename
        let removeCount = isSelected ? max(selectionCount, 1) : 1
        var entries = [
            TileDragView.MenuEntry(title: "Open", action: onOpen),
            TileDragView.MenuEntry(title: "Rename", action: { onRename(.label) }),
        ]
        if let onCompress {
            entries.append(TileDragView.MenuEntry(title: "Compress \u{201C}\(item.displayName)\u{201D}",
                                                  isEnabled: folderItemCount > 0 && !isCompressing,
                                                  action: onCompress))
        }
        return entries + [
            TileDragView.MenuEntry(title: item.isPinned ? "Unpin" : "Pin", startsGroup: true, action: onTogglePinned),
            TileDragView.MenuEntry(title: removeCount > 1 ? "Remove \(removeCount) Items" : "Remove",
                                   startsGroup: true,
                                   action: onRemoveFromMenu),
        ]
    }

    /// "Move To", a submenu listing the shelf folders, and "Shelf" while this tile is
    /// in one. Left out when there's nowhere to go, as on a shelf without folders.
    /// Read as the menu opens, so it lists the folders as they are then.
    private var moveToEntry: TileDragView.MenuEntry {
        let destinations = moveDestinations
        let move = onMove
        let count = isSelected ? max(movableSelectionCount, 1) : 1
        var entry = TileDragView.MenuEntry(title: count > 1 ? "Move \(count) Items To" : "Move To",
                                           startsGroup: true,
                                           action: {})
        entry.isShown = { !destinations().isEmpty }
        entry.submenu = {
            destinations().map { destination in
                TileDragView.MenuEntry(title: destination.title) { move(destination.folderID) }
            }
        }
        return entry
    }

    /// A shelf folder's type line: "Empty", "1 Item" or "3 Items".
    static func folderLine(count: Int) -> String {
        switch count {
        case 0: return "Empty"
        case 1: return "1 Item"
        default: return "\(count) Items"
        }
    }

    /// "Rename", a submenu like "Send To" for a file, folder or link: "Rename Label"
    /// changes only the tile's name, so a missing file can have one too; "Rename File"
    /// (or "Rename Folder") changes the name on disk, and "Edit Address" the link's web
    /// address. A file that can't be found, or is being copied or converted, can't be
    /// renamed on disk. Text has nothing underneath, so its "Rename" is the label alone,
    /// with no submenu.
    private var renameEntry: TileDragView.MenuEntry {
        let onRename = onRename
        let underneath: TileDragView.MenuEntry
        switch item.kind {
        case .file, .folder:
            underneath = TileDragView.MenuEntry(title: item.kind == .folder ? "Rename Folder" : "Rename File",
                                                isEnabled: isAvailable && !isConverting,
                                                action: { onRename(.file) })
        case .link:
            underneath = TileDragView.MenuEntry(title: "Edit Address", action: { onRename(.address) })
        case .text, .shelfFolder:
            return TileDragView.MenuEntry(title: "Rename", action: { onRename(.label) })
        }
        let label = TileDragView.MenuEntry(title: "Rename Label", action: { onRename(.label) })
        var entry = TileDragView.MenuEntry(title: "Rename", action: {})
        entry.submenu = { [label, underneath] }
        return entry
    }

    /// What's drawn of the tile: its picture, name and type line. The tile itself also
    /// measures the name and type line, and hides the name while it's being renamed.
    /// The picture the dust starts from does neither.
    private func face(isLive: Bool) -> some View {
        VStack(spacing: 2) {
            artwork
                .frame(width: Self.imageSide, height: Self.imageSide)
                // Part of the face, so it goes with the tile when it turns to dust,
                // and dims with it when the file can't be found.
                .overlay(alignment: .topLeading) {
                    if item.isPinned {
                        GlassPinBadge()
                            .position(pinBadgeCenter)
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.15), value: item.isPinned)
                .saturation(isAvailable ? 1 : 0)
                .opacity(isAvailable ? 1 : 0.35)
                // Copied: a quick brighten, the one sign a copy worked.
                .modifier(CopyPulse(trigger: isLive ? copyPulses : 0))
                // Taking dragged tiles: a touch larger, as a folder on iPhone grows.
                .scaleEffect(isLive && isDropTarget && !reduceMotion ? Self.dropTargetScale : 1)
                .animation(.spring(duration: 0.25, bounce: 0.3), value: isDropTarget)
                // Selected, as in Finder: a soft square behind the picture, brighter
                // while it would take dragged tiles...
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(isLive && isDropTarget ? 0.26 : isSelected ? 0.16 : 0))
                        .padding(-5)
                        .animation(.easeOut(duration: 0.12), value: isDropTarget)
                )
                .padding(.bottom, 4)
            Text(item.displayName)
                .font(Font(Self.nameFont))
                .foregroundStyle(.white.opacity(isAvailable || isSelected ? 1 : 0.5))
                .lineLimit(1)
                // File names keep their extension; link titles keep the site name, and
                // text its first words.
                .truncationMode(item.kind == .link || item.kind == .text ? .tail : .middle)
                // ...and the name in an accent-colored capsule.
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Capsule().fill(Color.accentColor.opacity(isSelected ? 1 : 0)))
                .modifier(FrameReport(isOn: isLive, space: Self.coordinateSpace) { nameFrame = $0 })
                // The rename field takes its place, at once, as in Finder, rather than
                // with the selection's fade.
                .opacity(isLive && isRenaming ? 0 : 1)
                .animation(nil, value: isRenaming)
            Text(detailLine)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
                .modifier(FrameReport(isOn: isLive, space: Self.coordinateSpace) { typeLineFrame = $0 })
        }
    }

    var body: some View {
        face(isLive: true)
        // The picture and text, measured before the tile stretches to its column. Like
        // an icon on the desktop, only what's drawn of them counts as the tile, for
        // presses and hover (`tileShape`); the rest of the column is free space.
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named(Self.coordinateSpace))
        } action: { area in
            pressArea = area
            // The picture is the top of this area, centered across it.
            onPictureInSlotMeasured(CGRect(x: area.midX - Self.imageSide / 2,
                                           y: area.minY,
                                           width: Self.imageSide,
                                           height: Self.imageSide))
        }
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named(ShelfGridView.viewportSpace))
        } action: { area in
            onPressAreaMoved(area)
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            tileWidth = width
        }
        .coordinateSpace(.named(Self.coordinateSpace))
        .overlay {
            ShelfItemDragHandle(source: dragSource,
                                menuEntries: menuEntries,
                                shape: tileShape,
                                removeButtonArea: removeButtonArea,
                                isHovering: isHovering,
                                onHoverChanged: { isHovering = $0 },
                                onClick: onClick,
                                onDoubleClick: onOpen,
                                dragContents: dragContents)
        }
        // Over the drag layer, so it gets its own clicks, and placed once the picture
        // has been measured. Always built, and only shown while hovered. Making and
        // throwing away a Button each time the pointer crosses a tile also makes SwiftUI
        // redo the panel's focus order, which is slow enough to drop frames while tiles
        // scroll past the pointer.
        .overlay(alignment: .topLeading) {
            if let removeBadgeCenter, !isOnDisk {
                deleteButton
                    .position(removeBadgeCenter)
                    .opacity(isHovering ? 1 : 0)
                    .allowsHitTesting(isHovering)
                    .accessibilityHidden(!isHovering)
            }
        }
        // Over the drag layer as well, so clicks in the field place the caret instead
        // of pressing the tile. Only built while renaming: unlike the × button, it's
        // made once per rename, not on every hover.
        .overlay(alignment: .topLeading) {
            if isRenaming, let nameFrame {
                renameField
                    .position(x: nameFrame.midX, y: nameFrame.midY)
                    // At once, like the name it replaces, not with the selection's fade.
                    .transition(.identity)
            }
        }
        .onChange(of: isRenaming) { _, renaming in
            if !renaming { typedName = nil }
        }
        // Removed: a picture of the tile goes to the dust, and then the tile hides, at
        // once. The dust's first frame looks just like the tile, so for a moment both
        // may show, but never neither.
        .background {
            if isDissolving {
                DissolveSnapshot(face: face(isLive: false).padding(Self.snapshotMargin),
                                 width: tileWidth + 2 * Self.snapshotMargin) { picture, scale in
                    onDissolve(picture, scale)
                    isDissolved = true
                }
            }
        }
        .opacity(isDissolved ? 0 : 1)
        .animation(nil, value: isDissolved)
        .onChange(of: isDissolving) { _, dissolving in
            if !dissolving { isDissolved = false }
        }
        // Lifting out is instant, since the picture is already under the pointer.
        // Coming back is a quick fade, so it doesn't pop in.
        .opacity(isLifted ? 0 : 1)
        .animation(isLifted ? nil : .easeOut(duration: 0.1), value: isLifted)
        // Quick fades, so moving across the grid doesn't leave buttons flickering.
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .animation(.easeOut(duration: 0.12), value: isSelected)
        // The tile outlives the closed panel now, and a closing panel stops taking
        // mouse events, so the pointer leaving may never be reported. Start clean.
        .onChange(of: isActive) { _, active in
            if !active { isHovering = false }
        }
        .task(id: item.id) {
            loadedThumbnail = await images.loadThumbnail(for: item, side: Self.imageSide)
        }
        .onDisappear {
            onPressAreaMoved(nil)
        }
    }

    /// A link shows its site's icon in a rounded square, with glass built in like an
    /// iOS 27 app icon (`SiteIconStyle`). A tile made for phone home screens fills
    /// the square. A bare logo or a favicon sits on dark glass with room around it,
    /// or on the light card if it's dark. File icons and thumbnails keep their own
    /// shape and look.
    @ViewBuilder
    private var artwork: some View {
        switch images.siteIconStyle(for: item) {
        case .tile:
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: Self.imageSide, height: Self.imageSide)
                .clipShape(Self.linkIconShape)
                .overlay(GlassPictureFinish(shape: Self.linkIconShape))
        case .logo:
            GlassSurface(Self.linkIconShape, gradient: Self.logoGlassGradient, rimLight: Self.logoGlassRim)
                .overlay(siteIcon)
                .overlay(GlassPictureFinish(shape: Self.linkIconShape,
                                            sheen: Self.logoGlassSheen, rimLight: Self.logoGlassRim))
        case .darkLogo:
            LightGlassCard(shape: Self.linkIconShape)
                .overlay(siteIcon)
        case nil:
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
        }
    }

    /// The site's icon fitted in the middle of its glass or card: small for a
    /// favicon, which is drawn for 16 to 64 pixels, larger for a big logo.
    private var siteIcon: some View {
        let side = ShelfItemImages.isLargeSiteIcon(image) ? Self.logoSide : Self.faviconSide
        return Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: side, height: side)
    }

    /// A link's icon or card.
    private static let linkIconShape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    /// The dark glass behind a bare logo is quieter than the panel's other glass, so
    /// the logo stands out: a nearly flat body, half the sheen, and a softer edge.
    private static let logoGlassGradient = 0.4
    private static let logoGlassSheen = 0.5
    private static let logoGlassRim = 0.7
    /// A bare logo in its 52 pt square, leaving room around it like an app icon's art.
    private static let logoSide: CGFloat = 34
    /// A small favicon, kept small, since it's drawn for 16 to 64 pixels.
    private static let faviconSide: CGFloat = 28

    /// How far inside the picture's top-right corner the remove badge's middle sits,
    /// so the badge hangs over the corner, as on an iPhone app being deleted (which
    /// has it on the left).
    private static let removeBadgeInset: CGFloat = 4

    /// How much lower a folder's remove badge sits, as a part of the picture's height.
    /// The folder icon leaves the top of its square empty above the tab, so at the
    /// square's corner the badge would float above the folder.
    private static let folderBadgeDrop: CGFloat = 0.15

    /// A folder on disk, or a shelf folder, which is drawn from the same icon.
    private var isFolderShaped: Bool {
        item.kind == .folder || item.isShelfFolder
    }

    /// The part of the picture square the picture covers. A link's icon or card fills
    /// it; a file's thumbnail or icon is fitted, so a page is narrower than it's tall.
    private var visiblePicture: CGRect {
        let square = CGRect(x: 0, y: 0, width: Self.imageSide, height: Self.imageSide)
        let size = image.size
        guard item.linkPreview?.iconFileName == nil, size.width > 0, size.height > 0 else {
            return square
        }
        let scale = min(Self.imageSide / size.width, Self.imageSide / size.height)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(x: (Self.imageSide - fitted.width) / 2,
                      y: (Self.imageSide - fitted.height) / 2,
                      width: fitted.width,
                      height: fitted.height)
    }

    /// Where the remove badge's middle goes in the tile: over the top-right corner of
    /// the picture you can see, a little lower on a folder. The picture is the top of
    /// the measured area, centered across it. Nil until the tile has been measured.
    private var removeBadgeCenter: CGPoint? {
        guard let pressArea else { return nil }
        let picture = visiblePicture
        let drop = isFolderShaped ? picture.height * Self.folderBadgeDrop : 0
        return CGPoint(x: pressArea.midX - Self.imageSide / 2 + picture.maxX - Self.removeBadgeInset,
                       y: pressArea.minY + picture.minY + Self.removeBadgeInset + drop)
    }

    /// How far inside the picture's top-left corner the pin's middle sits: nearer the
    /// corner than the remove badge, since the pin is smaller.
    private static let pinBadgeInset: CGFloat = 2

    /// Where the pin's middle goes in the picture square: over the top-left corner of
    /// the picture you can see, mirroring the remove badge, and as much lower on a
    /// folder.
    private var pinBadgeCenter: CGPoint {
        let picture = visiblePicture
        let drop = isFolderShaped ? picture.height * Self.folderBadgeDrop : 0
        return CGPoint(x: picture.minX + Self.pinBadgeInset,
                       y: picture.minY + Self.pinBadgeInset + drop)
    }

    /// The picture as drawn, in the picture square. A link's icon or card fills it. A
    /// file's thumbnail or icon is fitted, and only its visible part counts, without
    /// the see-through room a folder or a document icon leaves around its drawing.
    private var drawnPicture: CGRect {
        let fitted = visiblePicture
        guard item.linkPreview?.iconFileName == nil else { return fitted }
        let visible = images.visibleBounds(of: image)
        return CGRect(x: fitted.minX + visible.minX * fitted.width,
                      y: fitted.minY + visible.minY * fitted.height,
                      width: visible.width * fitted.width,
                      height: visible.height * fitted.height)
    }

    /// What counts as the tile for hover and presses, in the tile: the picture as
    /// drawn, the name and the type line, each as wide as it's drawn. The small gaps
    /// between them count too, so moving down the tile doesn't leave it and come back.
    /// Empty until the tile has been measured.
    private var tileShape: [CGRect] {
        guard let pressArea else { return [] }
        var parts = [drawnPicture.offsetBy(dx: pressArea.midX - Self.imageSide / 2, dy: pressArea.minY)]
        parts += [nameFrame, typeLineFrame].compactMap { $0 }
        // Top to bottom: each part reaches down to the next one.
        for index in parts.indices.dropLast() where parts[index + 1].minY > parts[index].maxY {
            parts[index].size.height = parts[index + 1].minY - parts[index].minY
        }
        return parts
    }

    /// The remove button's area in the tile, its invisible margin included.
    private var removeButtonArea: CGRect? {
        // A tile of a folder on disk has no ×.
        guard !isOnDisk else { return nil }
        return removeBadgeCenter.map {
            CGRect(x: $0.x - Self.removeButtonSide / 2, y: $0.y - Self.removeButtonSide / 2,
                   width: Self.removeButtonSide, height: Self.removeButtonSide)
        }
    }

    /// The remove button: its badge with an invisible margin around it, easier to hit.
    private static let removeButtonSide: CGFloat = 26

    /// Removes the item from the shelf. The original file is never touched. The badge
    /// iPhone puts on an app being deleted, with a × for its minus, and a larger
    /// invisible hit area.
    private var deleteButton: some View {
        Button(action: onDelete) {
            GlassRemoveBadge()
                .frame(width: Self.removeButtonSide, height: Self.removeButtonSide)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Remove \(item.displayName) from the shelf")
    }

    // MARK: - Rename

    /// Room around the text inside the rename field, the same as the selection
    /// capsule's, so the text doesn't move when editing starts.
    private static let renameInset = CGSize(width: 5, height: 2)

    /// The field the name turns into, like Finder's: a dark box with a focus ring,
    /// as wide as what's typed, and at most as wide as the tile, ring included, so
    /// the grid's edge never cuts the ring off. A longer name scrolls inside it.
    /// What the rename field starts with: the tile's label, the file's name on disk,
    /// or the link's address.
    private var renameStartText: String {
        switch renameKind {
        case .label: return item.displayName
        case .file: return item.url.lastPathComponent
        case .address: return item.url.absoluteString
        }
    }

    /// Left out of the first selection: a file's extension, for its label or its name.
    /// An address is selected whole.
    private var renameExtension: String? {
        guard item.kind == .file, renameKind != .address else { return nil }
        return item.url.pathExtension
    }

    private var renameField: some View {
        let text = typedName ?? renameStartText
        let textWidth = ceil((text as NSString).size(withAttributes: [.font: Self.nameFont]).width)
        // A little extra for the caret at the end, and never so narrow it's hard to click.
        let width = min(max(textWidth + 4 + Self.renameInset.width * 2, 32), max(tileWidth - 8, 32))
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        return TileNameEditor(name: renameStartText,
                              fileExtension: renameExtension,
                              font: Self.nameFont,
                              onTextChange: { typedName = $0 },
                              onFinish: onRenameFinished,
                              onCancel: onRenameCancelled)
            .padding(.horizontal, Self.renameInset.width)
            .padding(.vertical, Self.renameInset.height)
            .frame(width: width)
            .background(shape.fill(Color(white: 0.14)))
            // The system's focus ring color, a softened accent, just outside the box.
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3)
                    .padding(-3)
            )
    }
}

/// A copied tile's picture brightens for a moment and swells a touch, then settles,
/// in about a third of a second. A keyframe animation, so it plays even when the copy
/// came from the right-click menu as it closes. With Reduce Motion it only brightens.
private struct CopyPulse: ViewModifier {
    let trigger: Int

    static let brightness = 0.22
    static let swell = 0.06

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let brightness = Self.brightness
        let swell = reduceMotion ? 0 : Self.swell
        return content.keyframeAnimator(initialValue: 0.0, trigger: trigger) { view, pulse in
            view
                .brightness(brightness * pulse)
                .scaleEffect(1 + swell * pulse)
        } keyframes: { _ in
            KeyframeTrack(\.self) {
                MoveKeyframe(0)
                CubicKeyframe(1, duration: 0.1, startVelocity: 0, endVelocity: 0)
                CubicKeyframe(0, duration: 0.25, startVelocity: 0, endVelocity: 0)
            }
        }
    }
}

/// Reports where a part of the tile is drawn, in the tile, when `isOn`. The picture the
/// dust starts from is drawn outside the tile, so it must not report.
private struct FrameReport: ViewModifier {
    let isOn: Bool
    let space: String
    let action: (CGRect) -> Void

    func body(content: Content) -> some View {
        if isOn {
            content.onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .named(space))
            } action: { frame in
                action(frame)
            }
        } else {
            content
        }
    }
}

/// Takes the picture a removed tile turns to dust from, as soon as it's added: `face`
/// laid out `width` wide, at the display's scale.
///
/// `ImageRenderer` draws outside the panel, so it doesn't inherit the panel's
/// settings, such as Reduce Transparency, which the glass reads. This view passes all
/// of them on. It only exists for that moment, so the tiles themselves don't have to
/// watch every setting.
private struct DissolveSnapshot<Face: View>: View {
    let face: Face
    let width: CGFloat
    let onTaken: @MainActor (CGImage?, CGFloat) -> Void

    @Environment(\.self) private var environment

    var body: some View {
        Color.clear
            .onAppear {
                let renderer = ImageRenderer(content: face.environment(\.self, environment))
                renderer.proposedSize = ProposedViewSize(width: width, height: nil)
                renderer.scale = environment.displayScale
                onTaken(renderer.cgImage, renderer.scale)
            }
    }
}

extension ShelfItem {
    /// The short type line under a tile's name.
    var typeLabel: String {
        switch kind {
        case .folder, .shelfFolder:
            return "Folder"
        case .link:
            return "Link"
        case .text:
            return "Text"
        case .file:
            let fileExtension = url.pathExtension.uppercased()
            return fileExtension.isEmpty ? "File" : fileExtension
        }
    }
}
