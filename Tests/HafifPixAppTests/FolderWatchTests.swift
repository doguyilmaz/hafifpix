import Foundation
import Testing
@testable import HafifPixApp

@MainActor
struct FolderWatchTests {
    @Test(arguments: ["png", "svg"])
    func interruptedWriteDoesNotPublishAPartialFile(_ format: String) async throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: directory) }
        let image = directory.appendingPathComponent("new.\(format)")
        let partialSVG = "<svg><rect width=\"25\"/>"
        let split = format == "png" ? 24 : partialSVG.utf8.count
        let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
        let original = format == "png" ? png : Data((partialSVG + "</svg>").utf8)
        try original.write(to: directory.appendingPathComponent("existing.\(format)"))
        var sizes: [Int] = []
        let watcher = try #require(FolderWatch(folder: directory) { urls in
            for url in urls {
                if let data = try? Data(contentsOf: url) { sizes.append(data.count) }
            }
        })
        defer { withExtendedLifetime(watcher) {} }
        try await Task.sleep(for: .milliseconds(100))
        try original.write(to: directory.appendingPathComponent("copy-hafif.\(format)"))
        try original.prefix(split).write(to: image)
        let writer = try FileHandle(forWritingTo: image)
        try writer.seekToEnd()
        try await Task.sleep(for: .milliseconds(1250))
        #expect(sizes.isEmpty)
        try writer.write(contentsOf: original.dropFirst(split))
        try writer.close()
        let deadline = ContinuousClock.now + .seconds(4)
        while sizes.isEmpty && .now < deadline { try await Task.sleep(for: .milliseconds(50)) }
        #expect(sizes == [original.count])
    }
}
