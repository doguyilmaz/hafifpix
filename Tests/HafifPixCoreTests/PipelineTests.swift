import Foundation
import Testing
import ImageIO
import UniformTypeIdentifiers
@testable import HafifPixCore

private final class Fixture {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    init() throws { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false) }
    deinit { try? FileManager.default.removeItem(at: dir) }

    func file(_ name: String, _ contents: String) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try Data(contents.utf8).write(to: url)
        return url
    }

    func image(_ name: String, orientation: Int = 1) throws -> URL {
        let url = dir.appendingPathComponent(name)
        let ctx = try #require(CGContext(data: nil, width: 120, height: 80, bitsPerComponent: 8, bytesPerRow: 480,
                                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 10, y: 5, width: 70, height: 50))
        let image = try #require(ctx.makeImage())
        try ImageIOCodec.encode(images: [image], to: name.hasSuffix(".png") ? .png : .jpeg, quality: 95,
                                output: url, metadata: [kCGImagePropertyOrientation: orientation])
        return url
    }
}

@Suite("Output policy")
struct PipelineTests {
    @Test func safeDefaultsAndLegacyMigration() throws {
        let defaults = OptimizationSettings()
        #expect(defaults.writeCopy && !defaults.lossyEnabled && !defaults.stripJPEGMetadata)
        #expect(defaults.effectiveConcurrency <= 3)
        let legacy = Data(#"{"jpegQuality":67,"level":1,"lossyEnabled":true,"backupMode":"sidecar"}"#.utf8)
        let saved = try SettingsStorage.decode(legacy)
        #expect(saved.jpegQuality == 67 && saved.lossyEnabled && saved.level == .normal)
        #expect(!saved.writeCopy && saved.backupMode == .sidecar)
        #expect(try SettingsStorage.decode(JSONEncoder().encode(defaults)) == defaults)
    }

    @Test func svgKeepsAccessibleTextAndSpaces() throws {
        let input = #"<svg xmlns="http://www.w3.org/2000/svg" aria-labelledby="a"><title id="a">Box</title><desc>Blue</desc><text><tspan>one</tspan> <tspan>two</tspan></text></svg>"#
        let data = try SVGMinifier.minify(Data(input.utf8))
        let output = String(decoding: data, as: UTF8.self)
        #expect(output.contains(#"<title id="a">Box</title>"#))
        #expect(output.contains("<desc>Blue</desc>"))
        #expect(output.contains("</tspan> <tspan>"))
    }

    @Test(arguments: ["photo.png", "photo.jpg"])
    func rejectsTruncation(_ name: String) throws {
        let fixture = try Fixture()
        let original = try fixture.image(name)
        let data = try Data(contentsOf: original)
        #expect(ImageIOCodec.verifyDecodable(original))
        for percent in [50, 85, 98] {
            try data.prefix(data.count * percent / 100).write(to: original)
            #expect(!ImageIOCodec.verifyDecodable(original))
        }
    }

    @Test func protectsJPEGGainMapDuringOptimizationAndConversion() async throws {
        let fixture = try Fixture()
        let original = fixture.dir.appendingPathComponent("hdr.jpg")
        let space = try #require(CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3))
        let flags = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue
            | CGBitmapInfo.byteOrder16Little.rawValue
        let ctx = try #require(CGContext(data: nil, width: 256, height: 256, bitsPerComponent: 16,
                                         bytesPerRow: 2048, space: space, bitmapInfo: flags))
        ctx.setFillColor(try #require(CGColor(colorSpace: space, components: [3, 1, 1, 1])))
        ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 240))
        let dest = try #require(CGImageDestinationCreateWithURL(original as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        let options = [kCGImageDestinationEncodeRequest: kCGImageDestinationEncodeToISOGainmap] as CFDictionary
        CGImageDestinationAddImage(dest, try #require(ctx.makeImage()), options)
        try #require(CGImageDestinationFinalize(dest))
        let source = try #require(CGImageSourceCreateWithURL(original as CFURL, nil))
        try #require(CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeISOGainMap) != nil)
        let bytes = try Data(contentsOf: original)
        let request = JobRequest(url: original, format: .jpeg)
        try #require(request.hasAuxiliaryImages)
        var settings = OptimizationSettings()
        for copy in [true, false] {
            settings.writeCopy = copy
            let result = await JobExecutor.execute(request, settings: settings, cache: nil) { _ in }
            guard case .skipped = result else { Issue.record("Expected protected JPEG to be skipped"); return }
        }
        settings.convertTarget = .png
        settings.convertRemovesOriginal = true
        settings.resizeEnabled = true
        settings.maxDimension = 32
        let result = await JobExecutor.execute(request, settings: settings, cache: nil) { _ in }
        guard case .converted(let old, let new, let output, let removed, _) = result else {
            Issue.record("Expected a separate conversion")
            return
        }
        #expect(new < old)
        #expect(!removed)
        #expect(ImageIOCodec.verifyDecodable(output))
        #expect(try Data(contentsOf: original) == bytes)
    }

    @Test func rejectsBadPNGChecksum() throws {
        let fixture = try Fixture()
        let original = try fixture.image("a.png")
        var data = try Data(contentsOf: original)
        data[data.count - 1] ^= 1
        try data.write(to: original)
        #expect(!ImageIOCodec.verifyDecodable(original))
    }

    @Test func extendedWebPReadsWholeChunks() {
        let payload = Data("ICCP".utf8) + Data([0, 8, 0, 0]) + Data(repeating: 0, count: 2048)
        let bytes = Data("RIFF".utf8) + Data([20, 8, 0, 0]) + Data("WEBP".utf8) + payload
            + Data("VP8L".utf8) + Data([0, 0, 0, 0])
        #expect(ContainerChecks.webPCodec(bytes) == "VP8L")
        #expect(ContainerChecks.webPCodec(bytes.dropLast()) == nil)
    }

    @Test func collisionIsAtomic() async throws {
        let fixture = try Fixture()
        let original = try fixture.file("sample.jpg", "new")
        let other = try fixture.file("sample-hafif.jpg", "existing")
        let version = try FileVersion(original)
        let urls = try await withThrowingTaskGroup(of: URL.self) { group in
            for _ in 0..<8 {
                group.addTask { try FileReplacer.publish(original, for: original, ext: "jpg", version: version) }
            }
            var outputs = Set<URL>()
            for try await output in group { outputs.insert(output) }
            return outputs
        }
        #expect(urls.count == 8)
        #expect(try Data(contentsOf: other) == Data("existing".utf8))
    }

    @Test func exclusiveReservationNeverReusesAnExistingFile() throws {
        let fixture = try Fixture()
        let staged = try fixture.file("staged.png", "candidate")
        let occupied = try fixture.file("photo.png", "existing")
        let available = fixture.dir.appendingPathComponent("other.png")
        #expect(try !FileReplacer.publishReserved(staged, at: occupied))
        #expect(try Data(contentsOf: occupied) == Data("existing".utf8))
        #expect(try FileReplacer.publishReserved(staged, at: available))
        #expect(try Data(contentsOf: available) == Data("candidate".utf8))
        let failed = fixture.dir.appendingPathComponent("incomplete.png")
        #expect(throws: POSIXError.self) { try FileReplacer.publishReserved(staged, at: failed) }
        #expect(!FileManager.default.fileExists(atPath: failed.path))
    }

    @Test func repeatBackupKeepsOldVersions() throws {
        let fixture = try Fixture()
        let original = try fixture.file("item.png", "source")
        let backup = try fixture.file("item.orig.png", "earlier")
        let result = try fixture.file("copy.png", "copy")
        var settings = OptimizationSettings()
        settings.backupMode = .sidecar
        try FileReplacer.replace(original: original, with: result, settings: settings)
        #expect(try Data(contentsOf: backup) == Data("earlier".utf8))
        #expect(try Data(contentsOf: fixture.dir.appendingPathComponent("item.orig-2.png")) == Data("source".utf8))
    }

    @Test func scansExcludeGeneratedFilesAndSymlinks() throws {
        let fixture = try Fixture()
        let svg = "<svg width=\"12\"/>"
        let original = try fixture.file("drawing.svg", svg)
        let copy = try fixture.file("drawing-hafif-2.svg", svg)
        _ = try fixture.file("drawing.orig-2.svg", svg)
        _ = try fixture.file("drawing.orig.svg", svg)
        try FileManager.default.createSymbolicLink(at: fixture.dir.appendingPathComponent("alias.svg"), withDestinationURL: original)
        #expect(FileCollector.collect(from: [fixture.dir]).map(\.url) == [original])
        #expect(FileCollector.collect(from: [copy]).count == 1)
        #expect(FileCollector.collect(from: [fixture.dir, copy]).map(\.url) == [original, copy])
    }

    @Test func externalEditsBlockReplaceAndUndo() async throws {
        let fixture = try Fixture()
        let original = try fixture.file("item.png", "original")
        let result = try fixture.file("copy.png", "after")
        let cache = RevertCache()
        let version = try FileVersion(original)
        try await cache.replace(original, with: result, settings: .init(), expected: version)
        #expect(await cache.original(original) != nil)
        _ = try fixture.file("item.png", "external")
        #expect(throws: WriteError.self) {
            try FileReplacer.replace(original: original, with: result, settings: .init(), expected: version)
        }
        await #expect(throws: WriteError.self) { try await cache.revert(original) }
        #expect(try Data(contentsOf: original) == Data("external".utf8))
        await cache.cleanup()
    }

    @Test func copyAndOverwriteStayDistinct() async throws {
        let fixture = try Fixture()
        let original = try fixture.file("item.svg", "<svg xmlns=\"http://www.w3.org/2000/svg\"><!--hello--><rect/></svg>")
        let before = try Data(contentsOf: original)
        let request = JobRequest(url: original, format: .svg)
        let copy = await JobExecutor.execute(request, settings: .init(), cache: nil) { _ in }
        guard case .converted(_, _, let url, false, nil) = copy else { Issue.record("Copy failed"); return }
        #expect(url.lastPathComponent == "item-hafif.svg")
        #expect(try Data(contentsOf: original) == before)
        var settings = OptimizationSettings()
        settings.writeCopy = false
        let cache = RevertCache()
        let status = await JobExecutor.execute(request, settings: settings, cache: cache) { _ in }
        guard case .optimized = status else { Issue.record("Overwrite failed"); return }
        #expect(try Data(contentsOf: original) != before)
        _ = try await cache.revert(original)
        #expect(try Data(contentsOf: original) == before)
        await cache.cleanup()
    }

    @Test(arguments: Array(1...8))
    func jpegOrientation(_ orientation: Int) async throws {
        let fixture = try Fixture()
        let original = try fixture.image("oriented.jpg", orientation: orientation)
        let info = try #require(ImageIOCodec.info(of: original))
        #expect(info.width == (orientation >= 5 ? 80 : 120))
        if ToolRegistry.url(for: .jpegtran) != nil {
            let request = JobRequest(url: original, format: .jpeg)
            let status = await JobExecutor.execute(request, settings: .init(), cache: nil) { _ in }
            guard case .converted(_, _, let url, _, _) = status else { Issue.record("No JPEG output"); return }
            #expect(ImageIOCodec.info(of: url)?.orientation == orientation)
        }
    }

    @Test func cancelBeforeLaunchDoesNotWrite() async throws {
        let fixture = try Fixture()
        let url = try fixture.file("a.svg", "<svg><!-- comment --></svg>")
        let request = JobRequest(url: url, format: .svg)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await JobExecutor.execute(request, settings: .init(), cache: nil) { _ in }
        }
        #expect(await task.value == .cancelled)
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.dir.path) == ["a.svg"])
    }

    @Test func boundedProcessDiagnostics() async throws {
        let result = try await ProcessRunner.run(URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "head -c 131072 /dev/zero >&2"])
        #expect(result.stderr.count == 16_384)
        #expect(result.exitCode == 0)
    }

    @Test func previewCommitsExactlyTheReviewedFile() async throws {
        let fixture = try Fixture()
        let original = try fixture.file("item.svg", "<svg><!-- note --><rect/></svg>")
        let draft = try await PreparedCopy(url: original, settings: .init())
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.dir.path) == ["item.svg"])
        let expected = try Data(contentsOf: draft.output)
        let saved = try await draft.save()
        #expect(try Data(contentsOf: saved) == expected)
        _ = try fixture.file("item.svg", "changed")
        await #expect(throws: WriteError.self) { try await draft.save() }
    }

    @Test func sameTargetDoesNotRewriteMixedInputs() async throws {
        let fixture = try Fixture()
        let original = try fixture.file("item.svg", "<svg><!-- note --><rect/></svg>")
        let version = try FileVersion(original)
        var settings = OptimizationSettings()
        settings.convertTarget = .webp
        settings.writeCopy = false
        let status = await JobExecutor.execute(JobRequest(url: original, format: .svg), settings: settings, cache: nil) { _ in }
        guard case .skipped = status else { Issue.record("Expected a skipped SVG"); return }
        #expect(try FileVersion(original) == version)
    }

    @Test func repeatedCopyDoesNotAccumulateSuffixes() throws {
        let fixture = try Fixture()
        let original = try fixture.file("item-hafif.png", "first")
        let result = try FileReplacer.publish(original, for: original, ext: "png", version: FileVersion(original))
        #expect(result.lastPathComponent == "item-hafif-2.png")
    }

    @Test func stripKeepsOrientation() async throws {
        guard ToolRegistry.url(for: .jpegoptim) != nil else { return }
        let fixture = try Fixture()
        let original = try fixture.image("angle.jpg", orientation: 6)
        var settings = OptimizationSettings()
        settings.stripJPEGMetadata = true
        let draft = try await PreparedCopy(url: original, settings: settings)
        #expect(ImageIOCodec.info(of: draft.output)?.orientation == 6)
    }

    @Test func losslessWebPCopy() async throws {
        guard ToolRegistry.url(for: .cwebp) != nil else { return }
        let fixture = try Fixture()
        let original = try fixture.image("a.png")
        var settings = OptimizationSettings()
        settings.convertTarget = .webp
        let draft = try await PreparedCopy(url: original, settings: settings)
        #expect(try WebPRecompressStep().isLosslessWebP(draft.output))
    }

    @Test func stripWebPDoesNotReencodeLossyPixels() async throws {
        guard ToolRegistry.url(for: .cwebp) != nil else { return }
        let fixture = try Fixture()
        let original = try fixture.image("photo.jpg")
        let encoded = fixture.dir.appendingPathComponent("photo.webp")
        var settings = OptimizationSettings()
        settings.lossyEnabled = true
        try await WebPRecompressStep.encode(original, encoded, settings: settings, lossless: false, quality: 80, resize: nil)
        func pixels(_ url: URL) throws -> Data {
            let data = try Data(contentsOf: url)
            var result = Data()
            _ = ContainerChecks.webPCodec(data) { tag, range in
                if tag == "VP8 " { result = data.subdata(in: range) }
            }
            return result
        }
        let originalPixels = try pixels(encoded)
        #expect(!originalPixels.isEmpty)
        settings.lossyEnabled = false
        settings.stripWebPMetadata = true
        let draft = try await PreparedCopy(url: encoded, settings: settings)
        #expect(try pixels(draft.output) == originalPixels)
        #expect(try Data(contentsOf: draft.output).range(of: Data("EXIF".utf8)) == nil)
    }

    @Test func animatedConversionHonorsSizeAndTiming() async throws {
        guard ToolRegistry.url(for: .gif2webp) != nil, ToolRegistry.url(for: .gifsicle) != nil else { return }
        let fixture = try Fixture()
        let original = fixture.dir.appendingPathComponent("a.gif")
        let gif = try #require(CGImageDestinationCreateWithURL(original as CFURL, "com.compuserve.gif" as CFString, 2, nil))
        CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for index in 0...1 {
            let context = try #require(CGContext(data: nil, width: 120, height: 80, bitsPerComponent: 8, bytesPerRow: 480,
                                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.setFillColor(CGColor(red: CGFloat(index), green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
            CGImageDestinationAddImage(gif, try #require(context.makeImage()),
                [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: index == 0 ? 0.08 : 0.14]] as CFDictionary)
        }
        #expect(CGImageDestinationFinalize(gif))
        var settings = OptimizationSettings()
        settings.convertTarget = .webp
        settings.resizeEnabled = true
        settings.maxDimension = 60
        let draft = try await PreparedCopy(url: original, settings: settings)
        let info = try #require(ImageIOCodec.info(of: draft.output))
        #expect(info.width == 60 && info.height == 40 && info.frameCount == 2)
        #expect(ImageIOCodec.sameAnimation(original, draft.output))
    }

    @Test func trashFailureKeepsSourceAndExistingNeighbor() throws {
        let fixture = try Fixture()
        let original = try fixture.file("photo.png", "original data")
        let neighbor = try fixture.file("photo (original).png", "existing file")
        let candidate = try fixture.file("tmp.png", "new")
        var settings = OptimizationSettings()
        settings.backupMode = .trash
        let expected = try FileVersion(original)
        #expect(throws: CocoaError.self) {
            try FileReplacer.replace(original: original, with: candidate, settings: settings, expected: expected) { staged in
                #expect(staged.deletingLastPathComponent() != fixture.dir)
                #expect(try Data(contentsOf: staged) == Data("original data".utf8))
                throw CocoaError(.fileWriteNoPermission)
            }
        }
        #expect(try FileVersion(original) == expected)
        #expect(try Data(contentsOf: neighbor) == Data("existing file".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.dir.path).count == 3)
    }

    @Test func folderExportRejectsSymlinkAndSkipsNestedDestination() async throws {
        let fixture = try Fixture()
        let fm = FileManager.default
        let source = fixture.dir.appendingPathComponent("source")
        let output = source.appendingPathComponent("export")
        let outside = fixture.dir.appendingPathComponent("outside")
        let nested = source.appendingPathComponent("icons")
        for url in [nested, output, outside] { try fm.createDirectory(at: url, withIntermediateDirectories: true) }
        let svg = Data("<svg><!-- a --><rect/></svg>".utf8)
        try svg.write(to: nested.appendingPathComponent("logo.svg"))
        try svg.write(to: output.appendingPathComponent("existing.svg"))
        try fm.createSymbolicLink(at: output.appendingPathComponent("icons"), withDestinationURL: outside)
        let scan = FileCollector.scan([source], excluding: output)
        #expect(scan.requests.count == 1)
        let request = try #require(scan.requests.first)
        var settings = OptimizationSettings()
        settings.outputDirectory = output
        settings.keepFolders = true
        let result = await JobExecutor.execute(request, settings: settings, cache: nil) { _ in }
        guard case .failed = result else { Issue.record("Expected unsafe folder rejection"); return }
        #expect(try fm.contentsOfDirectory(atPath: outside.path).isEmpty)
    }

    @Test func smallerOnlyDoesNotPublishAnUnchangedCopy() async throws {
        let fixture = try Fixture()
        let original = try fixture.file("art.svg", "<svg><rect/></svg>")
        var settings = OptimizationSettings()
        settings.onlySmaller = true
        let request = JobRequest(url: original, format: .svg)
        let result = await JobExecutor.execute(request, settings: settings, cache: nil) { _ in }
        guard case .skipped = result else { Issue.record("Expected skip"); return }
        let draft = try await PreparedCopy(url: original, settings: settings)
        await #expect(throws: ProcessingError.self) { try await draft.save() }
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.dir.path) == ["art.svg"])
    }

    @Test func unreachableTargetPreservesSource() async throws {
        let fixture = try Fixture()
        let input = try fixture.file("art.svg", "<svg><text>" + String(repeating: "a", count: 1200) + "</text></svg>")
        let before = try FileVersion(input)
        var settings = OptimizationSettings()
        settings.targetKB = 1
        settings.writeCopy = false
        let result = await JobExecutor.execute(JobRequest(url: input, format: .svg), settings: settings, cache: nil) { _ in }
        guard case .failed = result else { Issue.record("Expected a target failure"); return }
        #expect(try FileVersion(input) == before)
    }

    @Test func transparentBackgroundPreservesDarkSubject() throws {
        let fixture = try Fixture()
        let input = fixture.dir.appendingPathComponent("dark.png")
        let output = fixture.dir.appendingPathComponent("subject.png")
        let context = try #require(CGContext(data: nil, width: 24, height: 24, bitsPerComponent: 8, bytesPerRow: 96,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 6, y: 6, width: 12, height: 12))
        try ImageIOCodec.encode(images: [try #require(context.makeImage())], to: .png, quality: 100, output: input)
        try BackgroundRemover.removeBackground(from: input, output: output)
        let source = try #require(CGImageSourceCreateWithURL(output as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        context.clear(CGRect(x: 0, y: 0, width: 24, height: 24))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 24, height: 24))
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        #expect(pixels[3] == 0)
        #expect(pixels[(12 * 24 + 12) * 4 + 3] == 255)
    }

    @Test func timeoutEndsProcess() async {
        await #expect(throws: ProcessError.self) {
            try await ProcessRunner.run(URL(fileURLWithPath: "/bin/sleep"), arguments: ["10"], timeout: .milliseconds(100))
        }
    }
}

