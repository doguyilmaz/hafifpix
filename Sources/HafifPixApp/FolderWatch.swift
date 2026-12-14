import AppKit
import HafifPixCore

final class FolderWatch: Sendable {
    private final class Monitor: @unchecked Sendable {
        // All mutable state is confined to the source's serial queue.
        let queue = DispatchQueue(label: "HafifPix.folder", qos: .utility)
        let folder: URL
        var known: Set<URL>?
        var pending: DispatchWorkItem?
        struct Arrival {
            let version: FileVersion
            var incompleteSince: ContinuousClock.Instant?
        }
        var checking: [URL: Arrival] = [:]
        let onAdd: @MainActor @Sendable ([URL]) -> Void

        init(folder: URL, onAdd: @escaping @MainActor @Sendable ([URL]) -> Void) {
            self.folder = folder
            self.onAdd = onAdd
        }

        func refresh() {
            guard let children = try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [], options: .skipsHiddenFiles
            ) else { return }
            let files = Set(children.lazy.filter {
                ImageFormat.allExtensions.contains($0.pathExtension.lowercased()) && !FileReplacer.generated($0)
            })
            defer { known = files }
            guard let known else { return }
            let wasIdle = checking.isEmpty
            for file in files.subtracting(known) {
                if let version = try? FileVersion(file) { checking[file] = Arrival(version: version) }
            }
            if wasIdle && !checking.isEmpty { checkWhenStable() }
        }

        // Read only the header and trailer while an incoming file may still be open.
        private static func appearsComplete(_ file: URL, size: Int64) -> Bool {
            guard size >= 12, let handle = try? FileHandle(forReadingFrom: file) else { return false }
            defer { try? handle.close() }
            guard let header = try? handle.read(upToCount: 4096),
                  let format = ImageFormat.sniff(header) else { return false }
            func tail(_ count: Int) -> Data {
                if size <= header.count { return header.suffix(count) }
                do {
                    try handle.seek(toOffset: UInt64(max(0, size - Int64(count))))
                    return try handle.read(upToCount: count) ?? Data()
                } catch { return Data() }
            }
            switch format {
            case .png:
                return tail(12).elementsEqual([0, 0, 0, 0, 0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82]) // IEND
            case .jpeg: return tail(2).elementsEqual([0xff, 0xd9])
            case .gif: return tail(1).last == 0x3b
            case .webp:
                let length = header.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self).littleEndian }
                return Int64(length) + 8 == size
            case .svg:
                let end = String(decoding: tail(4096), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if end.contains("</svg>") { return true }
                let start = String(decoding: header, as: UTF8.self)
                guard let root = start.range(of: "<svg"), let close = start[root.upperBound...].firstIndex(of: ">") else {
                    return false
                }
                return start[..<close].hasSuffix("/")
            case .heic, .avif:
                guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return false }
                return CGImageSourceGetStatus(source) == .statusComplete && CGImageSourceGetCount(source) > 0
            }
        }

        // A directory notification can precede the last write to a newly arriving file.
        private func checkWhenStable() {
            queue.asyncAfter(deadline: .now() + .milliseconds(450)) { [weak self] in
                guard let self else { return }
                var ready: [URL] = []
                var writing: [URL: Arrival] = [:]
                for (file, previous) in checking {
                    guard let current = try? FileVersion(file) else { continue }
                    if current != previous.version {
                        writing[file] = Arrival(version: current)
                    } else if let since = previous.incompleteSince {
                        // Report malformed files through the regular pipeline after a bounded wait.
                        if since.duration(to: .now) < .seconds(30) { writing[file] = previous }
                        else { ready.append(file) }
                    } else if Self.appearsComplete(file, size: current.size) {
                        ready.append(file)
                    } else {
                        writing[file] = Arrival(version: current, incompleteSince: .now)
                    }
                }
                checking = writing
                if !writing.isEmpty { checkWhenStable() }
                if !ready.isEmpty { Task { @MainActor [onAdd, ready] in onAdd(ready) } }
            }
        }
    }

    private let source: any DispatchSourceFileSystemObject

    init?(folder: URL, onAdd: @escaping @MainActor @Sendable ([URL]) -> Void) {
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let monitor = Monitor(folder: folder, onAdd: onAdd)
        source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete],
                                                            queue: monitor.queue)
        monitor.queue.async { monitor.refresh() }
        source.setEventHandler {
            monitor.pending?.cancel()
            let item = DispatchWorkItem { [weak monitor] in monitor?.refresh() }
            monitor.pending = item
            monitor.queue.asyncAfter(deadline: .now() + .milliseconds(250), execute: item)
        }
        source.setCancelHandler { close(fd) }
        source.resume()
    }

    deinit { source.cancel() }
}

extension AppModel {
    func chooseFolder(watch: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = !watch
        panel.present { [weak self] result in
            guard result == .OK, let folder = panel.url, let self else { return }
            if watch {
                self.watcher = FolderWatch(folder: folder) { [weak self] urls in
                    guard self?.watchedFolder == folder else { return }
                    self?.add(urls: urls, copiesOnly: true)
                }
                self.watchedFolder = self.watcher == nil ? nil : folder
                if self.watcher == nil { self.message = L("Cannot read the original file") }
            } else {
                self.settings.outputDirectory = folder
                self.settings.writeCopy = true
            }
        }
    }

    func pasteImages() {
        let pasteboard = NSPasteboard.general
        if let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !files.isEmpty {
            add(urls: files, copiesOnly: true)
            return
        }
        guard let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff) else {
            message = L("No supported image or unreadable input")
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Clipboard.png"
        panel.present { [weak self] response in
            guard response == .OK, let self, let url = panel.url else { return }
            Task.detached {
                do {
                    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                        throw ImageIOCodec.CodecError.unreadable
                    }
                    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).png")
                    defer { try? FileManager.default.removeItem(at: temp) }
                    try ImageIOCodec.encode(images: [image], to: .png, quality: 100, output: temp)
                    try FileManager.default.copyItem(at: temp, to: url)
                    await self.add(urls: [url], copiesOnly: true)
                } catch { await MainActor.run { self.message = error.localizedDescription } }
            }
        }
    }
}
