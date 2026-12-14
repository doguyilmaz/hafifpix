import Foundation
import UniformTypeIdentifiers

/// Optional pre-pass: fit the image inside settings.maxDimension before the
/// compressors run. GIFs go through gifsicle to preserve animation.
public struct ResizeStep: OptimizationStep {
    public let name = "resize"
    public let allowsDimensionChange = true

    public init() {}

    public func produce(from input: URL, to output: URL, context: WorkContext) async throws -> Bool {
        let maxDimension = context.settings.maxDimension
        guard maxDimension > 0 else { return false }

        switch context.format {
        case .png:
            return try ImageIOCodec.resize(input, maxDimension: maxDimension, to: .png, quality: 100, output: output, keepMetadata: !context.settings.stripPNGMetadata)
        case .jpeg:
            return try ImageIOCodec.resize(input, maxDimension: maxDimension, to: .jpeg, quality: context.settings.lossyEnabled ? context.settings.jpegQuality : 100, output: output, keepMetadata: !context.settings.stripJPEGMetadata)
        case .gif:
            return try await resizeGIF(input, maxDimension: maxDimension, output: output)
        case .webp:
            return try await resizeWebP(input, maxDimension: maxDimension, output: output, context: context)
        case .svg, .heic, .avif:
            return false
        }
    }

    private func resizeGIF(_ input: URL, maxDimension: Int, output: URL) async throws -> Bool {
        guard let info = ImageIOCodec.info(of: input),
              max(info.pixelWidth, info.pixelHeight) > maxDimension else {
            return false
        }
        let tool = try ToolRegistry.require(.gifsicle)
        let args = ["--resize-fit", "\(maxDimension)x\(maxDimension)", "-o", output.path, input.path]
        let result = try await ProcessRunner.run(tool, arguments: args)
        guard result.exitCode == 0 else {
            throw ProcessError.failed(tool: name, exitCode: result.exitCode, stderr: result.stderrText)
        }
        return FileManager.default.fileExists(atPath: output.path)
    }

    private func resizeWebP(_ input: URL, maxDimension: Int, output: URL, context: WorkContext) async throws -> Bool {
        guard let info = ImageIOCodec.info(of: input), info.frameCount == 1,
              max(info.pixelWidth, info.pixelHeight) > maxDimension else {
            return false
        }
        guard info.orientation == 1 || !context.settings.stripWebPMetadata else { throw ProcessingError.orientation }
        let lossless = try !context.settings.lossyEnabled || WebPRecompressStep().isLosslessWebP(input)
        try await WebPRecompressStep.encode(input, output, settings: context.settings, lossless: lossless,
                                            quality: context.settings.webpQuality, resize: maxDimension)
        return true
    }
}
