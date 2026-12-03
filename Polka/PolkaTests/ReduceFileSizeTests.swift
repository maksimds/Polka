import AVFoundation
import AppKit
import Foundation
import ImageIO
import PDFKit
import Testing
import UniformTypeIdentifiers
@testable import Polka

/// A file tile's Reduce File Size, with real pictures, PDFs, audio and video made in
/// a temporary folder.
@MainActor
struct ReduceFileSizeTests {
    private let fileManager = FileManager.default

    /// A temporary folder holding `Files` (yours) and `Copies` (Polka's), removed when
    /// `body` returns.
    private func withFolders(_ body: (_ files: URL, _ copies: ShelfCopies) async throws -> Void) async throws {
        let root = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let files = root.appendingPathComponent("Files", isDirectory: true)
        try fileManager.createDirectory(at: files, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }
        try await body(files, ShelfCopies(folder: root.appendingPathComponent("Copies", isDirectory: true)))
    }

    private func file(_ name: String) -> ShelfItem {
        ShelfItem(id: UUID(), kind: .file, title: name, source: .file(path: "/tmp/\(name)", bookmark: nil),
                  storageMode: .reference, createdAt: Date(), sortOrder: 0)
    }

    /// Random colors, which no format squeezes much, like a photo's grain, with a
    /// see-through corner when `seeThrough`.
    private func noise(width: Int, height: Int, seeThrough: Bool = false) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let bytes = context.data!.bindMemory(to: UInt8.self, capacity: width * height * 4)
        var generator = SystemRandomNumberGenerator()
        for pixel in 0..<(width * height) {
            for channel in 0..<3 {
                bytes[pixel * 4 + channel] = UInt8.random(in: 0...255, using: &generator)
            }
            bytes[pixel * 4 + 3] = 255
        }
        if seeThrough {
            context.clear(CGRect(x: 0, y: 0, width: width / 4, height: height / 4))
        }
        return context.makeImage()!
    }

    private func save(_ image: CGImage, named name: String, in folder: URL, quality: Double? = nil) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let type = UTType(filenameExtension: url.pathExtension)!
        let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
        let options = quality.map { [kCGImageDestinationLossyCompressionQuality: $0] as CFDictionary }
        CGImageDestinationAddImage(destination, image, options)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    private func pixelSize(of url: URL) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (width, height)
    }

    private func size(of url: URL) -> Int {
        (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
    }

    private func path(of item: ShelfItem) -> String? {
        guard case .file(let path, _) = item.source else { return nil }
        return path
    }

    // MARK: - Which files, and names

    @Test func onlyFilesPolkaCanShrinkAreOffered() {
        #expect(FileReduction.kind(of: file("photo.JPG")) == .picture)
        #expect(FileReduction.kind(of: file("shot.png")) == .picture)
        #expect(FileReduction.kind(of: file("live.heic")) == .picture)
        #expect(FileReduction.kind(of: file("scan.tiff")) == .picture)
        #expect(FileReduction.kind(of: file("report.pdf")) == .pdf)
        #expect(FileReduction.kind(of: file("clip.mov")) == .video)
        #expect(FileReduction.kind(of: file("clip.mp4")) == .video)
        #expect(FileReduction.kind(of: file("song.wav")) == .audio)
        #expect(FileReduction.kind(of: file("song.aiff")) == .audio)
        #expect(FileReduction.kind(of: file("anim.gif")) == nil)
        #expect(FileReduction.kind(of: file("song.mp3")) == nil)
        #expect(FileReduction.kind(of: file("notes.docx")) == nil)
        #expect(FileReduction.kind(of: file("archive.zip")) == nil)
        #expect(FileReduction.kind(of: file("logo.svg")) == nil)
        #expect(FileReduction.kind(of: file("no extension")) == nil)
        let link = ShelfItem(id: UUID(), kind: .link, title: "Site",
                             source: .link(URL(string: "https://example.com/a.jpg")!),
                             storageMode: .reference, createdAt: Date(), sortOrder: 0)
        #expect(FileReduction.kind(of: link) == nil)
    }

    @Test func smallerCopiesAreNamedAfterTheOriginal() {
        #expect(FileReduction.reducedName(for: "photo.png", fileExtension: "jpg") == "photo reduced.jpg")
        #expect(FileReduction.reducedName(for: "photo.png", fileExtension: "jpg", attempt: 2) == "photo reduced 2.jpg")
        #expect(FileReduction.reducedName(for: "song.wav", fileExtension: "m4a") == "song reduced.m4a")
        #expect(FileReduction.fileExtension(for: .video, original: "MOV") == "mov")
        #expect(FileReduction.fileExtension(for: .video, original: "m4v") == "mp4")
        #expect(FileReduction.fileExtension(for: .audio, original: "aiff") == "m4a")
        #expect(FileReduction.fileExtension(for: .pdf, original: "pdf") == "pdf")
    }

    @Test func picturesKeepTheirFormatUnlessJPEGDoesBetter() {
        #expect(FileReduction.pictureFormat(forExtension: "jpg", hasTransparency: false) == .jpeg)
        #expect(FileReduction.pictureFormat(forExtension: "heic", hasTransparency: false) == .heic)
        #expect(FileReduction.pictureFormat(forExtension: "png", hasTransparency: false) == .jpeg)
        #expect(FileReduction.pictureFormat(forExtension: "png", hasTransparency: true) == .png)
        #expect(FileReduction.pictureFormat(forExtension: "tiff", hasTransparency: false) == .jpeg)
    }

    @Test func aCopyHasToBeAtLeastFivePercentSmaller() {
        #expect(FileReduction.isWorthKeeping(original: 1000, reduced: 950))
        #expect(!FileReduction.isWorthKeeping(original: 1000, reduced: 951))
        #expect(!FileReduction.isWorthKeeping(original: 1000, reduced: 1200))
        #expect(!FileReduction.isWorthKeeping(original: 0, reduced: 0))
        #expect(FileReduction.savedText(original: 10_000_000, reduced: 3_200_000) == "Saved 6.8 MB (68%)")
    }

    @Test func thePanelSaysWhatWasSavedOrWhatWentWrong() {
        var outcome = FileReducer.Outcome(reducedCount: 1, originalBytes: 4_000_000, reducedBytes: 1_000_000)
        #expect(NotchViewModel.reduceMessage(for: outcome) == "Saved 3 MB (75%)")
        outcome.reducedCount = 2
        outcome.notSmaller = ["tiny.jpg"]
        #expect(NotchViewModel.reduceMessage(for: outcome)
                == "Saved 3 MB (75%) on 2 files. tiny.jpg was already as small as it gets")
        #expect(NotchViewModel.reduceMessage(for: FileReducer.Outcome(notSmaller: ["tiny.jpg"]))
                == "tiny.jpg is already as small as Polka can make it")
        outcome.failed = ["broken.pdf"]
        #expect(NotchViewModel.reduceMessage(for: outcome) == "Couldn't make a smaller copy of broken.pdf")
        #expect(NotchViewModel.reduceMessage(for: FileReducer.Outcome()) == nil)
    }

    // MARK: - Pictures

    @Test func aLargeSolidPNGBecomesASmallerJPEGNextToIt() async throws {
        try await withFolders { files, copies in
            let png = try save(noise(width: 4000, height: 2000), named: "photo.png", in: files)
            let store = ShelfStore()
            store.add([ShelfItem.Draft(fileURL: png)])
            let reducer = FileReducer(store: store, copies: copies)

            let outcome = await reducer.run(on: [store.items[0].id])

            #expect(outcome.failed.isEmpty && outcome.notSmaller.isEmpty)
            #expect(outcome.added.count == 1)
            let jpeg = files.appendingPathComponent("photo reduced.jpg")
            #expect(store.items.map(path(of:)) == [png.path, jpeg.path])
            #expect(pixelSize(of: jpeg).map { $0.width == 3000 && $0.height == 1500 } == true)
            #expect(size(of: jpeg) < size(of: png))
            #expect(outcome.originalBytes == Int64(size(of: png)))
            #expect(pixelSize(of: png).map { $0.width == 4000 } == true)
            #expect(copies.folderNames().isEmpty)
            #expect(store.convertingItemIDs.isEmpty && store.convertingWork.isEmpty)
        }
    }

    @Test func aSeeThroughPictureStaysAPNG() async throws {
        try await withFolders { files, copies in
            let png = try save(noise(width: 4000, height: 1000, seeThrough: true), named: "logo.png", in: files)
            let store = ShelfStore()
            store.add([ShelfItem.Draft(fileURL: png)])
            let reducer = FileReducer(store: store, copies: copies)

            let outcome = await reducer.run(on: [store.items[0].id])

            #expect(outcome.added.count == 1)
            let reduced = files.appendingPathComponent("logo reduced.png")
            #expect(fileManager.fileExists(atPath: reduced.path))
            #expect(pixelSize(of: reduced).map { $0.width == 3000 } == true)
        }
    }

    @Test func aFileThatDoesNotGetSmallerLeavesNothingBehind() async throws {
        try await withFolders { files, copies in
            // Already a low-quality JPEG: at 70% it would only grow.
            let jpeg = try save(noise(width: 600, height: 400), named: "tiny.jpg", in: files, quality: 0.2)
            let store = ShelfStore()
            store.add([ShelfItem.Draft(fileURL: jpeg)])
            let reducer = FileReducer(store: store, copies: copies)

            let outcome = await reducer.run(on: [store.items[0].id])

            #expect(outcome.added.isEmpty)
            #expect(outcome.notSmaller == ["tiny.jpg"])
            #expect(store.items.count == 1)
            #expect(try fileManager.contentsOfDirectory(atPath: files.path) == ["tiny.jpg"])
            #expect(copies.folderNames().isEmpty)
        }
    }

    // MARK: - PDFs

    @Test func aPDFWithALargePictureGetsSmaller() async throws {
        try await withFolders { files, copies in
            let url = files.appendingPathComponent("scan.pdf")
            var page = CGRect(x: 0, y: 0, width: 612, height: 792)
            let context = CGContext(url as CFURL, mediaBox: &page, nil)!
            context.beginPDFPage(nil)
            context.draw(noise(width: 2400, height: 3200), in: page)
            context.endPDFPage()
            context.closePDF()
            let store = ShelfStore()
            store.add([ShelfItem.Draft(fileURL: url)])
            let reducer = FileReducer(store: store, copies: copies)

            let outcome = await reducer.run(on: [store.items[0].id])

            #expect(outcome.failed.isEmpty)
            #expect(outcome.added.count == 1)
            let reduced = files.appendingPathComponent("scan reduced.pdf")
            #expect(size(of: reduced) < size(of: url))
            #expect(PDFDocument(url: reduced)?.pageCount == 1)
        }
    }

    // MARK: - Audio and video

    @Test func uncompressedAudioBecomesAAC() async throws {
        try await withFolders { files, copies in
            let url = files.appendingPathComponent("song.wav")
            let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
            let frames: AVAudioFrameCount = 44_100 * 3
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
            buffer.frameLength = frames
            for channel in 0..<2 {
                let samples = buffer.floatChannelData![channel]
                for frame in 0..<Int(frames) {
                    samples[frame] = Float(sin(Double(frame) * 2 * .pi * 440 / 44_100)) * 0.5
                }
            }
            let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100,
                                           AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16,
                                           AVLinearPCMIsFloatKey: false]
            do {
                let wav = try AVAudioFile(forWriting: url, settings: settings)
                try wav.write(from: buffer)
            }
            let store = ShelfStore()
            store.add([ShelfItem.Draft(fileURL: url)])
            let reducer = FileReducer(store: store, copies: copies)

            let outcome = await reducer.run(on: [store.items[0].id])

            #expect(outcome.failed.isEmpty)
            let reduced = files.appendingPathComponent("song reduced.m4a")
            #expect(fileManager.fileExists(atPath: reduced.path))
            #expect(size(of: reduced) < size(of: url))
        }
    }

    @Test func aVideoBecomesHEVCWithoutGrowing() async throws {
        try await withFolders { files, copies in
            let url = files.appendingPathComponent("clip.mov")
            try await writeVideo(to: url, width: 640, height: 360, frames: 30)
            let store = ShelfStore()
            store.add([ShelfItem.Draft(fileURL: url)])
            let reducer = FileReducer(store: store, copies: copies)

            let outcome = await reducer.run(on: [store.items[0].id])

            #expect(outcome.failed.isEmpty)
            let reduced = files.appendingPathComponent("clip reduced.mov")
            #expect(fileManager.fileExists(atPath: reduced.path))
            #expect(size(of: reduced) < size(of: url))
            // Small videos aren't enlarged to 1080p.
            let track = try await AVURLAsset(url: reduced).loadTracks(withMediaType: .video).first
            let natural = try await track?.load(.naturalSize)
            #expect(natural.map { Int($0.width) == 640 && Int($0.height) == 360 } == true)
        }
    }

    /// A second of noise as nearly lossless ProRes, so there's plenty to save.
    private func writeVideo(to url: URL, width: Int, height: Int, frames: Int) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.proRes422,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<frames {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(5))
            }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            let pixels = buffer!
            CVPixelBufferLockBaseAddress(pixels, [])
            let base = CVPixelBufferGetBaseAddress(pixels)!.bindMemory(to: UInt8.self,
                                                                     capacity: CVPixelBufferGetDataSize(pixels))
            for index in 0..<CVPixelBufferGetDataSize(pixels) {
                base[index] = UInt8.random(in: 0...255)
            }
            CVPixelBufferUnlockBaseAddress(pixels, [])
            adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        #expect(writer.status == .completed)
    }
}
