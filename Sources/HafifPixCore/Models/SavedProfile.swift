import Foundation

public struct SavedProfile: Identifiable, Equatable, Sendable, Codable {
    public var id: String { name }
    public let name: String
    private let options: Data

    public init?(name: String, settings: OptimizationSettings) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("--"), trimmed.count <= 64,
              trimmed.rangeOfCharacter(from: .controlCharacters) == nil,
              let data = try? JSONEncoder().encode(Self.portable(settings)) else { return nil }
        self.name = trimmed
        options = data
    }

    // Output paths and destructive behavior never travel with a preset.
    private static func portable(_ source: OptimizationSettings) -> OptimizationSettings {
        var value = source
        value.outputDirectory = nil
        value.writeCopy = true
        value.convertRemovesOriginal = false
        value.backupMode = .none
        value.maxConcurrentJobs = 0
        return value
    }

    public func applying(to current: OptimizationSettings) -> OptimizationSettings? {
        guard let saved = try? SettingsStorage.decode(options) else { return nil }
        var result = Self.portable(saved)
        result.outputDirectory = current.outputDirectory
        result.maxConcurrentJobs = current.maxConcurrentJobs
        result.backupMode = current.backupMode
        return result
    }

    public func named(_ text: String) -> Bool {
        name.caseInsensitiveCompare(text.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
    }

    private static let key = "profiles.v1"

    public static func load(from defaults: UserDefaults? = UserDefaults(suiteName: SettingsStorage.suiteName)) -> [Self] {
        guard let data = defaults?.data(forKey: key),
              let saved = try? JSONDecoder().decode([Self].self, from: data) else { return [] }
        return saved.filter { $0.applying(to: OptimizationSettings()) != nil }
    }

    public static func save(_ profiles: [Self], to defaults: UserDefaults? = UserDefaults(suiteName: SettingsStorage.suiteName)) {
        guard let defaults else { return }
        var updated = profiles
        if let data = defaults.data(forKey: key) {
            guard let previous = try? JSONDecoder().decode([Self].self, from: data) else { return }
            updated += previous.filter { $0.applying(to: OptimizationSettings()) == nil }
        }
        if let data = try? JSONEncoder().encode(updated) { defaults.set(data, forKey: key) }
    }
}
