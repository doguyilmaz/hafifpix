import Foundation
import HafifPixCore

let usage = """
hafif: image optimizer (HafifPix CLI)

USAGE: hafif [options] <files or directories...>

OPTIONS:
  --copy                  Save a -hafif copy (default)
  --overwrite             Replace only when smaller, without changing the name
  --output <directory>    Write copies into an existing folder
  --keep-folders          Preserve subfolders under --output
  --only-smaller          Skip copies that are not smaller
  --min-savings <percent> Save copies only if at least this much smaller (1-99)
  --preset <name>         Use a saved app profile without its destination
  --list-presets          List saved app profiles
  --profile <name>        safe | web | smallest
  --lossless              No lossy compression (default). Resize changes pixels.
  --lossy                 Allow lossy encoding
  --use-app-settings      Load app preferences before CLI options
  --target-kb <n>         Limit output size, up to five lossy attempts
  --remove-background     Save a transparent subject PNG
  --strip-metadata        Remove optional metadata when supported
  --trash-source          Trash smaller conversions' originals (explicit only)
  --dry-run               List inputs and settings without writing
  --json                  Machine-readable results and settings
  --                      Treat remaining arguments as paths
  --quality <n>           Enable lossy compression and set all qualities (1-100)
  --jpeg-quality <n>      Enable lossy JPEG output (default 82)
  --png-quality <n>       Enable lossy PNG output (default 80)
  --gif-quality <n>       Enable lossy GIF output (default 80)
  --webp-quality <n>      Enable lossy WebP output (default 80)
  --level <l>             fast | normal | extra | insane (default fast)
  --convert <f>           Convert to webp | png | jpeg | heic | avif (writes sibling files)
  --resize <n>            Fit images within n pixels on the longest side
  --jobs <n>              Parallel jobs, 0 automatic, 1-\(OptimizationSettings.jobLimit) manual
  --backup <mode>         none | trash | sidecar (backups need --overwrite)
  --keep-metadata         Don't strip EXIF/color profile metadata
  --keep-dates            Preserve file modification dates
  --quiet                 Only print the summary
  --version               Print version
  --help                  Show this help
"""

struct CLIOptions {
    var settings = OptimizationSettings()
    var lossyFormats = Set<ImageFormat>()
    var dryRun = false
    var json = false
    var background = false
    var paths: [URL] = []
    var quiet = false
}

