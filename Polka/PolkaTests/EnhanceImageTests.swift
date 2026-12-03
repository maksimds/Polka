import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Polka

/// An image tile's Enhance Image Quality: the tile math on its own, then real pictures
/// through the real model.
@MainActor
struct EnhanceImageTests {
    private let fileManager = FileManager.default

    private func withFolders(_ body: (_ pictures: URL, _ copies: ShelfCopies) async throws -> Void) async throws {
        let root = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let pictures = root.appendingPathComponent("Pictures", isDirectory: true)
        try fileManager.createDirectory(at: pictures, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }
        try await body(pictures, ShelfCopies(folder: root.appendingPathComponent("Copies", isDirectory: true)))
    }

    /// Stripes and a soft circle, so the model has edges to work on, over a see-through
    /// corner when `seeThrough` is set.
    private func makePicture(named name: String, in folder: URL, width: Int, height: Int,
                             seeThrough: Bool = false) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 0.9, green: 0.85, blue: 0.7, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(srgbRed: 0.1, green: 0.2, blue: 0.6, alpha: 1))
        for x in stride(from: 0, to: width, by: 24) {
            context.fill(CGRect(x: x, y: 0, width: 8, height: height))
        }
        context.setFillColor(CGColor(srgbRed: 0.8, green: 0.2, blue: 0.1, alpha: 1))
        context.fillEllipse(in: CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))
        if seeThrough {
            context.clear(CGRect(x: 0, y: 0, width: width / 4, height: height / 4))
        }
        let type = UTType(filenameExtension: url.pathExtension)!
        let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    private func image(at url: URL) -> CGImage? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    /// The alpha at a point, counted from the top left.
    private func alpha(of image: CGImage, at point: (x: Int, y: Int)) -> UInt8 {
        var data = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: -point.x, y: point.y + 1 - image.height,
                                       width: image.width, height: image.height))
        return data[3]
    }

    private func path(of item: ShelfItem) -> String? {
        guard case .file(let path, _) = item.source else { return nil }
        return path
    }

    // MARK: - Tiles

    @Test func tilesCoverEverySideWithEnoughContextAndNoGaps() {
        for length in [1, 7, 100, 511, 512, 513, 900, 1000, 4033, 10_000] {
            let spans = ImageEnhancing.spans(length: length)
            #expect(spans.first?.core.lowerBound == 0)
            #expect(spans.last?.core.upperBound == length)
            for (span, next) in zip(spans, spans.dropFirst()) {
                #expect(span.core.upperBound == next.core.lowerBound, "length \(length)")
            }
            for span in spans {
                #expect(!span.core.isEmpty)
                // The window holds the core and its context, as far as the picture goes.
                let window = span.window..<(span.window + ImageEnhancing.tileSide)
                #expect(window.lowerBound <= max(span.core.lowerBound - ImageEnhancing.context, 0), "length \(length)")
                #expect(window.upperBound >= min(span.core.upperBound + ImageEnhancing.context, length), "length \(length)")
                // It only runs past the picture when the picture is shorter than a tile.
                #expect(window.lowerBound >= 0)
                #expect(window.upperBound <= max(length, ImageEnhancing.tileSide))
            }
        }
        // The model's reach is 34 pixels; less context would leave seams.
        #expect(ImageEnhancing.context >= 34)
        #expect(ImageEnhancing.tiles(width: 1000, height: 300).count == 3)
        #expect(ImageEnhancing.spans(length: 0).isEmpty)
    }

    @Test func resultsStopAtAHundredMegapixels() {
        #expect(ImageEnhancing.fits(width: 5000, height: 5000, scale: .double))
        #expect(!ImageEnhancing.fits(width: 5001, height: 5000, scale: .double))
        #expect(ImageEnhancing.fits(width: 2500, height: 2500, scale: .quadruple))
        #expect(!ImageEnhancing.fits(width: 4032, height: 3024, scale: .quadruple))
        #expect(ImageEnhancing.fits(width: 4032, height: 3024, scale: .double))
        #expect(!ImageEnhancing.fits(width: 0, height: 10, scale: .double))
    }

    @Test func enhancedPicturesKeepTheirFormatWhenPolkaCanWriteIt() {
        #expect(ImageEnhancing.enhancedName(for: "photo.jpg", scale: .double) == "photo 2x.jpg")
        #expect(ImageEnhancing.enhancedName(for: "photo.jpg", scale: .quadruple, attempt: 2) == "photo 4x 2.jpg")
        #expect(ImageEnhancing.enhancedName(for: "IMG_0001.HEIC", scale: .double) == "IMG_0001 2x.HEIC")
        #expect(ImageEnhancing.enhancedName(for: "logo.png", scale: .quadruple) == "logo 4x.png")
        #expect(ImageEnhancing.enhancedName(for: "scan.tiff", scale: .double) == "scan 2x.png")
        #expect(ImageEnhancing.enhancedName(for: "cat.gif", scale: .double) == "cat 2x.png")
        #expect(ImageEnhancing.outputFormat(for: "photo.jpeg") == .jpeg)
        #expect(ImageEnhancing.outputFormat(for: "scan.tiff") == .png)
    }

    // MARK: - The model

    @Test func aSmallPictureComesOutExactlyTwiceAndFourTimesAsLarge() async throws {
        try await withFolders { pictures, copies in
            let photo = try makePicture(named: "photo.jpg", in: pictures, width: 300, height: 200)
            let store = ShelfStore()
            store.add([ShelfItem.Draft(fileURL: photo)])
            let converter = ImageConverter(store: store, copies: copies)

            let twice = await converter.run(.enhance(.double), on: [store.items[0].id])
            let four = await converter.run(.enhance(.quadruple), on: [store.items[0].id])

            #expect(twice.added.count == 1 && four.added.count == 1)
            #expect(twice.failed.isEmpty && four.failed.isEmpty)
            let double = pictures.appendingPathComponent("photo 2x.jpg")
            let quadruple = pictures.appendingPathComponent("photo 4x.jpg")
            // Each lands right after the picture it came from.
            #expect(store.items.map(path(of:)) == [photo.path, quadruple.path, double.path])
            #expect(image(at: double).map { $0.width == 600 && $0.height == 400 } == true)
            #expect(image(at: quadruple).map { $0.width == 1200 && $0.height == 800 } == true)
            let source = try #require(CGImageSourceCreateWithURL(double as CFURL, nil))
            let type = CGImageSourceGetType(source).map { $0 as String }
            #expect(type == UTType.jpeg.identifier)
            #expect(store.convertingItemIDs.isEmpty && store.enhancingItemIDs.isEmpty)
            #expect(copies.folderNames().isEmpty)
        }
    }

    @Test func aPictureLargerThanATileIsPutTogetherAtTheRightSize() async throws {
        try await withFolders { pictures, copies in
            // Three tiles across, two down, the last of each cut short.
            let photo = try makePicture(named: "wide.png", in: pictures, width: 1000, height: 600, seeThrough: true)
            let store = ShelfStore()
            store.add([ShelfItem.Draft(fileURL: photo)])
            let converter = ImageConverter(store: store, copies: copies)

            let outcome = await converter.run(.enhance(.double), on: [store.items[0].id])

            #expect(outcome.failed.isEmpty)
            let result = try #require(image(at: pictures.appendingPathComponent("wide 2x.png")))
            #expect(result.width == 2000 && result.height == 1200)
            // The see-through corner (bottom left) stays see-through, the rest opaque.
            #expect(alpha(of: result, at: (10, 1190)) == 0)
            #expect(alpha(of: result, at: (1000, 600)) == 255)
        }
    }

    @Test func aPictureTooLargeFor4xSaysSoAndMakesNothing() async throws {
        try await withFolders { pictures, copies in
            let photo = try makePicture(named: "big.png", in: pictures, width: 2600, height: 2600)
            let store = ShelfStore()
            store.add([ShelfItem.Draft(fileURL: photo)])
            let converter = ImageConverter(store: store, copies: copies)

            let outcome = await converter.run(.enhance(.quadruple), on: [store.items[0].id])

            #expect(outcome.added.isEmpty)
            #expect(outcome.tooLarge == ["big.png"])
            #expect(try fileManager.contentsOfDirectory(atPath: pictures.path) == ["big.png"])
            #expect(copies.folderNames().isEmpty)
            #expect(NotchViewModel.imageMessage(for: outcome) == "big.png is too large to enhance 4x. Try 2x.")
        }
    }

    @Test func tooLargeIsWhatThePanelSays() {
        var outcome = ImageConverter.Outcome(tooLarge: ["a.jpg", "b.jpg"], enhanceScale: .double)
        #expect(NotchViewModel.imageMessage(for: outcome) == "2 images are too large to enhance 2x.")
        outcome.tooLarge = []
        #expect(NotchViewModel.imageMessage(for: outcome) == nil)
    }
}
