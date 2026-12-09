import AppKit
import Quartz

/// Builds the shelf and the helpers around it, then starts the notch panel.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var notchController: NotchPanelController?
    private var copyKeeper: CopyKeeper?
    private var fileSaver: FileSaver?
    private var pdfConverter: PDFConverter?
    private var imageConverter: ImageConverter?
    private var fileReducer: FileReducer?
    private var folderCompressor: FolderCompressor?
    private var linkPreviewFetcher: LinkPreviewFetcher?
    private var screenshotCatcher: ScreenshotCatcher?
    private var downloadCatcher: DownloadCatcher?
    private var settingsWindow: SettingsWindowController?

    /// One switch shared by the menu bar menu and the Settings window, so they always agree.
    private(set) lazy var loginItem = LoginItem()
    /// Shared by Settings, Quick Look, Get Info, Share and the Open dialog, the windows that take focus.
    private lazy var focus = FocusReturner()
    private lazy var quickLook = QuickLookController(focus: focus)
    private lazy var share = ShareController(focus: focus)
    private lazy var fileChooser = FileChooser(focus: focus)
    private lazy var itemInfo = ItemInfoWindowController(focus: focus)
    /// Polka Help and the About window, from Polka's own menu bar.
    private(set) lazy var help = HelpWindowController(focus: focus)
    /// Puts Polka Help's topics in the Help menu's search results.
    private var helpSearch: HelpSearch?
    /// "Add to Polka" in Finder's right-click menu and the Services menu (FR-34).
    private var addToPolka: AddToPolkaService?
    /// Nearby Sharing's discovery, running while its Settings switch is on.
    private lazy var nearby = NearbyService()
    /// The header's coffee cup: keeps the display awake with `caffeinate -d` (FR-28).
    private let caffeinator = Caffeinator()
    /// Looks for a newer Polka on GitHub every 3 hours (FR-30).
    private let updates = UpdateChecker()
    /// Clean's Tidy Up (FR-29), kept here so its last scan outlives the panel closing.
    private let tidyUp = TidyUp()
    /// Clean's Explorer, kept here so what it has measured outlives the panel closing.
    private let explorer = Explorer()
    /// Clean's Uninstaller, kept here so its last scan outlives the panel closing.
    private let uninstaller = Uninstaller()

    /// Settings opens on the built-in screen, below the shelf, which opens with it and
    /// stays open until Settings closes, so changes to its look show as they're made.
    func showSettings() {
        let controller = settingsWindow ?? SettingsWindowController(loginItem: loginItem,
                                                                    screenshots: screenshotCatcher,
                                                                    downloads: downloadCatcher,
                                                                    nearby: nearby,
                                                                    focus: focus)
        controller.onClose = { [weak self] in self?.notchController?.settingsClosed() }
        settingsWindow = controller
        let screen = NotchGeometry.settingsScreen()
        let shelf = notchController?.openForSettings(on: screen)
        controller.show(on: screen, avoiding: shelf)
    }

    /// caffeinate would end by itself once Polka is gone (`-w`); this ends it at once.
    func applicationWillTerminate(_ notification: Notification) {
        caffeinator.stop()
        copyKeeper?.letGoOfUndo()
        // Downloads saved after this are found at the next launch.
        downloadCatcher?.saveProgress()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Unit tests run inside the app; the panel and its mouse monitors stay off for them.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }

        Log.app.info("Polka launched")
        let search = HelpSearch { [weak self] topic, query in self?.help.show(topic: topic, search: query) }
        NSApp.registerUserInterfaceItemSearchHandler(search)
        helpSearch = search
        let locations = makeLocations()
        let store = makeStore(locations: locations)
        store.refreshReferences()

        if let locations {
            // Files Polka makes or receives are made in copy folders, then moved on to
            // the "Save new files to" folder once they're whole.
            let saver = FileSaver(copies: ShelfCopies(folder: locations.copiesFolder))
            fileSaver = saver
            let keeper = CopyKeeper(store: store, copies: ShelfCopies(folder: locations.copiesFolder))
            keeper.saver = saver
            keeper.start()
            copyKeeper = keeper
            // Kept copies from before Keep a Copy was removed: back to their originals,
            // or on to the save folder.
            Task { await keeper.retireKeptCopies() }
            // PDFs are drawn in a copy folder before they move next to their documents.
            pdfConverter = PDFConverter(store: store, copies: ShelfCopies(folder: locations.copiesFolder), saver: saver)
            // So are the new pictures Remove Background and Convert Image make.
            imageConverter = ImageConverter(store: store, copies: ShelfCopies(folder: locations.copiesFolder), saver: saver)
            // And Reduce File Size's smaller copies.
            fileReducer = FileReducer(store: store, copies: ShelfCopies(folder: locations.copiesFolder), saver: saver)
            // A shelf folder's zip is laid out and made in copy folders too.
            folderCompressor = FolderCompressor(store: store, copies: ShelfCopies(folder: locations.copiesFolder), saver: saver)
        }

        if let locations {
            let fetcher = LinkPreviewFetcher(store: store, previewsFolder: locations.previewsFolder)
            fetcher.start()
            linkPreviewFetcher = fetcher
        }

        if let locations {
            nearby.copies = ShelfCopies(folder: locations.copiesFolder)
            nearby.previewsFolder = locations.previewsFolder
            nearby.rememberedFile = locations.rememberedMacsFile
        }

        let images = ShelfItemImages(previewsFolder: locations?.previewsFolder)
        let controller = NotchPanelController(store: store,
                                              images: images,
                                              copies: copyKeeper,
                                              converter: pdfConverter,
                                              imageConverter: imageConverter,
                                              fileReducer: fileReducer,
                                              compressor: folderCompressor,
                                              quickLook: quickLook,
                                              itemInfo: itemInfo,
                                              share: share,
                                              fileChooser: fileChooser,
                                              nearby: nearby,
                                              caffeinator: caffeinator,
                                              updates: updates,
                                              tidyUp: tidyUp,
                                              explorer: explorer,
                                              uninstaller: uninstaller,
                                              openSettings: { [weak self] in self?.showSettings() })
        controller.start()
        notchController = controller
        fileSaver?.onNotice = { [weak controller] message in controller?.showNotice(message) }

        // After the panel, so screenshots that arrived while Polka was closed show
        // when it next opens.
        if let locations, let system = UserDefaults(suiteName: ScreenshotCatcher.systemDomain) {
            let catcher = ScreenshotCatcher(store: store,
                                            copies: ShelfCopies(folder: locations.copiesFolder),
                                            inbox: locations.screenshotsFolder,
                                            system: system)
            catcher.onAdded = { [weak controller] ids in controller?.reveal(ids) }
            catcher.saver = fileSaver
            catcher.start()
            screenshotCatcher = catcher
        }

        // Downloads too (FR-33): the next hover opens scrolled to them.
        if let downloads = DownloadCatcher.standardFolder() {
            let catcher = DownloadCatcher(store: store,
                                          folder: downloads,
                                          seenFile: locations?.downloadsSeenFile)
            catcher.onAdded = { [weak controller] ids in controller?.reveal(ids) }
            catcher.start()
            downloadCatcher = catcher
        }

        nearby.start()
        updates.start()

        // "Add to Polka" (FR-34). macOS holds a Services call that launched Polka until
        // the provider is set, here at the end of launching. Asking macOS to read the
        // Services list again makes a newly installed copy's item show at once.
        let service = AddToPolkaService { [weak controller] contents, image in
            controller?.addFromService(contents, image: image)
        }
        NSApp.servicesProvider = service
        addToPolka = service
        NSUpdateDynamicServices()
    }

    // MARK: - Quick Look control

    // Quick Look asks down the responder chain for an object to supply its files,
    // starting at the key window. Polka's panels never become key, so the question
    // reaches the end of the chain: the app delegate. SwiftUI's own app delegate
    // passes it on to this one, and this one to the Quick Look controller.

    nonisolated override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        MainActor.assumeIsolated { quickLook.isOpen }
    }

    nonisolated override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { quickLook.beginControl(panel) }
    }

    nonisolated override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { quickLook.endControl(panel) }
    }

    /// Polka's Application Support folder. Without it Polka still runs, but the shelf
    /// only lasts until it quits, links get no saved previews, and nothing can be
    /// kept as a copy.
    private func makeLocations() -> ShelfLocations? {
        do {
            let locations = try ShelfLocations.standard()
            Log.storage.info("Shelf file: \(locations.shelfFile.path, privacy: .private)")
            return locations
        } catch {
            Log.storage.error("""
                No Application Support folder, so the shelf won't be saved: \
                \(error.logCode, privacy: .public), \(error.localizedDescription, privacy: .private)
                """)
            return nil
        }
    }

    private func makeStore(locations: ShelfLocations?) -> ShelfStore {
        let sort = ShelfSettings().shelfSort
        guard let locations else { return ShelfStore(sort: sort) }
        return ShelfStore(persistence: JSONFileShelfPersistence(fileURL: locations.shelfFile), sort: sort)
    }
}
