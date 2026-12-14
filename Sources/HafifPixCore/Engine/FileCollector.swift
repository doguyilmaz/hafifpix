import Foundation

public enum FileCollector {
    public struct Result: Sendable {
        public var requests: [JobRequest] = []
        public var rejected: [URL] = []
        public var skipped = 0
    }

    public static func collect(from urls: [URL]) -> [JobRequest] { scan(urls).requests }

    public static func scan(_ urls: [URL], removeBackground: Bool = false, excluding output: URL? = nil,
                            previousRoots: [URL: URL] = [:], progress: @Sendable (Int, Int) -> Void = { _, _ in }) -> Result {
        var result = Result()
        var seen = Set<String>()
        let fm = FileManager.default
        var last = ContinuousClock.now
        let destination = output?.standardizedFileURL.path
        func append(_ url: URL, root: URL? = nil) {
            let explicit = root == nil
            let file = url.standardizedFileURL
            defer {
                if last.duration(to: .now) >= .milliseconds(100) {
                    progress(result.requests.count, result.skipped)
                    last = .now
                }
            }
            guard ImageFormat.allExtensions.contains(file.pathExtension.lowercased()), explicit || !FileReplacer.generated(file) else {
                if explicit { result.rejected.append(file) }
                else { result.skipped += 1 }
                return
            }
            guard seen.insert(file.path).inserted else { return }
            guard let version = try? FileVersion(file), let format = ImageFormat.detect(url: file) else {
                if explicit { result.rejected.append(file) }
                else { result.skipped += 1 }
                return
            }
            result.requests.append(JobRequest(url: file, format: format, removeBackground: removeBackground, version: version,
                                              inputRoot: root ?? previousRoots[file]))
        }
        for url in urls {
            if Task.isCancelled { break }
            let url = url.standardizedFileURL
            let attributes = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if attributes?.isSymbolicLink == true {
                result.rejected.append(url)
            } else if attributes?.isDirectory == true {
                guard let files = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
                                                options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                                errorHandler: { path, _ in result.rejected.append(path); return true }) else {
                    result.rejected.append(url)
                    continue
                }
                while !Task.isCancelled, let child = files.nextObject() as? URL {
                    let kind = try? child.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey])
                    if kind?.isDirectory == true && child.standardizedFileURL.path == destination {
                        files.skipDescendants()
                    } else if kind?.isRegularFile == true {
                        autoreleasepool { append(child, root: url) }
                    }
                }
            } else {
                append(url)
            }
        }
        return result
    }
}
