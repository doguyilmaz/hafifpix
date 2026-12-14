import Foundation

public struct OptimizationSettings: Codable, Sendable, Equatable {
    public enum Level: Int, Codable, Sendable, CaseIterable {
        case fast = 0
        case normal = 1
        case extra = 2
        case insane = 3

        public var displayName: String {
            switch self {
            case .fast: LC("Fast")
            case .normal: LC("Normal")
            case .extra: LC("Extra")
            case .insane: LC("Insane")
            }
        }
    }

    public enum BackupMode: String, Codable, Sendable, CaseIterable {
        case none
        case trash
        case sidecar

        public var displayName: String {
            switch self {
            case .none: LC("No backup (overwrite in place)")
            case .trash: LC("Move originals to Trash")
            case .sidecar: LC("Keep originals as .orig files")
            }
        }
    }

    public enum ConvertTarget: String, Codable, Sendable, CaseIterable {
        case none
        case webp
        case heic
        case avif, png, jpeg

        public var displayName: String {
            switch self {
            case .none: LC("Don't convert")
            case .webp: "WebP"
            case .heic: "HEIC"
            case .avif: "AVIF"
            case .png: "PNG"
            case .jpeg: "JPEG"
            }
        }

        public var fileExtension: String? {
            switch self {
            case .none: nil
            case .webp: "webp"
            case .heic: "heic"
            case .avif: "avif"
            case .png: "png"
            case .jpeg: "jpg"
            }
        }
    }

    public enum ToolID: String, Codable, Sendable, CaseIterable {
        case pngquant
        case oxipng
        case zopfli      // oxipng's built-in zopfli pass (Insane level)
        case jpegoptim
        case jpegtran    // MozJPEG
        case jpegli      // modern encoder; preferred for lossy JPEG when present
        case gifsicle
        case svgMinifier
        case cwebp

        public var displayName: String {
            switch self {
            case .pngquant: LC("pngquant (lossy PNG)")
            case .oxipng: LC("OxiPNG (lossless PNG)")
            case .zopfli: LC("Zopfli (extreme PNG deflate)")
            case .jpegoptim: "JPEGOptim"
            case .jpegtran: "MozJPEG jpegtran"
            case .jpegli: LC("jpegli (modern lossy JPEG)")
            case .gifsicle: "Gifsicle"
            case .svgMinifier: LC("SVG Minifier (built-in)")
            case .cwebp: "cwebp (WebP)"
            }
        }
    }

    public var lossyEnabled: Bool = false
    public var jpegQuality: Int = 82
    public var pngQuality: Int = 80
    public var gifQuality: Int = 80
    public var webpQuality: Int = 80
    public var level: Level = .fast

    public var stripPNGMetadata: Bool = false
    public var stripJPEGMetadata: Bool = false
    public var preservePermissions: Bool = true
    public var preserveDates: Bool = false

    public var writeCopy = true
    public var outputDirectory: URL?
    public var keepFolders = false
    public var onlySmaller = false
    public var minimumSavingsPercent = 0

    func checkSavings(original: Int64, output: Int64) throws {
        guard onlySmaller else { return }
        guard output < original else { throw ProcessingError.notSmaller }
        let percent = Int64(min(99, max(0, minimumSavingsPercent)))
        let threshold = original / 100 * percent + (original % 100 * percent + 99) / 100
        guard original - output >= threshold else { throw ProcessingError.minimumSavings }
    }
    public var targetKB: Int?
    public var stripWebPMetadata = false
    public var backupMode: BackupMode = .none

    public var resizeEnabled: Bool = false
    public var maxDimension: Int = 2048

    public var convertTarget: ConvertTarget = .none
    public var convertQuality: Int = 85
    /// When converting, delete the source file if conversion won (smaller file).
    public var convertRemovesOriginal: Bool = false

    public var disabledTools: Set<ToolID> = []
    /// Zero uses a bounded automatic budget.
    public var maxConcurrentJobs: Int = 0

    public init() {}

    public enum Profile: String, CaseIterable, Sendable {
        case safe, web, smallest

        public var title: String {
            switch self {
            case .safe: LC("Safe")
            case .web: LC("Web")
            case .smallest: LC("Smallest")
            }
        }
    }

