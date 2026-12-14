import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Native decode/encode/verify built on Apple ImageIO. Used for integrity
/// verification, resizing, and HEIC/AVIF/JPEG/PNG encoding.
public enum ImageIOCodec {
    public struct ImageInfo: Sendable {
        public let pixelWidth: Int
        public let pixelHeight: Int
        public let frameCount: Int
        public let orientation: Int
        public let alpha: Bool
        public var width: Int { orientation >= 5 ? pixelHeight : pixelWidth }
        public var height: Int { orientation >= 5 ? pixelWidth : pixelHeight }
        public var longest: Int { max(width, height) }
        var withinBudget: Bool {
            width > 0 && height > 0 && width <= 100_000_000 / height
                && frameCount <= 10_000 && frameCount <= 500_000_000 / (width * height)
        }

        func matches(_ other: ImageInfo, limit: Int? = nil) -> Bool {
            guard frameCount == other.frameCount else { return false }
            guard let limit, longest > limit else {
                return width == other.width && height == other.height
                    && (orientation == other.orientation || other.orientation == 1)
            }
            let scale = Double(limit) / Double(longest)
            return other.longest <= limit && abs(Double(other.width) - Double(width) * scale) <= 1
                && abs(Double(other.height) - Double(height) * scale) <= 1
        }
    }

