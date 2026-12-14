import Foundation
import Synchronization

public actor OptimizationEngine {
    public typealias EventHandler = @Sendable (JobEvent) -> Void

    private struct Job: Sendable {
        let request: JobRequest
        let settings: OptimizationSettings
        var cost: Int { request.removeBackground ? 32 : min(32, max(1, (request.pixels + 999_999) / 1_000_000)) }
    }

    private var pending: [Job] = []
    private var head = 0
    private var running: [JobID: Task<Void, Never>] = [:]
    private var paths = Set<URL>()
    private var pixels = 0
    private var stopped = false
    private nonisolated let paused = Atomic<Bool>(false)
    private let cache: RevertCache?
    private let emit: EventHandler

    public init(undo: Bool = true, onEvent: @escaping EventHandler) {
        cache = undo ? RevertCache() : nil
        emit = onEvent
    }

    public var isBusy: Bool { head < pending.count || !running.isEmpty }

    public func enqueue(_ requests: [JobRequest], settings: OptimizationSettings, lossyFormats: Set<ImageFormat> = []) {
        for request in requests {
            guard !stopped, paths.insert(request.url).inserted else {
                emit(JobEvent(id: request.id, status: stopped ? .cancelled : .skipped(ProcessingError.busy.localizedDescription)))
                continue
            }
            var effective = settings
            if !lossyFormats.isEmpty {
                let output = ImageFormat(rawValue: settings.convertTarget.rawValue) ?? request.format
                effective.lossyEnabled = lossyFormats.contains(output)
                if settings.convertTarget == .webp { effective.convertQuality = settings.webpQuality }
                if settings.convertTarget == .jpeg { effective.convertQuality = settings.jpegQuality }
            }
            pending.append(Job(request: request, settings: effective))
        }
        pump()
    }

    /// Pausing leaves active encoders and file commits alone. Resume only dispatches queued work.
    public nonisolated func setPaused(_ value: Bool) {
        paused.store(value, ordering: .releasing)
        if !value { Task { await pump() } }
    }

    private func pump() {
        while !stopped && head < pending.count && !paused.load(ordering: .acquiring) {
            let job = pending[head]
            guard running.count < job.settings.effectiveConcurrency, pixels + job.cost <= 32 else { break }
            head += 1
            pixels += job.cost
            let id = job.request.id
            running[id] = Task.detached(priority: .userInitiated) { [cache, emit] in
                let status = await JobExecutor.execute(job.request, settings: job.settings, cache: cache) { step in
                    emit(JobEvent(id: id, status: .running(step: step)))
                }
                await self.finished(job, status: status)
            }
        }
        if head == pending.count || (head > 512 && head * 2 >= pending.count) {
            pending.removeFirst(head)
            head = 0
        }
    }

    private func finished(_ job: Job, status: JobStatus) {
        running[job.request.id] = nil
        pixels -= job.cost
        paths.remove(job.request.url)
        emit(JobEvent(id: job.request.id, status: status))
        pump()
    }

    public func cancel(_ ids: Set<JobID>? = nil) {
        var keep: [Job] = []
        for job in pending.dropFirst(head) {
            let id = job.request.id
            if ids?.contains(id) ?? true {
                paths.remove(job.request.url)
                emit(JobEvent(id: id, status: .cancelled))
            } else { keep.append(job) }
        }
        pending = keep
        head = 0
        for (id, task) in running where ids?.contains(id) ?? true { task.cancel() }
        pump()
    }

    public func original(_ url: URL) async -> URL? { await cache?.original(url) }

    public func revert(id: JobID, url: URL) async {
        guard let cache, paths.insert(url).inserted else {
            emit(JobEvent(id: id, status: .failed(message: ProcessingError.busy.localizedDescription)))
            return
        }
        defer { paths.remove(url) }
        do {
            let bytes = try await cache.revert(url)
            emit(JobEvent(id: id, status: .reverted(bytes: bytes)))
        } catch {
            emit(JobEvent(id: id, status: .failed(message: error.localizedDescription)))
        }
    }

    public func shutdown() async {
        stopped = true
        cancel()
        let tasks = Array(running.values)
        for task in tasks { await task.value }
        await cache?.cleanup()
    }
}
