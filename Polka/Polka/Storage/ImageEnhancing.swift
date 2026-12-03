import Foundation

/// How much "Enhance Image Quality" enlarges a picture: twice or four times as wide
/// and tall.
enum EnhanceScale: Int, CaseIterable, Sendable {
    case double = 2
    case quadruple = 4

    /// As the submenu names it.
    var title: String { "\(rawValue)x" }
}

/// "Enhance Image Quality": the numbers behind it, kept apart from Core ML so they can
/// be tested on their own. The work itself is in `ImageWork.enhance`.
///
/// The model (Real-ESRGAN's small general one, `Scripts/make-enhance-model.py`) takes a
/// fixed 512 × 512 tile and gives back one 4 times as wide and tall. A picture is cut
/// into such tiles, each reaching `context` pixels past the part of the picture it's
/// kept for (its core) on every side where the picture goes on. The model looks no
/// further than 34 pixels around any pixel (34 layers of 3 × 3), so with 40 of context
/// each kept pixel comes out exactly as if the whole picture had gone through at once:
/// there are no seams to blend. 2x is the 4x result halved, each 2 × 2 block averaged
/// by the model itself, a tile at a time, so the 4x picture never has to exist whole.
enum ImageEnhancing {
    /// The model's input tile, in pixels. `TILE` in the script that makes the model.
    static let tileSide = 512
    /// How far each tile reaches past its core, at least the model's 34-pixel reach.
    static let context = 40
    /// The core's side, where it isn't cut short by the picture's edge.
    static var coreSide: Int { tileSide - 2 * context }

    /// The largest result made, in pixels: 100 megapixels, a 10,000 × 10,000 picture
    /// (400 MB in memory while it's made), already far beyond any camera's.
    static let maxResultPixels = 100_000_000

    /// Whether a picture of this size can be enhanced this much.
    static func fits(width: Int, height: Int, scale: EnhanceScale) -> Bool {
        guard width > 0, height > 0 else { return false }
        return width * scale.rawValue * height * scale.rawValue <= maxResultPixels
    }

    /// One tile along one side of the picture: the model's input starts at `window`
    /// (it's `tileSide` long, running past the picture's end only when the picture is
    /// shorter than that, filled with the edge's last pixel), and `core` is the part of
    /// the picture whose result is kept from it.
    struct Span: Equatable {
        var window: Int
        var core: Range<Int>
    }

    /// The tiles along a side `length` pixels long. Cores follow one another with no
    /// gap or overlap from 0 to `length`. Each window covers its core plus `context` on
    /// both sides, as far as the picture goes, and stays inside the picture when it's
    /// long enough, so the model sees real pixels rather than made-up ones. At the
    /// picture's own edges it sees what it would see for the whole picture.
    static func spans(length: Int) -> [Span] {
        guard length > 0 else { return [] }
        guard length > tileSide else { return [Span(window: 0, core: 0..<length)] }
        var spans: [Span] = []
        var start = 0
        while start < length {
            let end = min(start + coreSide, length)
            let window = min(max(start - context, 0), length - tileSide)
            spans.append(Span(window: window, core: start..<end))
            start = end
        }
        return spans
    }

    /// A tile of the picture: its window's top left, and its core.
    struct Tile: Equatable {
        var x: Span
        var y: Span
    }

    /// Every tile of a picture, row by row.
    static func tiles(width: Int, height: Int) -> [Tile] {
        let columns = spans(length: width)
        return spans(length: height).flatMap { row in columns.map { Tile(x: $0, y: row) } }
    }

    /// The format the result is saved in: the picture's own when Polka can write it
    /// (JPEG, PNG, HEIC), otherwise PNG, which keeps every pixel.
    static func outputFormat(for fileName: String) -> ImageFormat {
        let format = ImageConversion.format(ofExtension: (fileName as NSString).pathExtension)
        return format.flatMap { ImageFormat.writable.contains($0) ? $0 : nil } ?? .png
    }

    /// "photo.jpg" enhanced 2x is "photo 2x.jpg", then "photo 2x 2.jpg" while that's
    /// taken. A picture kept in its own format keeps its extension as written ("IMG.HEIC"
    /// gives "IMG 2x.HEIC"); one saved as PNG ends in ".png". `attempt` counts from 1.
    static func enhancedName(for fileName: String, scale: EnhanceScale, attempt: Int = 1) -> String {
        let name = fileName as NSString
        let base = name.deletingPathExtension + " " + scale.title
        let format = outputFormat(for: fileName)
        let fileExtension = ImageConversion.format(ofExtension: name.pathExtension) == format
            ? name.pathExtension : format.fileExtension
        return attempt <= 1 ? "\(base).\(fileExtension)" : "\(base) \(attempt).\(fileExtension)"
    }
}