    public mutating func apply(_ profile: Profile) {
        lossyEnabled = profile != .safe
        level = profile == .smallest ? .extra : .fast
        writeCopy = true
        convertTarget = profile == .web ? .webp : .none
        convertRemovesOriginal = false
        resizeEnabled = false
        targetKB = nil
        jpegQuality = profile == .smallest ? 72 : 82
        pngQuality = profile == .smallest ? 70 : 80
        gifQuality = pngQuality
        webpQuality = pngQuality
        convertQuality = profile == .smallest ? 72 : 85
        stripJPEGMetadata = lossyEnabled
        stripPNGMetadata = lossyEnabled
        stripWebPMetadata = lossyEnabled
    }

    public var activeProfile: Profile? {
        Profile.allCases.first { profile in
            var preset = self
            preset.apply(profile)
            return preset == self
        }
    }

    public var makesCopy: Bool { writeCopy || convertTarget != .none || outputDirectory != nil }

    public var webPMethod: String {
        switch level {
        case .fast, .normal: "4"
        case .extra: "5"
        case .insane: "6"
        }
    }

    public var stripMetadata: Bool {
        get { stripPNGMetadata && stripJPEGMetadata && stripWebPMetadata }
        set {
            stripJPEGMetadata = newValue
            stripPNGMetadata = newValue
            stripWebPMetadata = newValue
        }
    }

    public func isEnabled(_ tool: ToolID) -> Bool {
        !disabledTools.contains(tool)
    }

    public static let jobLimit = 32

    public var effectiveConcurrency: Int {
        maxConcurrentJobs > 0 ? min(maxConcurrentJobs, Self.jobLimit) : min(3, ProcessInfo.processInfo.activeProcessorCount)
    }

    public var compressionTitle: String { lossyEnabled ? LC("Lossy") : LC("Lossless optimization") }

    public var summaryLine: String { summary(includeOutput: true) }

    public func summary(includeOutput: Bool) -> String {
        var parts = [compressionTitle, level.displayName]
        if resizeEnabled { parts.append(LC("Fit to \(maxDimension)px")) }
        if convertTarget != .none { parts.append(convertTarget.displayName) }
        if let targetKB { parts.append("\(targetKB) KB") }
        if includeOutput { parts.append(makesCopy ? LC("Save a copy") : backupMode.displayName) }
        if convertTarget != .none && convertRemovesOriginal { parts.append(BackupMode.trash.displayName) }
        return parts.joined(separator: " · ")
    }
}

/// Shared persistence between the app and the CLI.
public enum SettingsStorage {
    // Must differ from the bundle identifier; macOS rejects a suite that
    // equals it (and the app/CLI would then not share settings).
    public static let suiteName = "com.doguyilmaz.HafifPix.settings"
    static let key = "settings.v1"

    public static func load() -> OptimizationSettings {
        guard let defaults = UserDefaults(suiteName: suiteName),
              let data = defaults.data(forKey: key),
              let settings = try? decode(data) else {
            return OptimizationSettings()
        }
        return settings
    }

    static func decode(_ data: Data) throws -> OptimizationSettings {
        let decoder = JSONDecoder()
        if let settings = try? decoder.decode(OptimizationSettings.self, from: data) { return settings }
        let encoded = try JSONEncoder().encode(OptimizationSettings())
        var fields = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] ?? [:]
        let saved = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        fields.merge(saved) { _, value in value }
        if saved["writeCopy"] == nil, saved["backupMode"] as? String != "none", saved["backupMode"] != nil {
            fields["writeCopy"] = false
        }
        let migrated = try decoder.decode(OptimizationSettings.self, from: JSONSerialization.data(withJSONObject: fields))
        var oldDefaults = OptimizationSettings()
        oldDefaults.lossyEnabled = true
        oldDefaults.level = .normal
        oldDefaults.stripJPEGMetadata = true
        oldDefaults.stripPNGMetadata = true
        return saved["writeCopy"] == nil && migrated == oldDefaults ? OptimizationSettings() : migrated
    }

    public static func save(_ settings: OptimizationSettings) {
        guard let defaults = UserDefaults(suiteName: suiteName),
              let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: key)
    }
}