func parseArguments(_ arguments: [String]) -> CLIOptions? {
    var options = CLIOptions()
    let flags = arguments.prefix { $0 != "--" }
    if flags.contains("--use-app-settings") {
        options.settings = SettingsStorage.load()
        options.settings.convertRemovesOriginal = false
        options.settings.writeCopy = true
    }
    if arguments == ["--list-presets"] {
        for preset in SavedProfile.load() { print(preset.name) }
        exit(0)
    }
    var remaining = arguments
    let selectors = flags.indices.filter { flags[$0] == "--preset" || flags[$0] == "--profile" }
    if let index = selectors.first {
        guard selectors.count == 1, index + 1 < flags.endIndex else {
            FileHandle.standardError.write(Data("error: specify one profile or preset name\n".utf8))
            return nil
        }
        let name = flags[index + 1]
        if flags[index] == "--profile" {
            guard let profile = OptimizationSettings.Profile(rawValue: name) else {
                FileHandle.standardError.write(Data("error: expected safe, web or smallest\n".utf8))
                return nil
            }
            options.settings.apply(profile)
        } else {
            guard let preset = SavedProfile.load().first(where: { $0.named(name) }),
                  let result = preset.applying(to: options.settings) else {
                FileHandle.standardError.write(Data("error: expected a saved profile from --list-presets\n".utf8))
                return nil
            }
            options.settings = result
        }
        remaining.removeSubrange(index...index + 1)
    }
    var iterator = remaining.makeIterator()
    var lossless = false
    var trashSource = false
    var overwrite = false
    var explicitBackup = false

    func nextValue(for flag: String) -> String? {
        guard let value = iterator.next() else {
            FileHandle.standardError.write(Data("error: \(flag) requires a value\n".utf8))
            return nil
        }
        return value
    }
    func nextInt(for flag: String, in range: ClosedRange<Int>) -> Int? {
        guard let raw = nextValue(for: flag), let value = Int(raw), range.contains(value) else {
            FileHandle.standardError.write(Data("error: \(flag) expects a number in \(range)\n".utf8))
            return nil
        }
        return value
    }

    while let arg = iterator.next() {
        switch arg {
        case "--help", "-h":
            print(usage)
            exit(0)
        case "--version":
            print("hafif \(hafifVersion()) (HafifPix)")
            exit(0)
        case "--":
            while let path = iterator.next() { options.paths.append(URL(fileURLWithPath: path)) }
        case "--use-app-settings": continue
        case "--keep-folders": options.settings.keepFolders = true
        case "--only-smaller": options.settings.onlySmaller = true
        case "--min-savings":
            guard let percent = nextInt(for: arg, in: 1...99) else { return nil }
            options.settings.onlySmaller = true
            options.settings.minimumSavingsPercent = percent
        case "--dry-run": options.dryRun = true
        case "--json": options.json = true
        case "--remove-background": options.background = true
        case "--trash-source": trashSource = true
        case "--overwrite":
            overwrite = true
            options.settings.writeCopy = false
        case "--copy":
            options.settings.writeCopy = true
            overwrite = false
        case "--output":
            guard let path = nextValue(for: arg) else { return nil }
            let folder = URL(fileURLWithPath: path, isDirectory: true)
            guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
                FileHandle.standardError.write(Data("error: invalid output directory\n".utf8))
                return nil
            }
            options.settings.outputDirectory = folder
        case "--target-kb":
            guard let n = nextInt(for: arg, in: 1...1_000_000) else { return nil }
            options.settings.targetKB = n
        case "--strip-metadata": options.settings.stripMetadata = true
        case "--lossy": options.settings.lossyEnabled = true
        case "--lossless": lossless = true
        case "--quality":
            guard let q = nextInt(for: arg, in: 1...100) else { return nil }
            options.settings.lossyEnabled = true
            options.settings.jpegQuality = q
            options.settings.pngQuality = q
            options.settings.gifQuality = q
            options.settings.webpQuality = q
            options.settings.convertQuality = q
        case "--jpeg-quality":
            options.lossyFormats.insert(.jpeg)
            guard let q = nextInt(for: arg, in: 1...100) else { return nil }
            options.settings.jpegQuality = q
        case "--png-quality":
            options.lossyFormats.insert(.png)
            guard let q = nextInt(for: arg, in: 1...100) else { return nil }
            options.settings.pngQuality = q
        case "--gif-quality":
            options.lossyFormats.insert(.gif)
            guard let q = nextInt(for: arg, in: 1...100) else { return nil }
            options.settings.gifQuality = q
        case "--webp-quality":
            options.lossyFormats.insert(.webp)
            guard let q = nextInt(for: arg, in: 1...100) else { return nil }
            options.settings.webpQuality = q
        case "--level":
            guard let raw = nextValue(for: arg) else { return nil }
            switch raw {
            case "fast": options.settings.level = .fast
            case "normal": options.settings.level = .normal
            case "extra": options.settings.level = .extra
            case "insane": options.settings.level = .insane
            default:
                FileHandle.standardError.write(Data("error: unknown level '\(raw)'\n".utf8))
                return nil
            }
        case "--convert":
            guard let raw = nextValue(for: arg),
                  let target = OptimizationSettings.ConvertTarget(rawValue: raw), target != .none else {
                FileHandle.standardError.write(Data("error: --convert expects webp, png, jpeg, heic or avif\n".utf8))
                return nil
            }
            options.settings.convertTarget = target
        case "--resize":
            guard let n = nextInt(for: arg, in: 16...100_000) else { return nil }
            options.settings.resizeEnabled = true
            options.settings.maxDimension = n
        case "--jobs":
            guard let n = nextInt(for: arg, in: 0...OptimizationSettings.jobLimit) else { return nil }
            options.settings.maxConcurrentJobs = n
        case "--backup":
            guard let raw = nextValue(for: arg),
                  let mode = OptimizationSettings.BackupMode(rawValue: raw) else {
                FileHandle.standardError.write(Data("error: --backup expects none, trash or sidecar\n".utf8))
                return nil
            }
            options.settings.backupMode = mode
            explicitBackup = mode != .none
        case "--keep-metadata":
            options.settings.stripMetadata = false
        case "--keep-dates":
            options.settings.preserveDates = true
        case "--quiet", "-q":
            options.quiet = true
        default:
            if arg.hasPrefix("-") {
                FileHandle.standardError.write(Data("error: unknown option '\(arg)'\n\(usage)\n".utf8))
                return nil
            }
            options.paths.append(URL(fileURLWithPath: arg))
        }
    }

    if options.settings.convertTarget == .jpeg, options.lossyFormats.contains(.jpeg) {
        options.settings.convertQuality = options.settings.jpegQuality
    }
    if options.settings.convertTarget == .webp, options.lossyFormats.contains(.webp) {
        options.settings.convertQuality = options.settings.webpQuality
    }
    if lossless { options.settings.lossyEnabled = false }
    if lossless || options.settings.lossyEnabled { options.lossyFormats.removeAll() }
    if options.settings.keepFolders && options.settings.outputDirectory == nil && flags.contains("--keep-folders") {
        FileHandle.standardError.write(Data("error: --keep-folders requires --output\n".utf8))
        return nil
    }
    if (flags.contains("--only-smaller") || flags.contains("--min-savings")) && (overwrite || options.background) {
        FileHandle.standardError.write(Data("error: savings filters require copy mode\n".utf8))
        return nil
    }
    if explicitBackup && !overwrite || overwrite && (options.settings.outputDirectory != nil || options.settings.convertTarget != .none || options.background) ||
        trashSource && (options.settings.convertTarget == .none || options.background) ||
        options.background && (options.settings.convertTarget != .none || options.settings.targetKB != nil || options.settings.resizeEnabled) {
        FileHandle.standardError.write(Data("error: incompatible output options\n".utf8))
        return nil
    }
    if overwrite { options.settings.writeCopy = false }
    options.settings.convertRemovesOriginal = trashSource
    guard !options.paths.isEmpty else {
        print(usage)
        return nil
    }
    return options
}

