import Foundation
import Observation
import Synchronization
import HafifPixCore

private final class EventBuffer: Sendable {
    private let events = Mutex<[JobID: JobEvent]>([:])

    func receive(_ event: JobEvent, owner: AppModel) {
        let first = events.withLock { pending in
            let empty = pending.isEmpty
            pending[event.id] = event
            return empty
        }
        if first {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(32))
                let batch = events.withLock { pending in
                    let result = pending
                    pending = [:]
                    return result
                }
                owner.apply(batch.values)
            }
        }
    }
}

@MainActor
@Observable
final class AppModel {
    struct Entry: Identifiable {
        enum DisplayStatus: Equatable {
            case pending, running(String), optimized, converted(URL), alreadyOptimal, reverted
            case skipped(String), cancelled, failed(String)
        }

        let id: UUID
        let url: URL
        let format: ImageFormat
        var inputRoot: URL?
        var originalBytes: Int64
        var currentBytes: Int64
        var status: DisplayStatus = .pending
        var jobID: JobID
        var canRevert = false
        var sourceRemoved = false
        var warning: String?
        var background = false
        var copiesOnly = false

        var resultURL: URL {
            if case .converted(let url) = status { return url }
            return url
        }
        var name: String { url.lastPathComponent }
        var savedBytes: Int64 { max(0, originalBytes - currentBytes) }
        var busy: Bool { statusRank < 2 }
        var canCompare: Bool { format != .svg && !busy && !sourceRemoved && (canRevert || resultURL != url) }
        var hasError: Bool {
            if case .failed = status { return true }
            return warning != nil
        }
        var hasResult: Bool {
            switch status {
            case .converted, .optimized, .alreadyOptimal, .reverted: true
            default: false
            }
        }
        var retryable: Bool {
            switch status {
            case .cancelled, .failed: true
            default: false
            }
        }

        var statusText: String {
            switch status {
            case .pending: L("Waiting")
            case .running(let step): step
            case .optimized: L("Saved \(Formatting.bytes(savedBytes))")
            case .converted(let out): warning ?? "→ \(out.lastPathComponent)"
            case .alreadyOptimal: L("Already optimized")
            case .reverted: L("Reverted to original")
            case .failed(let message), .skipped(let message): message
            case .cancelled: L("Cancelled")
            }
        }

        var statusRank: Int {
            switch status {
            case .pending: 0
            case .running: 1
            case .optimized: 2
            case .converted: 3
            case .alreadyOptimal: 4
            case .reverted: 5
            case .failed: 6
            case .skipped: 7
            case .cancelled: 8
            }
        }

        var savingsFraction: Double {
            originalBytes > 0 ? Double(originalBytes - currentBytes) / Double(originalBytes) : 0
        }
    }

    struct Totals {
        var warnings = 0
        var active = 0, failed = 0, skipped = 0, cancelled = 0, copied = 0, unchanged = 0, reverted = 0
        var saved: Int64 = 0
        var added: Int64 = 0

        mutating func count(_ entry: Entry, by n: Int) {
            switch entry.status {
            case .pending, .running: active += n
            case .failed: failed += n
            case .skipped: skipped += n
            case .cancelled: cancelled += n
            case .converted:
                added += Int64(n) * entry.currentBytes
                copied += n
                if entry.warning != nil { warnings += n }
            case .optimized: saved += Int64(n) * entry.savedBytes
            case .alreadyOptimal: unchanged += n
            case .reverted: reverted += n
            }
        }
    }

    var failuresOnly = false { didSet { rebuildFilter() } }
    var searchText = "" { didSet { rebuildFilter() } }
    var hasFilter: Bool { failuresOnly || !searchText.isEmpty }
    private var filtered = IndexSet()
    private var filteredTotals = Totals()
    var visibleCount: Int { hasFilter ? filtered.count : entries.count }
    var visibleTotals: Totals { hasFilter ? filteredTotals : totals }
    var visibleEntries: [Entry] { hasFilter ? filtered.map { entries[$0] } : entries }

    private func rebuildFilter() {
        var indices = IndexSet()
        var counts = Totals()
        if hasFilter {
            for (index, row) in entries.enumerated() where matches(row) {
                indices.insert(index)
                counts.count(row, by: 1)
            }
        }
        filtered = indices
        filteredTotals = counts
    }

    private func refreshFilter(at index: Int, previous: Entry?) {
        guard hasFilter else { return }
        if let previous, filtered.remove(index) != nil { filteredTotals.count(previous, by: -1) }
        let row = entries[index]
        if matches(row) {
            filtered.insert(index)
            filteredTotals.count(row, by: 1)
        }
    }

    private func matches(_ row: Entry) -> Bool {
        guard !failuresOnly || row.hasError else { return false }
        return searchText.isEmpty || row.name.localizedStandardContains(searchText)
            || (row.resultURL != row.url && row.resultURL.lastPathComponent.localizedStandardContains(searchText))
    }

    private(set) var paused = false
    func togglePause() {
        paused.toggle()
        updateQueue()
    }

