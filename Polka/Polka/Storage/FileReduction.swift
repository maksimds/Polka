import Foundation
import ImageIO
import UniformTypeIdentifiers

/// "Reduce File Size" in a file tile's menu: which files Polka knows how to make
/// smaller, how much, and what the smaller copy is called. The work itself is in
/// `FileReducer` (App).
///
/// One balanced setting, at the user's choice: pictures at about 70% quality and at
/// most 3000 px on their longest side, PDFs with their pictures made lighter (PDFKit's
/// screen optimization), videos as HEVC at up to 1080p, uncompressed or lossless audio
/// as AAC. Anything else (a Word file, a zip, an app) isn't offered it, since most
/// formats are compressed already. The original is never changed; the smaller copy
/// goes next to it.
enum FileReduction {
    enum Kind: Equatable, Sendable {
        case picture
        case pdf
        case video
        case audio
    }

    /// The longest side a reduced picture keeps, in pixels. Larger ones are scaled down.
    static let maxPictureSide = 3000
    /// JPEG and HEIC quality for a reduced picture.
    static let pictureQuality = 0.7
    /// A copy has to be at least this much smaller than the original to be kept: less
    /// isn't worth a second file.
    static let minimumSaving = 0.05

    /// What kind of reducible file `item` is, or nil when Polka has no way to shrink it
    /// (or it isn't a file).
    static func kind(of item: ShelfItem) -> Kind? {
        guard item.kind == .file else { return nil }
        return kind(ofExtension: item.url.pathExtension)
    }

    /// The same for a file's extension ("JPG", "pdf", "mov").
    static func kind(ofExtension fileExtension: String) -> Kind? {
        guard !fileExtension.isEmpty, let type = UTType(filenameExtension: fileExtension) else { return nil }
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .image) {
            // An animated GIF would lose its animation, and icons their sizes.
            let skipped: [UTType] = [.gif, .ico, .icns, .svg]
            guard !skipped.contains(where: { type.conforms(to: $0) }),
                  readablePictureTypes.contains(type.identifier) else { return nil }
            return .picture
        }
        if videoTypes.contains(where: { type.conforms(to: $0) }) { return .video }
        if audioTypes.contains(where: { type.conforms(to: $0) }) { return .audio }
        return nil
    }

    private static let readablePictureTypes = Set(CGImageSourceCopyTypeIdentifiers() as? [String] ?? [])

    /// Videos AVFoundation reads and writes: QuickTime and MPEG-4.
    private static let videoTypes: [UTType] = [.quickTimeMovie, .mpeg4Movie]
        + [UTType("com.apple.m4v-video")].compactMap { $0 }

    /// Audio that's uncompressed or lossless, where AAC saves a lot. MP3 and AAC are
    /// compressed already, so they're left out.
    private static let audioTypes: [UTType] = [.wav, .aiff]
        + ["public.aifc-audio", "com.apple.coreaudio-format", "org.xiph.flac"].compactMap { UTType($0) }

    // MARK: - The smaller copy

    /// The format a reduced picture is saved in: JPEG and HEIC stay as they are; any
    /// other picture (PNG, TIFF, RAW) becomes a JPEG, unless it has see-through parts,
    /// which JPEG can't keep, so it stays a PNG and is only scaled down.
    static func pictureFormat(forExtension fileExtension: String, hasTransparency: Bool) -> ImageFormat {
        switch ImageConversion.format(ofExtension: fileExtension) {
        case .heic where ImageFormat.writable.contains(.heic): return .heic
        case .jpeg: return .jpeg
        default: return hasTransparency ? .png : .jpeg
        }
    }

    /// The extension a reduced video or audio file gets: a QuickTime movie stays .mov,
    /// other videos become .mp4, and audio .m4a.
    static func fileExtension(for kind: Kind, original fileExtension: String) -> String {
        switch kind {
        case .picture, .pdf:
            return fileExtension
        case .video:
            let type = UTType(filenameExtension: fileExtension)
            return type?.conforms(to: .quickTimeMovie) == true ? "mov" : "mp4"
        case .audio:
            return "m4a"
        }
    }

    /// "photo.png" made smaller as a JPEG is "photo reduced.jpg", then "photo reduced
    /// 2.jpg" while that's taken, as Finder numbers copies. `attempt` counts from 1.
    static func reducedName(for fileName: String, fileExtension: String, attempt: Int = 1) -> String {
        let base = (fileName as NSString).deletingPathExtension + " reduced"
        let ending = fileExtension.isEmpty ? "" : ".\(fileExtension)"
        return attempt <= 1 ? "\(base)\(ending)" : "\(base) \(attempt)\(ending)"
    }

    /// Whether a copy of `reduced` bytes is worth keeping next to `original`.
    static func isWorthKeeping(original: Int64, reduced: Int64) -> Bool {
        original > 0 && reduced > 0 && Double(reduced) <= Double(original) * (1 - minimumSaving)
    }

    /// "Saved 3.2 MB (68%)", for the panel, with the size in Finder's words.
    static func savedText(original: Int64, reduced: Int64) -> String {
        let saved = max(original - reduced, 0)
        let percent = original > 0 ? Int((Double(saved) / Double(original) * 100).rounded()) : 0
        let size = ByteCountFormatter.string(fromByteCount: saved, countStyle: .file)
        return "Saved \(size) (\(percent)%)"
    }
}
