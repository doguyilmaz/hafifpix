import Foundation

public enum ChainBuilder {
    /// Assembles the step sequence for a format, honoring tool toggles.
    /// Order matters: lossy passes first (they change pixels), lossless
    /// recompression last (it squeezes whatever the lossy pass produced).
    public static func steps(for format: ImageFormat, settings: OptimizationSettings) -> [any OptimizationStep] {
        var steps: [any OptimizationStep] = []

        if settings.resizeEnabled, format != .svg {
            steps.append(ResizeStep())
        }

        switch format {
        case .heic, .avif: return []
        case .png:
            if settings.lossyEnabled, settings.isEnabled(.pngquant), ToolRegistry.url(for: .pngquant) != nil {
                steps.append(PngquantStep())
            }
            if settings.isEnabled(.oxipng), ToolRegistry.url(for: .oxipng) != nil {
                steps.append(OxipngStep())
            }
        case .jpeg:
            let jpegliActive = settings.lossyEnabled
                && settings.isEnabled(.jpegli)
                && ToolRegistry.url(for: .cjpegli) != nil
            if jpegliActive {
                steps.append(CjpegliStep())
            }
            if settings.isEnabled(.jpegoptim), ToolRegistry.url(for: .jpegoptim) != nil,
               settings.lossyEnabled || settings.stripJPEGMetadata {
                // jpegli owns the lossy pass when active; jpegoptim then only
                // strips/optimizes losslessly instead of re-encoding again.
                steps.append(JpegoptimStep(lossyAllowed: !jpegliActive))
            }
            if settings.isEnabled(.jpegtran), ToolRegistry.url(for: .jpegtran) != nil {
                steps.append(JpegtranStep())
            }
        case .gif:
            if settings.isEnabled(.gifsicle), ToolRegistry.url(for: .gifsicle) != nil {
                steps.append(GifsicleStep())
            }
        case .svg:
            if settings.isEnabled(.svgMinifier) {
                steps.append(SVGMinifyStep())
            }
        case .webp:
            if settings.stripWebPMetadata && !settings.resizeEnabled { steps.append(WebPMetadataStep()) }
            if settings.isEnabled(.cwebp), ToolRegistry.url(for: .cwebp) != nil {
                steps.append(WebPRecompressStep())
            }
        }
        return steps
    }
}

public enum ChainRunner {
    public struct Outcome: Sendable {
        /// Best candidate produced by the chain, or nil when nothing beat the original.
        public let bestURL: URL?
        public let originalBytes: Int64
        public let bestBytes: Int64
    }

    public static func run(
        original: URL, format: ImageFormat, context: WorkContext,
        onStep: @Sendable @escaping (String) -> Void
    ) async throws -> Outcome {
        let bytes = original.fileSize
        let reference = format == .svg ? nil : ImageIOCodec.info(of: original)
        if format != .svg {
            guard let reference, reference.withinBudget, ContainerChecks.complete(original, format: format) else {
                throw ImageIOCodec.CodecError.unreadable
            }
        }
        var settings = context.settings
        let limit = settings.resizeEnabled ? settings.maxDimension : nil
        let resizing = (reference?.longest ?? 0) > (limit ?? Int.max)
        if resizing && (reference?.frameCount ?? 0) > 1 && format != .gif { throw ProcessingError.unsupported }
        if format == .webp && (reference?.frameCount ?? 0) > 1 { throw ProcessingError.unsupported }
        if !resizing { settings.resizeEnabled = false }
        if format == .png, (reference?.frameCount ?? 0) > 1 { settings.lossyEnabled = false }
        if resizing, format == .jpeg || format == .webp {
            settings.lossyEnabled = false
            settings.disabledTools.insert(.cwebp)
        }
        let steps = ChainBuilder.steps(for: format, settings: settings)
        guard !steps.isEmpty else { throw ProcessingError.unsupported }
        var best = original
        var bestSize = bytes
        var candidates: [(URL, Int64)] = []
        for (index, step) in steps.enumerated() {
            try Task.checkCancellation()
            onStep(step.name)
            let candidate = context.tempDir.appendingPathComponent("step-\(index).\(format.fileExtensions[0])")
            let stepContext = step.allowsDimensionChange ? context :
                WorkContext(settings: settings, tempDir: context.tempDir, format: format)
            guard try await step.produce(from: best, to: candidate, context: stepContext) else {
                if step.allowsDimensionChange { throw ProcessingError.unsupported }
                continue
            }
            if format == .jpeg, !resizing, let reference, reference.orientation != 1,
               ImageIOCodec.info(of: candidate)?.orientation != reference.orientation {
                try ImageIOCodec.restoreJPEGOrientation(reference.orientation, at: candidate)
            }
            let size = candidate.fileSize
            let stripJPEG = step is JpegoptimStep && settings.stripJPEGMetadata
            let stripPNG = step is OxipngStep && settings.stripPNGMetadata && candidates.isEmpty
            guard size > 0, size < bestSize || step.allowsDimensionChange || stripJPEG || stripPNG else { continue }
            if let reference {
                guard ImageFormat.detect(url: candidate) == format, let info = ImageIOCodec.info(of: candidate),
                      resizing || reference.orientation == info.orientation,
                      reference.matches(info, limit: limit),
                      ImageIOCodec.preservesAlpha(original, info: reference, output: info) else { throw ProcessingError.invalidOutput }
            }
            best = candidate
            bestSize = size
            candidates.append((candidate, size))
        }
        for (url, size) in candidates.reversed() {
            try Task.checkCancellation()
            guard format == .svg || ImageIOCodec.verifyDecodable(url) else { continue }
            if let reference, reference.frameCount > 1, !ImageIOCodec.sameAnimation(original, url) { continue }
            guard size < bytes || settings.makesCopy else {
                if resizing { throw ProcessingError.requiresCopy }
                continue
            }
            return Outcome(bestURL: url, originalBytes: bytes, bestBytes: size)
        }
        if !resizing, !settings.makesCopy && candidates.allSatisfy({ $0.1 >= bytes }) {
            return Outcome(bestURL: nil, originalBytes: bytes, bestBytes: bytes)
        }
        guard candidates.isEmpty && !resizing else { throw ProcessingError.invalidOutput }
        if settings.makesCopy && format != .svg && !ImageIOCodec.verifyDecodable(original) {
            throw ImageIOCodec.CodecError.unreadable
        }
        return Outcome(bestURL: nil, originalBytes: bytes, bestBytes: bytes)
    }
}
