import Foundation

/// Remove metadata without touching compressed pixels, including lossy sources in Safe mode.
struct WebPMetadataStep: OptimizationStep {
    let name = "WebP"

    func produce(from input: URL, to output: URL, context: WorkContext) async throws -> Bool {
        let data = try Data(contentsOf: input, options: .mappedIfSafe)
        var ranges: [Range<Int>] = []
        let codec = ContainerChecks.webPCodec(data) { tag, range in
            if tag == "EXIF" || tag == "XMP " { ranges.append(range) }
        }
        guard codec != nil else { throw ProcessingError.invalidOutput }
        guard !ranges.isEmpty else { return false }
        guard ImageIOCodec.info(of: input)?.orientation == 1 else { throw ProcessingError.orientation }
        guard data.count >= 30, data[12..<16].elementsEqual("VP8X".utf8) else {
            throw ProcessingError.invalidOutput
        }
        var clean = Data()
        clean.reserveCapacity(data.count - ranges.reduce(0) { $0 + $1.count })
        var start = 0
        for range in ranges {
            clean.append(data[start..<range.lowerBound])
            start = range.upperBound
        }
        clean.append(data[start...])
        clean[20] &= ~0x0c // Clear EXIF and XMP flags, retaining ICC and alpha.
        var size = UInt32(clean.count - 8).littleEndian
        withUnsafeBytes(of: &size) { clean.replaceSubrange(4..<8, with: $0) }
        try clean.write(to: output)
        return true
    }
}

public struct WebPRecompressStep: OptimizationStep {
    public let name = "cwebp"
    public init() {}

    public func produce(from input: URL, to output: URL, context: WorkContext) async throws -> Bool {
        guard let info = ImageIOCodec.info(of: input), info.frameCount == 1 else { return false }
        let lossless = try isLosslessWebP(input)
        guard lossless || context.settings.lossyEnabled else { return false }
        try await Self.encode(input, output, settings: context.settings, lossless: lossless,
                              quality: context.settings.webpQuality, resize: nil)
        return true
    }

    func isLosslessWebP(_ url: URL) throws -> Bool {
        ContainerChecks.webPCodec(try Data(contentsOf: url, options: .mappedIfSafe)) == "VP8L"
    }

    static func encode(_ input: URL, _ output: URL, settings: OptimizationSettings,
                       lossless: Bool, quality: Int, resize: Int?) async throws {
        let tool = try ToolRegistry.require(.cwebp)
        let effort = [3, 5, 7, 9][settings.level.rawValue]
        var args = lossless ? ["-z", String(effort), "-exact"] : ["-q", String(quality), "-m", settings.webPMethod]
        if let resize, let info = ImageIOCodec.info(of: input), info.longest > resize {
            args += ["-resize", info.pixelWidth >= info.pixelHeight ? String(resize) : "0",
                     info.pixelWidth < info.pixelHeight ? String(resize) : "0"]
        }
        args += ["-metadata", settings.stripWebPMetadata ? "icc" : "all", "-quiet", input.path, "-o", output.path]
        let result = try await ProcessRunner.run(tool, arguments: args)
        guard result.exitCode == 0 else {
            throw ProcessError.failed(tool: "cwebp", exitCode: result.exitCode, stderr: result.stderrText)
        }
    }
}
