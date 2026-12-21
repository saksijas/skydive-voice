import Foundation

/// Something that can say a piece of text and return when it has finished (or was stopped).
@MainActor public protocol SpeechProvider: AnyObject {
    var name: String { get }
    func speak(_ text: String) async throws
    func stop()
}

/// Speaks queued text one piece at a time. If the chosen provider fails, the same text is spoken
/// with the fallback (on-device) provider and the failure is reported, never swallowed.
@MainActor public final class SpeechQueue {
    public enum Event: Equatable {
        case started(String, provider: String)
        case failed(String)
        case idle
    }

    public var onEvent: ((Event) -> Void)?
    public private(set) var isSpeaking = false
    public var pendingCount: Int { items.count }

    private let primary: () -> SpeechProvider
    private let fallback: SpeechProvider?
    private let maxChunk: Int
    private var items: [String] = []
    private var current: SpeechProvider?
    private var generation = 0
    private var runner: Task<Void, Never>?
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []

    /// `primary` is asked for each item, so a settings change applies to the next sentence.
    public init(primary: @escaping () -> SpeechProvider, fallback: SpeechProvider?, maxChunk: Int = 800) {
        self.primary = primary; self.fallback = fallback; self.maxChunk = maxChunk
    }

    public func enqueue(_ text: String) {
        let chunks = SpeechText.chunks(text, maxChars: maxChunk)
        guard !chunks.isEmpty else { return }
        items.append(contentsOf: chunks)
        startIfNeeded()
    }

    /// Stops the sentence being spoken and continues with the next one.
    public func skipCurrent() { current?.stop() }

    /// Stops speaking and forgets everything queued.
    public func stopAll() {
        generation += 1
        items.removeAll()
        current?.stop()
    }

    public func waitUntilIdle() async {
        if runner == nil && items.isEmpty { return }
        await withCheckedContinuation { idleWaiters.append($0) }
    }

    private func startIfNeeded() {
        guard runner == nil else { return }
        runner = Task { @MainActor [weak self] in await self?.run() }
    }

    private func run() async {
        isSpeaking = true
        while !items.isEmpty {
            let text = items.removeFirst()
            let startedIn = generation
            let provider = primary()
            current = provider
            onEvent?(.started(text, provider: provider.name))
            do {
                try await provider.speak(text)
            } catch {
                onEvent?(.failed(error.localizedDescription))
                if let fallback, fallback !== provider, startedIn == generation {
                    current = fallback
                    onEvent?(.started(text, provider: fallback.name))
                    do { try await fallback.speak(text) } catch { onEvent?(.failed(error.localizedDescription)) }
                }
            }
            current = nil
        }
        isSpeaking = false
        runner = nil
        onEvent?(.idle)
        let waiters = idleWaiters
        idleWaiters = []
        waiters.forEach { $0.resume() }
    }
}

/// A source of visible text, polled by the pipeline. Returns the paragraphs visible right now.
@MainActor public protocol TextSource: AnyObject {
    func snapshot() async throws -> [String]
}

/// One watch loop iteration: snapshot -> tracker -> sentences to speak.
@MainActor public final class WatchPipeline {
    public private(set) var lastError: String?
    public private(set) var lastParagraphCount = 0
    private let source: TextSource
    private var tracker: ResponseTracker
    private let clock: () -> Double
    private let emit: (String) -> Void

    public init(source: TextSource, config: TrackerConfig, clock: @escaping () -> Double, emit: @escaping (String) -> Void) {
        self.source = source; self.tracker = ResponseTracker(config: config); self.clock = clock; self.emit = emit
    }

    public func step() async {
        do {
            let paragraphs = try await source.snapshot()
            lastParagraphCount = paragraphs.count
            lastError = nil
            for sentence in tracker.ingest(paragraphs: paragraphs, at: clock()) { emit(sentence) }
        } catch {
            // Keep the tracker's memory: a failed frame must not make old text look new afterwards.
            lastError = error.localizedDescription
        }
    }
}