extension PipelineTests {
    @Test func savedProfilesNeverRestoreDangerousOptions() throws {
        var original = OptimizationSettings()
        original.apply(.web)
        original.outputDirectory = URL(fileURLWithPath: "/old")
        original.writeCopy = false
        original.convertRemovesOriginal = true
        original.resizeEnabled = true
        original.maxDimension = 1920
        original.targetKB = 120
        original.onlySmaller = true
        original.minimumSavingsPercent = 7
        let profile = try #require(SavedProfile(name: "  Blog  ", settings: original))
        #expect(profile.named("blog"))
        #expect(SavedProfile(name: " ", settings: original) == nil)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        SavedProfile.save([profile], to: defaults)
        var current = OptimizationSettings()
        current.maxConcurrentJobs = 2
        current.outputDirectory = URL(fileURLWithPath: "/new")
        let restored = try #require(SavedProfile.load(from: defaults).first?.applying(to: current))
        #expect(restored.convertTarget == .webp && restored.maxDimension == 1920 && restored.resizeEnabled)
        #expect(restored.outputDirectory == current.outputDirectory && restored.maxConcurrentJobs == 2)
        #expect(restored.writeCopy && !restored.convertRemovesOriginal)
        #expect(restored.targetKB == 120 && restored.minimumSavingsPercent == 7)
    }

