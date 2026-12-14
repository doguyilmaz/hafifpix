import Foundation
import CoreGraphics
import Testing
import HafifPixCore
@testable import HafifPixApp

@MainActor
struct AppModelTests {
    private func waitForIdle(_ model: AppModel) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while model.isBusy && .now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(!model.isBusy)
    }

    @Test func retryRespectsFilterAndCopyPolicy() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let good = folder.appendingPathComponent("good.svg")
        let bad = folder.appendingPathComponent("bad.svg")
        let data = Data("<svg><!-- extra --><rect/></svg>".utf8)
        try data.write(to: good)
        try Data("<svg><broken>".utf8).write(to: bad)
        var settings = OptimizationSettings()
        settings.writeCopy = false
        let model = AppModel(settings: settings)
        model.add(urls: [good, bad], copiesOnly: true)
        try await waitForIdle(model)
        #expect(model.totals.copied == 1)
        #expect(model.totals.failed == 1)
        model.failuresOnly = true
        try data.write(to: bad)
        model.again()
        try await waitForIdle(model)
        #expect(model.totals.copied == 2)
        #expect(model.totals.failed == 0)
        #expect(try Data(contentsOf: bad) == data)
        #expect(try Data(contentsOf: good) == data)
        #expect(try fm.contentsOfDirectory(atPath: folder.path).count == 4)
        model.clear()
        #expect(model.entries.count == 2)
        #expect(!model.failuresOnly)
        model.clear()
        #expect(model.entries.isEmpty && model.filenameCounts.isEmpty)
        await model.shutdown()
    }

    @Test func savingACopyKeepsUndoForPreviousOverwrite() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let file = folder.appendingPathComponent("icon.svg")
        let data = Data("<svg><!-- extra --><rect/></svg>".utf8)
        try data.write(to: file)
        var settings = OptimizationSettings()
        settings.writeCopy = false
        let model = AppModel(settings: settings)
        model.add(urls: [file])
        try await waitForIdle(model)
        let entry = try #require(model.entries.first)
        #expect(entry.canRevert)
        #expect(try Data(contentsOf: file) != data)
        model.add(urls: [file], copiesOnly: true)
        try await waitForIdle(model)
        #expect(model.totals.copied == 1 && model.entry(entry.id)?.canRevert == true)
        model.revert(entryID: entry.id)
        try await waitForIdle(model)
        #expect(try Data(contentsOf: file) == data)
        await model.shutdown()
    }

    @Test func backgroundRemovalKeepsTheSourceSubfolder() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let nested = folder.appendingPathComponent("icons")
        let output = folder.appendingPathComponent("out")
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        try fm.createDirectory(at: output, withIntermediateDirectories: false)
        let file = nested.appendingPathComponent("badge.png")
        let context = try #require(CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 160,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 10, y: 10, width: 20, height: 20))
        try ImageIOCodec.encode(images: [try #require(context.makeImage())], to: .png, quality: 100, output: file)
        var settings = OptimizationSettings()
        settings.outputDirectory = output
        settings.keepFolders = true
        let model = AppModel(settings: settings)
        model.add(urls: [folder])
        try await waitForIdle(model)
        let entry = try #require(model.entries.first)
        model.removeBackground(entryIDs: [entry.id])
        try await waitForIdle(model)
        let result = output.appendingPathComponent("icons/badge-nobg-hafif.png")
        #expect(model.entry(entry.id)?.resultURL == result)
        #expect(ImageIOCodec.verifyDecodable(result))
        await model.shutdown()
    }

    @Test func clearCannotHideAnActiveJob() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let finished = folder.appendingPathComponent("finished.svg")
        let queued = folder.appendingPathComponent("queued.svg")
        let image = Data("<svg><!-- extra --><rect/></svg>".utf8)
        try image.write(to: finished)
        try image.write(to: queued)
        let model = AppModel(settings: OptimizationSettings())
        model.add(urls: [finished])
        try await waitForIdle(model)
        try #require(model.totals.copied == 1)

        model.togglePause()
        model.add(urls: [queued])
        let deadline = ContinuousClock.now + .seconds(10)
        while model.scanCount > 0 && .now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(model.totals.active == 1)
        model.clear()
        #expect(model.entries.map { $0.url } == [queued])
        #expect(model.isBusy)
        model.cancel()
        try await waitForIdle(model)
        #expect(model.totals.cancelled == 1)
        #expect(model.totals.copied == 0)
        #expect(!fm.fileExists(atPath: folder.appendingPathComponent("queued-hafif.svg").path))
        model.clear()
        #expect(model.entries.isEmpty)
        await model.shutdown()
    }
}
