import Foundation

enum JobExecutor {
    private struct Candidate {
        let file: URL
        let ext: String
        let size: Int64
    }

    static func execute(_ request: JobRequest, settings: OptimizationSettings, cache: RevertCache?,
                        progress: @Sendable @escaping (String) -> Void) async -> JobStatus {
        let fm = FileManager.default
        let original = request.url
        let temp = fm.temporaryDirectory.appendingPathComponent("hafifpix-job-\(UUID())")
        defer { try? fm.removeItem(at: temp) }
        do {
            guard let version = request.version else { throw CocoaError(.fileReadUnknown) }
            try version.check(original)
            let modern = request.format == .heic || request.format == .avif
            let convert = settings.convertTarget != .none
            if !request.removeBackground {
                if convert && (request.format == .svg || request.format.rawValue == settings.convertTarget.rawValue) {
                    return .skipped(ProcessingError.unsupported.localizedDescription)
                }
                if request.format == .jpeg && request.pixels == 0 { throw ImageIOCodec.CodecError.unreadable }
                if request.hasAuxiliaryImages && !convert {
                    return .skipped(LC("JPEG contains auxiliary images. Choose another output format to save a copy."))
                }
                if modern && !convert { return .skipped(LC("Choose an output format first")) }
                if settings.resizeEnabled && (settings.maxDimension < 1 || request.format == .svg) {
                    return .skipped(ProcessingError.unsupported.localizedDescription)
                }
            }
            try fm.createDirectory(at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            let result: Candidate
            if request.removeBackground {
                progress(LC("Removing background"))
                let output = temp.appendingPathComponent("subject.png")
                try BackgroundRemover.removeBackground(from: original, output: output)
                result = Candidate(file: output, ext: "png", size: output.fileSize)
            } else {
                result = try await candidate(request, settings: settings, temp: temp, progress: progress)
            }
            try version.check(original)
            if settings.makesCopy || request.removeBackground {
                if !request.removeBackground {
                    do { try settings.checkSavings(original: version.size, output: result.size) }
                    catch { return .skipped(error.localizedDescription) }
                }
                let directory = try FileReplacer.destination(for: request, settings: settings)
                let output = try FileReplacer.publish(result.file, for: original, directory: directory,
                    suffix: request.removeBackground ? "-nobg-hafif" : "-hafif", ext: result.ext,
                    version: version, settings: settings)
                var removed = false
                var warning: String?
                if convert && !modern && !request.hasAuxiliaryImages && !request.removeBackground &&
                    settings.convertRemovesOriginal && result.size < version.size {
                    do {
                        try version.check(original)
                        try fm.trashItem(at: original, resultingItemURL: nil)
                        removed = true
                    } catch { warning = error.localizedDescription }
                }
                return .converted(originalBytes: version.size, newBytes: result.size, outputURL: output,
                                  removed: removed, warning: warning)
            }
            guard result.file != original, result.size < version.size else {
                return .alreadyOptimal(bytes: version.size)
            }
            try Task.checkCancellation()
            if let cache {
                try await cache.replace(original, with: result.file, settings: settings, expected: version)
            } else {
                try FileReplacer.replace(original: original, with: result.file, settings: settings, expected: version)
            }
            return .optimized(originalBytes: version.size, newBytes: result.size)
        } catch {
            if Task.isCancelled || error is CancellationError { return .cancelled }
            if case ProcessingError.unsupported = error { return .skipped(error.localizedDescription) }
            return .failed(message: error.localizedDescription)
        }
    }

    private static func candidate(_ request: JobRequest, settings: OptimizationSettings, temp: URL,
                                  progress: @Sendable @escaping (String) -> Void) async throws -> Candidate {
        let input = settings.convertTarget == .none ? nil : try ConvertPipeline.Input(request, settings: settings)
        let target = settings.targetKB.map { Int64(min(1_000_000, max(1, $0))) * 1000 }
        var search = target != nil && settings.lossyEnabled && settings.convertTarget != .png && request.format != .svg
        if search && settings.convertTarget == .none {
            switch request.format {
            case .webp: search = try !WebPRecompressStep().isLosslessWebP(request.url)
            case .png: search = settings.isEnabled(.pngquant) && ImageIOCodec.info(of: request.url)?.frameCount == 1
            default: break
            }
        }
        var low = 1
        var high = settings.convertTarget != .none ? settings.convertQuality : qualityLimit(request.format, settings)
        var best: (candidate: Candidate, directory: URL)?
        for attempt in 0..<(search ? 5 : 1) {
            try Task.checkCancellation()
            guard low <= high else { break }
            let quality = attempt == 0 ? high : (attempt == 4 && best == nil ? low : (low + high) / 2)
            var trial = settings
            if search {
                trial.jpegQuality = quality
                trial.pngQuality = quality
                trial.webpQuality = quality
                trial.gifQuality = quality
                trial.convertQuality = quality
            }
            let dir = temp.appendingPathComponent(String(attempt))
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
            let context = WorkContext(settings: trial, tempDir: dir, format: request.format)
            let candidate: Candidate
            if let input, let ext = trial.convertTarget.fileExtension {
                progress(LC("Converting to \(trial.convertTarget.displayName)"))
                let url = try await ConvertPipeline.convert(input, context: context)
                candidate = Candidate(file: url, ext: ext, size: url.fileSize)
            } else {
                let outcome = try await ChainRunner.run(original: request.url, format: request.format, context: context, onStep: progress)
                let ext = request.format.fileExtensions.contains(request.url.pathExtension.lowercased())
                    ? request.url.pathExtension : request.format.fileExtensions[0]
                candidate = Candidate(file: outcome.bestURL ?? request.url, ext: ext, size: outcome.bestBytes)
            }
            guard let target else { return candidate }
            if candidate.size <= target {
                if attempt == 0 { return candidate }
                if let previous = best { try? FileManager.default.removeItem(at: previous.directory) }
                best = (candidate, dir)
                low = quality + 1
            } else {
                try? FileManager.default.removeItem(at: dir)
                high = quality - 1
            }
        }
        guard let best else { throw ProcessingError.target }
        return best.candidate
    }

    private static func qualityLimit(_ format: ImageFormat, _ settings: OptimizationSettings) -> Int {
        switch format {
        case .png: settings.pngQuality
        case .jpeg: settings.jpegQuality
        case .gif: settings.gifQuality
        default: settings.webpQuality
        }
    }
}
