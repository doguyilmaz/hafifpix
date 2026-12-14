import Foundation
import UniformTypeIdentifiers

/// Converting to a modern format writes a *sibling* file (photo.png → photo-hafif.webp)
/// instead of replacing in place — a format change is never silently destructive.
public enum ConvertPipeline {
    struct Input {
        let original: URL
        let format: ImageFormat
        let info: ImageIOCodec.ImageInfo

        init(_ request: JobRequest, settings: OptimizationSettings) throws {
            original = request.url
            format = request.format
            guard let info = ImageIOCodec.info(of: original), info.withinBudget,
                  ContainerChecks.complete(original, format: format) else { throw ConvertError.undecodable }
            if settings.convertTarget == .jpeg && settings.lossyEnabled && info.frameCount == 1 && info.alpha,
               !ImageIOCodec.isOpaque(original, info: info) {
                throw ProcessingError.transparentJPEG
            }
            self.info = info
        }
    }

    static func convert(_ input: Input, context: WorkContext) async throws -> URL {
        let original = input.original
        let format = input.format
        let info = input.info
        let settings = context.settings
        let target = settings.convertTarget
        guard let ext = target.fileExtension else { throw ConvertError.noTarget }
        let limit = settings.resizeEnabled ? settings.maxDimension : nil
        let resize = info.longest > (limit ?? Int.max)
        var source = original
        let converted = context.tempDir.appendingPathComponent("converted.\(ext)")
        if info.frameCount > 1 {
            guard format == .gif, target == .webp else { throw ConvertError.animatedUnsupported(target.displayName) }
            if resize {
                source = context.tempDir.appendingPathComponent("scaled.gif")
                guard try await ResizeStep().produce(from: original, to: source, context: context) else {
                    throw ProcessingError.unsupported
                }
            }
            let tool = try ToolRegistry.require(.gif2webp)
            var args = ["-q", String(settings.convertQuality), "-m", settings.webPMethod,
                        "-metadata", settings.stripWebPMetadata ? "icc" : "all"]
            if settings.lossyEnabled { args.append("-lossy") }
            args += ["-quiet", source.path, "-o", converted.path]
            let result = try await ProcessRunner.run(tool, arguments: args)
            guard result.exitCode == 0 else {
                throw ProcessError.failed(tool: "gif2webp", exitCode: result.exitCode, stderr: result.stderrText)
            }
        } else if target == .webp {
            if ![ImageFormat.jpeg, .png, .webp].contains(format) || (info.orientation != 1 && settings.stripWebPMetadata) {
                source = context.tempDir.appendingPathComponent("normalized.png")
                try ImageIOCodec.render(original, to: .png, limit: limit, quality: 100,
                                        output: source, keepMetadata: !settings.stripWebPMetadata)
            }
            try await WebPRecompressStep.encode(source, converted, settings: settings,
                                               lossless: !settings.lossyEnabled, quality: settings.convertQuality, resize: limit)
        } else {
            let type: UTType
            switch target {
            case .png: type = .png
            case .jpeg: type = .jpeg
            case .heic: type = .heic
            case .avif:
                guard ImageIOCodec.supportsAVIFEncoding, let avif = UTType("public.avif") else {
                    throw ImageIOCodec.CodecError.encoderUnavailable("AVIF")
                }
                type = avif
            default: throw ConvertError.noTarget
            }
            guard target == .png || settings.lossyEnabled else { throw ProcessingError.requiresLossy }
            try ImageIOCodec.render(original, to: type, limit: limit, quality: settings.convertQuality,
                                    output: converted, keepMetadata: keepMetadata(for: target, settings: settings))
        }
        try Task.checkCancellation()
        guard ImageFormat.detect(url: converted)?.rawValue == target.rawValue, let result = ImageIOCodec.info(of: converted),
              info.matches(result, limit: limit),
              target == .jpeg || ImageIOCodec.preservesAlpha(original, info: info, output: result),
              ImageIOCodec.verifyDecodable(converted) else {
            throw ConvertError.verificationFailed
        }
        if info.frameCount > 1 && !ImageIOCodec.sameAnimation(original, converted) {
            throw ConvertError.verificationFailed
        }
        return converted
    }

    private static func keepMetadata(for target: OptimizationSettings.ConvertTarget, settings: OptimizationSettings) -> Bool {
        switch target {
        case .png: !settings.stripPNGMetadata
        case .jpeg: !settings.stripJPEGMetadata
        default: !settings.stripMetadata
        }
    }

    public enum ConvertError: Error, LocalizedError {
        case noTarget
        case undecodable
        case animatedUnsupported(String)
        case verificationFailed

        public var errorDescription: String? {
            switch self {
            case .noTarget: LC("No conversion target selected")
            case .undecodable: LC("Could not decode source image")
            case .animatedUnsupported(let format): LC("Animated images can't be converted to \(format)")
            case .verificationFailed: LC("Converted file failed verification")
            }
        }
    }
}