    public static func info(of url: URL) -> ImageInfo? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return info(of: source)
    }

    static func inputInfo(of url: URL, format: ImageFormat) -> (pixels: Int, hasAuxiliaryImages: Bool)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let info = info(of: source), info.withinBudget else { return nil }
        let pixels = info.width * info.height
        guard format == .jpeg else { return (pixels, false) }

        // Inspect the index once at intake without decoding a second image or HDR gain map.
        guard let properties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any] else { return nil }
        let contents = properties[kCGImagePropertyFileContentsDictionary] as? [CFString: Any]
        let images = contents?[kCGImagePropertyImages] as? [[CFString: Any]] ?? []
        let hasAuxiliaryImages = images.contains { image in
            guard let auxiliary = image[kCGImagePropertyAuxiliaryData] as? [Any] else { return false }
            return !auxiliary.isEmpty
        }
        return (pixels, hasAuxiliaryImages)
    }

    private static func info(of source: CGImageSource) -> ImageInfo? {
        guard CGImageSourceGetCount(source) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int else {
            return nil
        }
        return ImageInfo(pixelWidth: width, pixelHeight: height, frameCount: CGImageSourceGetCount(source),
                         orientation: props[kCGImagePropertyOrientation] as? Int ?? 1,
                         alpha: props[kCGImagePropertyHasAlpha] as? Bool ?? false)
    }

    static func restoreJPEGOrientation(_ orientation: Int, at url: URL) throws {
        guard orientation != 1 else { return }
        let staged = url.deletingLastPathComponent().appendingPathComponent("oriented-\(UUID()).jpg")
        defer { try? FileManager.default.removeItem(at: staged) }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let writer = CGImageDestinationCreateWithURL(staged as CFURL, UTType.jpeg.identifier as CFString, 1, nil),
              CGImageDestinationCopyImageSource(writer, source,
                  [kCGImageDestinationOrientation: orientation] as CFDictionary, nil),
              info(of: staged)?.orientation == orientation else { throw ProcessingError.orientation }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: staged)
    }

    // An unused transparent palette entry can set HasAlpha on a fully opaque GIF.
    static func preservesAlpha(_ original: URL, info: ImageInfo, output: ImageInfo) -> Bool {
        !info.alpha || output.alpha || isOpaque(original, info: info)
    }

    static func isOpaque(_ original: URL, info: ImageInfo) -> Bool {
        guard let source = CGImageSourceCreateWithURL(original as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let context = CGContext(data: nil, width: info.pixelWidth, height: info.pixelHeight,
                                      bitsPerComponent: 8, bytesPerRow: info.pixelWidth * 2, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return false }
        let rect = CGRect(x: 0, y: 0, width: info.pixelWidth, height: info.pixelHeight)
        context.setBlendMode(.copy)
        let pixels = UnsafeRawBufferPointer(start: data, count: info.pixelWidth * info.pixelHeight * 2)
        for index in 0..<info.frameCount {
            guard !Task.isCancelled, autoreleasepool(invoking: {
                guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else { return false }
                context.draw(image, in: rect)
                return stride(from: 1, to: pixels.count, by: 2).allSatisfy { pixels[$0] == 255 }
            }) else { return false }
        }
        return true
    }

    static func sameAnimation(_ original: URL, _ output: URL) -> Bool {
        func timing(_ url: URL) -> (Int, [Int])? {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let props = CGImageSourceCopyProperties(source, nil) as? [String: Any] else { return nil }
            for key in ["{GIF}", "{WebP}", "{PNG}"] {
                guard let fields = props[key] as? [String: Any],
                      let frames = fields["FrameInfo"] as? [[String: Any]] else { continue }
                let durations = frames.map { frame in
                    let seconds = frame["UnclampedDelayTime"] as? Double ?? frame["DelayTime"] as? Double ?? 0
                    return Int((seconds * 1000).rounded())
                }
                return (fields["LoopCount"] as? Int ?? 1, durations)
            }
            return nil
        }
        guard let first = timing(original), let second = timing(output) else { return false }
        return first.0 == second.0 && first.1 == second.1
    }

    public static func verifyDecodable(_ url: URL) -> Bool {
        guard let format = ImageFormat.detect(url: url), let info = info(of: url), info.withinBudget,
              ContainerChecks.complete(url, format: format),
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetStatus(source) == .statusComplete else { return false }
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        for index in 0..<info.frameCount {
            guard !Task.isCancelled, autoreleasepool(invoking: {
                CGImageSourceCreateImageAtIndex(source, index, options) != nil &&
                    CGImageSourceGetStatusAtIndex(source, index) == .statusComplete
            }) else { return false }
        }
        return true
    }

    static func metadata(_ source: CGImageSource, keep: Bool, normalized: Bool) -> [CFString: Any] {
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        var result: [CFString: Any] = [:]
        if keep {
            for key in [kCGImagePropertyExifDictionary, kCGImagePropertyTIFFDictionary,
                        kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary] {
                result[key] = props[key]
            }
        }
        if normalized {
            if var tiff = result[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                tiff[kCGImagePropertyTIFFOrientation] = 1
                result[kCGImagePropertyTIFFDictionary] = tiff
            }
            result[kCGImagePropertyOrientation] = 1
        } else {
            result[kCGImagePropertyOrientation] = props[kCGImagePropertyOrientation]
        }
        return result
    }

    public static var supportsAVIFEncoding: Bool {
        let types = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        return types.contains("public.avif")
    }

    /// Downscales so the longest side is at most `maxDimension`, writing the
    /// result in the given format. Returns nil if the image is already small enough.
    public static func resize(
        _ url: URL,
        maxDimension: Int,
        to type: UTType,
        quality: Int,
        output: URL,
        keepMetadata: Bool = true,
        normalize: Bool = false
    ) throws -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let info = info(of: url) else {
            throw CodecError.unreadable
        }
        guard normalize || max(info.pixelWidth, info.pixelHeight) > maxDimension else {
            return false
        }

        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let scaled = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            throw CodecError.decodeFailed
        }
        try encode(images: [scaled], to: type, quality: quality, output: output, metadata: metadata(source, keep: keepMetadata, normalized: true))
        return true
    }

    static func render(_ url: URL, to type: UTType, limit: Int?, quality: Int, output: URL, keepMetadata: Bool) throws {
        guard let info = info(of: url) else { throw CodecError.unreadable }
        if info.longest > (limit ?? Int.max) || info.orientation != 1 {
            _ = try resize(url, maxDimension: min(limit ?? info.longest, info.longest), to: type,
                           quality: quality, output: output, keepMetadata: keepMetadata, normalize: true)
        } else {
            try transcode(url, to: type, quality: quality, output: output, keepMetadata: keepMetadata)
        }
    }

    /// Re-encodes url into the given format (used for HEIC/AVIF/JPEG/PNG conversion).
    public static func transcode(
        _ url: URL,
        to type: UTType,
        quality: Int,
        output: URL,
        keepMetadata: Bool = true
    ) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [
                  kCGImageSourceShouldCache: false,
              ] as CFDictionary) else {
            throw CodecError.unreadable
        }
        try encode(images: [image], to: type, quality: quality, output: output, metadata: metadata(source, keep: keepMetadata, normalized: false))
    }

    public static func encode(images: [CGImage], to type: UTType, quality: Int, output: URL, metadata: [CFString: Any] = [:]) throws {
        guard let destination = CGImageDestinationCreateWithURL(
            output as CFURL, type.identifier as CFString, images.count, nil
        ) else {
            throw CodecError.encoderUnavailable(type.identifier)
        }
        var options = metadata
        options[kCGImageDestinationLossyCompressionQuality] = Double(quality) / 100.0
        for image in images {
            CGImageDestinationAddImage(destination, image, options as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination) else {
            throw CodecError.encodeFailed(type.identifier)
        }
    }

    public enum CodecError: Error, LocalizedError {
        case unreadable
        case decodeFailed
        case encoderUnavailable(String)
        case encodeFailed(String)

        public var errorDescription: String? {
            switch self {
            case .unreadable: LC("Could not read image")
            case .decodeFailed: LC("Could not decode image")
            case .encoderUnavailable(let type): LC("No encoder for \(type) on this system")
            case .encodeFailed(let type): LC("Encoding to \(type) failed")
            }
        }
    }
}
