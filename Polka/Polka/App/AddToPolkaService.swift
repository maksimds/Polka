import AppKit

/// "Add to Polka" (FR-34): the item macOS puts in Finder's right-click menu and in every
/// app's Services menu, declared under `NSServices` in `Polka-Info.plist`. Whatever was
/// selected (files and folders, text, a link, a picture) comes on a pasteboard of its
/// own and is read the way Paste reads the clipboard, so it lands as the same tiles.
///
/// macOS calls `addToPolka(_:userData:error:)` on the main thread, launching Polka first
/// if it isn't running. Polka doesn't become the active app, so you stay in Finder.
@MainActor
final class AddToPolkaService: NSObject {
    private let add: (Pasteable, PastedImage?) -> Void

    /// `add` gets what was selected, and the picture's bytes if it's a picture: the
    /// pasteboard is only good while macOS's call lasts.
    init(add: @escaping (Pasteable, PastedImage?) -> Void) {
        self.add = add
    }

    /// The selector `NSMessage` names: `addToPolka:userData:error:`.
    @objc func addToPolka(_ pasteboard: NSPasteboard,
                          userData: String?,
                          error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let types = pasteboard.types?.map(\.rawValue).joined(separator: ", ") ?? "none"
        guard let contents = PasteReader.contents(of: pasteboard) else {
            Log.app.info("Add to Polka got nothing Polka can keep (types: \(types, privacy: .public))")
            error.pointee = "Polka can't keep what was selected."
            NSSound.beep()
            return
        }
        var image: PastedImage?
        if contents == .image {
            image = PasteReader.image(from: pasteboard)
            guard image != nil else {
                error.pointee = "Polka couldn't read the picture."
                NSSound.beep()
                return
            }
        }
        Log.app.info("Add to Polka: \(Self.kind(of: contents), privacy: .public)")
        add(contents, image)
    }

    /// For the log: the kind and a count, never names.
    private static func kind(of contents: Pasteable) -> String {
        switch contents {
        case .files(let urls): return "\(urls.count) file(s)"
        case .links(let urls): return "\(urls.count) link(s)"
        case .text: return "text"
        case .image: return "a picture"
        }
    }
}