/// hafif lives at HafifPix.app/Contents/Resources/bin/hafif, so the app's
/// version is in ../../Info.plist. Resolve symlinks first, since the tool is
/// usually invoked through a symlink on PATH.
func hafifVersion() -> String {
    let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    let infoPlist = executable
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Info.plist")
    if let dict = NSDictionary(contentsOf: infoPlist),
       let version = dict["CFBundleShortVersionString"] as? String {
        return version
    }
    return "dev"
}

struct Report: Encodable {
    struct Row: Encodable {
        let input: String
        var status: String
        var output: String?
        var inputBytes: Int64?
        var outputBytes: Int64?
        var message: String?
        var sourceRemoved = false
    }
    let settings: OptimizationSettings
    let lossyFormats: [String]
    let dryRun: Bool
    let background: Bool
    var files: [Row] = []
    var skippedEntries: Int
    var failures = 0
    var savedInPlace: Int64 = 0
    var copiesBytes: Int64 = 0
}

let arguments = Array(CommandLine.arguments.dropFirst())
guard let options = parseArguments(arguments) else {
    exit(1)
}

let scan = FileCollector.scan(options.paths, removeBackground: options.background, excluding: options.settings.outputDirectory)
var report = Report(settings: options.settings, lossyFormats: options.lossyFormats.map(\.rawValue).sorted(), dryRun: options.dryRun, background: options.background,
                    skippedEntries: scan.skipped)
for url in scan.rejected {
    report.failures += 1
    report.files.append(.init(input: url.path, status: "invalid", message: "Unsupported or unreadable input"))
}
if !options.json && !options.quiet {
    if options.background { print("Remove background · PNG") }
    else if !report.lossyFormats.isEmpty { print("Lossy only for " + report.lossyFormats.joined(separator: ", ")) }
    else { print(options.settings.summaryLine) }
}
if options.dryRun {
    report.files += scan.requests.map { .init(input: $0.url.path, status: "planned", inputBytes: $0.version?.size) }
} else if !scan.requests.isEmpty {
    let (events, continuation) = AsyncStream<JobEvent>.makeStream()
    let engine = OptimizationEngine(undo: false) { event in
        if event.status.isFinished { continuation.yield(event) }
    }
    let requests = Dictionary(uniqueKeysWithValues: scan.requests.map { ($0.id, $0) })
    signal(SIGINT, SIG_IGN)
    let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
    interrupt.setEventHandler { Task { await engine.cancel() } }
    interrupt.resume()
    await engine.enqueue(scan.requests, settings: options.settings, lossyFormats: options.lossyFormats)
    var remaining = requests.count
    for await event in events {
        guard let request = requests[event.id] else { continue }
        var row = Report.Row(input: request.url.path, status: "unchanged", inputBytes: request.version?.size)
        switch event.status {
        case .optimized(let old, let new):
            row.status = "optimized"
            row.output = row.input
            row.outputBytes = new
            report.savedInPlace += old - new
        case .converted(_, let new, let output, let removed, let warning):
            row.status = "copied"
            row.output = output.path
            row.outputBytes = new
            row.sourceRemoved = removed
            row.message = warning
            if warning != nil { report.failures += 1 }
            report.copiesBytes += new
        case .failed(let message):
            row.status = "failed"
            row.message = message
            report.failures += 1
        case .cancelled:
            row.status = "cancelled"
            report.failures += 1
        case .skipped(let reason):
            row.status = "skipped"
            row.message = reason
        case .alreadyOptimal(let bytes): row.outputBytes = bytes
        default: continue
        }
        report.files.append(row)
        remaining -= 1
        if remaining == 0 { break }
    }
    interrupt.cancel()
    continuation.finish()
    await engine.shutdown()
}

if options.json {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    print(String(decoding: try encoder.encode(report), as: UTF8.self))
} else {
    for row in report.files {
        let output = row.output.map { " → \($0)" } ?? ""
        let detail = row.message.map { " · \($0)" } ?? ""
        let bytes = row.outputBytes.map { " · \(Formatting.bytes($0))" } ?? ""
        let line = "\(row.status) · \(row.input)\(output)\(bytes)\(detail)"
        if row.message != nil { FileHandle.standardError.write(Data((line + "\n").utf8)) }
        else if !options.quiet { print(line) }
    }
    let groups = Dictionary(grouping: report.files, by: \.status)
    let counts = groups.keys.sorted().map { "\($0) \(groups[$0]!.count)" }.joined(separator: " · ")
    print(counts.isEmpty ? "No supported images" : counts)
    if report.savedInPlace > 0 { print("Reduced in place by \(Formatting.bytes(report.savedInPlace))") }
    if report.copiesBytes > 0 { print("New files: \(Formatting.bytes(report.copiesBytes))") }
}
exit(report.failures > 0 ? 2 : scan.requests.isEmpty ? 1 : 0)
