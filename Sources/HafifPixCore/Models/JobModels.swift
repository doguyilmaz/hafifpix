import Foundation

public struct JobID: Hashable, Sendable {
    public let raw: UUID
    public init() { raw = UUID() }
}

public enum JobStatus: Sendable, Equatable {
    case cancelled
    case skipped(String)
    case pending
    case running(step: String)
    case optimized(originalBytes: Int64, newBytes: Int64)
    /// Saved independently of the source.
    case converted(originalBytes: Int64, newBytes: Int64, outputURL: URL, removed: Bool = false, warning: String? = nil)
    case alreadyOptimal(bytes: Int64)
    case reverted(bytes: Int64)
    case failed(message: String)

    public var isFinished: Bool {
        switch self {
        case .pending, .running: false
        default: true
        }
    }
}

/// A progress or completion event for one request.
public struct JobEvent: Sendable {
    public let id: JobID
    public let status: JobStatus

    public init(id: JobID, status: JobStatus) {
        self.id = id
        self.status = status
    }
}

/// A file accepted into the queue, resolved and format-detected.
public struct JobRequest: Sendable {
    public let id: JobID
    public let url: URL
    public let format: ImageFormat

    public let version: FileVersion?
    public let pixels: Int
    let hasAuxiliaryImages: Bool
    public let removeBackground: Bool
    public let inputRoot: URL?
    public init(id: JobID = JobID(), url: URL, format: ImageFormat, removeBackground: Bool = false) {
        self.init(id: id, url: url, format: format, removeBackground: removeBackground, version: try? FileVersion(url))
    }

    init(id: JobID = JobID(), url: URL, format: ImageFormat, removeBackground: Bool, version: FileVersion?, inputRoot: URL? = nil) {
        self.inputRoot = inputRoot
        self.removeBackground = removeBackground
        self.version = version
        if format != .svg, let info = ImageIOCodec.inputInfo(of: url, format: format) {
            pixels = info.pixels
            hasAuxiliaryImages = info.hasAuxiliaryImages
        } else {
            pixels = 0
            hasAuxiliaryImages = false
        }
        self.id = id
        self.url = url
        self.format = format
    }
}

enum ProcessingError: LocalizedError {
    case notSmaller, minimumSavings, transparentJPEG, unsupported, invalidOutput, requiresCopy, requiresLossy, orientation, target, busy

    var errorDescription: String? {
        switch self {
        case .transparentJPEG: LC("JPEG cannot keep transparency. Choose PNG or WebP.")
        case .minimumSavings: LC("Minimum savings not reached")
        case .notSmaller: LC("Output is not smaller")
        case .unsupported: LC("No compatible operation for this file")
        case .invalidOutput: LC("Output failed verification")
        case .requiresCopy: LC("Resized file is larger. Save a copy instead.")
        case .requiresLossy: LC("Enable lossy compression for JPEG, HEIC or AVIF")
        case .orientation: LC("Keep metadata to preserve image orientation")
        case .target: LC("Size target could not be reached")
        case .busy: LC("File is already being processed")
        }
    }
}