    @Test func savingsRoundUpAndAlsoApplyToPreparedCopies() async throws {
        var settings = OptimizationSettings()
        settings.onlySmaller = true
        settings.minimumSavingsPercent = 10
        try settings.checkSavings(original: 100, output: 90)
        #expect(throws: ProcessingError.self) { try settings.checkSavings(original: 101, output: 91) }
        let fixture = try Fixture()
        let url = try fixture.file("a.svg", "<svg><!-- note --><rect/></svg>")
        settings.minimumSavingsPercent = 99
        let preview = try await PreparedCopy(url: url, settings: settings)
        await #expect(throws: ProcessingError.self) { _ = try await preview.save() }
        let status = await JobExecutor.execute(JobRequest(url: url, format: .svg), settings: settings, cache: nil) { _ in }
        guard case .skipped = status else { Issue.record("Unexpected result: \(status)"); return }
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.dir.path) == ["a.svg"])
    }

    @Test func pausedJobsWaitAndCanBeCancelled() async throws {
        let fixture = try Fixture()
        let first = try fixture.file("a.svg", "<svg><!-- note --><rect/></svg>")
        let second = try fixture.file("b.svg", "<svg><!-- note --><rect/></svg>")
        let jobs = FileCollector.collect(from: [first, second])
        let engine = OptimizationEngine(undo: false) { _ in }
        await engine.setPaused(true)
        await engine.enqueue(jobs, settings: OptimizationSettings())
        #expect(await engine.isBusy)
        await engine.cancel([jobs[0].id])
        #expect(await engine.isBusy)
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.dir.path).count == 2)
        await engine.setPaused(false)
        let deadline = ContinuousClock.now + .seconds(5)
        while await engine.isBusy && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        await engine.shutdown()
        #expect(!FileManager.default.fileExists(atPath: fixture.dir.appendingPathComponent("a-hafif.svg").path))
        #expect(FileManager.default.fileExists(atPath: fixture.dir.appendingPathComponent("b-hafif.svg").path))
    }

    @Test func jpegConversionNeedsConsentAndPreservesTheSource() async throws {
        let fixture = try Fixture()
        let file = try fixture.image("input.png")
        let bytes = try Data(contentsOf: file)
        var options = OptimizationSettings()
        options.convertTarget = .jpeg
        let request = JobRequest(url: file, format: .png)
        let denied = await JobExecutor.execute(request, settings: options, cache: nil) { _ in }
        guard case .failed = denied else { Issue.record("Expected lossy opt-in"); return }
        options.lossyEnabled = true
        options.maxDimension = 60
        options.resizeEnabled = true
        let result = await JobExecutor.execute(request, settings: options, cache: nil) { _ in }
        guard case .converted(_, _, let output, _, _) = result else { Issue.record("Unexpected result: \(result)"); return }
        #expect(output.lastPathComponent == "input-hafif.jpg")
        #expect(ImageFormat.detect(url: output) == .jpeg)
        #expect(ImageIOCodec.info(of: output)?.longest == 60)
        #expect(try Data(contentsOf: file) == bytes)
    }
}

