import Foundation

/// One page of Polka Help: a topic in the help window's sidebar, and a result in the
/// Help menu's search field.
///
/// Plain values with no AppKit in them, since the Help menu may search on a
/// background thread (`HelpSearch`).
struct HelpTopic: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    /// An SF Symbol for the sidebar.
    let symbol: String
    /// One line under the title.
    let summary: String
    let blocks: [HelpBlock]

    /// Everything the topic says, lowercased and without Markdown's `**`, for search.
    var searchText: String {
        let words = [title, summary] + blocks.flatMap(\.texts)
        return words.joined(separator: " ")
            .replacingOccurrences(of: "**", with: "")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Whether every word of `query` appears in the topic. An empty query matches all.
    func matches(_ query: String) -> Bool {
        let words = Self.words(of: query)
        guard !words.isEmpty else { return true }
        let text = searchText
        return words.allSatisfy { text.contains($0) }
    }

    /// Whether every word of `query` appears in the title, which ranks a topic first.
    func titleMatches(_ query: String) -> Bool {
        let words = Self.words(of: query)
        let title = title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return !words.isEmpty && words.allSatisfy { title.contains($0) }
    }

    private static func words(of query: String) -> [String] {
        query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: { $0.isWhitespace || $0.isPunctuation })
            .map(String.init)
    }
}

/// A piece of a help page. Text may use Markdown's `**bold**` for what you click.
enum HelpBlock: Hashable, Sendable {
    case heading(String)
    case paragraph(String)
    case bullets([String])
    case shortcuts([HelpShortcut])

    var texts: [String] {
        switch self {
        case .heading(let text), .paragraph(let text): [text]
        case .bullets(let items): items
        case .shortcuts(let shortcuts): shortcuts.flatMap { [$0.keys, $0.action] }
        }
    }
}

/// A row on the Keyboard Shortcuts page.
struct HelpShortcut: Hashable, Sendable {
    let keys: String
    let action: String
}

extension HelpTopic {
    static let shortcutsID = "shortcuts"

    /// Topics matching `query`, those with it in their title first, each group in
    /// the sidebar's order.
    static func search(_ query: String) -> [HelpTopic] {
        let found = all.filter { $0.matches(query) }
        return found.filter { $0.titleMatches(query) } + found.filter { !$0.titleMatches(query) }
    }

    static func topic(_ id: String) -> HelpTopic? {
        all.first { $0.id == id }
    }

