import AppIntents
import Foundation
import HafifPixCore

struct OptimizeImageIntent: AppIntent {
    static let title: LocalizedStringResource = "Optimize Image with HafifPix"

    @Parameter(title: "Image", inputConnectionBehavior: .connectToPreviousIntentResult) var image: IntentFile

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: directory) }
        let data = image.data
        guard let format = ImageFormat.sniff(data.prefix(4096)) else { throw ImageIOCodec.CodecError.unreadable }
        let url = directory.appendingPathComponent("image.\(format.fileExtensions[0])")
        try data.write(to: url)
        var settings = OptimizationSettings()
        if format == .heic || format == .avif { settings.convertTarget = .png }
        let copy = try await PreparedCopy(url: url, settings: settings)
        let source = URL(fileURLWithPath: image.filename)
        let output = try withExtendedLifetime(copy) { try Data(contentsOf: copy.output) }
        return .result(value: IntentFile(data: output,
                                         filename: FileReplacer.copyName(for: source, ext: copy.output.pathExtension),
                                         type: settings.convertTarget == .png ? .png : format.utType))
    }
}