extension PipelineTests {
    @Test func alternatePreviewKeepsTheChosenDestinationAndRechecksTheSource() async throws {
        let fixture = try Fixture()
        let original = try fixture.image("input.png")
        let directory = fixture.dir.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        var settings = OptimizationSettings()
        settings.outputDirectory = directory
        settings.lossyEnabled = true
        settings.convertTarget = .jpeg
        let preview = try await PreparedCopy(url: original, settings: settings)
        settings.outputDirectory = nil
        settings.convertRemovesOriginal = true
        settings.resizeEnabled = true
        settings.maxDimension = 40
        let revised = try await preview.preview(using: settings)
        let result = try await revised.save()
        #expect(result.path == directory.appendingPathComponent("input-hafif.jpg").path)
        #expect(try Data(contentsOf: result) == Data(contentsOf: revised.output))
        #expect(ImageIOCodec.info(of: result)?.longest == 40)
        #expect(ImageIOCodec.info(of: original)?.longest == 120)
        try Data("updated".utf8).write(to: original)
        await #expect(throws: WriteError.self) { _ = try await preview.preview(using: settings) }
    }

    @Test func jpegDoesNotDiscardTransparency() async throws {
        let fixture = try Fixture()
        let file = fixture.dir.appendingPathComponent("alpha.png")
        let ctx = try #require(CGContext(data: nil, width: 48, height: 48, bitsPerComponent: 8, bytesPerRow: 192,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.clear(CGRect(x: 0, y: 0, width: 48, height: 48))
        try ImageIOCodec.encode(images: [try #require(ctx.makeImage())], to: .png, quality: 100, output: file)
        var options = OptimizationSettings()
        options.lossyEnabled = true
        options.convertTarget = .jpeg
        options.convertRemovesOriginal = true
        let status = await JobExecutor.execute(JobRequest(url: file, format: .png), settings: options, cache: nil) { _ in }
        #expect(status == .failed(message: ProcessingError.transparentJPEG.localizedDescription))
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.dir.path) == ["alpha.png"])
    }

    @Test func profileUpdatesPreserveUnrecognizedSettings() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let profile = try #require(SavedProfile(name: "Poster", settings: OptimizationSettings()))
        SavedProfile.save([profile], to: defaults)
        let key = "profiles.v1"
        let data = try #require(defaults.data(forKey: key))
        var objects = try #require(JSONSerialization.jsonObject(with: data) as? [[String: String]])
        objects[0]["options"] = Data("unknown".utf8).base64EncodedString()
        defaults.set(try JSONSerialization.data(withJSONObject: objects), forKey: key)
        #expect(SavedProfile.load(from: defaults).isEmpty)
        let next = try #require(SavedProfile(name: "Icon", settings: OptimizationSettings()))
        SavedProfile.save([next], to: defaults)
        let updated = try #require(defaults.data(forKey: key))
        #expect(try JSONDecoder().decode([SavedProfile].self, from: updated).count == 2)
        #expect(SavedProfile.load(from: defaults).map(\.name) == ["Icon"])
    }
}
