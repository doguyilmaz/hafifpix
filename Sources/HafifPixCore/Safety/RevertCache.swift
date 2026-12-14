import Foundation

public actor RevertCache {
    private struct Entry {
        let original: URL
        let current: FileVersion
        let bytes: Int64
    }

    private let directory: URL
    private var entries: [URL: Entry] = [:]
    private var used: Int64 = 0

    public init() {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HafifPix-revert-\(ProcessInfo.processInfo.processIdentifier)-\(UUID())")
    }

    public static func removeAbandoned() {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory
        guard let folders = try? fm.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil) else { return }
        for folder in folders where folder.lastPathComponent.hasPrefix("HafifPix-revert-") {
            let parts = folder.lastPathComponent.dropFirst("HafifPix-revert-".count).split(separator: "-", maxSplits: 1)
            guard parts.count == 2, UUID(uuidString: String(parts[1])) != nil,
                  let pid = Int32(parts[0]), pid > 0, kill(pid, 0) != 0, errno == ESRCH else { continue }
            try? fm.removeItem(at: folder)
        }
    }

    func replace(_ url: URL, with candidate: URL, settings: OptimizationSettings, expected: FileVersion) throws {
        let fm = FileManager.default
        let old = entries[url]
        if let old, old.current == expected {
            let current = try FileReplacer.replace(original: url, with: candidate, settings: settings, expected: expected)
            entries[url] = Entry(original: old.original, current: current, bytes: old.bytes)
            return
        }
        try expected.check(url)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let free = try directory.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        guard used + expected.size <= 4 * 1024 * 1024 * 1024,
              free.map({ Int64($0) > expected.size + 128 * 1024 * 1024 }) ?? true else {
            throw WriteError.insufficientSpace
        }
        let copy = directory.appendingPathComponent("\(UUID()).\(url.pathExtension)")
        do {
            try fm.copyItem(at: url, to: copy)
            let current = try FileReplacer.replace(original: url, with: candidate, settings: settings, expected: expected)
            if let old { try? fm.removeItem(at: old.original) }
            used += expected.size - (old?.bytes ?? 0)
            entries[url] = Entry(original: copy, current: current, bytes: expected.size)
        } catch {
            try? fm.removeItem(at: copy)
            throw error
        }
    }

    public func original(_ url: URL) -> URL? {
        guard let entry = entries[url], (try? FileVersion(url)) == entry.current else { return nil }
        return entry.original
    }

    public func revert(_ url: URL) throws -> Int64 {
        guard let entry = entries[url] else { throw WriteError.changed }
        var settings = OptimizationSettings()
        settings.preservePermissions = false
        let version = try FileReplacer.replace(original: url, with: entry.original, settings: settings, expected: entry.current)
        discard(url)
        return version.size
    }

    func discard(_ url: URL) {
        if let entry = entries.removeValue(forKey: url) {
            try? FileManager.default.removeItem(at: entry.original)
            used -= entry.bytes
        }
    }

    public func cleanup() {
        try? FileManager.default.removeItem(at: directory)
        entries.removeAll()
        used = 0
    }
}