    /// Polka Help, in the sidebar's order. Written from the README, in its words.
    static let all: [HelpTopic] = [
        HelpTopic(
            id: "start",
            title: "Getting Started",
            symbol: "hand.wave",
            summary: "Polka turns the notch at the top of your screen into a little shelf for files, links, pictures and text.",
            blocks: [
                .heading("Open the shelf"),
                .paragraph("Move your pointer to the notch. The shelf opens after a moment. Move away and it closes."),
                .paragraph("On a screen without a notch, Polka shows a small dark bar at the top middle instead. To move it, hold **Command** and drag it: along the top, against the left or right side, where it stands upright and the shelf slides out sideways, or anywhere else. Each screen remembers its spot, and **Reset** next to **Bar position** in Settings puts every bar back."),
                .paragraph("The shelf follows your pointer to whichever screen you're using. To keep it on one screen only, turn off **Show on all displays** in Settings: Polka then stays at the notch on your MacBook's screen, or on the main display when the lid is closed."),
                .heading("Settings"),
                .paragraph("Click the tray icon in the menu bar and choose **Settings**, or click the gear at the top right of the shelf. The **General** tab is where you change how the shelf looks, how quickly it opens, where new files are saved and where screenshots go. The **Nearby Sharing** tab is for sending to other Macs."),
                .heading("Keep your display awake"),
                .paragraph("Click the coffee cup just left of the notch on the open shelf. It turns brown with a puff of steam, and your Mac's display stays awake until you click it again, the same as running `caffeinate -d` in Terminal. Quitting Polka lets the display sleep again, and the cup is off each time Polka starts. It's on the shelf itself, not inside a folder."),
                .heading("Clean up your Mac"),
                .paragraph("Click the broom just left of the coffee cup on the open shelf to find and clear what's filling up your Mac. See **Clean**."),
                .heading("Start Polka automatically"),
                .paragraph("Click the tray icon in the menu bar and choose **Open at Login**, or turn it on in Settings. Polka then starts every time you log in to your Mac."),
                .heading("Updates"),
                .paragraph("Polka checks for a new version every few hours. When there is one, **New update available** shows under the notch. Open the shelf and click the blue **Update** button at the top, where the broom and coffee cup usually are, to open the download page, then download and install it the same way as the first time. Click the **×** next to it to skip that version; Polka tells you again when the next one comes out."),
                .heading("Quit"),
                .paragraph("Click the tray icon in the menu bar and choose **Quit Polka**."),
            ]),
        HelpTopic(
            id: "add",
            title: "Adding Items",
            symbol: "plus.circle",
            summary: "Drag things to the notch, add them from the + button, or right-click them in Finder.",
            blocks: [
                .heading("Drag it in"),
                .paragraph("Drag a file, folder, link, picture or some text up to the notch and let go. A pair of eyes shows you the shelf is ready to catch it."),
                .heading("Use the + button"),
                .paragraph("Click **+** at the top of the shelf:"),
                .bullets([
                    "**Link** to type a web address.",
                    "**File** to pick files from your Mac.",
                    "**Folder** to make a folder on the shelf.",
                    "**Paste** to add whatever you last copied.",
                ]),
                .heading("Paste"),
                .paragraph("Point at the open shelf and press **Command-V (⌘V)** to paste. Right-clicking an empty spot on the shelf also gives you **New Folder** and **Paste**."),
                .heading("From Finder and other apps"),
                .paragraph("Select files or folders in Finder, right-click them and choose **Add to Polka**. With many services turned on, it may be under **Services** instead."),
                .paragraph("In other apps, select some text, a link or a picture and choose the app's name in the menu bar, then **Services** › **Add to Polka**. The shelf opens for a moment to show what was added."),
                .paragraph("To give it a keyboard shortcut, go to System Settings › Keyboard › Keyboard Shortcuts › Services."),
                .paragraph("If something is already on the shelf, Polka tells you instead of adding it twice."),
            ]),
        HelpTopic(
            id: "out",
            title: "Taking Items Out",
            symbol: "arrow.up.right.square",
            summary: "Drag items into any app, or copy and paste them.",
            blocks: [
                .paragraph("Drag an item from the shelf into any app, folder or email. It stays on the shelf, so you can use it again. Your original file is never moved."),
                .paragraph("To copy instead, right-click an item and choose **Copy**, or select items and press **Command-C (⌘C)** while your pointer is over the shelf. Then paste wherever you like: Finder gets a copy of the file, and an email gets it attached."),
            ]),
        HelpTopic(
            id: "open",
            title: "Opening and Sharing",
            symbol: "eye",
            summary: "Open, preview, get info on and share what's on the shelf.",
            blocks: [
                .heading("Open and preview"),
                .paragraph("Double-click an item to open it. To peek without opening it, right-click and choose **Quick Look**. **Get Info** shows its kind, size, location and dates in an Info window, right over the app you're in."),
                .heading("Share"),
                .paragraph("Right-click an item and choose **Share** to send it with AirDrop, Mail, Messages, Notes and more, just like sharing from Finder. Links are shared as their web address, and text as text."),
            ]),
        HelpTopic(
            id: "images",
            title: "Image Editing",
            symbol: "photo",
            summary: "Copy the text in a picture, remove its background, enhance it, change its format or make it smaller.",
            blocks: [
                .paragraph("Right-click a picture on the shelf, or in a folder you opened in the panel, for five more choices. With several pictures selected, each choice works on all of them. The original is never changed."),
                .heading("Copy Text from Image"),
                .paragraph("Reads the text in the picture, in any language, and puts it on the clipboard, ready to paste. With several pictures, their text is copied one after another."),
                .heading("Remove Background"),
                .paragraph("Keeps what's in front, like a person or a product, and saves it as \u{201C}photo no bg.png\u{201D} with a see-through background."),
                .heading("Enhance Image Quality"),
                .paragraph("Makes a larger, sharper copy of a small or blurry picture: choose **2x** or **4x** for twice or four times the width and height. It's saved as \u{201C}photo 2x.jpg\u{201D} or \u{201C}photo 4x.jpg\u{201D}, and while Polka works, which can take up to half a minute for a large photo, the picture says **Enhancing…**. Everything happens on your Mac; nothing is uploaded. A result can be up to 100 megapixels, so a large photo may only go 2x."),
                .heading("Convert Image"),
                .paragraph("Saves a copy as JPEG, PNG or HEIC, keeping the picture's details, like when and where it was taken."),
                .heading("Reduce File Size"),
                .paragraph("Saves a smaller copy, \u{201C}photo reduced.jpg\u{201D}, for sending or uploading. See **Saved Files and Screenshots**."),
                .heading("Where new pictures go"),
                .paragraph("New pictures are saved next to the original and added to the shelf right after it. If that folder can't be written to, they go to your save folder (see **Saved Files and Screenshots**)."),
            ]),
        HelpTopic(
            id: "select",
            title: "Selecting Items",
            symbol: "checkmark.circle",
            summary: "Work with several items at once.",
            blocks: [
                .paragraph("Click an item to select it. Hold **Command (⌘)** and click to add more, hold **Shift (⇧)** and click to select everything in between, or drag a box around them."),
                .paragraph("Then you can drag, copy, preview, share, send or remove them all at once. Click an empty spot to clear the selection."),
            ]),
        HelpTopic(
            id: "arrange",
            title: "Arranging, Sorting and Pins",
            symbol: "arrow.up.arrow.down",
            summary: "Put items in your own order, sort them, and pin the ones you use most.",
            blocks: [
                .heading("Arrange and sort"),
                .paragraph("Drag items around to put them in your own order, like apps on an iPhone. Or click the arrows button at the top of the shelf to sort by name, kind, file type or date added. Choose **None** to go back to arranging them yourself."),
                .heading("Pin"),
                .paragraph("Right-click an item and choose **Pin** to keep it in the top row, marked with a small red pin. Pinned items stay at the top however the shelf is sorted. You can pin up to five on the shelf, and five in each folder. To let one go, right-click it and choose **Unpin**."),
            ]),
        HelpTopic(
            id: "folders",
            title: "Folders",
            symbol: "folder",
            summary: "Keep the shelf tidy with folders, and look inside folders from your Mac.",
            blocks: [
                .heading("Folders on the shelf"),
                .paragraph("Click **+** and choose **Folder**, or right-click an empty spot on the shelf and choose **New Folder**. Type a name and press **Return**."),
                .paragraph("To put items in a folder, drag them onto it, or right-click and choose **Move To**. Double-click a folder to open it. Click **Polka** at the top left to go back to the shelf, or drag items onto **Polka** to move them back out. Anything you add while a folder is open goes into it."),
                .paragraph("When you drag something from another app up to the notch, your folders show up under the drop area, so you can drop it straight into one."),
                .paragraph("Each folder has its own sort order and its own pinned items. These folders only live on Polka's shelf: nothing is created or moved in Finder, and your files stay where they are. A folder can't be dragged out of Polka, but you can right-click it and choose **Compress** to get everything in it as one .zip file."),
                .paragraph("Removing a folder puts the items inside it back on the shelf."),
                .heading("Folders from your Mac"),
                .paragraph("Double-click a folder you added from Finder to look inside it right on the shelf. Double-click a folder inside it to go deeper, click **…** at the top to go up a level, or click **Polka** to go back. Right-click and choose **Open in Finder** to see it in Finder instead."),
                .paragraph("Items dropped or pasted while it's open are copied into that folder on your Mac. Right-click an item inside and choose **Add to Shelf** to put it on the shelf itself. Polka never deletes anything in these folders."),
            ]),
        HelpTopic(
            id: "rename",
            title: "Renaming and Removing",
            symbol: "pencil",
            summary: "Rename items, remove them, and see how Polka keeps track of your files.",
            blocks: [
                .heading("Rename"),
                .paragraph("Right-click an item and choose **Rename**:"),
                .bullets([
                    "**Rename Label** changes the name on the shelf only. Your file keeps its real name.",
                    "**Rename File** renames the file itself, on your Mac (**Rename Folder** for a folder). The ending, like .pdf, can't be changed.",
                    "**Edit Address** changes a link's web address.",
                ]),
                .paragraph("Type the new name and press **Return**, or press **Esc** to keep the old one. Text and Polka's own folders just have **Rename**."),
                .heading("Remove"),
                .paragraph("Point at an item and click the **×** on its corner, or right-click and choose **Remove**. This only takes it off the shelf. Your file stays where it is."),
                .paragraph("Changed your mind? Click **Undo** at the bottom of the shelf within 5 seconds, and it comes back where it was."),
                .heading("Where your files are"),
                .paragraph("Polka remembers where your files are and follows them if you move or rename them. If you delete a file, its item shows **Unavailable**."),
            ]),
        HelpTopic(
            id: "files",
            title: "Saved Files and Screenshots",
            symbol: "tray.and.arrow.down",
            summary: "Where Polka puts the files it makes for you.",
            blocks: [
                .heading("Save new files to"),
                .paragraph("Pictures you paste, files dropped from apps like Photos or Mail, zips, screenshots and files from Macs nearby are saved in **Documents**. To pick another folder, open Settings and choose it under **Files**, in **Save new files to**. Removing their items from the shelf leaves the files where they are."),
                .heading("Convert to PDF"),
                .paragraph("Right-click a document (Word, RTF or plain text) and choose **Convert to PDF**. The PDF is saved next to the original and added to the shelf. Your document isn't changed."),
                .heading("Reduce File Size"),
                .paragraph("Right-click a picture, PDF, video or audio file and choose **Reduce File Size** for a smaller copy, like \u{201C}photo reduced.jpg\u{201D}. Pictures are saved at a little lower quality and at most 3000 pixels across, PDFs get lighter pictures inside while their text stays sharp, videos are made HEVC at up to 1080p, and audio like WAV becomes AAC. The copy is saved next to the original and added to the shelf, and Polka says how much space it saved. If the copy wouldn't be at least 5% smaller, Polka doesn't keep it and says the file is already as small as it can make it. Your file isn't changed."),
                .heading("Compress"),
                .paragraph("Right-click a folder and choose **Compress** to make a .zip of it. A folder from your Mac gets its zip next to it, and a folder on the shelf gets it in your save folder. The zip is added to the shelf next to the folder."),
                .heading("Screenshots"),
                .paragraph("In Settings, turn on **Save Screenshots to Polka**. New screenshots and screen recordings then go straight onto the shelf, a few seconds after you take them, and their files are saved in your save folder instead of the Desktop."),
                .heading("Downloads"),
                .paragraph("In Settings, turn on **Add Downloads to Polka**. Each new file in your Downloads folder, from any browser, AirDrop or Mail, then goes onto the shelf as soon as it has finished downloading. Downloads your browser saves somewhere else, like the Desktop, go onto the shelf too. The files stay where they were saved, and removing their items leaves them there."),
                .paragraph("Files you had before turning it on aren't added, but downloads that arrive while Polka is closed are added when it opens."),
                .paragraph("Your Mac may ask once if Polka can save to a folder like Documents or Desktop, or read your Downloads folder. Click **Allow**."),
            ]),
        HelpTopic(
            id: "nearby",
            title: "Nearby Sharing",
            symbol: "dot.radiowaves.left.and.right",
            summary: "Send items straight to another Mac's shelf, without AirDrop.",
            blocks: [
                .heading("Turn it on"),
                .paragraph("Open Settings, click the **Nearby Sharing** tab and turn on **Share with Macs Nearby**. Your Mac asks once if Polka can find devices on your local network. Click **Allow**. Under **Name** you can change the name other Macs see."),
                .paragraph("Both Macs need Polka and Wi-Fi turned on. They don't need to be on the same network."),
                .heading("Send"),
                .paragraph("Right-click an item, choose **Send To** and pick a Mac. Or start dragging an item on the shelf, or a file, link or text from another app, up to the notch: a small box with the Macs nearby appears beside the shelf, and you drop it on the one you want. You can send files, links and text, up to 50 items and 1 GB at a time. Folders can't be sent."),
                .heading("Receive"),
                .paragraph("When someone sends you something, the shelf opens and shows what it is. Click **Accept** to put it on your shelf, or **Decline** to say no. **Decline and Block** also turns that Mac away, and for the next 10 minutes stops offers from any Mac you haven't remembered."),
                .heading("Remember a Mac you trust"),
                .paragraph("On both Macs, open the **Nearby Sharing** tab and click **Remember a Nearby Mac…**, then pick the other Mac on one of them. Both show a 6-digit code. If the codes are the same, click **Codes Match** on both. From then on, items between you arrive without asking."),
                .paragraph("To stay hidden from everyone else, set **Receive From** to **Remembered Macs Only**. You can **Forget** a Mac at any time."),
            ]),
        HelpTopic(
            id: "clean",
            title: "Clean",
            symbol: "sparkles",
            summary: "Find what's filling up your Mac, and clear what you don't need.",
            blocks: [
                .heading("Open Clean"),
                .paragraph("Click the broom just left of the coffee cup on the open shelf. It sweeps, and the shelf turns into **Clean**. To go back, click **Polka** at the top left or the arrow at the top right. Pick **Tidy Up**, **Explorer** or **Uninstaller** in the bar under the notch."),
                .heading("Tidy Up"),
                .paragraph("**Tidy Up** finds things in your Library you don't need:"),
                .bullets([
                    "**User Caches**: files apps make again when they need them.",
                    "**Logs** and **Crash Reports**: records of what apps did, and reports from apps that quit unexpectedly.",
                    "**Xcode Junk**: build files and device support Xcode makes again. Quit Xcode first.",
                    "**Mail Downloads**: copies of attachments you opened in Mail.",
                    "**iOS Backups**: backups of an iPhone or iPad. They stay unchecked unless you check them, since they can't be made again.",
                ]),
                .paragraph("Check what you want to clear and click **Move to Trash**. Polka leaves alone what macOS and your open apps are using. Click **Scan Again** to look again."),
                .heading("Empty Trash"),
                .paragraph("**Empty Trash** deletes what's in the Trash for good, on every disk, as Finder does. The first time, your Mac asks if Polka can control Finder, which empties the Trash for it. Click **Allow**."),
                .heading("Explorer"),
                .paragraph("**Explorer** shows what takes up room in your home folder, biggest first. Sizes fill in as Polka measures them. Click a folder to look inside, and click a name in the path above the list to go back. Double-click a file to preview it, or right-click anything for **Quick Look**, **Show in Finder**, **Add to Shelf** or **Move to Trash**."),
                .paragraph("To find something without clicking through folders, click the magnifier and type part of its name. Polka looks through your whole home folder, hidden folders included, and lists what it finds biggest first, with the folder each one is in. Click a folder it found to open it there. The **×** clears what you typed; click elsewhere with nothing typed, or press **Esc**, to close the search."),
                .paragraph("Some things can't be moved to the Trash: see **Protected places** below. A file in iCloud Drive, Dropbox or another synced folder can, but Polka tells you first that it's removed from your other devices too. A small lock beside a size means part of it needs Full Disk Access to be measured, so it takes at least that much."),
                .heading("Uninstaller"),
                .paragraph("**Uninstaller** lists your apps, biggest first, counting the files each one keeps in your Library. Apps you keep outside Applications, like on the Desktop, are listed too, and an app's helpers, like Adobe's, are grouped under it. Click the magnifier to find an app by name. Click an app to see everything it would leave behind:"),
                .bullets([
                    "The app itself and any helper apps.",
                    "Its files in your Library, such as Application Support, Caches, Preferences, its container and saved state.",
                    "Its files in your Mac's Library, such as a background helper that starts with the Mac.",
                ]),
                .paragraph("Files named after the app but not by its ID start unchecked, since another app could use the same name, and so do files another copy of the app also uses. Uncheck the app to delete only its files. Quit the app first; **Quit** does it for you."),
                .paragraph("Click **Uninstall**. Polka asks first, then deletes what's checked **for good**, not to the Trash, as CleanMyMac does. An app installed for all users, like most App Store apps, and files in your Mac's Library need an administrator: your Mac asks for your password, and Polka never sees it. Cancel it and nothing is deleted."),
                .heading("Protected places"),
                .paragraph("Clean never moves or deletes what your Mac and you can't do without, whatever you pick. Right-click one in **Explorer** to see why it's kept."),
                .bullets([
                    "Your home folder and its main folders, like Documents, Downloads and Library, and the folders inside Library that every app uses, like Caches and Preferences. What's inside them can still go.",
                    "Your passwords, accounts, mail, messages, contacts, calendars, reminders, Safari's bookmarks and history, shortcuts, text replacements and documents you haven't saved yet.",
                    "Photo and music libraries, wherever they are.",
                    "Data macOS and Apple's apps keep, like your notes.",
                    "iCloud Drive and your cloud storage folders themselves, your SSH and encryption keys, and the Trash.",
                ]),
                .heading("Nothing is deleted without asking"),
                .paragraph("Polka always asks before it moves anything to the Trash, empties it, or uninstalls an app. Anything moved to the Trash can be put back until you empty it; an uninstalled app is gone for good. Only the Uninstaller ever asks for your administrator password."),
                .heading("Full Disk Access"),
                .paragraph("Some places, like Mail's attachments, iPhone backups and other apps' data, need **Full Disk Access**. Click **Allow…** and turn on Polka in System Settings."),
            ]),
        HelpTopic(
            id: "look",
            title: "Appearance and Hover",
            symbol: "paintpalette",
            summary: "Change how the shelf looks and how it opens.",
            blocks: [
                .heading("Transparency"),
                .paragraph("In Settings, under **Appearance**, **Transparency** lets your desktop show through the open shelf, softly blurred, like the sidebar in Finder. Slide it all the way to the left for the solid shelf."),
                .heading("Color"),
                .paragraph("**Color** tints the shelf. Pick a shade on the rainbow bar, then drag in the square above it, or type a color code such as **#2881DB** in the **Hex** box and press **Return**. Polka turns your color into a deep, glassy gradient, so the names on the shelf always stay easy to read. The block on the left shows how the shelf will look. Drag to the very bottom of the square for the classic black."),
                .paragraph("If **Reduce transparency** is on in your Mac's Accessibility settings, the shelf stays solid."),
                .heading("Hover"),
                .paragraph("Under **Hover**, **Open after** sets how long your pointer rests on the notch before the shelf opens, and **Hover area** sets how close to the notch it needs to be."),
            ]),
        HelpTopic(
            id: shortcutsID,
            title: "Keyboard Shortcuts",
            symbol: "keyboard",
            summary: "Keys that work with the shelf and Polka's windows.",
            blocks: [
                .heading("On the open shelf"),
                .paragraph("These work while your pointer is over the open shelf, whichever app you're in."),
                .shortcuts([
                    HelpShortcut(keys: "⌘V", action: "Paste what you copied onto the shelf"),
                    HelpShortcut(keys: "⌘C", action: "Copy the selected items"),
                    HelpShortcut(keys: "⌘-click", action: "Add an item to the selection, or take it out"),
                    HelpShortcut(keys: "⇧-click", action: "Select everything between two items"),
                    HelpShortcut(keys: "⇧-drag", action: "Add the items in a box to the selection"),
                    HelpShortcut(keys: "⌘-drag", action: "Flip the selection of the items in a box"),
                    HelpShortcut(keys: "Esc", action: "Put an item you're moving back where it was"),
                ]),
                .heading("Renaming and adding links"),
                .shortcuts([
                    HelpShortcut(keys: "Return", action: "Keep the new name, or add the link"),
                    HelpShortcut(keys: "Tab", action: "Keep the new name"),
                    HelpShortcut(keys: "Esc", action: "Keep the old name, or close the link field"),
                ]),
                .heading("Quick Look"),
                .shortcuts([
                    HelpShortcut(keys: "Space", action: "Close Quick Look"),
                    HelpShortcut(keys: "← →", action: "Go to the previous or next item"),
                ]),
                .heading("Polka's windows"),
                .paragraph("These work while Polka is the active app: click its Dock icon or press ⌘Tab to it."),
                .shortcuts([
                    HelpShortcut(keys: "⌘,", action: "Open Settings"),
                    HelpShortcut(keys: "⌘1  ⌘2", action: "Switch between the General and Nearby Sharing tabs"),
                    HelpShortcut(keys: "⌘?", action: "Open Polka Help"),
                    HelpShortcut(keys: "⌘W", action: "Close the window"),
                    HelpShortcut(keys: "⌘Q", action: "Quit Polka"),
                ]),
            ]),
        HelpTopic(
            id: "trouble",
            title: "If Something's Not Right",
            symbol: "questionmark.circle",
            summary: "Answers to things that can come up.",
            blocks: [
                .heading("My Mac says it can't check the app"),
                .paragraph("Click **Done**. Then open **System Settings**, go to **Privacy & Security**, scroll down and click **Open Anyway**. You only need to do this once."),
                .heading("An item says Unavailable"),
                .paragraph("Polka can't find its file anymore, usually because it was deleted or is on a disk that's not connected. Connect the disk, or remove the item."),
                .heading("I can't see any Macs nearby"),
                .paragraph("Make sure Wi-Fi is on and Nearby Sharing is turned on on both Macs. If you turned down Local Network access, open **System Settings**, go to **Privacy & Security** › **Local Network** and turn on Polka."),
                .heading("My Mac asks for my password after an update"),
                .paragraph("While Nearby Sharing is on, macOS asks once after each update of Polka before it can use its sharing key. Type your login password and click **Always Allow**."),
                .heading("Empty Trash doesn't work"),
                .paragraph("If you didn't allow Polka to control Finder, open **System Settings**, go to **Privacy & Security** › **Automation**, find Polka and turn on **Finder**."),
                .heading("Clean says it needs Full Disk Access"),
                .paragraph("Open **System Settings**, go to **Privacy & Security** › **Full Disk Access** and turn on Polka. If Clean still can't look there, quit Polka and open it again."),
                .heading("Uninstall says macOS kept Polka from deleting an app"),
                .paragraph("macOS lets only apps you allow change other apps. Click **Allow…**, or open **System Settings**, go to **Privacy & Security** › **App Management** and turn on Polka. Then uninstall it again."),
                .heading("An app isn't in the Uninstaller"),
                .paragraph("Polka lists apps in Applications, and anywhere else in your home folder that Spotlight knows about. Apple's own apps aren't listed, since macOS keeps them. Click **Scan Again** after installing or moving an app."),
                .heading("Something else"),
                .paragraph("Choose **Help** › **Report an Issue** in the menu bar to tell us about it on GitHub."),
            ]),
    ]
}
