import Foundation

/// A single verified output shared by the comparison window and Shortcuts.
public final class PreparedCopy: Sendable {
    public let original: URL
    public let output: URL
    public let originalBytes: Int64
    public let outputBytes: Int64
    public let settings: OptimizationSettings
    private let directory: URL
    private let sourceVersion: FileVersion
    private let outputVersion: FileVersion

    public init(url: URL, settings: OptimizationSettings) async throws {
        guard let request = FileCollector.collect(from: [url]).first, request.url == url.standardizedFileURL,
              let version = request.version else { throw ImageIOCodec.CodecError.unreadable }
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("hafifpix-preview-\(UUID())")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            var preview = settings
            preview.outputDirectory = folder
            preview.onlySmaller = false
            preview.writeCopy = true
            preview.convertRemovesOriginal = false
            let status = await JobExecutor.execute(request, settings: preview, cache: nil) { _ in }
            try Task.checkCancellation()
            switch status {
            case .converted(let old, let new, let result, _, _):
                output = result
                outputVersion = try FileVersion(result)
                originalBytes = old
                outputBytes = new
            case .failed(let reason), .skipped(let reason):
                throw NSError(domain: "HafifPix", code: 1, userInfo: [NSLocalizedDescriptionKey: reason])
            default: throw ProcessingError.unsupported
            }
            directory = folder
            sourceVersion = version
            original = request.url
            self.settings = settings
        } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    public func preview(using options: OptimizationSettings) async throws -> PreparedCopy {
        try sourceVersion.check(original)
        var next = options
        next.outputDirectory = settings.outputDirectory
        next.writeCopy = true
        next.convertRemovesOriginal = false
        let result = try await PreparedCopy(url: original, settings: next)
        try sourceVersion.check(original)
        return result
    }

    public func save() async throws -> URL {
        try settings.checkSavings(original: originalBytes, output: outputBytes)
        try outputVersion.check(output)
        return try FileReplacer.publish(output, for: original, directory: settings.outputDirectory,
                                        ext: output.pathExtension, version: sourceVersion, settings: settings)
    }
}
