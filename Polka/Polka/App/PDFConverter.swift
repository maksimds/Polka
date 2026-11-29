import Foundation

/// "Convert to PDF" (FR-18): makes a PDF of each document and puts it on the shelf
/// right after it.
///
/// The PDF is saved next to the file the tile opens, like Finder's "Convert Image",
/// so it stays on disk when the tile is removed. A file that only lives in Polka's
/// folder (a promised file, or a kept copy whose original is gone) gets its PDF kept
/// there too, as one of Polka's copies, and so does one whose folder can't be written
/// to. A name that's taken gets the next number ("report 2.pdf"); nothing is ever
/// overwritten, and the document itself is never changed.
///
/// Each PDF is drawn into a new copy folder first, and only then moved out, so a
/// half-written PDF never shows up in your folders, and the only files Polka deletes
/// are in its own folder.
@MainActor
final class PDFConverter {
    /// What happened to a batch, for the panel's message.
    struct Outcome: Equatable {
        /// The new PDF items, in the order they were made.
        var added: [ShelfItem.ID] = []
        /// The names of the documents that couldn't be converted.
        var failed: [String] = []
        /// PDFs Polka keeps in its own folder because the document's folder couldn't
        /// be written to.
        var keptInPolka: [String] = []
        /// PDFs saved next to documents in a folder opened in the panel, which show up
        /// there rather than as new tiles.
        var placed: [URL] = []
    }

    private let store: ShelfStore
    private let copies: ShelfCopies
    private let defaultPage: @MainActor () -> PDFRenderer.Page

    init(store: ShelfStore,
         copies: ShelfCopies,
         defaultPage: @escaping @MainActor () -> PDFRenderer.Page = { .systemDefault }) {
        self.store = store
        self.copies = copies
        self.defaultPage = defaultPage
    }

    /// Converts the documents one after another. Each tile shows "Converting…" from
    /// the start until its PDF is on the shelf. A document already being converted is
    /// skipped.
    func convert(_ ids: [ShelfItem.ID]) async -> Outcome {
        let ids = ids.filter { !store.convertingItemIDs.contains($0) }
        for id in ids {
            store.setConverting(id, true)
        }
        var outcome = Outcome()
        for id in ids {
            // Removed from the shelf while it waited: nothing to put a PDF next to.
            if let item = store.items.first(where: { $0.id == id }) {
                await convert(item, into: &outcome)
            }
            store.setConverting(id, false)
        }
        return outcome
    }

    /// The same for documents in a folder on disk opened in the panel (temporary
    /// items, not on the shelf): each PDF goes next to its document, where the folder
    /// shows it, and no tile is added. One whose folder can't be written to is kept in
    /// Polka and goes on the shelf, as it would from a tile there.
    func convertOnDisk(_ items: [ShelfItem]) async -> Outcome {
        let items = items.filter { !store.convertingItemIDs.contains($0.id) }
        for item in items {
            store.setConverting(item.id, true)
        }
        var outcome = Outcome()
        for item in items {
            await convert(item, into: &outcome, addsPlacedTile: false)
            store.setConverting(item.id, false)
        }
        return outcome
    }

    private func convert(_ item: ShelfItem, into outcome: inout Outcome, addsPlacedTile: Bool = true) async {
        let document = item.urlToOpen()
        let staging: URL
        let scratch: URL
        do {
            staging = try copies.makeFolder()
            scratch = try copies.makeFolder()
        } catch {
            Log.storage.error("No folder to make a PDF in: \(error.logCode, privacy: .public), \(error.localizedDescription, privacy: .private)")
            outcome.failed.append(item.displayName)
            return
        }
        defer { copies.removeFolder(named: scratch.lastPathComponent) }

        let pdf = staging.appendingPathComponent(PDFConversion.pdfName(for: document.lastPathComponent))
        do {
            try await PDFRenderer.render(document, to: pdf, scratch: scratch, defaultPage: defaultPage())
        } catch {
            Log.storage.error("Couldn't convert \(item.title, privacy: .private) to PDF: \(error.logCode, privacy: .public)")
            copies.removeFolder(named: staging.lastPathComponent)
            outcome.failed.append(item.displayName)
            return
        }

        // A document that lives in Polka's folder has no folder of yours to go next to.
        let livesInPolka = copies.folderName(containing: document.path) != nil
        let documentName = document.lastPathComponent
        let placed = livesInPolka ? nil : await NextToFile.move(pdf, into: document.deletingLastPathComponent()) {
            PDFConversion.pdfName(for: documentName, attempt: $0)
        }
        let draft: ShelfItem.Draft
        if let placed {
            copies.removeFolder(named: staging.lastPathComponent)
            guard addsPlacedTile else {
                Log.storage.info("Converted a document in an open folder to PDF")
                outcome.placed.append(placed)
                return
            }
            draft = ShelfItem.Draft(fileURL: placed)
        } else {
            if !livesInPolka {
                outcome.keptInPolka.append(pdf.lastPathComponent)
            }
            draft = ShelfItem.Draft(fileURL: pdf, storageMode: .copy)
        }
        Log.storage.info("Converted \(item.title, privacy: .private) to PDF")
        outcome.added += store.add([draft], after: item.id).added.map(\.id)
    }
}
