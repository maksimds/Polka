import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The formats "Convert Image" offers, Finder's set.
enum ImageFormat: String, CaseIterable, Sendable {
    case jpeg, png, heic

    /// As the submenu names it.
    var title: String {
        switch self {
        case .jpeg: return "JPEG"
        case .png: return "PNG"
        case .heic: return "HEIC"
        }
    }

    var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .png: return "png"
        case .heic: return "heic"
        }
    }

    var type: UTType {
        switch self {
        case .jpeg: return .jpeg
        case .png: return .png
        case .heic: return .heic
        }
    }

    /// The formats this Mac can write, in the submenu's order.
    static let writable: [ImageFormat] = {
        let types = Set(CGImageDestinationCopyTypeIdentifiers() as? [String] ?? [])
        return allCases.filter { types.contains($0.type.identifier) }
    }()
}

/// The image actions in an image tile's menu: Copy Text, Remove Background and
/// Convert Image. Which files they're offered for, and what the new files are called.
/// The work itself is in `ImageWork`.
enum ImageConversion {
    /// Every kind of picture this Mac can read, by its type's identifier.
    private static let readableTypes = Set(CGImageSourceCopyTypeIdentifiers() as? [String] ?? [])

    /// True for a file (not a folder or a link) whose extension names a picture macOS
    /// can read: photos, screenshots, RAW files, GIFs. Not a PDF, which isn't a
    /// picture, nor SVG, which ImageIO doesn't read.
    static func isImage(_ item: ShelfItem) -> Bool {
        item.kind == .file && type(of: item).map { readableTypes.contains($0.identifier) } == true
    }

    /// The format a picture is in already, if it's one Convert Image offers. A HEIF
    /// file counts as HEIC.
    static func format(of item: ShelfItem) -> ImageFormat? {
        format(ofExtension: item.url.pathExtension)
    }

    /// The same for a file's extension ("jpg", "HEIC").
    static func format(ofExtension fileExtension: String) -> ImageFormat? {
        guard !fileExtension.isEmpty, let type = UTType(filenameExtension: fileExtension),
              type.conforms(to: .image) else { return nil }
        if type.conforms(to: .jpeg) { return .jpeg }
        if type.conforms(to: .png) { return .png }
        if type.conforms(to: .heic) || type.conforms(to: .heif) { return .heic }
        return nil
    }

    private static func type(of item: ShelfItem) -> UTType? {
        let fileExtension = item.url.pathExtension
        guard !fileExtension.isEmpty, let type = UTType(filenameExtension: fileExtension),
              type.conforms(to: .image) else { return nil }
        return type
    }

    /// "photo.png" as JPEG is "photo.jpg", then "photo 2.jpg" while that's taken, as
    /// Finder numbers copies. `attempt` counts from 1.
    static func convertedName(for fileName: String, format: ImageFormat, attempt: Int = 1) -> String {
        numbered(base(of: fileName), fileExtension: format.fileExtension, attempt: attempt)
    }

    /// "photo.jpg" without its background is "photo no bg.png", then "photo no bg 2.png".
    static func cutoutName(for fileName: String, attempt: Int = 1) -> String {
        numbered(base(of: fileName) + " no bg", fileExtension: "png", attempt: attempt)
    }

    private static func base(of fileName: String) -> String {
        (fileName as NSString).deletingPathExtension
    }

    private static func numbered(_ base: String, fileExtension: String, attempt: Int) -> String {
        attempt <= 1 ? "\(base).\(fileExtension)" : "\(base) \(attempt).\(fileExtension)"
    }
}
