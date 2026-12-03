import Accelerate
import CoreML
import CoreVideo
import Foundation
import ImageIO

/// "Enhance Image Quality": Real-ESRGAN's small general model (`RealESRGANGeneral`,
/// made by `Scripts/make-enhance-model.py`) makes the picture 2 or 4 times as wide and
/// tall and sharpens it, on the Neural Engine where there is one.
///
/// The model gives each tile back 4 times and 2 times as large; the one asked for is
/// kept. The picture goes through in 512-pixel tiles (`ImageEnhancing` holds the numbers), so
/// memory stays near the result's own size, at most 400 MB for the largest. One picture
/// is enhanced at a time, whoever asks, since each already keeps the Neural Engine busy.
extension ImageWork {
    /// Writes the picture enhanced `scale` times to `destination`, in the format its name
    /// says (`ImageEnhancing.outputFormat`), with its metadata kept, turned upright. A
    /// see-through picture keeps its see-through parts, enlarged smoothly, since the
    /// model only knows colors. Throws `tooLarge` for a result past 100 megapixels.
    static func enhance(_ source: URL, to destination: URL, scale: EnhanceScale) async throws {
        try await Task.detached(priority: .userInitiated) {
            try Enhancer.shared.enhance(source, to: destination, scale: scale)
        }.value
    }

    /// The picture's size in pixels, from its header, without reading it. Nil when
    /// ImageIO can't read it.
    static func pixelSize(of url: URL) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (width, height)
    }
}

/// Holds the model once it's loaded (about 0.7 s the first time) and lets one picture
/// through at a time.
private final class Enhancer: @unchecked Sendable {
    static let shared = Enhancer()

    private let lock = NSLock()
    private var model: MLModel?

    func enhance(_ source: URL, to destination: URL, scale: EnhanceScale) throws {
        guard let size = ImageWork.pixelSize(of: source) else { throw ImageWork.Failure.unreadable }
        guard ImageEnhancing.fits(width: size.width, height: size.height, scale: scale) else {
            throw ImageWork.Failure.tooLarge
        }
        lock.lock()
        defer { lock.unlock() }
        let model = try loadedModel()
        try Self.enhance(source, to: destination, scale: scale, with: model)
    }

    private func loadedModel() throws -> MLModel {
        if let model { return model }
        guard let url = Bundle.main.url(forResource: "RealESRGANGeneral", withExtension: "mlmodelc") else {
            Log.storage.error("The enhance model isn't in the app")
            throw ImageWork.Failure.unreadable
        }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        let loaded = try MLModel(contentsOf: url, configuration: configuration)
        model = loaded
        return loaded
    }

