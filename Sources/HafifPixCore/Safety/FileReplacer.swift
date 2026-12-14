import Foundation

public struct FileVersion: Sendable, Equatable {
    let device: dev_t
    let inode: ino_t
    public let size: Int64
    private let modified: Int
    private let changed: Int

    public init(_ url: URL) throws {
        var info = stat()
        guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
            throw CocoaError(.fileReadUnknown)
        }
        device = info.st_dev
        inode = info.st_ino
        size = info.st_size
        modified = info.st_mtimespec.tv_sec &* 1_000_000_000 &+ info.st_mtimespec.tv_nsec
        changed = info.st_ctimespec.tv_sec &* 1_000_000_000 &+ info.st_ctimespec.tv_nsec
    }

    func check(_ url: URL) throws {
        try Task.checkCancellation()
        guard try FileVersion(url) == self else { throw WriteError.changed }
    }
}

enum WriteError: LocalizedError {
    case changed, insufficientSpace
    var errorDescription: String? {
        switch self {
        case .changed: LC("The source file changed. Add it again.")
        case .insufficientSpace: LC("Not enough space for undo. Save a copy instead.")
        }
    }
}

public enum FileReplacer {
    public static func generated(_ url: URL) -> Bool {
        let stem = url.deletingPathExtension().lastPathComponent.lowercased()
        let base: Substring
        if let dash = stem.lastIndex(of: "-"), Int(stem[stem.index(after: dash)...]) != nil {
            base = stem[..<dash]
        } else {
            base = stem[...]
        }
        return base.hasSuffix(".orig") || base.hasSuffix("-hafif") || base.hasSuffix("-nobg")
    }

    public static func copyName(for url: URL, ext: String) -> String {
        sibling(of: url, ext: ext).lastPathComponent
    }

    static func sibling(of url: URL, directory: URL? = nil, suffix: String = "-hafif",
                        ext: String, number: Int = 1) -> URL {
        var stem = url.deletingPathExtension().lastPathComponent
        if suffix == "-hafif" {
            var base = stem
            if let dash = stem.lastIndex(of: "-"), Int(stem[stem.index(after: dash)...]) != nil {
                base = String(stem[..<dash])
            }
            if base.lowercased().hasSuffix(suffix), base.count > suffix.count { stem = String(base.dropLast(suffix.count)) }
        }
        let index = number == 1 ? "" : "-\(number)"
        return (directory ?? url.deletingLastPathComponent())
            .appendingPathComponent("\(stem)\(suffix)\(index).\(ext)")
    }

    static func destination(for request: JobRequest, settings: OptimizationSettings) throws -> URL? {
        guard var directory = settings.outputDirectory, settings.keepFolders,
              let root = request.inputRoot else { return settings.outputDirectory }
        let parents = request.url.deletingLastPathComponent().pathComponents
        let prefix = root.pathComponents
        guard parents.starts(with: prefix) else { throw CocoaError(.fileWriteInvalidFileName) }
        for component in parents.dropFirst(prefix.count) {
            try Task.checkCancellation()
            guard component != ".", component != "..", !component.contains("/") else {
                throw CocoaError(.fileWriteInvalidFileName)
            }
            directory.appendPathComponent(component, isDirectory: true)
            if mkdir(directory.path, 0o755) != 0 {
                var status = stat()
                guard errno == EEXIST, lstat(directory.path, &status) == 0,
                      (status.st_mode & S_IFMT) == S_IFDIR else { throw CocoaError(.fileWriteNoPermission) }
            }
        }
        return directory
    }

    private static func stage<T>(_ file: URL, in directory: URL, _ action: (URL) throws -> T) throws -> T {
        let fm = FileManager.default
        let folder = directory.appendingPathComponent(".hafifpix-\(UUID().uuidString)")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: folder) }
        let staged = folder.appendingPathComponent(file.lastPathComponent)
        try fm.copyItem(at: file, to: staged)
        return try action(staged)
    }

    // RENAME_EXCL reserves the name and publishes the complete file in one operation.
    static func publish(_ file: URL, for original: URL, directory: URL? = nil,
                        suffix: String = "-hafif", ext: String, version: FileVersion,
                        settings: OptimizationSettings? = nil) throws -> URL {
        let dir = directory ?? original.deletingLastPathComponent()
        return try stage(file, in: dir) { staged in
            if let settings { try preserve(original, on: staged, settings: settings) }
            var index = 1
            while true {
                let url = sibling(of: original, directory: dir, suffix: suffix, ext: ext, number: index)
                try version.check(original)
                if renamex_np(staged.path, url.path, UInt32(RENAME_EXCL)) == 0 { return url }
                let code = errno
                if code == ENOTSUP || code == EOPNOTSUPP {
                    if try publishReserved(staged, at: url) { return url }
                } else if code != EEXIST {
                    throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
                }
                index += 1
            }
        }
    }

    // exFAT lacks RENAME_EXCL. Reserve an empty file exclusively, keeping it open through rename.
    static func publishReserved(_ staged: URL, at url: URL) throws -> Bool {
        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            if errno == EEXIST { return false }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        defer { close(fd) }
        func ownsReservation() -> Bool {
            var opened = stat(), current = stat()
            return fstat(fd, &opened) == 0 && lstat(url.path, &current) == 0 &&
                opened.st_dev == current.st_dev && opened.st_ino == current.st_ino && current.st_size == 0
        }
        guard ownsReservation() else { throw WriteError.changed }
        guard rename(staged.path, url.path) == 0 else {
            let code = errno
            if ownsReservation() { unlink(url.path) }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        return true
    }

    @discardableResult
    public static func replace(original: URL, with candidate: URL, settings: OptimizationSettings,
                               expected: FileVersion? = nil) throws -> FileVersion {
        try replace(original: original, with: candidate, settings: settings, expected: expected) { copy in
            try FileManager.default.trashItem(at: copy, resultingItemURL: nil)
        }
    }

    @discardableResult
    static func replace(original: URL, with candidate: URL, settings: OptimizationSettings,
                        expected: FileVersion?, trash: (URL) throws -> Void) throws -> FileVersion {
        let version = try expected ?? FileVersion(original)
        let fm = FileManager.default
        let dir = original.deletingLastPathComponent()
        return try stage(candidate, in: dir) { staged in
            try preserve(original, on: staged, settings: settings)
            try version.check(original)
            switch settings.backupMode {
            case .none: break
            case .sidecar:
                _ = try publish(original, for: original, suffix: ".orig", ext: original.pathExtension, version: version)
            case .trash:
                try stage(original, in: dir) { copy in
                    try trash(copy)
                }
            }
            try version.check(original)
            _ = try fm.replaceItemAt(original, withItemAt: staged)
            return try FileVersion(original)
        }
    }

    private static func preserve(_ original: URL, on staged: URL, settings: OptimizationSettings) throws {
        guard settings.preservePermissions || settings.preserveDates else { return }
        let fm = FileManager.default
        let attributes = try fm.attributesOfItem(atPath: original.path)
        var values: [FileAttributeKey: Any] = [:]
        if settings.preservePermissions { values[.posixPermissions] = attributes[.posixPermissions] }
        if settings.preserveDates {
            values[.modificationDate] = attributes[.modificationDate]
            values[.creationDate] = attributes[.creationDate]
        }
        try fm.setAttributes(values, ofItemAtPath: staged.path)
    }
}
