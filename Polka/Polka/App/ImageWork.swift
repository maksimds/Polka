import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// The work behind an image tile's Copy Text, Remove Background and Convert Image
/// (Enhance Image Quality is in `ImageWork+Enhance.swift`):
/// Vision reads the text and finds the subject, ImageIO writes the new files. All of
/// it runs off the main thread, since a large photo takes a moment. The picture
/// itself is only ever read.
enum ImageWork {
    enum Failure: Error {
        /// ImageIO couldn't read the picture.
        case unreadable
        /// Vision found nothing to keep in front of a background.
        case noSubject
        /// The new file couldn't be written.
        case unwritable
        /// Enhanced this much, the picture would be larger than Polka makes.
        case tooLarge
    }

    // MARK: - Copy Text

    /// The text Vision reads in the picture, a line per line it finds, in reading
    /// order. Empty when there's none. The language is worked out from the picture, so
    /// Russian and English both read without a setting.
    static func recognizedText(at url: URL) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let image = try orientedImage(at: url)
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            try VNImageRequestHandler(cgImage: image).perform([request])
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }.value
    }

    // MARK: - Remove Background

    /// Writes a PNG of the picture with everything but its subjects (people, pets,
    /// things in front) made see-through, at the picture's own size, the way Preview's
    /// Remove Background leaves it. Vision only finds the outline; the colors are the
    /// picture's own, kept in its color space.
    static func removeBackground(from source: URL, to destination: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            let image = try orientedImage(at: source)
            let request = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(cgImage: image)
            try handler.perform([request])
            guard let result = request.results?.first, !result.allInstances.isEmpty else {
                throw Failure.noSubject
            }
            let mask = try result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler)

            let picture = CIImage(cgImage: image)
            let blend = CIFilter.blendWithMask()
            blend.inputImage = picture
            blend.backgroundImage = CIImage.empty()
            blend.maskImage = CIImage(cvPixelBuffer: mask)
            let colorSpace = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
                ?? CGColorSpace(name: CGColorSpace.sRGB)!
            guard let output = blend.outputImage,
                  let cutout = CIContext().createCGImage(output, from: picture.extent,
                                                         format: .RGBA8, colorSpace: colorSpace) else {
                throw Failure.unwritable
            }
            try write(cutout, to: destination, as: .png, properties: resolution(of: source))
        }.value
    }

    // MARK: - Convert Image

    /// Writes the picture in another format, its first frame for an animated GIF, with
    /// its metadata (where and when it was taken, its orientation) kept. A see-through
    /// picture made a JPEG goes on white, since JPEG has no see-through. JPEG and HEIC
    /// are saved at 90% quality, as Preview's slider starts.
    static func convert(_ source: URL, to destination: URL, as format: ImageFormat) async throws {
        try await Task.detached(priority: .userInitiated) {
            guard let input = CGImageSourceCreateWithURL(source as CFURL, nil),
                  CGImageSourceGetCount(input) > 0 else { throw Failure.unreadable }
            guard let output = CGImageDestinationCreateWithURL(destination as CFURL,
                                                               format.type.identifier as CFString, 1, nil) else {
                throw Failure.unwritable
            }
            var options: [CFString: Any] = [
                kCGImageDestinationBackgroundColor: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
            ]
            if format != .png {
                options[kCGImageDestinationLossyCompressionQuality] = 0.9
            }
            CGImageDestinationAddImageFromSource(output, input, 0, options as CFDictionary)
            guard CGImageDestinationFinalize(output) else { throw Failure.unwritable }
        }.value
    }

    // MARK: - Reading and writing

    /// The picture at full size, turned the way it's meant to be seen (a phone photo's
    /// orientation tag applied), which Vision needs to find text and subjects upright.
    static func orientedImage(at url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0 else { throw Failure.unreadable }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height, 1),
        ]
        if let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            return image
        }
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw Failure.unreadable }
        return image
    }

    /// The picture's dots per inch, so a cutout of a Retina screenshot opens at the
    /// same size in Preview.
    static func resolution(of url: URL) -> [CFString: Any] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return [:]
        }
        return properties.filter { $0.key == kCGImagePropertyDPIWidth || $0.key == kCGImagePropertyDPIHeight }
    }

    /// The picture's own metadata (when and where it was taken, the camera), for a new
    /// picture drawn upright from it: without its orientation or its
    /// old size. JPEG and HEIC at `quality`, 90% by default, as Convert Image saves.
    /// Shared by Enhance Image Quality and Reduce File Size.
    static func uprightProperties(from url: URL, format: ImageFormat, quality: Double = 0.9) -> [CFString: Any] {
        var kept: [CFString: Any] = [kCGImagePropertyOrientation: 1]
        if format != .png {
            kept[kCGImageDestinationLossyCompressionQuality] = quality
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return kept
        }
        for key in [kCGImagePropertyExifDictionary, kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary] {
            kept[key] = properties[key]
        }
        if var exif = kept[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = nil
            exif[kCGImagePropertyExifPixelYDimension] = nil
            kept[kCGImagePropertyExifDictionary] = exif
        }
        if var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            kept[kCGImagePropertyTIFFDictionary] = tiff
        }
        return kept
    }

    private static func write(_ image: CGImage, to url: URL, as format: ImageFormat,
                              properties: [CFString: Any]) throws {
        guard let output = CGImageDestinationCreateWithURL(url as CFURL, format.type.identifier as CFString, 1, nil) else {
            throw Failure.unwritable
        }
        CGImageDestinationAddImage(output, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(output) else { throw Failure.unwritable }
    }
}
