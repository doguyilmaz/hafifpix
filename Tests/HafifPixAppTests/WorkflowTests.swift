import AppIntents
import Foundation
import ImageIO
import Testing
import HafifPixCore
@testable import HafifPixApp

struct WorkflowTests {
    @Test func intentReturnsAnIndependentFile() async throws {
        let action = OptimizeImageIntent()
        let source = Data("<svg><!-- description --><rect/></svg>".utf8)
        action.image = IntentFile(data: source, filename: "drawing.svg", type: .svg)
        let result = try await action.perform()
        let file = try #require(result.value)
        #expect(file.filename == "drawing-hafif.svg")
        #expect(file.data.count < source.count)
        #expect(ImageFormat.sniff(file.data) == .svg)
        #expect(action.image.data == source)
    }

    @Test func intentRejectsUnreadableData() async {
        let action = OptimizeImageIntent()
        action.image = IntentFile(data: Data("invalid".utf8), filename: "photo.png", type: .png)
        await #expect(throws: ImageIOCodec.CodecError.self) { _ = try await action.perform() }
    }

    @Test func intentConvertsHEICToPNG() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).heic")
        defer { try? FileManager.default.removeItem(at: file) }
        let context = try #require(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 256,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        try ImageIOCodec.encode(images: [try #require(context.makeImage())], to: .heic, quality: 80, output: file)
        let action = OptimizeImageIntent()
        action.image = IntentFile(data: try Data(contentsOf: file), filename: "trip.heic", type: .heic)
        let result = try await action.perform()
        let output = try #require(result.value)
        #expect(output.filename == "trip-hafif.png")
        #expect(ImageFormat.sniff(output.data) == .png)
        #expect(ImageFormat.detect(url: file) == .heic)
    }

    @Test func csvQuotesPathsAndEscapesFormulas() {
        let url = URL(fileURLWithPath: "/images/a,\"b.svg")
        var entry = AppModel.Entry(id: UUID(), url: url, format: .svg, originalBytes: 105, currentBytes: 99, jobID: JobID())
        let pending = entry
        entry.status = .failed("=1+2")
        let failure = entry
        entry.status = .converted(URL(fileURLWithPath: "/images/out.svg"))
        let csv = String(decoding: ResultsExport.csv([pending, failure, entry]), as: UTF8.self)
        #expect(csv.contains("\"/images/a,\"\"b.svg\",,failed,105,,\"'=1+2\""))
        #expect(csv.contains("\"/images/out.svg\",copied,105,99"))
        #expect(csv.split(whereSeparator: \.isNewline).count == 3)
    }

    @MainActor @Test func searchLimitsBothRerunAndClear() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        for name in ["blue", "red"] {
            try Data("<svg><!-- comment --><rect/></svg>".utf8).write(to: folder.appendingPathComponent(name + ".svg"))
        }
        let model = AppModel(settings: OptimizationSettings())
        model.add(urls: [folder])
        try await wait(model)
        #expect(model.totals.copied == 2)
        model.searchText = "BLUE-hafif"
        #expect(model.visibleEntries.map(\.name) == ["blue.svg"])
        #expect(model.visibleCount == 1 && model.visibleTotals.copied == 1)
        model.again()
        try await wait(model)
        #expect(fm.fileExists(atPath: folder.appendingPathComponent("blue-hafif-2.svg").path))
        #expect(!fm.fileExists(atPath: folder.appendingPathComponent("red-hafif-2.svg").path))
        #expect(model.visibleCount == 1 && model.visibleTotals.copied == 1)
        model.clear()
        #expect(model.entries.map(\.name) == ["red.svg"])
        #expect(model.totals.copied == 1 && !model.hasFilter)
        await model.shutdown()
    }

    @MainActor private func wait(_ model: AppModel) async throws {
        let limit = ContinuousClock.now + .seconds(5)
        while model.isBusy && .now < limit { try await Task.sleep(for: .milliseconds(10)) }
        try #require(!model.isBusy)
    }
}
