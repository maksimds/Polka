import Foundation

/// Where Polka keeps its own files, normally
/// `~/Library/Application Support/com.maksimds.Polka/`.
struct ShelfLocations {
    let folder: URL

    var shelfFile: URL {
        folder.appendingPathComponent("shelf.json")
    }

    /// Saved link preview images, one per link, named after the item's id.
    var previewsFolder: URL {
        folder.appendingPathComponent("Previews", isDirectory: true)
    }

    /// Polka's own files: what it makes or receives, while it's made, and what couldn't
    /// go to the "Save new files to" folder (see `ShelfCopies`).
    var copiesFolder: URL {
        folder.appendingPathComponent("Copies", isDirectory: true)
    }

    /// The Macs remembered for Nearby Sharing: their public keys, names and when.
    var rememberedMacsFile: URL {
        folder.appendingPathComponent("remembered-macs.json")
    }

    /// Where macOS saves screenshots while "Save Screenshots to Polka" is on. Each one
    /// is moved on into a copy folder as soon as it arrives. The name is what the
    /// Screenshot toolbar's Options menu shows as the save location.
    var screenshotsFolder: URL {
        folder.appendingPathComponent("Polka Screenshots", isDirectory: true)
    }

    /// The names in the Downloads folder that "Add Downloads to Polka" has already
    /// seen, so it can tell what arrived while Polka wasn't running (FR-33).
    var downloadsSeenFile: URL {
        folder.appendingPathComponent("downloads-seen.json")
    }

    static func standard(fileManager: FileManager = .default) throws -> ShelfLocations {
        let support = try fileManager.url(for: .applicationSupportDirectory,
                                          in: .userDomainMask,
                                          appropriateFor: nil,
                                          create: true)
        let folderName = Bundle.main.bundleIdentifier ?? "com.maksimds.Polka"
        return ShelfLocations(folder: support.appendingPathComponent(folderName, isDirectory: true))
    }
}