    private static func enhance(_ source: URL, to destination: URL, scale: EnhanceScale,
                                with model: MLModel) throws {
        let factor = scale.rawValue
        // The picture as 8-bit BGRA with its alpha not premultiplied, the order the
        // model's input takes, in its own color space when that's RGB.
        let (input, hasAlpha, colorSpace) = try readPixels(of: source)
        defer { input.free() }
        let width = Int(input.width), height = Int(input.height)
        guard ImageEnhancing.fits(width: width, height: height, scale: scale) else { throw ImageWork.Failure.tooLarge }

        var output = try vImage_Buffer(width: width * factor, height: height * factor, bitsPerPixel: 32)
        defer { output.free() }

        let side = ImageEnhancing.tileSide
        let tile = try makeTileBuffer(side: side)
        for part in ImageEnhancing.tiles(width: width, height: height) {
            fill(tile, from: input, at: part)
            let result = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: [
                "image": MLFeatureValue(pixelBuffer: tile),
            ]))
            guard let enhanced = result.featureValue(for: "enhanced\(factor)x")?.imageBufferValue,
                  CVPixelBufferGetPixelFormatType(enhanced) == kCVPixelFormatType_32BGRA else {
                throw ImageWork.Failure.unwritable
            }
            keep(part, of: enhanced, in: output, factor: factor)
        }
        if hasAlpha {
            try enlargeAlpha(of: input, into: output)
        }
        try write(output, hasAlpha: hasAlpha, colorSpace: colorSpace, to: destination, metadataFrom: source)
    }

    // MARK: - Pixels in

    private static let littleEndian = CGBitmapInfo.byteOrder32Little.rawValue

    private static func readPixels(of url: URL) throws -> (vImage_Buffer, Bool, CGColorSpace) {
        let image = try ImageWork.orientedImage(at: url)
        let hasAlpha = ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let colorSpace = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
            ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let format = vImage_CGImageFormat(bitsPerComponent: 8, bitsPerPixel: 32, colorSpace: colorSpace,
                                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.first.rawValue
                                                                         | littleEndian)) else {
            throw ImageWork.Failure.unreadable
        }
        return (try vImage_Buffer(cgImage: image, format: format), hasAlpha, colorSpace)
    }

    /// One reusable input tile, backed by an IOSurface so the Neural Engine reads it
    /// without a copy.
    private static func makeTileBuffer(side: Int) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        guard CVPixelBufferCreate(nil, side, side, kCVPixelFormatType_32BGRA, attributes, &buffer) == kCVReturnSuccess,
              let buffer else { throw ImageWork.Failure.unwritable }
        return buffer
    }

    /// Copies the tile's window into the model's input. Where a picture is smaller than
    /// a tile, the rest repeats the edge's last row and column.
    private static func fill(_ tile: CVPixelBuffer, from input: vImage_Buffer, at part: ImageEnhancing.Tile) {
        CVPixelBufferLockBaseAddress(tile, [])
        defer { CVPixelBufferUnlockBaseAddress(tile, []) }
        guard let base = CVPixelBufferGetBaseAddress(tile) else { return }
        let side = ImageEnhancing.tileSide
        let tileRowBytes = CVPixelBufferGetBytesPerRow(tile)
        let width = Int(input.width), height = Int(input.height)
        let columns = min(side, width - part.x.window)
        for row in 0..<side {
            let sourceRow = min(part.y.window + row, height - 1)
            let from = input.data.advanced(by: sourceRow * input.rowBytes + part.x.window * 4)
            let to = base.advanced(by: row * tileRowBytes)
            memcpy(to, from, columns * 4)
            if columns < side {
                let last = to.advanced(by: (columns - 1) * 4).load(as: UInt32.self)
                let rest = to.advanced(by: columns * 4).bindMemory(to: UInt32.self, capacity: side - columns)
                rest.update(repeating: last, count: side - columns)
            }
        }
    }

    // MARK: - Pixels out

    /// Puts the tile's core into the result, from the model's output for this scale
    /// (`enhanced2x` is the 4x one with each 2 × 2 block averaged, made on the Neural
    /// Engine). Cores start on whole pixels of either, so nothing straddles two tiles.
    private static func keep(_ part: ImageEnhancing.Tile, of enhanced: CVPixelBuffer,
                             in output: vImage_Buffer, factor: Int) {
        CVPixelBufferLockBaseAddress(enhanced, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(enhanced, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(enhanced) else { return }
        let rowBytes = CVPixelBufferGetBytesPerRow(enhanced)
        let fromX = (part.x.core.lowerBound - part.x.window) * factor
        let fromY = (part.y.core.lowerBound - part.y.window) * factor
        let outX = part.x.core.lowerBound * factor
        let outY = part.y.core.lowerBound * factor
        for row in 0..<(part.y.core.count * factor) {
            memcpy(output.data.advanced(by: (outY + row) * output.rowBytes + outX * 4),
                   base.advanced(by: (fromY + row) * rowBytes + fromX * 4),
                   part.x.core.count * factor * 4)
        }
    }

    /// The model only makes colors, so a see-through picture's alpha is enlarged on its
    /// own, smoothly (Lanczos), and put in place of the model's opaque one.
    private static func enlargeAlpha(of input: vImage_Buffer, into output: vImage_Buffer) throws {
        var input = input, output = output
        var alpha = try vImage_Buffer(width: Int(input.width), height: Int(input.height), bitsPerPixel: 8)
        defer { alpha.free() }
        var large = try vImage_Buffer(width: Int(output.width), height: Int(output.height), bitsPerPixel: 8)
        defer { large.free() }
        // BGRA in memory: alpha is the fourth byte, the last bit of the copy mask.
        guard vImageExtractChannel_ARGB8888(&input, &alpha, 3, vImage_Flags(kvImageNoFlags)) == kvImageNoError,
              vImageScale_Planar8(&alpha, &large, nil, vImage_Flags(kvImageHighQualityResampling)) == kvImageNoError,
              vImageOverwriteChannels_ARGB8888(&large, &output, &output, 0x1,
                                               vImage_Flags(kvImageNoFlags)) == kvImageNoError else {
            throw ImageWork.Failure.unwritable
        }
    }

    private static func write(_ output: vImage_Buffer, hasAlpha: Bool, colorSpace: CGColorSpace,
                              to url: URL, metadataFrom source: URL) throws {
        let alpha = hasAlpha ? CGImageAlphaInfo.first : .noneSkipFirst
        // Drawn straight from the result's memory rather than copied: at 100 megapixels
        // a copy would be another 400 MB.
        guard let provider = CGDataProvider(dataInfo: nil, data: output.data,
                                            size: output.rowBytes * Int(output.height),
                                            releaseData: { _, _, _ in }),
              let image = CGImage(width: Int(output.width), height: Int(output.height),
                                  bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: output.rowBytes,
                                  space: colorSpace,
                                  bitmapInfo: CGBitmapInfo(rawValue: alpha.rawValue | littleEndian),
                                  provider: provider, decode: nil, shouldInterpolate: false,
                                  intent: .defaultIntent) else {
            throw ImageWork.Failure.unwritable
        }
        let format = ImageEnhancing.outputFormat(for: url.lastPathComponent)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, format.type.identifier as CFString,
                                                                 1, nil) else {
            throw ImageWork.Failure.unwritable
        }
        CGImageDestinationAddImage(destination, image, properties(from: source, format: format) as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ImageWork.Failure.unwritable }
    }

    /// The picture's own metadata (when and where it was taken, the camera), now upright,
    /// and without its old size. JPEG and HEIC at 90% quality, as Convert Image saves.
    private static func properties(from url: URL, format: ImageFormat) -> [CFString: Any] {
        var kept: [CFString: Any] = [kCGImagePropertyOrientation: 1]
        if format != .png {
            kept[kCGImageDestinationLossyCompressionQuality] = 0.9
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
}