    private func updateQueue() {
        Task { await engine.setPaused(paused) }
    }

    var profiles = SavedProfile.load() {
        didSet { SavedProfile.save(profiles) }
    }
    var selectedProfile: String?
    var activeProfileTitle: String {
        if let selectedProfile, let profile = profiles.first(where: { $0.name == selectedProfile }),
           profile.applying(to: settings) == settings { return profile.name }
        return settings.activeProfile?.title ?? L("Custom")
    }
    private(set) var entries: [Entry] = []
    private(set) var totals = Totals()
    private(set) var scanCount = 0
    private(set) var found = 0
    private(set) var scanSkipped = 0
    private(set) var ignored = 0
    var message: String?
    var watchedFolder: URL?
    var watcher: FolderWatch?
    var comparison: Comparison?
    private(set) var preview: Task<Void, Never>?
    var settings: OptimizationSettings {
        didSet { SettingsStorage.save(settings) }
    }

    @ObservationIgnored private var positions: [UUID: Int] = [:]
    private(set) var filenameCounts: [String: Int] = [:]
    @ObservationIgnored private var byURL: [URL: UUID] = [:]
    @ObservationIgnored private var jobs: [JobID: UUID] = [:]
    @ObservationIgnored private var scans: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var closing = false
    @ObservationIgnored private let buffer = EventBuffer()
    @ObservationIgnored private lazy var engine = OptimizationEngine { [weak self] event in
        guard let self else { return }
        self.buffer.receive(event, owner: self)
    }

    init(settings: OptimizationSettings = SettingsStorage.load()) {
        self.settings = settings
        Task.detached(priority: .utility) { RevertCache.removeAbandoned() }
    }

    var isBusy: Bool { totals.active > 0 || scanCount > 0 || preview != nil }

