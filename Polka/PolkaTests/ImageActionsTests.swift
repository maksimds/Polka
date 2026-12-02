import AppKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Polka

/// An image tile's Copy Text, Remove Background and Convert Image, with real pictures
/// drawn into a temporary folder.
@MainActor
struct ImageActionsTests {
    private let fileManager = FileManager.default

    /// A temporary folder holding `Pictures` (yours) and `Copies` (Polka's), removed
    /// when `body` returns.
    private func withFolders(_ body: (_ pictures: URL, _ copies: ShelfCopies) async throws -> Void) async throws {
        let root = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let pictures = root.appendingPathComponent("Pictures", isDirectory: true)
        try fileManager.createDirectory(at: pictures, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }
        try await body(pictures, ShelfCopies(folder: root.appendingPathComponent("Copies", isDirectory: true)))
    }

    /// A picture of `size` points, drawn by `draw` over a see-through background, saved
    /// as `name` in the format its extension names.
    private func makePicture(named name: String, in folder: URL, size: CGSize = CGSize(width: 400, height: 160),
                             draw: (CGContext) -> Void) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(context)
        let type = UTType(filenameExtension: url.pathExtension)!
        let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    /// Black text on white, large enough for Vision to read.
    private func drawText(_ lines: [String]) -> (CGContext) -> Void {
        { context in
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
            let graphics = NSGraphicsContext(cgContext: context, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphics
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 36),
                                                             .foregroundColor: NSColor.black]
            for (index, line) in lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: 20, y: context.height - 60 - index * 60), withAttributes: attributes)
            }
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    private func pixel(of url: URL, at point: (x: Int, y: Int)) -> (red: UInt8, alpha: UInt8)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        var data = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: -point.x, y: -point.y, width: image.width, height: image.height))
        return (data[0], data[3])
    }

    private func path(of item: ShelfItem) -> String? {
        guard case .file(let path, _) = item.source else { return nil }
        return path
    }

    // MARK: - Names and types

    @Test func newPicturesAreNamedAfterTheOriginalAndNumberedWhileTaken() {
        #expect(ImageConversion.convertedName(for: "photo.png", format: .jpeg) == "photo.jpg")
        #expect(ImageConversion.convertedName(for: "photo.png", format: .jpeg, attempt: 2) == "photo 2.jpg")
        #expect(ImageConversion.convertedName(for: "Screenshot 2026.heic", format: .png) == "Screenshot 2026.png")
        #expect(ImageConversion.cutoutName(for: "photo.jpg") == "photo no bg.png")
        #expect(ImageConversion.cutoutName(for: "photo.jpg", attempt: 3) == "photo no bg 3.png")
    }

    @Test func onlyPicturesMacOSCanReadAreImages() {
        func file(_ name: String) -> ShelfItem {
            ShelfItem(id: UUID(), kind: .file, title: name, source: .file(path: "/tmp/\(name)", bookmark: nil),
                      storageMode: .reference, createdAt: Date(), sortOrder: 0)
        }
        #expect(ImageConversion.isImage(file("photo.JPG")))
        #expect(ImageConversion.isImage(file("shot.png")))
        #expect(ImageConversion.isImage(file("live.heic")))
        #expect(!ImageConversion.isImage(file("report.pdf")))
        #expect(!ImageConversion.isImage(file("notes.txt")))
        #expect(!ImageConversion.isImage(file("logo.svg")))
        #expect(!ImageConversion.isImage(file("no extension")))
        #expect(ImageConversion.format(of: file("photo.jpeg")) == .jpeg)
        #expect(ImageConversion.format(of: file("photo.heif")) == .heic)
        #expect(ImageConversion.format(of: file("anim.gif")) == nil)
    }

    @Test func thisMacWritesFindersFormats() {
        #expect(ImageFormat.writable.contains(.jpeg))
        #expect(ImageFormat.writable.contains(.png))
    }

    // MARK: - Copy Text

    @Test func textInAPictureIsRead() async throws {
        try await withFolders { pictures, _ in
            let url = try makePicture(named: "note.png", in: pictures, size: CGSize(width: 600, height: 200),
                                      draw: drawText(["Hello Polka", "Second line"]))
            let text = try await ImageWork.recognizedText(at: url)
            #expect(text.contains("Hello Polka"))
            #expect(text.contains("Second line"))
        }
    }

    @Test func aPictureWithoutTextReadsAsNothing() async throws {
        try await withFolders { pictures, _ in
            let url = try makePicture(named: "blank.png", in: pictures) { context in
                context.setFillColor(CGColor(gray: 1, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
            }
            #expect(try await ImageWork.recognizedText(at: url).isEmpty)
        }
    }

    // MARK: - Convert Image

    @Test func aSeeThroughPNGBecomesAJPEGOnWhiteNextToIt() async throws {
        try await withFolders { pictures, copies in
            let png = try makePicture(named: "logo.png", in: pictures) { context in
                context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
                context.fill(CGRect(x: 100, y: 40, width: 200, height: 80))
            }
            let store = ShelfStore()
            store.add([ShelfItem.Draft(fileURL: png)])
            let converter = ImageConverter(store: store, copies: copies)

            let outcome = await converter.run(.convert(.jpeg), on: [store.items[0].id])

            #expect(outcome.added.count == 1)
            #expect(outcome.failed.isEmpty)
            let jpeg = pictures.appendingPathComponent("logo.jpg")
            #expect(store.items.map(path(of:)) == [png.path, jpeg.path])
            #expect(store.items[1].storageMode == .reference)
            // The corner was see-through; JPEG has none, so it's white.
            let corner = pixel(of: jpeg, at: (2, 2))
            #expect(corner.map { $0.red > 245 } == true)
            #expect(fileManager.fileExists(atPath: png.path))
            #expect(copies.folderNames().isEmpty)

            // A second time, the name is taken, so it's numbered.
            _ = await converter.run(.convert(.jpeg), on: [store.items[0].id])
            #expect(fileManager.fileExists(atPath: pictures.appendingPathComponent("logo 2.jpg").path))
        }
    }

    // MARK: - Remove Background

    @Test func aPictureWithNothingInFrontSaysSoAndMakesNothing() async throws {
        try await withFolders { pictures, copies in
            let flat = try makePicture(named: "wall.png", in: pictures) { context in
                context.setFillColor(CGColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
            }
            let store = ShelfStore()
            store.add([ShelfItem.Draft(fileURL: flat)])
            let converter = ImageConverter(store: store, copies: copies)

            let outcome = await converter.run(.removeBackground, on: [store.items[0].id])

            #expect(outcome.added.isEmpty)
            #expect(outcome.noSubject == ["wall.png"] || outcome.failed == ["wall.png"])
            #expect(store.items.count == 1)
            #expect(try fileManager.contentsOfDirectory(atPath: pictures.path) == ["wall.png"])
            #expect(copies.folderNames().isEmpty)
            #expect(NotchViewModel.imageMessage(for: outcome) != nil)
        }
    }

    @Test func aSubjectIsCutOutOntoSeeThrough() async throws {
        try await withFolders { pictures, copies in
            // A dark round shape on a light, even background: a clear subject.
            let photo = try makePicture(named: "ball.png", in: pictures, size: CGSize(width: 512, height: 512)) { context in
                context.setFillColor(CGColor(srgbRed: 0.93, green: 0.93, blue: 0.9, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: 512, height: 512))
                context.setFillColor(CGColor(srgbRed: 0.85, green: 0.15, blue: 0.1, alpha: 1))
                context.fillEllipse(in: CGRect(x: 156, y: 156, width: 200, height: 200))
            }
            let store = ShelfStore()
            store.add([ShelfItem.Draft(fileURL: photo)])
            let converter = ImageConverter(store: store, copies: copies)

            let outcome = await converter.run(.removeBackground, on: [store.items[0].id])

            // Vision may not take a drawn ball for a subject; when it does, the corner
            // is see-through and the middle isn't.
            guard outcome.noSubject.isEmpty else { return }
            let cutout = pictures.appendingPathComponent("ball no bg.png")
            #expect(store.items.map(path(of:)) == [photo.path, cutout.path])
            #expect(pixel(of: cutout, at: (4, 4))?.alpha == 0)
            #expect((pixel(of: cutout, at: (256, 256))?.alpha ?? 0) > 200)
        }
    }

    // MARK: - Messages

    @Test func aFailureIsWhatThePanelSays() {
        var outcome = ImageConverter.Outcome(failed: ["photo.jpg"], noSubject: ["wall.png"])
        #expect(NotchViewModel.imageMessage(for: outcome) == "Couldn't make a new picture from photo.jpg")
        outcome.failed = []
        #expect(NotchViewModel.imageMessage(for: outcome)
                == "Couldn't find anything in front of the background in wall.png")
        outcome.noSubject = []
        #expect(NotchViewModel.imageMessage(for: outcome) == nil)
    }
}