    func review(_ url: URL) {
        guard !isBusy else { return }
        let snapshot = settings
        preview = Task {
            defer { preview = nil }
            do {
                let draft = try await PreparedCopy(url: url, settings: snapshot)
                try Task.checkCancellation()
                comparison = Comparison(before: draft.original, after: draft.output, draft: draft)
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
        }
    }
    func entry(_ id: UUID) -> Entry? { positions[id].map { entries[$0] } }
    func selected(_ ids: Set<UUID>) -> [Entry] { ids.compactMap { entry($0) } }

    func add(urls: [URL], background: Bool = false, copiesOnly: Bool = false,
             previousRoots: [URL: URL] = [:]) {
        guard !closing, !urls.isEmpty else { return }
        var snapshot = settings
        if copiesOnly || background {
            snapshot.writeCopy = true
            snapshot.convertRemovesOriginal = false
        }
        let id = UUID()
        if scanCount == 0 { found = 0; scanSkipped = 0 }
        scanCount += 1
        scans[id] = Task.detached(priority: .userInitiated) { [snapshot] in
            let scan = FileCollector.scan(urls, removeBackground: background, excluding: snapshot.outputDirectory, previousRoots: previousRoots) { found, skipped in
                Task { @MainActor in
                    if self.scans[id] != nil { self.found = found; self.scanSkipped = skipped }
                }
            }
            await self.finishScan(id, scan: scan, settings: snapshot, copiesOnly: copiesOnly || background)
        }
    }

    private func finishScan(_ id: UUID, scan: FileCollector.Result, settings: OptimizationSettings, copiesOnly: Bool) async {
        guard scans.removeValue(forKey: id) != nil else { return }
        scanCount -= 1
        guard !Task.isCancelled, !closing else { return }
        ignored += scan.skipped + scan.rejected.count
        if !scan.rejected.isEmpty || scan.requests.isEmpty && !isBusy {
            message = ([L("No supported image or unreadable input")] + scan.rejected.prefix(5).map(\.lastPathComponent)).joined(separator: "\n")
        }
        var accepted: [JobRequest] = []
        for request in scan.requests {
            let existing = byURL[request.url].flatMap { positions[$0] }
            if let existing, entries[existing].busy { continue }
            let bytes = request.version?.size ?? 0
            let entry = Entry(id: existing.map { entries[$0].id } ?? UUID(), url: request.url,
                              format: request.format, inputRoot: request.inputRoot, originalBytes: bytes, currentBytes: bytes,
                              jobID: request.id, canRevert: existing.map { entries[$0].canRevert } ?? false,
                              background: request.removeBackground, copiesOnly: copiesOnly)
            if let existing {
                let previous = entries[existing]
                totals.count(previous, by: -1)
                entries[existing] = entry
                refreshFilter(at: existing, previous: previous)
            } else {
                filenameCounts[entry.name, default: 0] += 1
                byURL[entry.url] = entry.id
                positions[entry.id] = entries.count
                entries.append(entry)
                refreshFilter(at: entries.count - 1, previous: nil)
            }
            totals.count(entry, by: 1)
            jobs[request.id] = entry.id
            accepted.append(request)
        }
        await engine.enqueue(accepted, settings: settings)
    }

    func again(ids: Set<UUID>? = nil, failedOnly: Bool = false) {
        let candidates = ids.map { selected($0).filter { matches($0) } } ?? visibleEntries
        let rows = candidates.filter {
            !$0.busy && !$0.sourceRemoved && (!failedOnly || $0.retryable)
        }
        for (background, copiesOnly) in [(false, false), (false, true), (true, true)] {
            let group = rows.filter { $0.background == background && $0.copiesOnly == copiesOnly }
            guard !group.isEmpty else { continue }
            resubmit(group, background: background, copiesOnly: copiesOnly)
        }
    }

    private func resubmit(_ rows: [Entry], background: Bool, copiesOnly: Bool) {
        var roots: [URL: URL] = [:]
        for entry in rows { roots[entry.url] = entry.inputRoot }
        add(urls: rows.map(\.url), background: background, copiesOnly: copiesOnly, previousRoots: roots)
    }

    func cancel(ids: Set<UUID>? = nil) {
        if ids == nil {
            preview?.cancel()
            scans.values.forEach { $0.cancel() }
            scans.removeAll()
            scanCount = 0
        }
        let pending = ids.map { Set(selected($0).filter(\.busy).map(\.jobID)) }
        Task {
            await engine.cancel(pending)
            if paused && ids == nil {
                paused = false
                await engine.setPaused(false)
            }
        }
    }

    func clear() {
        let ids = Set(visibleEntries.lazy.filter { !$0.busy }.map(\.id))
        if !hasFilter { ignored = 0 }
        failuresOnly = false
        searchText = ""
        remove(ids: ids)
    }

    func remove(ids: Set<UUID>) {
        entries.removeAll { entry in
            guard !entry.busy, ids.contains(entry.id) else { return false }
            totals.count(entry, by: -1)
            filenameCounts[entry.name, default: 1] -= 1
            if filenameCounts[entry.name] == 0 { filenameCounts[entry.name] = nil }
            byURL[entry.url] = nil
            positions[entry.id] = nil
            return true
        }
        for index in entries.indices { positions[entries[index].id] = index }
        if entries.isEmpty { failuresOnly = false; searchText = "" }
        else if hasFilter { rebuildFilter() }
    }

    func revert(entryID: UUID) {
        guard let index = positions[entryID], entries[index].canRevert, !entries[index].busy else { return }
        let id = JobID()
        let url = entries[index].url
        totals.count(entries[index], by: -1)
        let previous = entries[index]
        entries[index].status = .pending
        entries[index].warning = nil
        refreshFilter(at: index, previous: previous)
        entries[index].jobID = id
        jobs[id] = entryID
        totals.active += 1
        Task { await engine.revert(id: id, url: url) }
    }

    func removeBackground(entryIDs: Set<UUID>) {
        let rows = selected(entryIDs).filter { !$0.busy && !$0.sourceRemoved && $0.format != .svg }
        resubmit(rows, background: true, copiesOnly: true)
    }

    func compare(_ entry: Entry) {
        guard entry.canCompare else { return }
        Task {
            let original = entry.resultURL == entry.url ? await engine.original(entry.url) : entry.url
            if let original {
                comparison = Comparison(before: original, after: entry.resultURL)
            } else {
                message = L("Cannot read the original file")
            }
        }
    }

    func shutdown() async {
        closing = true
        watcher = nil
        let tasks = Array(scans.values)
        cancel()
        await engine.shutdown()
        await preview?.value
        for task in tasks { await task.value }
    }

    fileprivate func apply(_ events: Dictionary<JobID, JobEvent>.Values) {
        for event in events {
            guard let id = jobs[event.id], let index = positions[id], entries[index].jobID == event.id else { continue }
            var entry = entries[index]
            switch event.status {
            case .pending: continue
            case .running(let step): entry.status = .running(step)
            case .optimized(let old, let new):
                entry.originalBytes = old
                entry.currentBytes = new
                entry.status = .optimized
                entry.canRevert = true
            case .converted(let old, let new, let url, let removed, let warning):
                entry.originalBytes = old
                entry.currentBytes = new
                entry.status = .converted(url)
                entry.sourceRemoved = removed
                if removed { entry.canRevert = false }
                entry.warning = warning
            case .alreadyOptimal: entry.status = .alreadyOptimal
            case .reverted(let bytes):
                entry.currentBytes = bytes
                entry.originalBytes = bytes
                entry.status = .reverted
                entry.canRevert = false
            case .failed(let error): entry.status = .failed(error)
            case .skipped(let reason): entry.status = .skipped(reason)
            case .cancelled: entry.status = .cancelled
            }
            if event.status.isFinished {
                jobs[event.id] = nil
                totals.active -= 1
                totals.count(entry, by: 1)
            }
            let previous = entries[index]
            entries[index] = entry
            if event.status.isFinished { refreshFilter(at: index, previous: previous) }
        }
        if paused && !isBusy { togglePause() }
    }
}
